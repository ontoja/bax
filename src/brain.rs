use crate::config::{Config, home};
use anyhow::{Context, Result, anyhow, bail};
use std::collections::HashMap;
use std::path::{Component, Path, PathBuf};

const RULE_FILES: [&str; 4] = ["BRAIN.md", "BAX.md", "CLAUDE.md", "AGENTS.md"];
const RULES_LIMIT: usize = 12_000;

const STARTER: &str = "# Brain rules\n\n\
- One topic per note, in plain Markdown, with a clear title.\n\
- Link related notes with [[Note title]].\n\
- `notes/` holds facts, decisions and fixes. `projects/` holds one folder per project.\n\
- Update an existing note instead of writing a second one about the same thing.\n\
- Never store passwords, API keys or other secrets.\n";

#[derive(Clone, Debug)]
pub struct Brain {
    pub root: PathBuf,
    pub own: bool,
    exclude: Vec<String>,
}

#[derive(Debug, Clone)]
pub struct Note {
    pub path: PathBuf,
    pub title: String,
}

#[derive(Debug, Clone)]
pub struct Hit {
    pub path: String,
    pub heading: String,
    pub snippet: String,
    pub score: f64,
}

#[derive(Debug, serde::Serialize)]
pub struct Node {
    pub path: String,
    pub title: String,
    pub created: i64,
}

#[derive(Debug, serde::Serialize)]
pub struct Graph {
    pub nodes: Vec<Node>,
    pub links: Vec<(usize, usize)>,
}

struct Section {
    path: String,
    title: String,
    heading: String,
    text: String,
    terms: HashMap<String, f64>,
    length: f64,
}

impl Brain {
    pub fn open(cfg: &Config) -> Result<Brain> {
        let root = cfg.brain_path();
        let own = cfg.brain.path.is_none();
        if own {
            for dir in ["notes", "projects"] {
                std::fs::create_dir_all(root.join(dir))?;
            }
            let rules = root.join("BRAIN.md");
            if !rules.exists() {
                std::fs::write(&rules, STARTER)?;
            }
        } else if !root.is_dir() {
            bail!("the connected brain folder is missing: {}", root.display());
        }
        let root = root
            .canonicalize()
            .with_context(|| format!("cannot open {}", root.display()))?;
        let mut exclude = cfg.brain.exclude.clone();
        if !own {
            exclude.extend(suggest_excludes(&root));
            exclude.sort();
            exclude.dedup();
        }
        Ok(Brain { root, own, exclude })
    }

    pub fn is_excluded(&self, path: &Path) -> bool {
        let Ok(relative) = path.strip_prefix(&self.root) else {
            return false;
        };
        self.exclude.iter().any(|entry| {
            let entry = Path::new(entry.trim_matches('/'));
            relative.starts_with(entry) || lower_starts(relative, entry)
        })
    }

    pub fn has_private_inside(&self, folder: &Path) -> bool {
        self.is_excluded(folder)
            || self
                .exclude
                .iter()
                .any(|entry| self.root.join(entry.trim_matches('/')).starts_with(folder))
    }

    pub fn excluded(&self) -> &[String] {
        &self.exclude
    }

    pub fn notes(&self) -> Vec<Note> {
        let mut notes = Vec::new();
        let this = self.clone();
        let walker = ignore::WalkBuilder::new(&self.root)
            .hidden(true)
            .git_ignore(false)
            .git_global(false)
            .git_exclude(false)
            .ignore(false)
            .parents(false)
            .follow_links(false)
            .filter_entry(move |entry| !this.is_excluded(entry.path()))
            .build();
        for entry in walker.flatten() {
            let path = entry.path();
            if entry.file_type().is_some_and(|t| t.is_file())
                && path
                    .extension()
                    .is_some_and(|e| e.eq_ignore_ascii_case("md"))
            {
                let title = path
                    .file_stem()
                    .unwrap_or_default()
                    .to_string_lossy()
                    .into_owned();
                notes.push(Note {
                    path: path.to_path_buf(),
                    title,
                });
            }
        }
        notes.sort_by(|a, b| a.path.cmp(&b.path));
        notes
    }

    fn relative(&self, path: &Path) -> String {
        path.strip_prefix(&self.root)
            .unwrap_or(path)
            .display()
            .to_string()
    }

