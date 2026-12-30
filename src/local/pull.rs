use super::{Model, engine};
use anyhow::{Context, Result, anyhow, bail};
use futures::StreamExt;
use sha2::{Digest, Sha256};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};
use tokio_util::sync::CancellationToken;

const TRIES: u32 = 6;
const SPARE: u64 = 3_000_000_000;

#[derive(Clone, Copy, Debug)]
pub struct Progress {
    pub received: u64,
    pub total: u64,
    pub rate: f64,
}

pub struct Item<'a> {
    pub url: String,
    pub target: PathBuf,
    pub bytes: u64,
    pub sha256: &'a str,
}

struct Meter<'a> {
    total: u64,
    received: u64,
    rate: f64,
    since: Instant,
    fresh: u64,
    tell: &'a (dyn Fn(Progress) + Send + Sync),
}

impl Meter<'_> {
    fn add(&mut self, bytes: u64) {
        self.received += bytes;
        self.fresh += bytes;
        let passed = self.since.elapsed().as_secs_f64();
        if passed < 0.25 {
            return;
        }
        let now = self.fresh as f64 / passed;
        self.rate = match self.rate {
            0.0 => now,
            old => old * 0.85 + now * 0.15,
        };
        self.fresh = 0;
        self.since = Instant::now();
        self.send();
    }

    fn send(&self) {
        (self.tell)(Progress {
            received: self.received,
            total: self.total,
            rate: self.rate,
        });
    }
}

pub fn part(path: &Path) -> PathBuf {
    let mut name = path.as_os_str().to_owned();
    name.push(".part");
    PathBuf::from(name)
}

pub fn space(path: &Path) -> u64 {
    let near = path.ancestors().find(|p| p.exists()).unwrap_or(path);
    let Ok(name) = std::ffi::CString::new(near.as_os_str().as_encoded_bytes()) else {
        return 0;
    };
    let mut stat: libc::statfs = unsafe { std::mem::zeroed() };
    match unsafe { libc::statfs(name.as_ptr(), &mut stat) } {
        0 => stat.f_bavail as u64 * stat.f_bsize as u64,
        _ => 0,
    }
}

pub async fn pull(
    model: &Model,
    cancel: &CancellationToken,
    tell: &(dyn Fn(Progress) + Send + Sync),
) -> Result<()> {
    let folder = model.folder();
    std::fs::create_dir_all(&folder)?;
    let lock = std::fs::File::create(folder.join(".lock"))?;
    if lock.try_lock().is_err() {
        bail!("{} is already being downloaded", model.title());
    }
    let total = model.size.bytes();
    let left = total - model.received().min(total);
    if space(&folder) < left + SPARE {
        bail!(
            "{} needs {:.1} GB of free disk space",
            model.title(),
            (left + SPARE) as f64 / 1e9
        );
    }
    engine::install(cancel).await?;
    let mut meter = Meter {
        total,
        received: model.received(),
        rate: 0.0,
        since: Instant::now(),
        fresh: 0,
        tell,
    };
    meter.send();
    for piece in model.size.pieces() {
        let path: Vec<String> = piece.path.split('/').map(escape).collect();
        let item = Item {
            url: format!(
                "https://huggingface.co/{}/resolve/{}/{}",
                model.size.repo,
                model.size.revision,
                path.join("/")
            ),
            target: model.path(piece),
            bytes: piece.bytes,
            sha256: &piece.sha256,
        };
        fetch(&item, cancel, &mut |bytes| meter.add(bytes)).await?;
    }
    meter.received = total;
    meter.send();
    Ok(())
}

fn escape(part: &str) -> String {
    part.bytes()
        .map(|b| match b {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                (b as char).to_string()
            }
            _ => format!("%{b:02X}"),
        })
        .collect()
}

pub async fn fetch(
    item: &Item<'_>,
    cancel: &CancellationToken,
    got: &mut (dyn FnMut(u64) + Send),
) -> Result<()> {
    if std::fs::metadata(&item.target).is_ok_and(|m| m.len() == item.bytes) {
        return Ok(());
    }
    let client = reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(45))
        .user_agent("bax")
        .build()?;
    let part = part(&item.target);
    let (mut hash, mut have) = read_part(&part, item.bytes, cancel).await?;
    let mut tries = 0;
    while have < item.bytes {
        let before = have;
        let run = stream(&client, item, &part, &mut hash, &mut have, got);
        let result = tokio::select! {
            result = run => result,
            _ = cancel.cancelled() => bail!("paused"),
        };
        let Err(error) = result else { continue };
        tries = if have > before { 1 } else { tries + 1 };
        if tries >= TRIES || error.downcast_ref::<Refused>().is_some() {
            return Err(error);
        }
        tokio::select! {
            _ = tokio::time::sleep(Duration::from_secs(1 << tries)) => {}
            _ = cancel.cancelled() => bail!("paused"),
        }
    }
    let sum: String = hash.finalize().iter().map(|b| format!("{b:02x}")).collect();
    if sum != item.sha256 {
        std::fs::remove_file(&part).ok();
        bail!("the downloaded file is damaged or was changed, so bax removed it. Try again");
    }
    std::fs::rename(&part, &item.target)?;
    Ok(())
}

