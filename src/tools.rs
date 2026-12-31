use crate::agent::{Change, Decision, Env, Line, LineKind, Out};
use crate::config::{Mode, expand_home};
use crate::types::{INVALID_JSON, ToolCall, ToolSpec, clip};
use crate::{artifact, browser, computer, crew, peers, project, secret, skills, web};
use anyhow::{Context, Result, anyhow, bail};
use serde_json::{Value, json};
use std::path::{Component, Path, PathBuf};
use std::process::Stdio;
use std::sync::{Arc, Mutex};
use std::time::Duration;
use tokio::io::AsyncReadExt;
use tokio_util::sync::CancellationToken;

const READ_LINES: usize = 2000;
const OUTPUT_LIMIT: usize = 30_000;
const MATCH_LIMIT: usize = 200;
const PREFIX_PROGRAMS: [&str; 16] = [
    "git",
    "cargo",
    "npm",
    "pnpm",
    "yarn",
    "bun",
    "go",
    "swift",
    "make",
    "uv",
    "pytest",
    "flutter",
    "xcodebuild",
    "gh",
    "docker",
    "node",
];

pub fn specs(delegates: bool, browser: bool, sessions: bool) -> Vec<ToolSpec> {
    let mut out = vec![
        spec(
            "read",
            "Read a text file with line numbers. Returns up to 2000 lines, use offset and limit for more.",
            json!({"path": text("File path"), "offset": number("First line, from 1"), "limit": number("Line count")}),
            &["path"],
        ),
        spec(
            "glob",
            "Find files by pattern, such as **/*.rs. Skips files ignored by git. Newest first.",
            json!({"pattern": text("Glob pattern"), "path": text("Folder to search, default: working directory")}),
            &["pattern"],
        ),
        spec(
            "grep",
            "Search file contents with a regular expression. Skips files ignored by git.",
            json!({"pattern": text("Regular expression"), "path": text("File or folder, default: working directory"),
                   "glob": text("Only files that match this pattern"), "ignore_case": flag("Ignore letter case")}),
            &["pattern"],
        ),
        spec(
            "edit",
            "Replace exact text in a file. `old` must match exactly, including whitespace, and appear once unless all is true. Read the file first.",
            json!({"path": text("File path"), "old": text("Text to replace"), "new": text("New text"),
                   "all": flag("Replace every occurrence")}),
            &["path", "old", "new"],
        ),
        spec(
            "write",
            "Create a file or replace its whole content.",
            json!({"path": text("File path"), "content": text("Full file content")}),
            &["path", "content"],
        ),
        spec(
            "bash",
            "Run a shell command in the working directory. Each call starts a new shell without a keyboard, so avoid interactive commands.",
            json!({"command": text("Command"), "timeout": number("Seconds, default 120, at most 600")}),
            &["command"],
        ),
        spec(
            "brain_search",
            "Search the user's second brain, their long-term Markdown notes. Works best with a few keywords.",
            json!({"query": text("Keywords")}),
            &["query"],
        ),
        spec(
            "brain_read",
            "Read one note from the second brain, with the notes it links to and the notes that link to it.",
            json!({"note": text("Note title or path inside the brain")}),
            &["note"],
        ),
        spec(
            "brain_write",
            "Save a note in the second brain. Creates a new note, or adds to the end of an existing one with append.",
            json!({"note": text("Path inside the brain, such as notes/Topic. A bare title goes to the inbox"),
                   "content": text("Markdown content"), "append": flag("Add to the existing note")}),
            &["note", "content"],
        ),
        secret::tool(),
        skills::tool(),
    ];
    if browser {
        out.extend(browser::specs());
    }
    if sessions {
        out.extend(peers::specs());
        out.extend(artifact::specs());
    }
    if delegates {
        out.push(spec(
            "delegate",
            "Give a self-contained task to another model and get its final answer. It has the same tools and permissions but does not see this conversation.",
            json!({"model": text("provider/model, or just the provider for its default model"),
                   "task": text("The complete task, with all needed context and file paths")}),
            &["model", "task"],
        ));
    }
    out
}