    pub fn count(&self) -> String {
        let count = self
            .notes()
            .iter()
            .filter(|n| {
                !RULE_FILES
                    .iter()
                    .any(|r| self.root.join(r) == self.root.join(&n.path))
            })
            .count();
        match count {
            1 => "1 note".into(),
            n => format!("{n} notes"),
        }
    }

    pub fn rules(&self) -> Option<String> {
        RULE_FILES
            .iter()
            .find_map(|name| std::fs::read_to_string(self.root.join(name)).ok())
            .map(|text| text.chars().take(RULES_LIMIT).collect())
    }

    pub fn folders(&self) -> String {
        let mut folders: Vec<String> = self
            .notes()
            .iter()
            .filter_map(|n| {
                Path::new(&self.relative(&n.path))
                    .parent()
                    .map(|p| p.display().to_string())
            })
            .filter(|p| !p.is_empty())
            .collect();
        folders.sort();
        folders.dedup();
        folders.truncate(80);
        folders.join(", ")
    }

    pub fn overview(&self) -> String {
        let mut out = format!("Location: {}\n", self.root.display());
        if !self.exclude.is_empty() {
            out.push_str(&format!(
                "Off limits, never open or list: {}\n",
                self.exclude.join(", ")
            ));
        }
        if let Some(rules) = self.rules() {
            out.push_str(&format!(
                "\nRules of this brain, follow them when you write notes:\n\n{rules}\n"
            ));
        }
        out
    }

    pub fn search(&self, query: &str, limit: usize) -> Vec<Hit> {
        let wanted = words(query);
        if wanted.is_empty() {
            return Vec::new();
        }
        let mut sections = Vec::new();
        for note in self.notes() {
            if let Ok(text) = std::fs::read_to_string(&note.path) {
                split_sections(
                    &self.relative(&note.path),
                    &note.title,
                    &text,
                    &mut sections,
                );
            }
        }
        if sections.is_empty() {
            return Vec::new();
        }
        let total = sections.len() as f64;
        let average = sections.iter().map(|s| s.length).sum::<f64>() / total;
        let mut terms: Vec<(String, f64)> = Vec::new();
        for word in &wanted {
            for (term, weight) in [(word.clone(), 0.4), (stem(word), 1.0)] {
                if !terms.iter().any(|(t, _)| *t == term) {
                    let seen = sections
                        .iter()
                        .filter(|s| s.terms.contains_key(&term))
                        .count() as f64;
                    let idf = ((total - seen + 0.5) / (seen + 0.5) + 1.0).ln();
                    terms.push((term, weight * idf));
                }
            }
        }
        let mut scored: Vec<(f64, &Section)> = sections
            .iter()
            .filter_map(|section| {
                let score: f64 = terms
                    .iter()
                    .filter_map(|(term, weight)| {
                        let count = section.terms.get(term)?;
                        let norm = count + 1.2 * (0.25 + 0.75 * section.length / average.max(1.0));
                        Some(weight * count * 2.2 / norm)
                    })
                    .sum();
                (score > 0.0).then_some((score, section))
            })
            .collect();
        scored.sort_by(|a, b| b.0.total_cmp(&a.0));
        let mut per_note: HashMap<&str, usize> = HashMap::new();
        scored
            .into_iter()
            .filter(|(_, section)| {
                let count = per_note.entry(section.path.as_str()).or_default();
                *count += 1;
                *count <= 2
            })
            .take(limit)
            .map(|(score, section)| Hit {
                path: section.path.clone(),
                heading: if section.heading.is_empty() {
                    section.title.clone()
                } else {
                    section.heading.clone()
                },
                snippet: snippet(&section.text, &wanted),
                score,
            })
            .collect()
    }

    pub fn find(&self, name: &str) -> Result<PathBuf> {
        let name = name.trim().trim_start_matches("[[").trim_end_matches("]]");
        let name = name.split(['|', '#']).next().unwrap_or_default().trim();
        let wanted = fold(name.trim_end_matches(".md"));
        let notes = self.notes();
        let by_path = notes
            .iter()
            .find(|n| fold(self.relative(&n.path).trim_end_matches(".md")) == wanted);
        let by_title = || {
            let last = wanted.rsplit('/').next().unwrap_or(&wanted).to_string();
            notes
                .iter()
                .find(|n| fold(&n.title) == last || fold(&n.title.replace('_', " ")) == last)
        };
        by_path
            .or_else(by_title)
            .map(|n| n.path.clone())
            .ok_or_else(|| anyhow!("no note called \"{name}\""))
    }

