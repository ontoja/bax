use crate::agent::Out;
use crate::config::{Config, home, show_path};
use crate::tools::{spec, text};
use crate::types::{ToolSpec, clip};
use anyhow::{Context, Result, bail};
use serde_json::{Value, json};
use std::path::{Path, PathBuf};

pub const TOOL: &str = "skill";
const LIMIT: usize = 28_000;

const ABOUT: &str = "\
Skills are instructions the user keeps for certain kinds of work. When a task fits a description below, call `skill` with the name before you start and follow what it says. Do not mention skills that do not fit.";

#[derive(Clone, Debug)]
pub struct Skill {
    pub name: String,
    pub about: String,
    pub body: String,
    pub folder: PathBuf,
    pub on: bool,
}

pub fn global() -> PathBuf {
    home().join("skills")
}

pub fn front(text: &str) -> (Vec<(String, String)>, String) {
    let Some(rest) = text.trim_start_matches('\u{feff}').strip_prefix("---\n") else {
        return (Vec::new(), text.trim().to_string());
    };
    let Some(end) = rest.find("\n---") else {
        return (Vec::new(), text.trim().to_string());
    };
    let mut fields: Vec<(String, String)> = Vec::new();
    for line in rest[..end].lines() {
        if line.starts_with([' ', '\t']) {
            if let Some((_, value)) = fields.last_mut() {
                value.push(' ');
                value.push_str(line.trim());
            }
        } else if let Some((key, value)) = line.split_once(':') {
            let value = match value.trim() {
                ">" | "|" | ">-" | "|-" | ">+" | "|+" => "",
                value => value,
            };
            fields.push((key.trim().to_lowercase(), value.to_string()));
        }
    }
    for (_, value) in &mut fields {
        let trimmed = value.trim();
        if let Ok(plain) = serde_json::from_str::<String>(trimmed) {
            *value = plain;
            continue;
        }
        let quoted = ['"', '\'']
            .iter()
            .find_map(|q| trimmed.strip_prefix(*q)?.strip_suffix(*q));
        *value = quoted.unwrap_or(trimmed).to_string();
    }
    let body = rest[end + 4..].trim_start_matches('-').trim().to_string();
    (fields, body)
}

fn open(folder: &Path, off: &[String]) -> Option<Skill> {
    let source = std::fs::read_to_string(folder.join("SKILL.md")).ok()?;
    let (fields, body) = front(&source);
    let get = |key: &str| {
        let found = fields.iter().find(|(name, _)| name == key);
        found
            .map(|(_, value)| value.clone())
            .filter(|v| !v.is_empty())
    };
    let name = folder.file_name()?.to_string_lossy().to_lowercase();
    crate::check_name(&name).ok()?;
    let about = get("description").unwrap_or_else(|| {
        let first = body.lines().find(|l| !l.trim().is_empty());
        clip(
            first.unwrap_or_default().trim_start_matches('#').trim(),
            200,
        )
    });
    Some(Skill {
        on: !off.contains(&name),
        name,
        about,
        body,
        folder: folder.to_path_buf(),
    })
}

pub fn load(cwd: Option<&Path>, off: &[String]) -> Vec<Skill> {
    let mut found: Vec<Skill> = Vec::new();
    let roots = cwd.map(|c| c.join(".bax/skills")).into_iter();
    for root in roots.chain([global()]) {
        let folders = std::fs::read_dir(&root).into_iter().flatten().flatten();
        for skill in folders.filter_map(|e| open(&e.path(), off)) {
            if !found.iter().any(|s| s.name == skill.name) {
                found.push(skill);
            }
        }
    }
    found.sort_by(|a, b| a.name.cmp(&b.name));
    found
}