pub fn text(about: &str) -> Value {
    json!({"type": "string", "description": about})
}

pub fn number(about: &str) -> Value {
    json!({"type": "integer", "description": about})
}

pub fn flag(about: &str) -> Value {
    json!({"type": "boolean", "description": about})
}

pub fn spec(name: &str, description: &str, properties: Value, required: &[&str]) -> ToolSpec {
    ToolSpec {
        name: name.into(),
        description: description.into(),
        schema: json!({"type": "object", "properties": properties, "required": required, "additionalProperties": false}),
    }
}

pub fn summary(call: &ToolCall) -> String {
    let get = |key: &str| call.args[key].as_str().unwrap_or_default().to_string();
    let text = match call.name.as_str() {
        "read" | "edit" | "write" => get("path"),
        "glob" => get("pattern"),
        "grep" => match get("path") {
            path if path.is_empty() => get("pattern"),
            path => format!("{} in {path}", get("pattern")),
        },
        "bash" => get("command"),
        "brain_search" => get("query"),
        "brain_read" | "brain_write" => get("note"),
        skills::TOOL => format!("{} {}", get("name"), get("file")),
        project::TOOL => get("file"),
        "delegate" => format!("{}: {}", get("model"), get("task")),
        name if name.starts_with("browser_") => browser::summary(call),
        name if name.starts_with("artifact_") => artifact::summary(call),
        name if name.starts_with("computer_") => computer::summary(call),
        "mcp__find" | peers::LIST => get("query"),
        peers::READ => String::new(),
        peers::ASK => get("message"),
        web::SEARCH => get("query"),
        web::READ => get("url"),
        crew::NAME => crew::phase(&call.args),
        secret::TOOL => secret::summary(&call.args),
        _ if call.args.as_object().is_some_and(|args| args.is_empty()) => String::new(),
        _ => call.args.to_string(),
    };
    clip(&text.split_whitespace().collect::<Vec<_>>().join(" "), 160)
}

fn arg<'a>(args: &'a Value, key: &str) -> Result<&'a str> {
    args[key]
        .as_str()
        .ok_or_else(|| anyhow!("missing text argument \"{key}\""))
}

fn normalize(path: &Path) -> PathBuf {
    let mut out = PathBuf::new();
    for part in path.components() {
        match part {
            Component::ParentDir => {
                out.pop();
            }
            Component::CurDir => {}
            other => out.push(other),
        }
    }
    out
}

pub fn real_path(path: &Path) -> PathBuf {
    let mut tail = Vec::new();
    let mut current = path;
    loop {
        if let Ok(real) = current.canonicalize() {
            return tail
                .iter()
                .rev()
                .fold(real, |acc: PathBuf, part| acc.join(part));
        }
        match (current.parent(), current.file_name()) {
            (Some(parent), Some(name)) => {
                tail.push(name.to_os_string());
                current = parent;
            }
            _ => return path.to_path_buf(),
        }
    }
}

pub fn resolve(env: &Env, path: &str) -> Result<PathBuf> {
    if path.trim().is_empty() {
        bail!("the path is empty");
    }
    let path = expand_home(path);
    let path = normalize(&if path.is_absolute() {
        path
    } else {
        env.cwd.join(path)
    });
    if let Some(brain) = &env.brain
        && (brain.is_excluded(&path) || brain.is_excluded(&real_path(&path)))
    {
        bail!(
            "{} is in a private part of the brain and is off limits",
            path.display()
        );
    }
    Ok(path)
}

