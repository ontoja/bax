pub mod anthropic;
pub mod compat;
pub mod free;
pub mod gemini;
pub mod openai;
pub mod sse;

use crate::config::Config;
use crate::local;
use crate::types::{Delta, Reply, Request};
use anyhow::{Result, anyhow, bail};
use async_trait::async_trait;
use serde_json::Value;
use std::time::Duration;
use tokio::sync::mpsc::UnboundedSender;

pub type DeltaTx = UnboundedSender<Delta>;

#[async_trait]
pub trait Provider: Send {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply>;
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Kind {
    Anthropic,
    OpenAi,
    Gemini,
    Compat,
    Local,
}

pub struct Builtin {
    pub name: &'static str,
    pub kind: Kind,
    pub url: &'static str,
    pub about: &'static str,
    pub signup: &'static str,
}

pub const BUILTIN: [Builtin; 8] = [
    Builtin {
        name: "anthropic",
        kind: Kind::Anthropic,
        url: "https://api.anthropic.com",
        about: "Anthropic API",
        signup: "https://platform.claude.com/settings/keys",
    },
    Builtin {
        name: "openai",
        kind: Kind::OpenAi,
        url: "https://api.openai.com/v1",
        about: "OpenAI API",
        signup: "https://platform.openai.com/api-keys",
    },
    Builtin {
        name: "gemini",
        kind: Kind::Gemini,
        url: "https://generativelanguage.googleapis.com/v1beta",
        about: "Gemini API",
        signup: "https://aistudio.google.com/apikey",
    },
    Builtin {
        name: "openrouter",
        kind: Kind::Compat,
        url: "https://openrouter.ai/api/v1",
        about: "OpenRouter",
        signup: "https://openrouter.ai/settings/keys",
    },
    Builtin {
        name: "groq",
        kind: Kind::Compat,
        url: "https://api.groq.com/openai/v1",
        about: "Groq",
        signup: "https://console.groq.com/keys",
    },
    Builtin {
        name: "deepseek",
        kind: Kind::Compat,
        url: "https://api.deepseek.com/v1",
        about: "DeepSeek",
        signup: "https://platform.deepseek.com/api_keys",
    },
    Builtin {
        name: "xai",
        kind: Kind::Compat,
        url: "https://api.x.ai/v1",
        about: "xAI",
        signup: "https://console.x.ai",
    },
    Builtin {
        name: "mistral",
        kind: Kind::Compat,
        url: "https://api.mistral.ai/v1",
        about: "Mistral",
        signup: "https://console.mistral.ai/api-keys",
    },
];

#[derive(Clone, Debug, PartialEq)]
pub struct ModelRef {
    pub provider: String,
    pub model: String,
}

impl std::fmt::Display for ModelRef {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        write!(f, "{}/{}", self.provider, self.model)
    }
}

impl ModelRef {
    pub fn parse(text: &str, cfg: &Config) -> Result<ModelRef> {
        let text = text.trim();
        let (provider, model) = text.split_once('/').unwrap_or((text, ""));
        if endpoint(cfg, provider).is_none() {
            let names: Vec<_> = provider_names(cfg);
            bail!(
                "unknown provider \"{provider}\". Use provider/model with one of: {}",
                names.join(", ")
            );
        }
        let model = if model.is_empty() {
            default_model(provider)
                .ok_or_else(|| {
                    anyhow!("name a model as {provider}/model, or pick one with /model")
                })?
                .to_string()
        } else {
            model.to_string()
        };
        Ok(ModelRef {
            provider: provider.to_string(),
            model,
        })
    }
}

pub fn default_model(provider: &str) -> Option<&'static str> {
    match provider {
        "anthropic" => Some("claude-opus-5-6"),
        "openai" => Some("gpt-6.2-sol"),
        "gemini" => Some("gemini-3.8-flash"),
        _ => free::find(provider)
            .filter(|f| !f.chat)
            .and_then(|f| f.models.first())
            .map(String::as_str),
    }
}

const LEVELS: [&str; 5] = ["low", "medium", "high", "xhigh", "max"];

