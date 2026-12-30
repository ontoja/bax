use anyhow::{Context, Result, bail};
use base64::Engine;
use futures::{SinkExt, StreamExt};
use serde_json::{Value, json};
use std::path::PathBuf;
use std::time::Duration;
use tokio_tungstenite::tungstenite::Message;
use tokio_tungstenite::tungstenite::client::IntoClientRequest;

const MODEL: &str = "gpt-realtime-2.1-mini";
const RATE: u32 = 24_000;
const READ: &str = "Read the supplied text aloud exactly as written, in its own language, \
in a warm and natural voice. Add nothing, answer nothing and leave nothing out.";

pub async fn speak(url: &str, key: &str, text: &str, voice: &str) -> Result<PathBuf> {
    let work = record(url, key, text, voice);
    let sound = tokio::time::timeout(Duration::from_secs(60), work)
        .await
        .context("OpenAI did not answer in time")??;
    let folder = std::env::temp_dir().join("bax-voice");
    std::fs::create_dir_all(&folder)?;
    let path = folder.join(format!("{}.wav", uuid::Uuid::new_v4().simple()));
    std::fs::write(&path, wav(&sound))?;
    Ok(path)
}

async fn record(url: &str, key: &str, text: &str, voice: &str) -> Result<Vec<u8>> {
    let address = url.replacen("http", "ws", 1);
    let mut request = format!("{address}/realtime?model={MODEL}").into_client_request()?;
    request
        .headers_mut()
        .insert("Authorization", format!("Bearer {key}").parse()?);
    let (mut socket, _) = match tokio_tungstenite::connect_async(request).await {
        Ok(open) => open,
        Err(tokio_tungstenite::tungstenite::Error::Http(answer)) if answer.status() == 401 => {
            bail!("OpenAI did not accept the API key")
        }
        Err(error) => return Err(error).context("cannot reach OpenAI"),
    };
    let format = json!({"type": "audio/pcm", "rate": RATE});
    let setup = json!({"type": "session.update", "session": {"type": "realtime", "model": MODEL,
        "output_modalities": ["audio"], "audio": {"output": {"format": format, "voice": voice}}}});
    let ask = json!({"type": "response.create", "response": {"output_modalities": ["audio"],
        "instructions": READ, "input": [{"type": "message", "role": "user",
            "content": [{"type": "input_text", "text": text}]}]}});
    for event in [setup, ask] {
        socket.send(Message::text(event.to_string())).await?;
    }
    let mut sound = Vec::new();
    while let Some(message) = socket.next().await {
        let Message::Text(body) = message? else {
            continue;
        };
        let event: Value = serde_json::from_str(&body)?;
        match event["type"].as_str() {
            Some("response.output_audio.delta") => {
                let part = event["delta"].as_str().unwrap_or_default();
                sound.extend(base64::engine::general_purpose::STANDARD.decode(part)?);
            }
            Some("response.done") => {
                if event["response"]["status"] != "completed" {
                    let details = &event["response"]["status_details"]["error"]["message"];
                    bail!(
                        "OpenAI could not read the text aloud{}",
                        details
                            .as_str()
                            .map(|d| format!(": {d}"))
                            .unwrap_or_default()
                    );
                }
                socket.close(None).await.ok();
                if sound.is_empty() {
                    bail!("OpenAI returned no sound");
                }
                return Ok(sound);
            }
            Some("error") => bail!(
                "{}",
                event["error"]["message"]
                    .as_str()
                    .unwrap_or("OpenAI returned an error")
            ),
            _ => {}
        }
    }
    bail!("the connection to OpenAI ended too early")
}

fn wav(sound: &[u8]) -> Vec<u8> {
    let size = sound.len() as u32;
    let mut out = Vec::with_capacity(sound.len() + 44);
    out.extend(b"RIFF");
    out.extend((size + 36).to_le_bytes());
    out.extend(b"WAVEfmt ");
    out.extend(16u32.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(1u16.to_le_bytes());
    out.extend(RATE.to_le_bytes());
    out.extend((RATE * 2).to_le_bytes());
    out.extend(2u16.to_le_bytes());
    out.extend(16u16.to_le_bytes());
    out.extend(b"data");
    out.extend(size.to_le_bytes());
    out.extend(sound);
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    async fn answer(events: Vec<Value>) -> Result<Vec<u8>> {
        let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
        let url = format!("http://{}/v1", listener.local_addr()?);
        let server = tokio::spawn(async move {
            let (stream, _) = listener.accept().await.unwrap();
            let mut socket = tokio_tungstenite::accept_async(stream).await.unwrap();
            let setup = socket.next().await.unwrap().unwrap().into_text().unwrap();
            let ask = socket.next().await.unwrap().unwrap().into_text().unwrap();
            assert!(setup.contains("\"voice\":\"marin\"") && ask.contains("Cześć"));
            for event in events {
                let text = Message::text(event.to_string());
                socket.send(text).await.unwrap();
            }
        });
        let sound = record(&url, "test", "Cześć", "marin").await;
        server.await?;
        sound
    }

    #[tokio::test]
    async fn collects_the_sound_and_reports_problems() {
        let part = |t: &str| json!({"type": "response.output_audio.delta", "delta": t});
        let done = |s: &str| json!({"type": "response.done", "response": {"status": s}});
        let sound = answer(vec![part("AQI="), part("AwQ="), done("completed")]).await;
        assert_eq!(sound.unwrap(), [1, 2, 3, 4]);
        assert!(answer(vec![part("AQI="), done("failed")]).await.is_err());
        let refused = json!({"type": "error", "error": {"message": "no credits"}});
        let error = answer(vec![refused]).await.unwrap_err();
        assert_eq!(error.to_string(), "no credits");
        assert!(answer(vec![part("AQI=")]).await.is_err());
    }

    #[test]
    fn the_file_has_a_header() {
        let file = wav(&[0; 10]);
        assert_eq!((file.len(), &file[..4], file[40]), (54, &b"RIFF"[..], 10));
    }
}
