pub mod engine;
pub mod fit;
pub mod pull;

use crate::config::home;
use crate::provider::{DeltaTx, Provider, compat::Compat};
use crate::types::{Reply, Request};
use anyhow::{Context, Result};
use async_trait::async_trait;
use fit::Mac;
use serde::Deserialize;
use serde_json::{Value, json};
use std::path::{Path, PathBuf};
use std::sync::LazyLock;

pub const NAME: &str = "local";

#[derive(Deserialize)]
pub struct Piece {
    pub path: String,
    pub bytes: u64,
    pub sha256: String,
}

#[derive(Deserialize)]
pub struct Size {
    pub id: String,
    pub repo: String,
    pub revision: String,
    pub quant: String,
    pub files: Vec<Piece>,
    pub context: u64,
    pub license: String,
    pub active: Option<f64>,
    pub eyes: Option<Piece>,
}

#[derive(Deserialize)]
pub struct Family {
    pub name: String,
    pub title: String,
    pub maker: String,
    pub about: String,
    pub tags: Vec<String>,
    pub sizes: Vec<Size>,
}

#[derive(Clone, Copy)]
pub struct Model {
    pub family: &'static Family,
    pub size: &'static Size,
}

pub static LIBRARY: LazyLock<Vec<Family>> =
    LazyLock::new(|| serde_json::from_str(include_str!("library.json")).expect("a valid library"));

pub fn all() -> impl Iterator<Item = Model> {
    LIBRARY.iter().flat_map(|family| {
        let sizes = family.sizes.iter();
        sizes.map(move |size| Model { family, size })
    })
}

pub fn find(name: &str) -> Option<Model> {
    let name = name.trim().to_lowercase().replace(':', "-");
    all().find(|m| m.id() == name)
}

pub fn installed() -> Vec<String> {
    let Ok(entries) = std::fs::read_dir(home().join("models")) else {
        return Vec::new();
    };
    let names = entries.flatten().map(|e| e.file_name());
    let mut ready: Vec<String> = names
        .filter_map(|n| find(n.to_str()?))
        .filter(Model::ready)
        .map(|m| m.id())
        .collect();
    ready.sort();
    ready
}

impl Piece {
    fn file(&self) -> &str {
        self.path.rsplit('/').next().unwrap_or(&self.path)
    }
}

impl Size {
    pub fn pieces(&self) -> impl Iterator<Item = &Piece> {
        self.files.iter().chain(&self.eyes)
    }

    pub fn bytes(&self) -> u64 {
        self.pieces().map(|p| p.bytes).sum()
    }

    pub fn weights(&self) -> u64 {
        self.files.iter().map(|p| p.bytes).sum()
    }
}

impl Model {
    pub fn id(&self) -> String {
        format!("{}-{}", self.family.name, self.size.id)
    }

    pub fn title(&self) -> String {
        format!("{} {}", self.family.title, label(&self.size.id))
    }

    pub fn has(&self, tag: &str) -> bool {
        self.family.tags.iter().any(|t| t == tag)
    }

    pub fn folder(&self) -> PathBuf {
        home().join("models").join(self.id())
    }

    pub fn path(&self, piece: &Piece) -> PathBuf {
        self.folder().join(piece.file())
    }

    pub fn ready(&self) -> bool {
        self.size
            .pieces()
            .all(|p| length(&self.path(p)) == Some(p.bytes))
    }

    pub fn received(&self) -> u64 {
        self.size
            .pieces()
            .map(|p| {
                let path = self.path(p);
                let done = length(&path).or_else(|| length(&pull::part(&path)));
                done.unwrap_or(0).min(p.bytes)
            })
            .sum()
    }

    pub fn remove(&self) -> Result<()> {
        let folder = self.folder();
        if !folder.exists() {
            return Ok(());
        }
        std::fs::remove_dir_all(&folder)
            .with_context(|| format!("cannot remove {}", folder.display()))
    }

    pub fn json(&self) -> Value {
        json!({"id": self.id(), "label": label(&self.size.id), "bytes": self.size.bytes(),
            "quant": self.size.quant, "context": self.size.context, "license": self.size.license,
            "page": format!("https://huggingface.co/{}", self.size.repo),
            "ready": self.ready(), "received": self.received(), "fit": fit::check(self)})
    }
}

pub fn shelf() -> Value {
    let families = LIBRARY.iter().map(|family| {
        let sizes = family.sizes.iter();
        let sizes: Vec<Value> = sizes.map(|size| Model { family, size }.json()).collect();
        json!({"name": family.name, "title": family.title, "maker": family.maker,
            "about": family.about, "tags": family.tags, "sizes": sizes})
    });
    json!({"mac": Mac::here().json(), "free": pull::space(&home()), "families": families.collect::<Vec<_>>()})
}

fn length(path: &Path) -> Option<u64> {
    std::fs::metadata(path).ok().map(|m| m.len())
}

fn label(id: &str) -> String {
    let words = id.split('-').map(|word| {
        if word.starts_with(|c: char| c.is_ascii_digit())
            || word.ends_with(|c: char| c == 'b') && word.chars().any(|c| c.is_ascii_digit())
        {
            return word.to_uppercase();
        }
        let mut letters = word.chars();
        letters
            .next()
            .map(|c| c.to_uppercase().chain(letters).collect())
            .unwrap_or_default()
    });
    words.collect::<Vec<String>>().join(" ")
}

pub struct Local;

#[async_trait]
impl Provider for Local {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply> {
        let model = find(request.model)
            .with_context(|| format!("{} is not in the library", request.model))?;
        let lease = engine::lease(&model, tx).await?;
        let mut compat = Compat::new(lease.key.clone(), lease.url.clone(), NAME.into())?;
        compat.tools = model.has("tools");
        compat.turn(request, tx).await
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_library_is_complete_and_pinned() {
        assert!(LIBRARY.len() >= 40);
        let ids: Vec<String> = all().map(|m| m.id()).collect();
        for (at, model) in all().enumerate() {
            let id = &ids[at];
            assert!(!ids[..at].contains(id), "{id}");
            assert!(crate::check_name(&id.replace('.', "-")).is_ok(), "{id}");
            assert!(!id.contains(".."), "{id}");
            let hex =
                |text: &str, len| text.len() == len && text.chars().all(|c| c.is_ascii_hexdigit());
            assert!(hex(&model.size.revision, 40), "{id}");
            assert!(
                !model.size.files.is_empty() && model.size.context > 0,
                "{id}"
            );
            let names: Vec<&str> = model.size.pieces().map(Piece::file).collect();
            for (n, piece) in model.size.pieces().enumerate() {
                assert!(hex(&piece.sha256, 64) && piece.bytes > 1_000_000, "{id}");
                assert!(
                    names[n].ends_with(".gguf") && !names[..n].contains(&names[n]),
                    "{id}"
                );
            }
            assert!(
                model.size.active.is_none_or(|a| a > 0.0 && a <= 1.0),
                "{id}"
            );
        }
    }

    #[test]
    fn models_are_found_by_both_spellings() {
        assert_eq!(find("qwen3.5:9b").unwrap().id(), "qwen3.5-9b");
        assert_eq!(find("Qwen3.5-9B").unwrap().title(), "Qwen3.5 9B");
        assert!(find("../qwen3.5-9b").is_none());
        assert_eq!(label("e4b"), "E4B");
        assert_eq!(label("bolt-74b"), "Bolt 74B");
        assert_eq!(label("flash-next"), "Flash Next");
        assert_eq!(label("270m"), "270M");
    }
}
