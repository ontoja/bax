use base64::Engine;
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::borrow::Cow;

pub const INVALID_JSON: &str = "INVALID_JSON";

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ToolCall {
    pub id: String,
    pub name: String,
    pub args: Value,
}

impl ToolCall {
    pub fn real(&self) -> Cow<'_, ToolCall> {
        let inner = self.args["name"].as_str().unwrap_or_default();
        if self.name != crate::mcp::USE || !inner.starts_with("mcp__") || inner == self.name {
            return Cow::Borrowed(self);
        }
        let args = match &self.args["arguments"] {
            Value::String(text) => serde_json::from_str(text).unwrap_or_else(|_| json!({})),
            Value::Null => json!({}),
            other => other.clone(),
        };
        Cow::Owned(ToolCall {
            id: self.id.clone(),
            name: inner.to_string(),
            args,
        })
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct ToolResult {
    pub id: String,
    pub name: String,
    pub output: String,
    pub error: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub image: Option<String>,
}

impl ToolResult {
    pub fn picture(&self) -> Option<String> {
        encoded(self.image.as_ref()?)
    }
}

fn encoded(path: &String) -> Option<String> {
    let bytes = std::fs::read(path).ok()?;
    Some(base64::engine::general_purpose::STANDARD.encode(bytes))
}

pub fn pictures(paths: &[String]) -> impl Iterator<Item = String> {
    paths.iter().filter_map(encoded)
}

pub fn shots() -> std::path::PathBuf {
    crate::config::home().join("shots")
}

pub fn keep_shot(bytes: &[u8]) -> anyhow::Result<String> {
    let folder = shots();
    std::fs::create_dir_all(&folder)?;
    let path = folder.join(format!("{}.jpg", uuid::Uuid::new_v4().simple()));
    std::fs::write(&path, bytes)?;
    Ok(path.to_string_lossy().into_owned())
}

pub const UNSEEN: &str =
    "(You cannot see this picture. Work from the text. For a web page use browser_read.)";

pub const UNSEEN_BY_USER: &str = "[bax: the user attached pictures to this message, but this model cannot see them. Say so and suggest picking a model that can.]";

pub fn hide_pictures(messages: &mut [Msg]) {
    for msg in messages {
        match msg {
            Msg::Tools { results } => {
                for result in results.iter_mut().filter(|r| r.image.is_some()) {
                    result.image = None;
                    result.output.push_str(&format!("\n{UNSEEN}"));
                }
            }
            Msg::User { note, images, .. } if !images.is_empty() => {
                images.clear();
                let before = note.take().map(|n| n + "\n").unwrap_or_default();
                *note = Some(before + UNSEEN_BY_USER);
            }
            _ => {}
        }
    }
}

pub fn has_pictures(messages: &[Msg]) -> bool {
    messages.iter().any(|msg| match msg {
        Msg::Tools { results } => results.iter().any(|r| r.image.is_some()),
        Msg::User { images, .. } => !images.is_empty(),
        Msg::Assistant { .. } => false,
    })
}

pub fn all_pictures(messages: &[Msg]) -> Vec<&String> {
    messages
        .iter()
        .flat_map(|msg| match msg {
            Msg::Tools { results } => results.iter().filter_map(|r| r.image.as_ref()).collect(),
            Msg::User { images, .. } => images.iter().collect(),
            Msg::Assistant { .. } => Vec::new(),
        })
        .collect()
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Native {
    pub provider: String,
    pub model: String,
    pub data: Value,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Peer {
    pub id: String,
    pub title: String,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub group: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(tag = "role", rename_all = "snake_case")]
pub enum Msg {
    User {
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        note: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        from: Option<Peer>,
        #[serde(default, skip_serializing_if = "Vec::is_empty")]
        images: Vec<String>,
    },
    Assistant {
        text: String,
        #[serde(default)]
        calls: Vec<ToolCall>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        native: Option<Native>,
    },
    Tools {
        results: Vec<ToolResult>,
    },
}

impl Msg {
    pub fn user(text: impl Into<String>) -> Self {
        Msg::User {
            text: text.into(),
            note: None,
            from: None,
            images: Vec::new(),
        }
    }
}

pub fn user_text(text: &str, note: &Option<String>) -> String {
    match note {
        Some(note) if text.is_empty() => note.clone(),
        Some(note) => format!("{text}\n\n{note}"),
        None => text.to_string(),
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ToolSpec {
    pub name: String,
    pub description: String,
    pub schema: Value,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Serialize, Deserialize)]
pub struct Usage {
    pub input: u64,
    pub output: u64,
    pub cached: u64,
    pub written: u64,
}

pub struct Request<'a> {
    pub model: &'a str,
    pub effort: Option<&'a str>,
    pub system: &'a str,
    pub tools: &'a [ToolSpec],
    pub messages: &'a [Msg],
    pub drop_thinking: bool,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Delta {
    Text(String),
    Thinking(String),
    Call { name: String, text: String },
}

#[derive(Clone, Debug, PartialEq, Default)]
pub enum Stop {
    #[default]
    End,
    Length,
    Refused(String),
    Pause,
}

#[derive(Clone, Debug, Default)]
pub struct Reply {
    pub text: String,
    pub calls: Vec<ToolCall>,
    pub native: Option<Value>,
    pub usage: Usage,
    pub stop: Stop,
}

pub fn parse_args(raw: &str) -> Value {
    if raw.trim().is_empty() {
        return Value::Object(Default::default());
    }
    match serde_json::from_str::<Value>(raw) {
        Ok(value @ Value::Object(_)) => value,
        _ => serde_json::json!({ INVALID_JSON: raw }),
    }
}

pub fn new_call_id() -> String {
    format!("call_{}", &uuid::Uuid::new_v4().simple().to_string()[..16])
}

pub fn clip(text: &str, max: usize) -> String {
    if text.chars().count() <= max {
        return text.to_string();
    }
    let mut out: String = text.chars().take(max.saturating_sub(1)).collect();
    out.push('…');
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pictures_from_the_user_are_found_and_hidden() {
        let mut messages = vec![
            Msg::user("hi"),
            Msg::User {
                text: String::new(),
                note: Some("before".into()),
                from: None,
                images: vec!["/a.jpg".into(), "/b.jpg".into()],
            },
        ];
        let text = serde_json::to_string(&messages).unwrap();
        assert_eq!(serde_json::from_str::<Vec<Msg>>(&text).unwrap(), messages);
        assert!(has_pictures(&messages));
        assert_eq!(all_pictures(&messages), ["/a.jpg", "/b.jpg"]);
        hide_pictures(&mut messages);
        assert!(!has_pictures(&messages));
        let Msg::User { text, note, .. } = &messages[1] else {
            panic!("not a user message");
        };
        assert_eq!(user_text(text, note), format!("before\n{UNSEEN_BY_USER}"));
    }
}
