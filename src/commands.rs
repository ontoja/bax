use crate::config::home;
use std::path::{Path, PathBuf};

#[derive(Clone, Debug)]
pub struct Custom {
    pub name: String,
    pub about: String,
    pub body: String,
    pub path: PathBuf,
}

pub fn load(cwd: &Path) -> Vec<Custom> {
    let mut found: Vec<Custom> = Vec::new();
    for dir in [cwd.join(".bax/commands"), home().join("commands")] {
        for path in markdown_files(&dir) {
            let Ok(text) = std::fs::read_to_string(&path) else {
                continue;
            };
            let name = command_name(&dir, &path);
            if name.is_empty() || found.iter().any(|c| c.name == name) {
                continue;
            }
            let (about, body) = split(&text);
            found.push(Custom {
                name,
                about,
                body,
                path,
            });
        }
    }
    found.sort_by(|a, b| a.name.cmp(&b.name));
    found
}

pub fn is_command_file(path: &Path) -> bool {
    let global = path.starts_with(home().join("commands"));
    let local = path.ancestors().any(|dir| dir.ends_with(".bax/commands"));
    let plain = path
        .components()
        .all(|c| !matches!(c, std::path::Component::ParentDir));
    plain && (global || local) && path.extension().is_some_and(|e| e == "md")
}

pub fn markdown_files(dir: &Path) -> Vec<PathBuf> {
    let mut files: Vec<PathBuf> = ignore::WalkBuilder::new(dir)
        .max_depth(Some(3))
        .git_ignore(false)
        .build()
        .flatten()
        .map(|e| e.into_path())
        .filter(|p| p.is_file() && p.extension().is_some_and(|e| e == "md"))
        .collect();
    files.sort();
    files
}

fn command_name(dir: &Path, path: &Path) -> String {
    path.strip_prefix(dir)
        .unwrap_or(path)
        .with_extension("")
        .to_string_lossy()
        .to_lowercase()
        .chars()
        .map(|c| {
            if c.is_alphanumeric() || c == '-' || c == '_' {
                c
            } else {
                '-'
            }
        })
        .collect()
}

fn split(text: &str) -> (String, String) {
    if let Some(rest) = text.strip_prefix("---\n")
        && let Some(end) = rest.find("\n---")
    {
        let about = rest[..end]
            .lines()
            .find_map(|l| l.strip_prefix("description:"))
            .map(|d| d.trim().trim_matches(['"', '\'']).to_string())
            .unwrap_or_default();
        let body = rest[end + 4..].trim().to_string();
        return (about, body);
    }
    let about = text
        .lines()
        .find(|l| !l.trim().is_empty())
        .unwrap_or_default();
    (
        crate::types::clip(about.trim_start_matches('#').trim(), 60),
        text.trim().to_string(),
    )
}

pub fn expand(body: &str, args: &str) -> String {
    let words: Vec<&str> = args.split_whitespace().collect();
    let pattern = regex::Regex::new(r"\$(ARGUMENTS|[1-9])").expect("static pattern");
    let used = pattern.is_match(body);
    let out = pattern.replace_all(body, |caps: &regex::Captures| match &caps[1] {
        "ARGUMENTS" => args.to_string(),
        index => words
            .get(index.parse::<usize>().unwrap_or(1) - 1)
            .unwrap_or(&"")
            .to_string(),
    });
    if used || args.is_empty() {
        out.into_owned()
    } else {
        format!("{out}\n\n{args}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn expands_arguments_once() {
        assert_eq!(expand("a $1 b $2 c $ARGUMENTS", "$2 y"), "a $2 b y c $2 y");
        assert_eq!(expand("review", "src"), "review\n\nsrc");
        assert_eq!(expand("review", ""), "review");
    }

    #[test]
    fn reads_frontmatter() {
        let (about, body) = split("---\ndescription: \"Check it\"\n---\n\nDo $1");
        assert_eq!((about.as_str(), body.as_str()), ("Check it", "Do $1"));
    }
}
