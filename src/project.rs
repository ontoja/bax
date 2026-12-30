use crate::agent::Out;
use crate::config::{home, write_private};
use crate::tools::{number, spec, text};
use crate::types::ToolSpec;
use anyhow::{Context, Result, anyhow, bail};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

pub const TOOL: &str = "project_read";
const LIMIT: usize = 28_000;
const PICTURES: [&str; 5] = ["png", "jpg", "jpeg", "gif", "webp"];

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(default)]
pub struct Project {
    pub id: String,
    pub name: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub folder: Option<PathBuf>,
    pub instructions: String,
    pub updated: i64,
}

fn root() -> PathBuf {
    home().join("projects")
}

pub fn folder(id: &str) -> Result<PathBuf> {
    crate::check_name(id)?;
    Ok(root().join(id))
}

pub fn load(id: &str) -> Result<Project> {
    let text = std::fs::read_to_string(folder(id)?.join("project.json"))
        .context("this project no longer exists")?;
    Ok(serde_json::from_str(&text)?)
}

pub fn list() -> Vec<Project> {
    let mut found: Vec<Project> = std::fs::read_dir(root())
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| load(&e.file_name().to_string_lossy()).ok())
        .collect();
    found.sort_by_key(|p| -p.updated);
    found
}

impl Project {
    fn files(&self) -> Vec<(String, u64)> {
        let Ok(folder) = folder(&self.id) else {
            return Vec::new();
        };
        let mut list: Vec<(String, u64)> = std::fs::read_dir(folder.join("files"))
            .into_iter()
            .flatten()
            .flatten()
            .filter(|e| e.path().is_file())
            .map(|e| {
                let size = e.metadata().map(|m| m.len()).unwrap_or_default();
                (e.file_name().to_string_lossy().into_owned(), size)
            })
            .filter(|(name, _)| !name.starts_with('.'))
            .collect();
        list.sort();
        list
    }

    pub fn json(&self) -> Value {
        let files: Vec<Value> = self
            .files()
            .iter()
            .map(|(name, size)| json!({"name": name, "size": size}))
            .collect();
        json!({"id": self.id, "name": self.name, "folder": self.folder,
            "instructions": self.instructions, "updated": self.updated, "files": files,
            "path": folder(&self.id).ok()})
    }

    fn store(&mut self) -> Result<()> {
        self.updated = chrono::Utc::now().timestamp();
        let path = folder(&self.id)?;
        std::fs::create_dir_all(path.join("files"))?;
        write_private(
            &path.join("project.json"),
            &serde_json::to_string_pretty(self)?,
        )
    }

    pub fn section(&self) -> String {
        let mut out = format!(
            "This conversation belongs to the project \"{}\".",
            self.name
        );
        if !self.instructions.trim().is_empty() {
            out.push_str(&format!(
                "\nThe user's instructions for every conversation in it:\n{}",
                self.instructions.trim()
            ));
        }
        let files = self.files();
        if !files.is_empty() {
            let names: Vec<String> = files.into_iter().map(|(name, _)| name).collect();
            out.push_str(&format!(
                "\nFiles of the project, read them with `{TOOL}` when they matter: {}",
                names.join(", ")
            ));
        }
        out
    }
}

pub fn save(params: &Value) -> Result<Value> {
    let name = params["name"].as_str().unwrap_or_default().trim();
    if name.is_empty() {
        bail!("give the project a name");
    }
    let mut project = match params["id"].as_str() {
        Some(id) => load(id)?,
        None => Project {
            id: uuid::Uuid::new_v4().simple().to_string()[..10].to_string(),
            ..Project::default()
        },
    };
    project.name = crate::types::clip(name, 80);
    project.instructions = params["instructions"]
        .as_str()
        .unwrap_or_default()
        .to_string();
    project.folder = params["folder"]
        .as_str()
        .filter(|f| !f.is_empty())
        .map(PathBuf::from);
    project.store()?;
    Ok(project.json())
}

pub fn add(id: &str, paths: &[PathBuf]) -> Result<Value> {
    let mut project = load(id)?;
    let target = folder(id)?.join("files");
    std::fs::create_dir_all(&target)?;
    for path in paths {
        let meta =
            std::fs::metadata(path).with_context(|| format!("cannot open {}", path.display()))?;
        let name = path.file_name().unwrap_or_default().to_string_lossy();
        if meta.is_dir() {
            bail!("{name} is a folder. Add files, or choose the folder as the project folder");
        }
        if meta.len() > 30_000_000 {
            bail!("{name} is larger than 30 MB");
        }
        std::fs::copy(path, target.join(name.trim_start_matches('.')))?;
    }
    project.store()?;
    Ok(project.json())
}

pub fn file(id: &str, name: &str) -> Result<PathBuf> {
    let project = load(id)?;
    if !project.files().iter().any(|(n, _)| n == name) {
        bail!("the project has no file {name}");
    }
    Ok(folder(id)?.join("files").join(name))
}

pub fn tool() -> ToolSpec {
    spec(
        TOOL,
        "Read a file of the project this conversation belongs to: text, PDF or a picture.",
        json!({"file": text("File name as listed"), "offset": number("First line, from 1")}),
        &["file"],
    )
}

fn content(path: &Path) -> Result<String> {
    let bytes = std::fs::read(path)?;
    if bytes.starts_with(b"%PDF-") {
        return pdf_extract::extract_text_from_mem(&bytes)
            .map_err(|_| anyhow!("this PDF has no text that can be read"));
    }
    String::from_utf8(bytes).map_err(|_| anyhow!("this file is not text"))
}

pub fn read(id: Option<&str>, args: &Value) -> Result<Out> {
    let id = id.context("this conversation is not in a project")?;
    let name = args["file"].as_str().context("missing file")?;
    let path = file(id, name)?;
    let kind = path.extension().unwrap_or_default().to_string_lossy();
    if PICTURES.contains(&kind.to_lowercase().as_str()) {
        let mut out = Out::text(format!("{name}, shown as a picture"));
        out.image = Some(path.to_string_lossy().into_owned());
        return Ok(out);
    }
    let text = content(&path)?;
    let start = args["offset"].as_u64().unwrap_or(1).max(1) as usize - 1;
    let mut out = String::new();
    for (at, line) in text.lines().enumerate().skip(start) {
        if out.len() + line.len() > LIMIT && !out.is_empty() {
            out.push_str(&format!("[bax: continue with offset {}]", at + 1));
            break;
        }
        out.push_str(&crate::types::clip(line, LIMIT));
        out.push('\n');
    }
    if out.is_empty() {
        out = "(nothing there)".into();
    }
    Ok(Out::text(out))
}