pub async fn run(
    env: &Arc<Env>,
    call: &ToolCall,
    chat: bool,
    depth: usize,
    cancel: &CancellationToken,
) -> Result<Out> {
    let args = &call.args;
    if let Some(raw) = args.get(INVALID_JSON) {
        bail!(
            "the arguments were not a valid JSON object, nothing was run. Received: {}",
            clip(&raw.to_string(), 400)
        );
    }
    let mode = env.mode();
    let changes = !matches!(
        call.name.as_str(),
        "read"
            | "glob"
            | "grep"
            | "brain_search"
            | "brain_read"
            | "delegate"
            | "mcp__find"
            | "computer_look"
            | skills::TOOL
            | web::SEARCH
            | web::READ
    ) && (!call.name.starts_with("browser_") || browser::changes_things(&call.name));
    if mode == Mode::Plan && changes {
        bail!(
            "the just looking mode is on, so nothing can be changed. Describe the change instead and let the user switch modes"
        );
    }
    match call.name.as_str() {
        "read" => read(env, args).map(Out::text),
        "glob" => blocking(env, args, glob).await,
        "grep" => blocking(env, args, grep).await,
        "edit" => edit(env, args, depth, cancel).await,
        "write" => write(env, args, depth, cancel).await,
        "bash" => bash(env, args, depth, cancel).await,
        "brain_search" | "brain_read" | "brain_write" => brain(env, call),
        name if name.starts_with("browser_") => browser::run(env, call, chat, depth, cancel).await,
        name if name.starts_with("computer_") => computer::run(env, call, depth, cancel).await,
        secret::TOOL => secret::run(env, args, cancel).await,
        skills::TOOL => skills::read((!chat).then_some(env.cwd.as_path()), &env.cfg, args),
        web::SEARCH | web::READ => web::run(env, call, cancel).await,
        crate::mcp::USE => bail!("give the full tool name found with mcp__find"),
        "mcp__find" => {
            let query = args["query"].as_str().unwrap_or_default();
            Ok(Out::text(truncate(&env.mcp().await.find(query))))
        }
        name if name.starts_with("mcp__") => {
            let body = plain(&serde_json::to_string_pretty(args)?);
            env.approve(
                &format!("Use {name}"),
                body,
                Some((name.into(), name.into())),
                depth,
                cancel,
            )
            .await?;
            let mcp = env.mcp().await;
            tokio::select! {
                _ = cancel.cancelled() => bail!("interrupted by the user"),
                result = mcp.call(name, args) => pictured(result?).await,
            }
        }
        name => bail!("there is no tool called {name}"),
    }
}

async fn pictured(answer: crate::mcp::Answer) -> Result<Out> {
    let mut out = Out::text(truncate(&answer.text));
    if answer.pictures.is_empty() {
        return Ok(out);
    }
    let kept = tokio::task::spawn_blocking(move || {
        crate::types::keep_shot(&crate::picture::jpeg(&answer.pictures)?)
    })
    .await?;
    match kept {
        Ok(path) => out.image = Some(path),
        Err(error) => out.output += &format!("\n(The picture cannot be shown: {error:#})"),
    }
    Ok(out)
}

async fn blocking(
    env: &Arc<Env>,
    args: &Value,
    work: fn(&Env, &Value) -> Result<String>,
) -> Result<Out> {
    let (env, args) = (env.clone(), args.clone());
    tokio::task::spawn_blocking(move || work(&env, &args))
        .await?
        .map(Out::text)
}