pub fn overview(cwd: Option<&Path>, cfg: &Config) -> Option<String> {
    let list: Vec<Skill> = load(cwd, &cfg.skills_off)
        .into_iter()
        .filter(|s| s.on)
        .collect();
    if list.is_empty() {
        return None;
    }
    let room = (9000 / list.len()).clamp(60, 320);
    let lines: Vec<String> = list
        .iter()
        .map(|s| {
            let about = s.about.split_whitespace().collect::<Vec<_>>().join(" ");
            format!("- {}: {}", s.name, clip(&about, room))
        })
        .collect();
    Some(format!("{ABOUT}\n{}", lines.join("\n")))
}

pub fn tool() -> ToolSpec {
    spec(
        TOOL,
        "Read the instructions of one of the user's skills listed under Skills. With file, read another file that belongs to the skill.",
        json!({"name": text("Skill name"), "file": text("Path of a file inside the skill, as its instructions name it")}),
        &["name"],
    )
}

fn files(folder: &Path) -> Vec<String> {
    let mut list: Vec<String> = ignore::WalkBuilder::new(folder)
        .max_depth(Some(4))
        .build()
        .flatten()
        .filter(|e| e.path().is_file())
        .filter_map(|e| {
            Some(
                e.path()
                    .strip_prefix(folder)
                    .ok()?
                    .to_string_lossy()
                    .into_owned(),
            )
        })
        .filter(|name| name != "SKILL.md")
        .take(80)
        .collect();
    list.sort();
    list
}

pub fn read(cwd: Option<&Path>, cfg: &Config, args: &Value) -> Result<Out> {
    let name = args["name"].as_str().context("missing name")?;
    let list = load(cwd, &cfg.skills_off);
    let skill = list
        .iter()
        .find(|s| s.on && s.name == name.to_lowercase())
        .with_context(|| format!("there is no skill called {name}"))?;
    if let Some(file) = args["file"].as_str().filter(|f| !f.is_empty()) {
        let root = skill.folder.canonicalize()?;
        let path = root
            .join(file)
            .canonicalize()
            .with_context(|| format!("the skill has no file {file}"))?;
        if !path.starts_with(&root) {
            bail!("that file is outside the skill");
        }
        let content =
            std::fs::read_to_string(&path).with_context(|| format!("{file} is not a text file"))?;
        return Ok(Out::text(clip(&content, LIMIT)));
    }
    let mut out = clip(&skill.body, LIMIT);
    let files = files(&skill.folder);
    if !files.is_empty() {
        out.push_str(&format!(
            "\n\n[bax: this skill is in {} and also has: {}]",
            skill.folder.display(),
            files.join(", ")
        ));
    }
    Ok(Out::text(out))
}

pub fn ask(skill: &Skill, args: &str) -> String {
    let ask = format!("Use the skill \"{}\".", skill.name);
    if args.is_empty() {
        ask
    } else {
        format!("{ask} {args}")
    }
}

pub fn save(params: &Value) -> Result<()> {
    let get = |key: &str| params[key].as_str().unwrap_or_default().trim();
    let (name, body) = (get("name").to_lowercase(), get("body"));
    crate::check_name(&name)?;
    if body.is_empty() {
        bail!("write what bax should do");
    }
    let about = get("about")
        .split_whitespace()
        .collect::<Vec<_>>()
        .join(" ");
    if about.is_empty() {
        bail!("say when bax should use it, so it knows when to pick it");
    }
    let folder = match params["path"].as_str() {
        Some(path) if is_skill(Path::new(path)) => PathBuf::from(path),
        Some(_) => bail!("that is not a skill"),
        None => {
            let folder = global().join(&name);
            if folder.exists() {
                bail!("there is already a skill called {name}");
            }
            folder
        }
    };
    std::fs::create_dir_all(&folder)?;
    let about = serde_json::to_string(&about)?;
    let file = folder.join("SKILL.md");
    let old = std::fs::read_to_string(&file).unwrap_or_default();
    let kept: String = front(&old)
        .0
        .iter()
        .filter(|(key, _)| !matches!(key.as_str(), "name" | "description"))
        .map(|(key, value)| format!("{key}: {value}\n"))
        .collect();
    std::fs::write(
        file,
        format!("---\nname: {name}\ndescription: {about}\n{kept}---\n\n{body}\n"),
    )?;
    Ok(())
}