    pub fn graph(&self) -> Graph {
        let notes = self.notes();
        let mut names: HashMap<String, usize> = HashMap::new();
        for (index, note) in notes.iter().enumerate() {
            names.entry(fold(&note.title)).or_insert(index);
        }
        for (index, note) in notes.iter().enumerate() {
            names
                .entry(fold(&note.title.replace('_', " ")))
                .or_insert(index);
        }
        let mut pairs = std::collections::BTreeSet::new();
        let mut nodes = Vec::new();
        for (index, note) in notes.into_iter().enumerate() {
            let text = std::fs::read_to_string(&note.path).unwrap_or_default();
            for link in links(&text) {
                let name = fold(link.trim_end_matches(".md"));
                if let Some(&other) = names.get(&name)
                    && other != index
                {
                    pairs.insert((index.min(other), index.max(other)));
                }
            }
            let created = note_date(&text).or_else(|| {
                let time = std::fs::metadata(&note.path).ok()?.modified().ok()?;
                let age = time.duration_since(std::time::UNIX_EPOCH).ok()?;
                Some(age.as_secs() as i64)
            });
            nodes.push(Node {
                path: self.relative(&note.path),
                title: note.title,
                created: created.unwrap_or(0),
            });
        }
        Graph {
            nodes,
            links: pairs.into_iter().collect(),
        }
    }

    pub fn read(&self, name: &str) -> Result<String> {
        let path = self.find(name)?;
        let text = std::fs::read_to_string(&path)?;
        let title = path
            .file_stem()
            .unwrap_or_default()
            .to_string_lossy()
            .into_owned();
        let links = links(&text);
        let back: Vec<String> = self
            .notes()
            .into_iter()
            .filter(|n| n.path != path)
            .filter(|n| {
                std::fs::read_to_string(&n.path)
                    .is_ok_and(|t| self::links(&t).iter().any(|l| fold(l) == fold(&title)))
            })
            .map(|n| n.title)
            .collect();
        let mut out = format!("{}\n\n{text}", self.relative(&path));
        if !links.is_empty() {
            out.push_str(&format!("\n\nLinks to: {}", links.join(", ")));
        }
        if !back.is_empty() {
            out.push_str(&format!("\nLinked from: {}", back.join(", ")));
        }
        Ok(out)
    }

    fn target(&self, note: &str) -> Result<PathBuf> {
        let mut name = note.trim().trim_matches('/').to_string();
        if name.is_empty() {
            bail!("the note needs a name");
        }
        if !name.to_lowercase().ends_with(".md") {
            name.push_str(".md");
        }
        let relative = Path::new(&name);
        if !relative
            .components()
            .all(|c| matches!(c, Component::Normal(_)))
        {
            bail!("the note path must stay inside the brain");
        }
        if relative
            .components()
            .any(|c| c.as_os_str().to_string_lossy().starts_with('.'))
        {
            bail!("hidden folders and files are off limits");
        }
        let relative = if relative.components().count() == 1 {
            let inbox = ["Inbox", "Inbox", "inbox", "notes"]
                .into_iter()
                .find(|d| self.root.join(d).is_dir());
            inbox
                .map(|d| Path::new(d).join(relative))
                .unwrap_or_else(|| relative.to_path_buf())
        } else {
            relative.to_path_buf()
        };
        let path = self.root.join(relative);
        let mut existing = path.as_path();
        while !existing.exists() {
            existing = existing
                .parent()
                .ok_or_else(|| anyhow!("invalid note path"))?;
        }
        let real = existing.canonicalize()?;
        if !real.starts_with(&self.root) || self.is_excluded(&path) || self.is_excluded(&real) {
            bail!("that folder is off limits");
        }
        Ok(path)
    }

