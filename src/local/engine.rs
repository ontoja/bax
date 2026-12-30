use super::{Model, fit, pull};
use crate::config::home;
use crate::provider::DeltaTx;
use crate::types::Delta;
use anyhow::{Context, Result, bail};
use std::path::PathBuf;
use std::process::Stdio;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::time::{Duration, Instant};
use tokio::process::{Child, ChildStdin, Command};
use tokio::sync::Mutex;
use tokio_util::sync::CancellationToken;

const VERSION: &str = "b13837";
const BYTES: u64 = 17_971_751;
const SHA256: &str = "b43bb212f0c573e2912521107c1ab6cabb42ea26773da54722c3e62f9c7b2814";
const IDLE: Duration = Duration::from_secs(300);
const PATIENCE: Duration = Duration::from_secs(600);
const LEASH: &str = "exec 3<&0; (read -r _ <&3; kill -9 $$) & exec \"$@\" 3<&- </dev/null";

struct Running {
    child: Child,
    _leash: Option<ChildStdin>,
    model: String,
    url: String,
    key: String,
    ready: bool,
    used: Instant,
}

static RUNNING: Mutex<Option<Running>> = Mutex::const_new(None);
static LEASES: AtomicUsize = AtomicUsize::new(0);
static WATCHED: AtomicBool = AtomicBool::new(false);

pub struct Lease {
    pub url: String,
    pub key: String,
}

impl Drop for Lease {
    fn drop(&mut self) {
        LEASES.fetch_sub(1, Ordering::SeqCst);
    }
}

fn root() -> PathBuf {
    home().join("engine")
}

fn server() -> PathBuf {
    root().join(VERSION).join("llama-server")
}

pub async fn install(cancel: &CancellationToken) -> Result<()> {
    if server().is_file() {
        return Ok(());
    }
    if !fit::Mac::here().supported() {
        bail!("models from the library need a Mac with Apple silicon");
    }
    std::fs::create_dir_all(root())?;
    let mark = uuid::Uuid::new_v4().simple().to_string();
    let archive = root().join(format!("{mark}.tgz"));
    let fresh = root().join(format!(".{mark}"));
    let item = pull::Item {
        url: format!(
            "https://github.com/ggml-org/llama.cpp/releases/download/{VERSION}/llama-{VERSION}-bin-macos-arm64.tar.gz"
        ),
        target: archive.clone(),
        bytes: BYTES,
        sha256: SHA256,
    };
    let result = async {
        pull::fetch(&item, cancel, &mut |_| {}).await?;
        std::fs::create_dir_all(&fresh)?;
        let status = Command::new("/usr/bin/tar")
            .arg("-xzf")
            .arg(&archive)
            .arg("-C")
            .arg(&fresh)
            .status()
            .await?;
        if !status.success() {
            bail!("cannot unpack the engine");
        }
        let ready = root().join(VERSION);
        if !server().is_file() {
            std::fs::rename(fresh.join(format!("llama-{VERSION}")), ready)?;
        }
        Ok(())
    }
    .await;
    std::fs::remove_file(&archive).ok();
    std::fs::remove_file(pull::part(&archive)).ok();
    std::fs::remove_dir_all(&fresh).ok();
    result.context("cannot install the engine that runs models")
}

pub async fn lease(model: &Model, tx: &DeltaTx) -> Result<Lease> {
    if !model.ready() {
        bail!("download {} in the Library first", model.title());
    }
    install(&CancellationToken::new()).await?;
    watch();
    let id = model.id();
    loop {
        let mut slot = RUNNING.lock().await;
        let alive = match slot.as_mut() {
            Some(run) => run.child.try_wait()?.is_none(),
            None => false,
        };
        let same = alive && slot.as_ref().is_some_and(|r| r.model == id);
        if !same {
            if alive && LEASES.load(Ordering::SeqCst) > 0 {
                drop(slot);
                tokio::time::sleep(Duration::from_millis(300)).await;
                continue;
            }
            if let Some(old) = slot.take() {
                end(old).await;
            }
            tx.send(Delta::Thinking(format!(
                "Loading {} into memory…\n",
                model.title()
            )))
            .ok();
            *slot = Some(start(model)?);
        }
        let run = slot.as_mut().context("the engine did not start")?;
        if !run.ready
            && let Err(error) = settle(run, model).await
        {
            if let Some(old) = slot.take() {
                end(old).await;
            }
            return Err(error);
        }
        run_used(slot.as_mut());
        let run = slot.as_ref().context("the engine did not start")?;
        LEASES.fetch_add(1, Ordering::SeqCst);
        return Ok(Lease {
            url: format!("{}/v1", run.url),
            key: run.key.clone(),
        });
    }
}