fn read(env: &Env, args: &Value) -> Result<String> {
    let path = resolve(env, arg(args, "path")?)?;
    if path.is_dir() {
        bail!("{} is a folder, use glob", path.display());
    }
    let size = std::fs::metadata(&path)
        .with_context(|| format!("cannot open {}", path.display()))?
        .len();
    if size > 20_000_000 {
        bail!("the file is too large ({size} bytes), search it with grep");
    }
    let bytes = std::fs::read(&path)?;
    if bytes.iter().take(8000).any(|b| *b == 0) {
        bail!("{} is a binary file", path.display());
    }
    let content = String::from_utf8_lossy(&bytes);
    let content = secret::hide(&content);
    let total = content.lines().count();
    let offset = args["offset"].as_u64().unwrap_or(1).max(1) as usize;
    let limit = args["limit"]
        .as_u64()
        .unwrap_or(READ_LINES as u64)
        .clamp(1, READ_LINES as u64) as usize;
    if total == 0 {
        return Ok("(empty file)".into());
    }
    if offset > total {
        bail!("the file has only {total} lines");
    }
    let mut out = String::new();
    let mut last = offset - 1;
    for (index, line) in content.lines().enumerate().skip(offset - 1).take(limit) {
        if out.len() > 100_000 {
            break;
        }
        out.push_str(&format!("{}\t{}\n", index + 1, clip(line, 2000)));
        last = index + 1;
    }
    if last < total {
        out.push_str(&format!(
            "(lines {offset}-{last} of {total}, continue with offset {})\n",
            last + 1
        ));
    }
    Ok(out)
}

fn walk(env: &Env, root: &Path) -> impl Iterator<Item = PathBuf> + use<> {
    let brain = env.brain.clone();
    ignore::WalkBuilder::new(root)
        .hidden(false)
        .require_git(false)
        .filter_entry(move |entry| {
            entry.file_name() != ".git"
                && !brain.as_ref().is_some_and(|b| b.is_excluded(entry.path()))
        })
        .build()
        .flatten()
        .filter(|e| e.file_type().is_some_and(|t| t.is_file()))
        .map(|e| e.into_path())
}

fn shown(env: &Env, path: &Path) -> String {
    path.strip_prefix(&env.cwd)
        .unwrap_or(path)
        .display()
        .to_string()
}

fn root(env: &Env, args: &Value) -> Result<PathBuf> {
    let path = resolve(
        env,
        args["path"]
            .as_str()
            .filter(|p| !p.is_empty())
            .unwrap_or("."),
    )?;
    if !path.exists() {
        bail!("{} does not exist", path.display());
    }
    Ok(real_path(&path))
}

fn matcher(pattern: &str) -> Result<globset::GlobMatcher> {
    let pattern = if pattern.contains('/') {
        pattern.to_string()
    } else {
        format!("**/{pattern}")
    };
    Ok(globset::GlobBuilder::new(pattern.trim_start_matches("./"))
        .literal_separator(true)
        .build()?
        .compile_matcher())
}

fn glob(env: &Env, args: &Value) -> Result<String> {
    let root = root(env, args)?;
    let matcher = matcher(arg(args, "pattern")?)?;
    let mut found: Vec<(std::time::SystemTime, PathBuf)> = walk(env, &root)
        .filter(|p| matcher.is_match(p.strip_prefix(&root).unwrap_or(p)))
        .map(|p| {
            (
                p.metadata()
                    .and_then(|m| m.modified())
                    .unwrap_or(std::time::UNIX_EPOCH),
                p,
            )
        })
        .collect();
    found.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.cmp(&b.1)));
    if found.is_empty() {
        return Ok("No files match.".into());
    }
    let total = found.len();
    let mut out: Vec<String> = found
        .into_iter()
        .take(MATCH_LIMIT)
        .map(|(_, p)| shown(env, &p))
        .collect();
    if total > MATCH_LIMIT {
        out.push(format!(
            "({} more, narrow the pattern)",
            total - MATCH_LIMIT
        ));
    }
    Ok(out.join("\n"))
}