    pub fn write(&self, note: &str, content: &str, append: bool) -> Result<String> {
        let content = content.trim();
        if content.is_empty() {
            bail!("the note is empty");
        }
        let path = if append {
            self.find(note).or_else(|_| self.target(note))?
        } else {
            self.target(note)?
        };
        if path.exists() {
            if !append {
                bail!(
                    "{} already exists. Read it, then add to it with append: true or change it with edit",
                    self.relative(&path)
                );
            }
            let old = std::fs::read_to_string(&path)?;
            std::fs::write(&path, format!("{}\n\n{content}\n", old.trim_end()))?;
            return Ok(format!("Added to {}", self.relative(&path)));
        }
        if let Some(parent) = path.parent() {
            std::fs::create_dir_all(parent)?;
        }
        let body = if content.starts_with("---\n") {
            format!("{content}\n")
        } else {
            let title = path
                .file_stem()
                .unwrap_or_default()
                .to_string_lossy()
                .replace('_', " ");
            let heading = if content.starts_with("# ") {
                String::new()
            } else {
                format!("# {title}\n\n")
            };
            format!(
                "---\ndate: {}\n---\n\n{heading}{content}\n",
                chrono::Local::now().format("%Y-%m-%d")
            )
        };
        std::fs::write(&path, body)?;
        Ok(format!("Saved {}", self.relative(&path)))
    }
}

pub fn suggest_excludes(root: &Path) -> Vec<String> {
    let mut found = Vec::new();
    find_private(root, root, 4, &mut found);
    found.sort();
    found
}

fn find_private(root: &Path, dir: &Path, depth: usize, found: &mut Vec<String>) {
    for entry in std::fs::read_dir(dir).into_iter().flatten().flatten() {
        let path = entry.path();
        let name = fold(&entry.file_name().to_string_lossy());
        if name.starts_with('.') || !entry.file_type().is_ok_and(|t| t.is_dir()) {
            continue;
        }
        if name.contains("prywat") || name.contains("private") {
            let relative = path.strip_prefix(root).unwrap_or(&path);
            found.push(relative.to_string_lossy().into_owned());
        } else if depth > 1 {
            find_private(root, &path, depth - 1, found);
        }
    }
}

pub fn connect(cfg: &mut Config, path: &Path) -> Result<Vec<String>> {
    let root = path
        .canonicalize()
        .with_context(|| format!("no such folder: {}", path.display()))?;
    if !root.is_dir() {
        bail!("{} is not a folder", root.display());
    }
    if root == home() || dirs::home_dir().is_some_and(|h| h == root) || root.parent().is_none() {
        bail!("pick the notes folder itself, not {}", root.display());
    }
    let mut exclude = suggest_excludes(&root);
    if cfg.brain.path.as_deref() == Some(&root) {
        exclude.extend(cfg.brain.exclude.iter().cloned());
        exclude.sort();
        exclude.dedup();
    }
    cfg.brain.path = Some(root);
    cfg.brain.exclude = exclude.clone();
    cfg.save()?;
    Ok(exclude)
}

fn lower_starts(path: &Path, prefix: &Path) -> bool {
    Path::new(&path.to_string_lossy().to_lowercase())
        .starts_with(prefix.to_string_lossy().to_lowercase())
}

pub fn fold(text: &str) -> String {
    text.to_lowercase()
        .chars()
        .filter(|c| !('\u{300}'..='\u{36f}').contains(c))
        .map(|c| match c {
            'ą' | 'á' | 'à' | 'ä' | 'â' => 'a',
            'ć' | 'č' | 'ç' => 'c',
            'ę' | 'é' | 'è' | 'ë' | 'ě' | 'ê' => 'e',
            'ł' => 'l',
            'ń' | 'ñ' => 'n',
            'ó' | 'ö' | 'ô' => 'o',
            'ś' | 'š' => 's',
            'ü' | 'ú' | 'ů' => 'u',
            'ź' | 'ż' | 'ž' => 'z',
            other => other,
        })
        .collect()
}

fn words(text: &str) -> Vec<String> {
    fold(text)
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.chars().count() > 1)
        .map(str::to_string)
        .collect()
}

fn stem(word: &str) -> String {
    let length = word.chars().count();
    let keep = if length <= 4 {
        length
    } else {
        (length - 2).clamp(4, 6)
    };
    format!("~{}", word.chars().take(keep).collect::<String>())
}

