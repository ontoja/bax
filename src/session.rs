use crate::config::{home, write_private};
use crate::group::Member;
use crate::prompt::Section;
use crate::types::{Msg, ToolSpec, clip};
use crate::worktree::Worktree;
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Setup {
    pub system: String,
    pub tools: Vec<ToolSpec>,
    pub told: Vec<Section>,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Session {
    pub id: String,
    pub cwd: PathBuf,
    pub model: String,
    pub title: String,
    pub updated: i64,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub chat: bool,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub setup: Option<Setup>,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub drop_thinking: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub archived: bool,
    #[serde(default, skip_serializing_if = "std::ops::Not::not")]
    pub crew: bool,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub members: Vec<Member>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub project: Option<String>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub worktree: Option<Worktree>,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub used: u64,
    pub messages: Vec<Msg>,
}

fn is_zero(count: &u64) -> bool {
    *count == 0
}

#[derive(Deserialize, Clone, Debug)]
pub struct Summary {
    pub id: String,
    pub cwd: PathBuf,
    pub title: String,
    pub updated: i64,
    #[serde(default)]
    pub chat: bool,
    #[serde(default)]
    pub model: String,
    #[serde(default)]
    pub members: Vec<Member>,
    #[serde(default)]
    pub project: Option<String>,
    #[serde(default)]
    pub worktree: Option<Worktree>,
    #[serde(default)]
    pub archived: bool,
}

fn dir() -> PathBuf {
    home().join("sessions")
}

impl Session {
    pub fn new(cwd: PathBuf, model: String) -> Session {
        let stamp = chrono::Local::now().format("%Y%m%d-%H%M%S");
        let tail = &uuid::Uuid::new_v4().simple().to_string()[..6];
        Session {
            id: format!("{stamp}-{tail}"),
            cwd,
            model,
            title: String::new(),
            updated: 0,
            chat: false,
            setup: None,
            drop_thinking: false,
            archived: false,
            crew: false,
            members: Vec::new(),
            project: None,
            worktree: None,
            used: 0,
            messages: Vec::new(),
        }
    }

    pub fn save(&mut self) -> Result<()> {
        if self.messages.is_empty() {
            return Ok(());
        }
        if self.title.is_empty()
            && let Some(Msg::User { text, .. }) = self.messages.first()
        {
            self.title = clip(&text.split_whitespace().collect::<Vec<_>>().join(" "), 70);
            if self.title.is_empty() {
                self.title = "Picture".into();
            }
        }
        self.updated = chrono::Utc::now().timestamp();
        self.store()
    }

    pub fn context(&self) -> (u64, bool) {
        if self.used > 0 {
            return (self.used, false);
        }
        let letters: usize = self
            .messages
            .iter()
            .map(|msg| match msg {
                Msg::User { text, note, .. } => text.len() + note.as_ref().map_or(0, String::len),
                Msg::Assistant { text, calls, .. } => {
                    let calls = calls.iter().map(|c| c.args.to_string().len());
                    text.len() + calls.sum::<usize>()
                }
                Msg::Tools { results } => results.iter().map(|r| r.output.len()).sum(),
            })
            .sum();
        (letters.div_ceil(4) as u64, true)
    }

    pub fn store(&self) -> Result<()> {
        write_private(&Session::file(&self.id)?, &serde_json::to_string(self)?)
    }

    pub fn file(id: &str) -> Result<PathBuf> {
        if id.is_empty() || !id.chars().all(|c| c.is_ascii_alphanumeric() || c == '-') {
            bail!("invalid session id");
        }
        Ok(dir().join(format!("{id}.json")))
    }

    pub fn load(id: &str) -> Result<Session> {
        let path = Session::file(id)?;
        let text = std::fs::read_to_string(&path).with_context(|| format!("no session {id}"))?;
        serde_json::from_str(&text).with_context(|| format!("cannot read {}", path.display()))
    }
}

pub fn list() -> Vec<Summary> {
    let mut found: Vec<Summary> = std::fs::read_dir(dir())
        .into_iter()
        .flatten()
        .flatten()
        .filter(|e| e.path().extension().is_some_and(|x| x == "json"))
        .filter_map(|e| std::fs::read_to_string(e.path()).ok())
        .filter_map(|t| serde_json::from_str(&t).ok())
        .collect();
    found.sort_by_key(|s| -s.updated);
    found
}

pub fn summary(id: &str) -> Option<Summary> {
    let text = std::fs::read_to_string(Session::file(id).ok()?).ok()?;
    serde_json::from_str(&text).ok()
}

pub fn latest(cwd: &std::path::Path) -> Option<String> {
    list()
        .into_iter()
        .find(|s| s.cwd == cwd && s.members.is_empty() && !s.archived)
        .map(|s| s.id)
}

pub fn age(updated: i64) -> String {
    let minutes = (chrono::Utc::now().timestamp() - updated).max(0) / 60;
    match minutes {
        0 => "just now".into(),
        1..60 => format!("{minutes} min ago"),
        60..1440 => format!("{} h ago", minutes / 60),
        _ => format!("{} d ago", minutes / 1440),
    }
}