fn grep(env: &Env, args: &Value) -> Result<String> {
    let root = root(env, args)?;
    let pattern = regex::RegexBuilder::new(arg(args, "pattern")?)
        .case_insensitive(args["ignore_case"].as_bool().unwrap_or(false))
        .build()?;
    let filter = args["glob"]
        .as_str()
        .filter(|g| !g.is_empty())
        .map(matcher)
        .transpose()?;
    let files: Box<dyn Iterator<Item = PathBuf>> = if root.is_file() {
        Box::new(std::iter::once(root.clone()))
    } else {
        Box::new(walk(env, &root))
    };
    let cover = secret::curtain();
    let mut out = Vec::new();
    for path in files {
        if filter
            .as_ref()
            .is_some_and(|f| !f.is_match(path.strip_prefix(&root).unwrap_or(&path)))
        {
            continue;
        }
        if path.metadata().is_ok_and(|m| m.len() > 5_000_000) {
            continue;
        }
        let Ok(bytes) = std::fs::read(&path) else {
            continue;
        };
        if bytes.iter().take(8000).any(|b| *b == 0) {
            continue;
        }
        for (index, line) in String::from_utf8_lossy(&bytes).lines().enumerate() {
            if pattern.is_match(line) {
                out.push(format!(
                    "{}:{}: {}",
                    shown(env, &path),
                    index + 1,
                    clip(&cover(line.trim_end()), 300)
                ));
                if out.len() >= MATCH_LIMIT {
                    out.push(format!(
                        "(stopped at {MATCH_LIMIT} matches, narrow the search)"
                    ));
                    return Ok(out.join("\n"));
                }
            }
        }
    }
    Ok(if out.is_empty() {
        "No matches.".into()
    } else {
        out.join("\n")
    })
}

fn plain(text: &str) -> Vec<Line> {
    text.lines()
        .map(|l| Line {
            kind: LineKind::Plain,
            text: l.to_string(),
        })
        .collect()
}

pub fn diff(old: &str, new: &str) -> (Vec<Line>, usize, usize) {
    let diff = similar::TextDiff::from_lines(old, new);
    let mut lines = Vec::new();
    let (mut added, mut removed) = (0, 0);
    for (index, group) in diff.grouped_ops(3).iter().enumerate() {
        if index > 0 {
            lines.push(Line {
                kind: LineKind::Dim,
                text: "      ⋯".into(),
            });
        }
        for op in group {
            for change in diff.iter_changes(op) {
                let number = change.new_index().or(change.old_index()).unwrap_or(0) + 1;
                let (kind, sign) = match change.tag() {
                    similar::ChangeTag::Insert => {
                        added += 1;
                        (LineKind::Add, '+')
                    }
                    similar::ChangeTag::Delete => {
                        removed += 1;
                        (LineKind::Del, '-')
                    }
                    similar::ChangeTag::Equal => (LineKind::Dim, ' '),
                };
                let body = change
                    .value()
                    .trim_end_matches(['\n', '\r'])
                    .replace('\t', "    ");
                lines.push(Line {
                    kind,
                    text: format!("{number:>5} {sign} {body}"),
                });
            }
        }
    }
    (lines, added, removed)
}

async fn save(
    env: &Arc<Env>,
    path: &Path,
    old: Option<&str>,
    new: &str,
    depth: usize,
    cancel: &CancellationToken,
) -> Result<Out> {
    let name = shown(env, path);
    let (lines, added, removed) = diff(old.unwrap_or_default(), new);
    let real = real_path(path);
    let inside = real.starts_with(&env.cwd)
        && !real
            .strip_prefix(&env.cwd)
            .unwrap_or(&real)
            .components()
            .any(|c| {
                let part = c.as_os_str();
                part == ".git" || part == ".bax"
            });
    if !(inside && env.mode() == Mode::Edits) {
        let verb = if old.is_some() { "Change" } else { "Create" };
        let always = inside.then(|| ("edits".to_string(), "edits in this folder".to_string()));
        env.approve(
            &format!("{verb} {name}"),
            lines.clone(),
            always,
            depth,
            cancel,
        )
        .await?;
    }
    if std::fs::read_to_string(path).ok().as_deref() != old {
        bail!("{name} changed on disk in the meantime. Read it again");
    }
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::write(path, new).with_context(|| format!("cannot write {name}"))?;
    Ok(Out {
        image: None,
        change: Some(Change {
            path: path.to_path_buf(),
            old: old.map(str::to_string),
        }),
        output: format!("Saved {name} (+{added} -{removed})"),
        detail: lines,
        note: format!("+{added} -{removed}"),
    })
}