fn split_sections(path: &str, title: &str, text: &str, out: &mut Vec<Section>) {
    let mut heading = String::new();
    let mut body = String::new();
    let mut in_code = false;
    let mut push = |heading: &str, body: &str| {
        if body.trim().is_empty() && heading.is_empty() {
            return;
        }
        let mut terms: HashMap<String, f64> = HashMap::new();
        let mut length = 0.0;
        for (source, weight) in [(title, 2.0), (heading, 2.0), (body, 1.0)] {
            for word in words(source) {
                *terms.entry(stem(&word)).or_default() += weight;
                *terms.entry(word).or_default() += weight;
                length += 1.0;
            }
        }
        out.push(Section {
            path: path.into(),
            title: title.into(),
            heading: heading.into(),
            text: body.trim().into(),
            terms,
            length,
        });
    };
    for line in text.lines() {
        if line.trim_start().starts_with("```") {
            in_code = !in_code;
        }
        let level = line.chars().take_while(|c| *c == '#').count();
        if !in_code && (1..=6).contains(&level) && line[level..].starts_with(' ') {
            push(&heading, &body);
            heading = line[level..].trim().to_string();
            body.clear();
        } else {
            body.push_str(line);
            body.push('\n');
        }
    }
    push(&heading, &body);
}

fn snippet(text: &str, wanted: &[String]) -> String {
    let stems: Vec<String> = wanted.iter().map(|w| stem(w)).collect();
    let lines: Vec<&str> = text.lines().filter(|l| !l.trim().is_empty()).collect();
    let best = lines
        .iter()
        .enumerate()
        .max_by_key(|(i, line)| {
            let hits = words(line)
                .iter()
                .filter(|w| stems.contains(&stem(w)))
                .count();
            (hits, usize::MAX - i)
        })
        .map(|(i, _)| i)
        .unwrap_or(0);
    let start = best.saturating_sub(1);
    crate::types::clip(
        &lines
            .iter()
            .skip(start)
            .take(5)
            .copied()
            .collect::<Vec<_>>()
            .join("\n"),
        500,
    )
}

fn note_date(text: &str) -> Option<i64> {
    let head = text.strip_prefix("---")?.split("\n---").next()?;
    let value = head.lines().find_map(|line| {
        ["date:", "created:", "data:"]
            .iter()
            .find_map(|key| line.strip_prefix(key))
    })?;
    let value = value.trim().trim_matches(['"', '\'']);
    let mut parts = value.get(..10)?.split('-').map(str::parse::<i64>);
    let (year, month, day) = (
        parts.next()?.ok()?,
        parts.next()?.ok()?,
        parts.next()?.ok()?,
    );
    if !(1..=12).contains(&month) || !(1..=31).contains(&day) {
        return None;
    }
    let year = if month <= 2 { year - 1 } else { year };
    let era = year.div_euclid(400);
    let of_era = year - era * 400;
    let of_year = (153 * ((month + 9) % 12) + 2) / 5 + day - 1;
    let days = era * 146_097 + of_era * 365 + of_era / 4 - of_era / 100 + of_year - 719_468;
    Some(days * 86_400)
}