fn run_used(run: Option<&mut Running>) {
    if let Some(run) = run {
        run.used = Instant::now();
    }
}

fn start(model: &Model) -> Result<Running> {
    let port = std::net::TcpListener::bind("127.0.0.1:0")?
        .local_addr()?
        .port();
    let key = uuid::Uuid::new_v4().simple().to_string();
    let log = std::fs::File::create(root().join("log.txt"))?;
    let context = fit::check(model).context.to_string();
    let first = model.size.files.first().context("the model has no files")?;
    let mut command = Command::new("/bin/sh");
    command
        .args(["-c", LEASH, "sh"])
        .arg(server())
        .arg("--model")
        .arg(model.path(first))
        .args(["--host", "127.0.0.1", "--port", &port.to_string()])
        .args(["--ctx-size", &context, "--alias", &model.id()])
        .args([
            "--parallel",
            "1",
            "--cache-ram",
            "0",
            "--offline",
            "--no-ui",
        ]);
    if let Some(eyes) = &model.size.eyes {
        command.arg("--mmproj").arg(model.path(eyes));
    }
    let mut child = command
        .env("LLAMA_API_KEY", &key)
        .stdin(Stdio::piped())
        .stdout(log.try_clone()?)
        .stderr(log)
        .kill_on_drop(true)
        .spawn()
        .context("cannot start the engine")?;
    Ok(Running {
        _leash: child.stdin.take(),
        child,
        model: model.id(),
        url: format!("http://127.0.0.1:{port}"),
        key,
        ready: false,
        used: Instant::now(),
    })
}

async fn settle(run: &mut Running, model: &Model) -> Result<()> {
    let client = reqwest::Client::builder()
        .timeout(Duration::from_secs(3))
        .build()?;
    let began = Instant::now();
    while began.elapsed() < PATIENCE {
        if run.child.try_wait()?.is_some() {
            bail!("{}", reason(model));
        }
        let answer = client.get(format!("{}/health", run.url)).send().await;
        if answer.is_ok_and(|r| r.status().is_success()) {
            run.ready = true;
            return Ok(());
        }
        tokio::time::sleep(Duration::from_millis(150)).await;
    }
    bail!("{} took too long to load", model.title())
}

fn reason(model: &Model) -> String {
    let log = std::fs::read(root().join("log.txt")).unwrap_or_default();
    let log = String::from_utf8_lossy(&log);
    let low = log.to_lowercase();
    if ["out of memory", "failed to allocate", "insufficient memory"]
        .iter()
        .any(|w| low.contains(w))
    {
        return format!(
            "there is not enough free memory for {}. Close other apps or pick a smaller size",
            model.title()
        );
    }
    let last = log.lines().rev().find(|l| l.contains(" E "));
    let last = crate::types::clip(last.unwrap_or("the engine stopped"), 300);
    format!("{} did not start: {last}", model.title())
}

async fn end(mut run: Running) {
    run.child.kill().await.ok();
}

pub async fn stop(id: &str) {
    let mut slot = RUNNING.lock().await;
    if slot.as_ref().is_some_and(|r| r.model == id)
        && let Some(run) = slot.take()
    {
        end(run).await;
    }
}

fn watch() {
    if WATCHED.swap(true, Ordering::SeqCst) {
        return;
    }
    tokio::spawn(async {
        loop {
            tokio::time::sleep(Duration::from_secs(10)).await;
            let mut slot = RUNNING.lock().await;
            if LEASES.load(Ordering::SeqCst) > 0 {
                run_used(slot.as_mut());
                continue;
            }
            let over = slot.as_mut().is_some_and(|run| {
                run.used.elapsed() > IDLE || !matches!(run.child.try_wait(), Ok(None))
            });
            if over && let Some(run) = slot.take() {
                end(run).await;
            }
        }
    });
}