async fn edit(
    env: &Arc<Env>,
    args: &Value,
    depth: usize,
    cancel: &CancellationToken,
) -> Result<Out> {
    let path = resolve(env, arg(args, "path")?)?;
    let current = std::fs::read_to_string(&path)
        .with_context(|| format!("cannot read {}", path.display()))?;
    let updated = replace(
        &current,
        &secret::restore(arg(args, "old")?, &current)?,
        &secret::restore(arg(args, "new")?, &current)?,
        args["all"].as_bool().unwrap_or(false),
    )?;
    save(env, &path, Some(&current), &updated, depth, cancel).await
}

pub fn replace(current: &str, old: &str, new: &str, all: bool) -> Result<String> {
    if old.is_empty() {
        bail!("`old` is empty, use write to create a file");
    }
    if old == new {
        bail!("`old` and `new` are the same");
    }
    let windows = current.contains("\r\n") && !old.contains('\r');
    let (old, new) = if windows {
        (
            old.replace('\n', "\r\n"),
            new.replace("\r\n", "\n").replace('\n', "\r\n"),
        )
    } else {
        (old.to_string(), new.to_string())
    };
    match current.matches(&old).count() {
        0 => bail!("`old` was not found. Read the file again and copy the text exactly"),
        1 => Ok(current.replacen(&old, &new, 1)),
        _ if all => Ok(current.replace(&old, &new)),
        count => {
            bail!("`old` appears {count} times. Add more surrounding lines, or set all to true")
        }
    }
}

async fn write(
    env: &Arc<Env>,
    args: &Value,
    depth: usize,
    cancel: &CancellationToken,
) -> Result<Out> {
    let path = resolve(env, arg(args, "path")?)?;
    if path.is_dir() {
        bail!("{} is a folder", path.display());
    }
    let old = match std::fs::read(&path) {
        Ok(bytes) => Some(
            String::from_utf8(bytes).map_err(|_| anyhow!("refusing to replace a binary file"))?,
        ),
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => None,
        Err(error) => return Err(error).with_context(|| format!("cannot read {}", path.display())),
    };
    save(
        env,
        &path,
        old.as_deref(),
        &secret::restore(arg(args, "content")?, old.as_deref().unwrap_or_default())?,
        depth,
        cancel,
    )
    .await
}

pub fn allow_rule(command: &str) -> (String, String) {
    let words: Vec<&str> = command.split_whitespace().collect();
    let simple = !command.contains([';', '|', '&', '$', '`', '<', '>', '\n', '(', ')']);
    if simple
        && words.len() >= 2
        && PREFIX_PROGRAMS.contains(&words[0])
        && words[1]
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == ':')
        && !words[1].starts_with('-')
    {
        let prefix = format!("{} {}", words[0], words[1]);
        return (
            format!("bash-prefix:{prefix}"),
            format!("commands starting with \"{prefix}\""),
        );
    }
    (format!("bash:{command}"), "this exact command".into())
}

#[derive(Default)]
struct Capture {
    head: Vec<u8>,
    tail: std::collections::VecDeque<u8>,
    dropped: usize,
}

impl Capture {
    fn push(&mut self, bytes: &[u8]) {
        let room = (OUTPUT_LIMIT / 2)
            .saturating_sub(self.head.len())
            .min(bytes.len());
        self.head.extend_from_slice(&bytes[..room]);
        self.tail.extend(&bytes[room..]);
        let extra = self.tail.len().saturating_sub(OUTPUT_LIMIT / 2);
        self.tail.drain(..extra);
        self.dropped += extra;
    }