fn links(text: &str) -> Vec<String> {
    let mut found = Vec::new();
    let mut rest = text;
    while let Some(start) = rest.find("[[") {
        rest = &rest[start + 2..];
        let Some(end) = rest.find("]]") else { break };
        let name = rest[..end]
            .split(['|', '#'])
            .next()
            .unwrap_or_default()
            .trim();
        let name = name.rsplit('/').next().unwrap_or(name).to_string();
        if !name.is_empty() && !name.contains('\n') && !found.contains(&name) {
            found.push(name);
        }
        rest = &rest[end + 2..];
    }
    found
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn graph_links_notes_and_skips_private_ones() {
        let (root, brain) = vault();
        std::fs::write(root.join("Private/Sekret.md"), "[[Sklep]] [[Stripe]]").unwrap();
        std::fs::write(
            root.join("Inbox/Nowy_pomysł.md"),
            "---\ndate: 2026-01-02\n---\n[[Sekret]] [[Stripe#Klucze|klucze]] [[Nowy pomysł]]",
        )
        .unwrap();
        let graph = brain.graph();
        let at = |title: &str| graph.nodes.iter().position(|n| n.title == title);
        assert!(at("Sekret").is_none());
        let (idea, shop, stripe) = (
            at("Nowy_pomysł").unwrap(),
            at("Sklep").unwrap(),
            at("Stripe").unwrap(),
        );
        assert_eq!(graph.nodes[idea].created, 1_767_312_000);
        let pair = |a: usize, b: usize| (a.min(b), a.max(b));
        assert!(graph.links.contains(&pair(idea, stripe)));
        assert!(graph.links.contains(&pair(shop, stripe)));
        assert!(graph.links.iter().all(|(a, b)| a != b));
        std::fs::remove_dir_all(root).ok();
    }

    fn vault() -> (PathBuf, Brain) {
        let root =
            std::env::temp_dir().join(format!("bax-brain-{}", uuid::Uuid::new_v4().simple()));
        for dir in ["Inbox", "Private", "Projects"] {
            std::fs::create_dir_all(root.join(dir)).unwrap();
        }
        std::fs::write(
            root.join("Projects/Sklep.md"),
            "# Sklep\n\nBaza w Supabase.\n\n## Płatności\nPłatność kartą obsługuje [[Stripe]].\n",
        )
        .unwrap();
        std::fs::write(
            root.join("Projects/Stripe.md"),
            "# Stripe\n\nKlucze i webhooki.\n",
        )
        .unwrap();
        std::fs::write(
            root.join("Private/Tajne.md"),
            "# Tajne\n\npłatności prywatne\n",
        )
        .unwrap();
        let root = root.canonicalize().unwrap();
        let brain = Brain {
            root: root.clone(),
            own: false,
            exclude: suggest_excludes(&root),
        };
        (root, brain)
    }

    #[test]
    fn private_folders_are_found_below_the_first_level() {
        let dir =
            std::env::temp_dir().join(format!("bax-nested-{}", uuid::Uuid::new_v4().simple()));
        let secret = dir.join("Vault/Private/Deep");
        std::fs::create_dir_all(&secret).unwrap();
        std::fs::write(secret.join("diary.md"), "sekretne haslo").unwrap();
        std::fs::write(dir.join("Vault/open.md"), "zwykla notatka").unwrap();
        let mut cfg = Config::default();
        cfg.brain.path = Some(dir.clone());
        let brain = Brain::open(&cfg).unwrap();
        assert_eq!(brain.excluded(), ["Vault/Private"]);
        assert!(brain.is_excluded(&brain.root.join("Vault/Private/Deep/diary.md")));
        assert_eq!(brain.notes().len(), 1);
        assert!(brain.search("sekretne haslo", 5).is_empty());
        assert!(brain.read("diary").is_err());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn search_handles_polish_inflection_and_private_folders() {
        let (root, brain) = vault();
        let hits = brain.search("platnosciami", 5);
        assert_eq!(hits[0].path, "Projects/Sklep.md");
        assert_eq!(hits[0].heading, "Płatności");
        assert!(hits.iter().all(|h| !h.path.contains("Private")));
        assert!(brain.read("Tajne").is_err());
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn read_shows_backlinks() {
        let (root, brain) = vault();
        assert!(
            brain
                .read("[[Stripe]]")
                .unwrap()
                .contains("Linked from: Sklep")
        );
        std::fs::remove_dir_all(root).unwrap();
    }

    #[test]
    fn write_stays_inside_and_never_overwrites() {
        let (root, brain) = vault();
        assert_eq!(
            brain.write("Nowa", "treść", false).unwrap(),
            "Saved Inbox/Nowa.md"
        );
        assert!(brain.write("Nowa", "inna", false).is_err());
        assert!(brain.write("Nowa", "dopisek", true).is_ok());
        let text = std::fs::read_to_string(root.join("Inbox/Nowa.md")).unwrap();
        assert!(text.contains("treść") && text.contains("dopisek"));
        for bad in ["../x", "Private/x", "private/x", ".obsidian/x", "/"] {
            assert!(brain.write(bad, "x", false).is_err(), "{bad}");
        }
        std::fs::remove_dir_all(root).unwrap();
    }
}