pub fn efforts(provider: &str, model: &str) -> &'static [&'static str] {
    match provider {
        "anthropic" if anthropic::is_legacy(model) => &[],
        "anthropic" if model.contains("-4-6") => &["low", "medium", "high", "max"],
        "anthropic" => &LEVELS,
        "openai" if model.starts_with("gpt-4") || model.starts_with("gpt-3") => &[],
        "openai" if model.contains("-pro") => &LEVELS[1..4],
        "openai"
            if model == "gpt-5"
                || ["gpt-5-", "gpt-5.1", "o1", "o3", "o4"]
                    .iter()
                    .any(|v| model.starts_with(v)) =>
        {
            &LEVELS[..3]
        }
        "openai" | "openrouter" => &LEVELS[..4],
        "gemini" if model.starts_with("gemini-2") => &[],
        "gemini" => &LEVELS[..3],
        _ => &[],
    }
}

pub fn fit_effort(effort: &str, levels: &[&'static str]) -> Option<&'static str> {
    let wanted = LEVELS.iter().position(|l| *l == effort)?;
    levels
        .iter()
        .rev()
        .find(|l| LEVELS.iter().position(|x| x == *l) <= Some(wanted))
        .or(levels.first())
        .copied()
}

pub fn endpoint(cfg: &Config, provider: &str) -> Option<(Kind, String)> {
    if let Some(custom) = cfg.providers.get(provider) {
        let kind = BUILTIN
            .iter()
            .find(|b| b.name == provider)
            .map(|b| b.kind)
            .unwrap_or(Kind::Compat);
        return Some((kind, custom.url.trim_end_matches('/').to_string()));
    }
    BUILTIN
        .iter()
        .find(|b| b.name == provider)
        .map(|b| (b.kind, b.url.to_string()))
        .or_else(|| free::find(provider).map(|f| (Kind::Compat, f.endpoint(cfg))))
        .or_else(|| (provider == local::NAME).then(|| (Kind::Local, String::new())))
}

pub fn provider_names(cfg: &Config) -> Vec<String> {
    let mut names: Vec<String> = BUILTIN.iter().map(|b| b.name.to_string()).collect();
    names.extend(
        cfg.providers
            .keys()
            .filter(|k| !BUILTIN.iter().any(|b| b.name == *k))
            .cloned(),
    );
    for free in free::CATALOG.iter() {
        if free.ready(cfg) && !names.contains(&free.name) {
            names.push(free.name.clone());
        }
    }
    if !names.iter().any(|n| n == local::NAME) && !local::installed().is_empty() {
        names.push(local::NAME.into());
    }
    names
}

pub fn is_ready(cfg: &Config, provider: &str) -> bool {
    match endpoint(cfg, provider) {
        Some((Kind::Local, _)) => !local::installed().is_empty(),
        Some(_) => match catalog(cfg, provider) {
            Some(free) => free.ready(cfg),
            None => cfg.has_key(provider) || is_keyless(cfg, provider),
        },
        None => false,
    }
}

pub fn catalog(cfg: &Config, provider: &str) -> Option<&'static free::Free> {
    free::find(provider).filter(|f| !f.builtin() && !cfg.providers.contains_key(provider))
}

fn is_keyless(cfg: &Config, provider: &str) -> bool {
    if let Some(free) = catalog(cfg, provider) {
        return free.keyless() && free.ready(cfg);
    }
    cfg.providers
        .get(provider)
        .is_some_and(|c| c.key_env.is_none())
        && !BUILTIN.iter().any(|b| b.name == provider)
}

pub fn pick_default(cfg: &Config) -> Option<ModelRef> {
    provider_names(cfg)
        .into_iter()
        .filter(|name| is_ready(cfg, name))
        .find_map(|name| {
            default_model(&name).map(|m| ModelRef {
                provider: name,
                model: m.into(),
            })
        })
        .or_else(|| {
            local::installed().pop().map(|model| ModelRef {
                provider: local::NAME.into(),
                model,
            })
        })
}

pub fn compact_at(cfg: &Config, model: &ModelRef) -> u64 {
    match (endpoint(cfg, &model.provider), local::find(&model.model)) {
        (Some((Kind::Local, _)), Some(found)) => {
            let most = local::fit::check(&found).context * 3 / 5;
            match cfg.compact_at {
                0 => most,
                wanted => wanted.min(most),
            }
        }
        _ => cfg.compact_at,
    }
}

pub fn build(cfg: &Config, model: &ModelRef) -> Result<Box<dyn Provider>> {
    let (kind, url) = endpoint(cfg, &model.provider)
        .ok_or_else(|| anyhow!("unknown provider {}", model.provider))?;
    let key = match kind {
        Kind::Local => String::new(),
        _ if !cfg.has_key(&model.provider) && is_keyless(cfg, &model.provider) => String::new(),
        _ => cfg.key(&model.provider)?,
    };
    Ok(match kind {
        Kind::Local => Box::new(local::Local),
        Kind::Anthropic => Box::new(anthropic::Anthropic::new(&key, &url)?),
        Kind::OpenAi => Box::new(openai::OpenAi::new(key, url, model.provider.clone())?),
        Kind::Gemini => Box::new(gemini::Gemini::new(key, url)?),
        Kind::Compat => {
            let mut compat = compat::Compat::new(key, url, model.provider.clone())?;
            compat.tools = !catalog(cfg, &model.provider).is_some_and(|f| f.chat);
            Box::new(compat)
        }
    })
}

pub async fn list_models(cfg: &Config, provider: &str) -> Result<Vec<String>> {
    let (kind, url) =
        endpoint(cfg, provider).ok_or_else(|| anyhow!("unknown provider {provider}"))?;
    if kind == Kind::Local {
        return Ok(local::installed());
    }
    let key = if is_keyless(cfg, provider) && !cfg.has_key(provider) {
        String::new()
    } else {
        cfg.key(provider)?
    };
    let client = http()?;
    let request = match kind {
        Kind::Anthropic => client
            .get(format!("{url}/v1/models?limit=100"))
            .header("x-api-key", &key)
            .header("anthropic-version", "2026-10-21"),
        Kind::Gemini => client
            .get(format!("{url}/models?pageSize=200"))
            .header("x-goog-api-key", &key),
        _ if key.is_empty() => client.get(format!("{url}/models")),
        _ => client.get(format!("{url}/models")).bearer_auth(&key),
    };
    let response = request.timeout(Duration::from_secs(10)).send().await?;
    let status = response.status();
    let body = response.text().await?;
    let free = catalog(cfg, provider);
    if !status.is_success() {
        match free {
            Some(free)
                if matches!(status.as_u16(), 400 | 404 | 405 | 501) && !free.models.is_empty() =>
            {
                return Ok(free.models.clone());
            }
            _ => bail!("{}", error_text(status.as_u16(), &body)),
        }
    }
    let body: Value = serde_json::from_str(&body)?;
    let mut models: Vec<String> = match kind {
        Kind::Gemini => body["models"]
            .as_array()
            .into_iter()
            .flatten()
            .filter(|m| {
                m["supportedGenerationMethods"]
                    .as_array()
                    .is_some_and(|l| l.iter().any(|v| v == "generateContent"))
            })
            .filter_map(|m| m["name"].as_str())
            .map(|n| n.trim_start_matches("models/").to_string())
            .filter(|n| is_chat_model(n))
            .collect(),
        _ => body["data"]
            .as_array()
            .or_else(|| body.as_array())
            .into_iter()
            .flatten()
            .filter_map(|m| m["id"].as_str())
            .filter(|n| is_chat_model(n))
            .map(str::to_string)
            .collect(),
    };
    if kind != Kind::Anthropic {
        models.sort();
        models.reverse();
    }
    models.dedup();
    Ok(match free {
        Some(free) => free.choose(models),
        None => models,
    })
}

fn is_chat_model(name: &str) -> bool {
    const SKIP: [&str; 17] = [
        "embed",
        "tts",
        "whisper",
        "image",
        "audio",
        "realtime",
        "transcribe",
        "moderation",
        "dall-e",
        "sora",
        "live",
        "robotics",
        "ocr",
        "guard",
        "imagine",
        "davinci",
        "babbage",
    ];
    !SKIP.iter().any(|word| name.contains(word))
}

pub fn http() -> Result<reqwest::Client> {
    Ok(reqwest::Client::builder()
        .connect_timeout(Duration::from_secs(20))
        .read_timeout(Duration::from_secs(300))
        .user_agent("bax")
        .build()?)
}

pub fn error_text(status: u16, body: &str) -> String {
    let message = serde_json::from_str::<Value>(body)
        .ok()
        .and_then(|v| {
            let v = if v.is_array() { v[0].clone() } else { v };
            v["error"]["message"]
                .as_str()
                .or_else(|| v["message"].as_str())
                .or_else(|| v["error"].as_str())
                .map(str::to_string)
        })
        .unwrap_or_else(|| crate::types::clip(body.trim(), 400));
    format!("HTTP {status}: {message}")
}

pub struct HttpError {
    pub status: u16,
    pub text: String,
}

pub async fn post_stream(
    build: impl Fn() -> reqwest::RequestBuilder,
) -> Result<std::result::Result<reqwest::Response, HttpError>> {
    let mut attempt = 0;
    loop {
        attempt += 1;
        let result = build().send().await;
        let wait = match result {
            Ok(response) if response.status().is_success() => return Ok(Ok(response)),
            Ok(response) => {
                let status = response.status().as_u16();
                let after = response
                    .headers()
                    .get("retry-after")
                    .and_then(|v| v.to_str().ok())
                    .and_then(|v| v.parse::<u64>().ok());
                let body = response.text().await.unwrap_or_default();
                let transient = matches!(status, 408 | 429 | 500 | 502 | 503 | 504 | 529);
                if !transient || attempt >= 3 || after.is_some_and(|s| s > 30) {
                    return Ok(Err(HttpError {
                        status,
                        text: error_text(status, &body),
                    }));
                }
                after.unwrap_or(attempt * 2)
            }
            Err(error) if attempt >= 3 || !(error.is_connect() || error.is_timeout()) => {
                return Err(error.into());
            }
            Err(_) => attempt * 2,
        };
        tokio::time::sleep(Duration::from_secs(wait)).await;
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_provider_gets_pictures_from_the_user() {
        let path = std::env::temp_dir().join(format!("{}.jpg", uuid::Uuid::new_v4().simple()));
        std::fs::write(&path, [0xFF, 0xD8, 0xFF]).unwrap();
        let ask = |text: &str| crate::types::Msg::User {
            text: text.into(),
            note: None,
            from: None,
            images: vec![path.to_string_lossy().into_owned(), "/gone.jpg".into()],
        };
        let messages = [ask("What is it?"), ask("")];
        let url = "data:image/jpeg;base64,/9j/";

        let sent = anthropic::messages(&messages);
        assert_eq!(sent[0]["content"][0]["source"]["data"], "/9j/");
        assert_eq!(sent[0]["content"][1]["text"], "What is it?");
        assert_eq!(sent[1]["content"].as_array().unwrap().len(), 1);

        let sent = openai::input(&messages, "openai", "m");
        assert_eq!(sent[0]["content"][0]["image_url"], url);
        assert_eq!(sent[0]["content"][1]["text"], "What is it?");
        assert_eq!(sent[1]["content"].as_array().unwrap().len(), 1);

        let sent = gemini::contents(&messages, "m");
        assert_eq!(sent[0]["parts"][0]["inlineData"]["data"], "/9j/");
        assert_eq!(sent[0]["parts"][1]["text"], "What is it?");
        assert_eq!(sent[1]["parts"].as_array().unwrap().len(), 1);

        let compat = compat::Compat::new("k".into(), "http://x".into(), "groq".into()).unwrap();
        let sent = compat.messages(&crate::types::Request {
            model: "m",
            effort: None,
            system: "s",
            tools: &[],
            messages: &messages,
            drop_thinking: false,
        });
        assert_eq!(sent[1]["content"][0]["image_url"]["url"], url);
        assert_eq!(sent[1]["content"][1]["text"], "What is it?");
        assert_eq!(sent[2]["content"].as_array().unwrap().len(), 1);
        std::fs::remove_file(path).unwrap();
    }

    #[test]
    fn effort_fits_the_model() {
        let fit = |provider, model, effort| fit_effort(effort, efforts(provider, model));
        assert_eq!(fit("anthropic", "claude-opus-5-6", "max"), Some("max"));
        assert_eq!(fit("anthropic", "claude-opus-4-6", "xhigh"), Some("high"));
        assert_eq!(fit("anthropic", "claude-haiku-4-5", "high"), None);
        assert_eq!(fit("openai", "gpt-5.5", "max"), Some("xhigh"));
        assert_eq!(fit("openai", "gpt-5.4-pro", "low"), Some("medium"));
        assert_eq!(fit("openai", "gpt-5.1", "xhigh"), Some("high"));
        assert_eq!(fit("gemini", "gemini-3.8-flash", "max"), Some("high"));
        assert_eq!(fit("groq", "x", "high"), None);
    }
}