    fn text(&self) -> String {
        let tail: Vec<u8> = self.tail.iter().copied().collect();
        if self.dropped == 0 {
            return String::from_utf8_lossy(&[self.head.clone(), tail].concat()).into_owned();
        }
        format!(
            "{}\n… {} bytes left out …\n{}",
            String::from_utf8_lossy(&self.head),
            self.dropped,
            String::from_utf8_lossy(&tail)
        )
    }
}

fn truncate(text: &str) -> String {
    let mut capture = Capture::default();
    capture.push(text.as_bytes());
    capture.text()
}

fn capture(
    mut stream: impl AsyncReadExt + Unpin + Send + 'static,
    into: Arc<Mutex<Capture>>,
) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut chunk = vec![0u8; 8192];
        while let Ok(n) = stream.read(&mut chunk).await {
            if n == 0 {
                break;
            }
            if let Ok(mut out) = into.lock() {
                out.push(&chunk[..n]);
            }
        }
    })
}

struct Group(i32);

impl Group {
    fn kill(&self) {
        unsafe {
            libc::killpg(self.0, libc::SIGKILL);
        }
    }
}

fn shell(env: &Env, command: &str) -> tokio::process::Command {
    let private = env
        .brain
        .as_ref()
        .map(|b| (b.root.clone(), b.excluded().to_vec()))
        .filter(|(_, e)| !e.is_empty());
    let mut process = match private {
        Some((root, excluded)) if cfg!(target_os = "macos") => {
            let rules: String = excluded
                .iter()
                .map(|entry| {
                    format!(
                        "(subpath {})",
                        json!(root.join(entry).display().to_string())
                    )
                })
                .collect();
            let parents: String = excluded
                .iter()
                .flat_map(|entry| {
                    root.join(entry)
                        .ancestors()
                        .skip(1)
                        .map(PathBuf::from)
                        .collect::<Vec<_>>()
                })
                .map(|path| format!("(literal {})", json!(path.display().to_string())))
                .collect();
            let mut process = tokio::process::Command::new("/usr/bin/sandbox-exec");
            process.arg("-p").arg(format!(
                "(version 1)(allow default)(deny file-read* file-write* {rules})(deny file-write-unlink {parents})"
            ));
            process.arg("/bin/bash");
            process
        }
        _ => tokio::process::Command::new("/bin/bash"),
    };
    process.arg("-c").arg(command);
    process
}

async fn bash(
    env: &Arc<Env>,
    args: &Value,
    depth: usize,
    cancel: &CancellationToken,
) -> Result<Out> {
    let command = arg(args, "command")?.trim();
    if command.is_empty() {
        bail!("the command is empty");
    }
    if secret::is_marked(command) {
        bail!(
            "the command contains the placeholder of a hidden key, not the key. Let the program read it from its env file"
        );
    }
    let seconds = args["timeout"].as_u64().unwrap_or(120).clamp(1, 600);
    env.approve(
        "Run a command",
        plain(command),
        Some(allow_rule(command)),
        depth,
        cancel,
    )
    .await?;
    let mut child = shell(env, command)
        .current_dir(&env.cwd)
        .env("TERM", "dumb")
        .env("NO_COLOR", "1")
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .process_group(0)
        .kill_on_drop(true)
        .spawn()?;
    let group = Group(
        child
            .id()
            .ok_or_else(|| anyhow!("the command did not start"))? as i32,
    );
    let out = Arc::new(Mutex::new(Capture::default()));
    let readers = [
        capture(child.stdout.take().context("no stdout")?, out.clone()),
        capture(child.stderr.take().context("no stderr")?, out.clone()),
    ];
    let outcome = tokio::select! {
        status = child.wait() => Ok(status?),
        _ = tokio::time::sleep(Duration::from_secs(seconds)) => Err(format!("stopped after {seconds} s")),
        _ = cancel.cancelled() => Err("interrupted by the user".to_string()),
    };
    if outcome.is_err() {
        group.kill();
    }
    tokio::time::timeout(
        Duration::from_millis(500),
        futures::future::join_all(readers),
    )
    .await
    .ok();
    let mut text = out
        .lock()
        .map(|o| o.text())
        .unwrap_or_default()
        .trim_end()
        .to_string();
    if text.contains("sandbox_apply: Operation not permitted") {
        text.push_str(
            "\n(bax runs commands in a sandbox that hides the private brain folders, so tools cannot start their own sandbox. For Swift packages add --disable-sandbox.)",
        );
    }
    let empty = text.is_empty();
    match outcome {
        Ok(status) if status.success() => {
            let detail = plain(&text);
            Ok(Out {
                change: None,
                image: None,
                output: if empty { "(no output)".into() } else { text },
                detail,
                note: String::new(),
            })
        }
        Ok(status) => {
            let code = status
                .code()
                .map(|c| format!("exit code {c}"))
                .unwrap_or_else(|| "killed by a signal".into());
            bail!("{code}\n{text}")
        }
        Err(reason) => bail!("{reason}\n{text}"),
    }
}