pub fn is_skill(folder: &Path) -> bool {
    let known = folder
        .parent()
        .is_some_and(|p| p == global() || p.ends_with(".bax/skills"));
    known && folder.join("SKILL.md").is_file()
}

fn copy(from: &Path, to: &Path) -> Result<()> {
    let mut size = 0;
    for entry in ignore::WalkBuilder::new(from)
        .max_depth(Some(8))
        .follow_links(true)
        .hidden(true)
        .git_ignore(false)
        .filter_entry(|e| e.file_name() != "node_modules")
        .build()
        .flatten()
    {
        let target = to.join(entry.path().strip_prefix(from)?);
        if entry.path().is_dir() {
            std::fs::create_dir_all(&target)?;
        } else if entry.path().is_file() {
            size += entry.metadata().map(|m| m.len()).unwrap_or_default();
            if size > 50_000_000 {
                bail!("{} is larger than 50 MB", show_path(from));
            }
            std::fs::copy(entry.path(), &target)?;
        }
    }
    Ok(())
}

pub fn import(from: &Path, to: &Path) -> Result<Vec<String>> {
    let sources = if from.join("SKILL.md").is_file() {
        vec![from.to_path_buf()]
    } else {
        let list = std::fs::read_dir(from).into_iter().flatten().flatten();
        list.map(|e| e.path())
            .filter(|p| p.join("SKILL.md").is_file())
            .collect()
    };
    let mut added = Vec::new();
    for source in sources {
        let name = source
            .file_name()
            .unwrap_or_default()
            .to_string_lossy()
            .to_lowercase();
        let target = to.join(&name);
        if crate::check_name(&name).is_err() || target.exists() {
            continue;
        }
        if let Err(error) = copy(&source, &target) {
            std::fs::remove_dir_all(&target).ok();
            return Err(error);
        }
        added.push(name);
    }
    added.sort();
    Ok(added)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn reads_every_form_of_a_description() {
        let (fields, body) =
            front("---\nname: a\ndescription: >\n  One\n  two: three\nother: 'x'\n---\n\nDo it\n");
        let get = |k: &str| fields.iter().find(|f| f.0 == k).unwrap().1.clone();
        assert_eq!(
            (get("description"), get("other")),
            ("One two: three".into(), "x".into())
        );
        assert_eq!(body, "Do it");
        let (fields, _) = front("---\ndescription: \"Say \\\"hi\\\"\"\n---\nx");
        assert_eq!(fields[0].1, "Say \"hi\"");
        assert_eq!(front("# Plain").1, "# Plain");
    }

    #[test]
    fn imports_a_folder_of_skills_once() {
        let base = std::env::temp_dir().join(format!("bax-skills-{}", uuid::Uuid::new_v4()));
        let (from, to) = (base.join("from"), base.join("to"));
        std::fs::create_dir_all(from.join("tidy/refs")).unwrap();
        std::fs::write(
            from.join("tidy/SKILL.md"),
            "---\ndescription: Tidy\n---\nTidy up",
        )
        .unwrap();
        std::fs::write(from.join("tidy/refs/a.md"), "A").unwrap();
        std::fs::create_dir_all(from.join("empty")).unwrap();
        assert_eq!(import(&from, &to).unwrap(), ["tidy"]);
        assert!(import(&from, &to).unwrap().is_empty());
        assert!(import(&from.join("tidy"), &to).unwrap().is_empty());
        let skill = open(&to.join("tidy"), &[]).unwrap();
        assert_eq!((skill.about.as_str(), skill.on), ("Tidy", true));
        assert_eq!(files(&skill.folder), ["refs/a.md"]);
        std::fs::remove_dir_all(base).unwrap();
    }
}