#[derive(Debug)]
struct Refused(u16);

impl std::fmt::Display for Refused {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "the download was refused with HTTP {}", self.0)
    }
}

impl std::error::Error for Refused {}

async fn read_part(part: &Path, most: u64, cancel: &CancellationToken) -> Result<(Sha256, u64)> {
    let (part, cancel) = (part.to_path_buf(), cancel.clone());
    tokio::task::spawn_blocking(move || {
        let mut hash = Sha256::new();
        let mut have = 0;
        let Ok(mut file) = std::fs::File::open(&part) else {
            return Ok((hash, 0));
        };
        if file.metadata()?.len() > most {
            std::fs::remove_file(&part)?;
            return Ok((hash, 0));
        }
        let mut buffer = vec![0u8; 1 << 20];
        loop {
            if cancel.is_cancelled() {
                bail!("paused");
            }
            match file.read(&mut buffer)? {
                0 => return Ok((hash, have)),
                size => {
                    hash.update(&buffer[..size]);
                    have += size as u64;
                }
            }
        }
    })
    .await?
}

async fn stream(
    client: &reqwest::Client,
    item: &Item<'_>,
    part: &Path,
    hash: &mut Sha256,
    have: &mut u64,
    got: &mut (dyn FnMut(u64) + Send),
) -> Result<()> {
    let mut request = client.get(&item.url);
    if *have > 0 {
        request = request.header("range", format!("bytes={have}-"));
    }
    let response = request.send().await.context("cannot reach the server")?;
    let status = response.status().as_u16();
    if matches!(status, 401 | 403 | 404 | 410) {
        return Err(Refused(status).into());
    }
    let expected = if *have > 0 { 206 } else { 200 };
    if status != expected {
        bail!("the server answered with HTTP {status}");
    }
    let mut file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(part)?;
    let mut body = response.bytes_stream();
    while let Some(chunk) = body.next().await {
        let chunk = chunk.context("the connection was lost")?;
        if *have + chunk.len() as u64 > item.bytes {
            return Err(anyhow!("the server sent more than expected"));
        }
        file.write_all(&chunk)?;
        hash.update(&chunk);
        *have += chunk.len() as u64;
        got(chunk.len() as u64);
    }
    if *have < item.bytes {
        bail!("the connection was lost");
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use tokio::io::{AsyncReadExt, AsyncWriteExt};

    async fn serve(body: &'static [u8], drops: usize) -> String {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await.unwrap();
        let url = format!("http://{}/m.gguf", listener.local_addr().unwrap());
        tokio::spawn(async move {
            let mut left = drops;
            while let Ok((mut socket, _)) = listener.accept().await {
                let mut head = vec![0u8; 4096];
                let size = socket.read(&mut head).await.unwrap_or(0);
                let text = String::from_utf8_lossy(&head[..size]).to_lowercase();
                let from = text
                    .split_once("range: bytes=")
                    .and_then(|(_, r)| r.split('-').next()?.parse::<usize>().ok());
                let (code, rest) = match from {
                    Some(at) => ("206 Partial Content", &body[at..]),
                    None => ("200 OK", body),
                };
                let head = format!(
                    "HTTP/1.1 {code}\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
                    rest.len()
                );
                socket.write_all(head.as_bytes()).await.ok();
                let send = if left > 0 { rest.len() / 2 } else { rest.len() };
                left = left.saturating_sub(1);
                socket.write_all(&rest[..send]).await.ok();
                socket.shutdown().await.ok();
            }
        });
        url
    }

    #[tokio::test]
    async fn a_broken_download_goes_on_and_a_wrong_file_is_removed() {
        let body: &'static [u8] = b"GGUF and then a lot of numbers that make a model";
        let folder = std::env::temp_dir().join(uuid::Uuid::new_v4().simple().to_string());
        std::fs::create_dir_all(&folder).unwrap();
        let sum: String = Sha256::digest(body)
            .iter()
            .map(|b| format!("{b:02x}"))
            .collect();
        let cancel = CancellationToken::new();
        let mut item = Item {
            url: serve(body, 1).await,
            target: folder.join("m.gguf"),
            bytes: body.len() as u64,
            sha256: &sum,
        };
        let mut seen = 0;
        fetch(&item, &cancel, &mut |n| seen += n).await.unwrap();
        assert_eq!(seen, body.len() as u64);
        assert_eq!(std::fs::read(&item.target).unwrap(), body);
        assert!(!part(&item.target).exists());

        let wrong = "0".repeat(64);
        item.target = folder.join("n.gguf");
        item.sha256 = &wrong;
        let error = fetch(&item, &cancel, &mut |_| {}).await.unwrap_err();
        assert!(error.to_string().contains("damaged"), "{error}");
        assert!(!item.target.exists() && !part(&item.target).exists());
        std::fs::remove_dir_all(folder).unwrap();
    }

    #[test]
    fn disk_space_is_read() {
        assert!(space(Path::new("/nowhere/at/all")) > 0);
    }
}