fn brain(env: &Env, call: &ToolCall) -> Result<Out> {
    let brain = env
        .brain
        .as_ref()
        .ok_or_else(|| anyhow!("the second brain is not available, see /brain"))?;
    let args = &call.args;
    match call.name.as_str() {
        "brain_search" => {
            let hits = brain.search(arg(args, "query")?, 8);
            if hits.is_empty() {
                return Ok(Out::text("No notes match.".into()));
            }
            let text: Vec<String> = hits
                .iter()
                .map(|h| format!("## {} › {}\n{}", h.path, h.heading, h.snippet))
                .collect();
            let note = format!("{} found", hits.len());
            Ok(Out {
                change: None,
                image: None,
                output: text.join("\n\n"),
                detail: Vec::new(),
                note,
            })
        }
        "brain_read" => brain
            .read(arg(args, "note")?)
            .map(|t| Out::text(truncate(&t))),
        _ => {
            let saved = brain.write(
                arg(args, "note")?,
                arg(args, "content")?,
                args["append"].as_bool().unwrap_or(false),
            )?;
            Ok(Out {
                change: None,
                image: None,
                output: saved.clone(),
                detail: Vec::new(),
                note: saved,
            })
        }
    }
}

pub fn declined(decision: Decision) -> anyhow::Error {
    match decision {
        Decision::Deny(Some(reason)) => anyhow!("the user declined this and said: {reason}"),
        _ => anyhow!(
            "the user declined this. Do not try it again in another way, ask what they want instead"
        ),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn replace_needs_one_match() {
        assert_eq!(replace("a b", "a", "x", false).unwrap(), "x b");
        assert!(replace("a a", "a", "x", false).is_err());
        assert_eq!(replace("a a", "a", "x", true).unwrap(), "x x");
        assert!(replace("a", "z", "x", false).is_err());
        assert_eq!(
            replace("a\r\nb\r\n", "a\nb", "c\nd", false).unwrap(),
            "c\r\nd\r\n"
        );
    }

    #[test]
    fn allow_rules_do_not_cover_chained_commands() {
        assert_eq!(allow_rule("cargo test --all").0, "bash-prefix:cargo test");
        assert_eq!(
            allow_rule("cargo test && rm -rf x").0,
            "bash:cargo test && rm -rf x"
        );
        assert_eq!(
            allow_rule("git -c alias.x=!sh x").0,
            "bash:git -c alias.x=!sh x"
        );
        assert_eq!(allow_rule("find . -delete").0, "bash:find . -delete");
    }

    #[test]
    fn capture_keeps_both_ends() {
        let mut capture = Capture::default();
        capture.push(&vec![b'a'; OUTPUT_LIMIT]);
        capture.push(b"end");
        let text = capture.text();
        assert!(
            text.starts_with("aaa") && text.ends_with("end") && text.contains("3 bytes left out")
        );
    }
}
