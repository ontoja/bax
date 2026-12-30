use crate::agent::{Env, Out};
use crate::browser;
use crate::config::{home, write_private};
use crate::session::Session;
use crate::tools;
use crate::types::{Msg, ToolCall, ToolSpec, clip};
use anyhow::{Context, Result, anyhow, bail};
use base64::Engine;
use regex::{Captures, Regex};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::hash::{DefaultHasher, Hash, Hasher};
use std::path::{Path, PathBuf};
use std::sync::{Arc, LazyLock, Mutex};
use tokio_util::sync::CancellationToken;

const DESIGN: &str = include_str!("artifact/design.md");
const SLIDES: &str = include_str!("artifact/slides.md");
const SCRIPT: &str = include_str!("artifact/runtime.js");
const STYLE: &str = include_str!("artifact/runtime.css");
const PART: usize = 60_000;
const LARGEST: usize = 4_000_000;
const PICTURE: u64 = 20_000_000;
const TOGETHER: i64 = 600;
const FILES: [&str; 11] = [
    "png", "jpg", "jpeg", "gif", "webp", "svg", "avif", "woff2", "woff", "ttf", "otf",
];

pub const ABOUT: &str = "\
You can make artifacts in the bax app: designs (mockups, prototypes, web pages, small tools) and slide decks. The user sees them next to this conversation, edits them by hand, and exports or publishes them.
- Make an artifact when the user wants something to look at, click through or present and did not ask for files in their project. In a code session, work on the project itself stays in its files.
- Call `artifact_guide` before the first artifact of a kind in a conversation and follow it. If the request leaves the audience or the direction open, ask up to three short questions first.
- After you create or change one, check it with `artifact_look` and fix what is broken, cut off or hard to read.
- Change it with `artifact_edit` and small replacements. The user may have edited it since, so read it again when a replacement does not match.
- After you finish, say in one or two sentences what you made. Do not repeat its content or code in the chat.";

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Kind {
    Design,
    Slides,
}

impl Kind {
    pub fn parse(text: &str) -> Result<Kind> {
        match text {
            "design" => Ok(Kind::Design),
            "slides" => Ok(Kind::Slides),
            _ => bail!("kind is design or slides"),
        }
    }

    fn name(self) -> &'static str {
        match self {
            Kind::Design => "design",
            Kind::Slides => "slides",
        }
    }

    pub fn guide(self) -> &'static str {
        match self {
            Kind::Design => DESIGN,
            Kind::Slides => SLIDES,
        }
    }

    fn part(self) -> &'static str {
        match self {
            Kind::Design => "screen",
            Kind::Slides => "slide",
        }
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Version {
    pub number: u32,
    pub by: String,
    pub note: String,
    pub at: i64,
}

#[derive(Serialize, Deserialize, Clone, Debug)]
pub struct Meta {
    pub id: String,
    pub title: String,
    pub kind: Kind,
    #[serde(default)]
    pub session: Option<String>,
    pub updated: i64,
    pub versions: Vec<Version>,
    #[serde(default)]
    pub touched: bool,
}

impl Meta {
    pub fn version(&self) -> u32 {
        self.versions.last().map_or(0, |v| v.number)
    }

    fn store(&self) -> Result<()> {
        write_private(
            &folder(&self.id)?.join("meta.json"),
            &serde_json::to_string(self)?,
        )
    }

    pub fn json(&self) -> Value {
        json!({"id": self.id, "title": self.title, "kind": self.kind, "session": self.session,
            "updated": self.updated, "version": self.version(), "versions": self.versions})
    }
}

static WRITING: Mutex<()> = Mutex::new(());

macro_rules! pattern {
    ($name:ident, $text:expr) => {
        static $name: LazyLock<Regex> =
            LazyLock::new(|| Regex::new($text).expect("static pattern"));
    };
}

pattern!(
    QUOTED,
    r#"(?i)(\s(?:src|href|poster)\s*=\s*)(["'])((?:/[^/"'>]|~/|file://|attached:)[^"'>]*)["']"#
);
pattern!(
    CALLED,
    r#"(?i)(url\(\s*["']?)((?:/[^/"')]|~/|file://|attached:)[^"')]*)(["']?\s*\))"#
);
pattern!(ASSET, r"assets/([0-9a-f]{16}\.[a-z0-9]+)");
pattern!(OUTSIDE, r#"(?i)<script[^>]+src\s*="#);
pattern!(SCREEN, r"(?i)<[a-z]+[^>]*\sdata-screen\s*=");
pattern!(SLIDE, r"(?i)<[a-z]+[^>]*\sdata-slide\s*=");
pattern!(ID, r"`([a-z0-9-]+)`");

pub fn dir() -> PathBuf {
    home().join("artifacts")
}

fn folder(id: &str) -> Result<PathBuf> {
    if id.is_empty()
        || !id
            .chars()
            .all(|c| c.is_ascii_lowercase() || c.is_ascii_digit() || c == '-')
    {
        bail!("invalid artifact id");
    }
    Ok(dir().join(id))
}

fn now() -> i64 {
    chrono::Utc::now().timestamp()
}

fn new_id(title: &str) -> String {
    let plain: String = title
        .to_lowercase()
        .chars()
        .map(|c| if c.is_ascii_alphanumeric() { c } else { '-' })
        .collect();
    let mut words: Vec<&str> = plain.split('-').filter(|w| !w.is_empty()).take(4).collect();
    let tail = uuid::Uuid::new_v4().simple().to_string();
    words.push(&tail[..6]);
    words.join("-")
}

pub fn load(id: &str) -> Result<Meta> {
    let path = folder(id)?.join("meta.json");
    let text = std::fs::read_to_string(path).with_context(|| format!("no artifact {id}"))?;
    Ok(serde_json::from_str(&text)?)
}

pub fn list() -> Vec<Meta> {
    let mut found: Vec<Meta> = std::fs::read_dir(dir())
        .into_iter()
        .flatten()
        .flatten()
        .filter_map(|e| std::fs::read_to_string(e.path().join("meta.json")).ok())
        .filter_map(|t| serde_json::from_str(&t).ok())
        .collect();
    found.sort_by_key(|m| -m.updated);
    found
}

pub fn html(id: &str, version: Option<u32>) -> Result<String> {
    let version = match version {
        Some(version) => version,
        None => load(id)?.version(),
    };
    let path = folder(id)?.join(format!("v{version}.html"));
    std::fs::read_to_string(path).with_context(|| format!("{id} has no version {version}"))
}

fn check(kind: Kind, html: &str) -> Result<usize> {
    if html.len() > LARGEST {
        bail!("the artifact is too large, keep it under 4 MB");
    }
    if OUTSIDE.is_match(html) {
        bail!("script files do not load. Put the script inline");
    }
    let count = match kind {
        Kind::Design => SCREEN.find_iter(html).count(),
        Kind::Slides => SLIDE.find_iter(html).count(),
    };
    if count == 0 {
        bail!(
            "there is no {0} in it. Wrap each one in <section data-{0}=\"Name\"> directly inside <body>, see artifact_guide",
            kind.part()
        );
    }
    Ok(count)
}

pub fn create(
    title: &str,
    kind: Kind,
    html: &str,
    session: Option<String>,
    by: &str,
) -> Result<Meta> {
    let title = clip(&title.split_whitespace().collect::<Vec<_>>().join(" "), 80);
    if title.is_empty() {
        bail!("give the artifact a title");
    }
    check(kind, html)?;
    let mut meta = Meta {
        id: new_id(&title),
        title,
        kind,
        session,
        updated: now(),
        versions: Vec::new(),
        touched: false,
    };
    std::fs::create_dir_all(folder(&meta.id)?.join("assets"))?;
    add(&mut meta, html, by, "Created")?;
    Ok(meta)
}

fn add(meta: &mut Meta, html: &str, by: &str, note: &str) -> Result<()> {
    let _writing = WRITING.lock().unwrap_or_else(|e| e.into_inner());
    let number = meta.version() + 1;
    write_private(&folder(&meta.id)?.join(format!("v{number}.html")), html)?;
    meta.updated = now();
    meta.versions.push(Version {
        number,
        by: by.into(),
        note: clip(note, 120),
        at: meta.updated,
    });
    meta.store()
}

pub fn save_by_hand(id: &str, html: &str, base: u32) -> Result<Meta> {
    let mut meta = load(id)?;
    check(meta.kind, html)?;
    if base != meta.version() {
        bail!("bax changed this artifact in the meantime, so your last edit was not saved");
    }
    meta.touched = true;
    match meta.versions.last_mut() {
        Some(last) if last.by == "you" && now() - last.at < TOGETHER => {
            let _writing = WRITING.lock().unwrap_or_else(|e| e.into_inner());
            write_private(&folder(id)?.join(format!("v{}.html", last.number)), html)?;
            meta.updated = now();
            meta.store()?;
        }
        _ => add(&mut meta, html, "you", "Edited by hand")?,
    }
    Ok(meta)
}

pub fn restore(id: &str, version: u32) -> Result<Meta> {
    let mut meta = load(id)?;
    let old = html(id, Some(version))?;
    meta.touched = true;
    add(
        &mut meta,
        &old,
        "you",
        &format!("Version {version} restored"),
    )?;
    Ok(meta)
}

pub fn rename(id: &str, title: &str) -> Result<Meta> {
    let mut meta = load(id)?;
    let title = clip(title.trim(), 80);
    if title.is_empty() {
        bail!("the name is empty");
    }
    meta.title = title;
    meta.store()?;
    Ok(meta)
}

pub fn copy(id: &str) -> Result<Meta> {
    let old = load(id)?;
    let mut meta = create(
        &format!("{} copy", old.title),
        old.kind,
        &html(id, None)?,
        None,
        "you",
    )?;
    for entry in std::fs::read_dir(folder(id)?.join("assets"))?.flatten() {
        std::fs::copy(
            entry.path(),
            folder(&meta.id)?.join("assets").join(entry.file_name()),
        )?;
    }
    meta.touched = false;
    Ok(meta)
}

pub fn moved(old: &str, new: &str) {
    for mut meta in list() {
        if meta.session.as_deref() == Some(old) {
            meta.session = Some(new.into());
            meta.store().ok();
        }
    }
}

pub fn place(id: &str) -> Result<PathBuf> {
    let path = folder(id)?;
    if !path.is_dir() {
        bail!("no artifact {id}");
    }
    Ok(path)
}

pub fn keep_file(id: &str, source: &Path) -> Result<String> {
    let kind = source
        .extension()
        .map(|e| e.to_string_lossy().to_lowercase())
        .filter(|e| FILES.contains(&e.as_str()))
        .with_context(|| format!("{} is not a picture or a font", source.display()))?;
    let size = std::fs::metadata(source)
        .with_context(|| format!("cannot open {}", source.display()))?
        .len();
    if size > PICTURE {
        bail!("{} is larger than 20 MB", source.display());
    }
    let bytes = std::fs::read(source)?;
    let mut hasher = DefaultHasher::new();
    bytes.hash(&mut hasher);
    let name = format!("{:016x}.{kind}", hasher.finish());
    let folder = folder(id)?.join("assets");
    std::fs::create_dir_all(&folder)?;
    std::fs::write(folder.join(&name), bytes)?;
    Ok(format!("assets/{name}"))
}

fn take_files(id: &str, html: &str, find: &dyn Fn(&str) -> Result<PathBuf>) -> Result<String> {
    let mut problem = None;
    let mut kept = |source: &str| match find(source).and_then(|path| keep_file(id, &path)) {
        Ok(name) => name,
        Err(error) => {
            problem.get_or_insert(error);
            source.to_string()
        }
    };
    let html = QUOTED.replace_all(html, |found: &Captures| {
        format!("{}{2}{}{2}", &found[1], kept(&found[3]), &found[2])
    });
    let html = CALLED
        .replace_all(&html, |found: &Captures| {
            format!("{}{}{}", &found[1], kept(&found[2]), &found[3])
        })
        .into_owned();
    match problem {
        Some(error) => Err(error),
        None => Ok(html),
    }
}

fn mime(name: &str) -> &'static str {
    match name.rsplit('.').next().unwrap_or_default() {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "gif" => "image/gif",
        "webp" => "image/webp",
        "svg" => "image/svg+xml",
        "avif" => "image/avif",
        "woff2" => "font/woff2",
        "woff" => "font/woff",
        "otf" => "font/otf",
        _ => "font/ttf",
    }
}

pub fn page(id: &str, version: Option<u32>) -> Result<String> {
    let meta = load(id)?;
    let folder = folder(id)?.join("assets");
    let html = html(id, version)?;
    let html = ASSET.replace_all(&html, |found: &Captures| {
        match std::fs::read(folder.join(&found[1])) {
            Ok(bytes) => {
                let data = base64::engine::general_purpose::STANDARD.encode(bytes);
                format!("data:{};base64,{data}", mime(&found[1]))
            }
            Err(_) => found[0].to_string(),
        }
    });
    Ok(standalone(&meta, &html))
}

fn standalone(meta: &Meta, html: &str) -> String {
    let title = meta
        .title
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;");
    let lower = html.to_ascii_lowercase();
    let mut head = String::new();
    if !lower.contains("<title") {
        head.push_str(&format!("<title>{title}</title>"));
    }
    if !lower.contains("charset") {
        head.push_str("<meta charset=\"utf-8\">");
    }
    if !lower.contains("name=\"viewport\"") {
        head.push_str("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1\">");
    }
    head.push_str(&format!("<style>{STYLE}</style>"));
    let script = format!(
        "<script>document.documentElement.dataset.kind = \"{}\"</script><script>{SCRIPT}</script>",
        meta.kind.name()
    );
    let mut out = html.to_string();
    match out.to_ascii_lowercase().rfind("</body>") {
        Some(at) => out.insert_str(at, &script),
        None => out.push_str(&script),
    }
    match lower.find("</head>") {
        Some(at) => out.insert_str(at, &head),
        None => out.insert_str(lower.find("<body").unwrap_or(0), &head),
    }
    out
}

pub fn blank(kind: Kind) -> &'static str {
    match kind {
        Kind::Design => {
            "<!DOCTYPE html>\n<html>\n<head>\n<style>\nbody { font: 16px/1.5 -apple-system, system-ui, sans-serif; color: #1d1d1f; }\n</style>\n</head>\n<body>\n<section data-screen=\"Screen 1\" style=\"width: 1280px; height: 800px; background: #ffffff\"></section>\n</body>\n</html>\n"
        }
        Kind::Slides => {
            "<!DOCTYPE html>\n<html>\n<head>\n<style>\nbody { font: 24px/1.4 \"Helvetica Neue\", Helvetica, sans-serif; color: #1d1d1f; }\n</style>\n</head>\n<body>\n<section data-slide=\"Slide 1\" style=\"background: #ffffff\">\n<h1 data-name=\"Heading\" style=\"position: absolute; left: 80px; top: 250px; width: 1120px; margin: 0; font-size: 72px; line-height: 1.1\">Your title</h1>\n<p data-name=\"Text\" style=\"position: absolute; left: 80px; top: 430px; width: 800px; margin: 0; font-size: 28px\">Double click a text to change it</p>\n</section>\n</body>\n</html>\n"
        }
    }
}

pub fn specs() -> Vec<ToolSpec> {
    let kind = json!({"type": "string", "enum": ["design", "slides"], "description": "design for screens, pages, posters and tools, slides for a presentation"});
    let edit = json!({
        "type": "object",
        "properties": {
            "old": tools::text("Text to replace, must appear exactly once unless all is true"),
            "new": tools::text("New text"),
            "all": tools::flag("Replace every occurrence"),
        },
        "required": ["old", "new"],
        "additionalProperties": false,
    });
    let id = tools::text("Artifact id");
    vec![
        tools::spec(
            "artifact_guide",
            "Get the format and quality rules for a kind of artifact. Read it before the first artifact of that kind.",
            json!({"kind": kind}),
            &["kind"],
        ),
        tools::spec(
            "artifact_create",
            "Create an artifact and show it to the user.",
            json!({"title": tools::text("Short name in the user's language"), "kind": kind,
                   "html": tools::text("The complete HTML document")}),
            &["title", "kind", "html"],
        ),
        tools::spec(
            "artifact_edit",
            "Change an artifact by replacing text in its HTML. All replacements run in order and make one new version, or none if one fails.",
            json!({"id": id, "about": tools::text("What changes, in a few words in the user's language"),
                   "edits": {"type": "array", "items": edit, "description": "Replacements in order"}}),
            &["id", "about", "edits"],
        ),
        tools::spec(
            "artifact_read",
            "Read the HTML of an artifact, with the user's own changes.",
            json!({"id": id, "part": tools::number("Part of a long document, from 1"),
                   "standalone": tools::flag("Get the finished single-file page for publishing, with pictures and navigation built in")}),
            &["id"],
        ),
        tools::spec(
            "artifact_look",
            "Take a picture of a screen or slide of an artifact.",
            json!({"id": id, "name": tools::text("Name of the screen or slide, default: all of them together")}),
            &["id"],
        ),
        tools::spec(
            "artifact_list",
            "List the user's artifacts with their ids, newest first.",
            json!({"query": tools::text("Only titles with this text")}),
            &[],
        ),
    ]
}

pub fn summary(call: &ToolCall) -> String {
    let get = |key: &str| call.args[key].as_str().unwrap_or_default();
    let title = || load(get("id")).map_or_else(|_| get("id").to_string(), |m| m.title);
    match call.name.as_str() {
        "artifact_create" => get("title").into(),
        "artifact_guide" => get("kind").into(),
        "artifact_list" => get("query").into(),
        "artifact_edit" => match get("about") {
            "" => title(),
            about => format!("{}: {about}", title()),
        },
        "artifact_look" if !get("name").is_empty() => format!("{}, {}", title(), get("name")),
        _ => title(),
    }
}

pub fn made(name: &str, output: &str) -> Option<String> {
    matches!(name, "artifact_create" | "artifact_edit")
        .then(|| ID.captures(output).map(|found| found[1].to_string()))?
}

fn replace(mut html: String, edits: &Value) -> Result<(String, usize)> {
    let list = match edits {
        Value::Array(list) => list.clone(),
        Value::String(text) => serde_json::from_str(text).unwrap_or_default(),
        _ => Vec::new(),
    };
    if list.is_empty() {
        bail!("edits is empty");
    }
    for (at, edit) in list.iter().enumerate() {
        let old = edit["old"].as_str().unwrap_or_default();
        let new = edit["new"]
            .as_str()
            .ok_or_else(|| anyhow!("edit {}: new is missing", at + 1))?;
        if old.is_empty() {
            bail!("edit {}: old is empty", at + 1);
        }
        let found = html.matches(old).count();
        if found == 0 {
            bail!(
                "edit {}: the text was not found, nothing was changed. The user may have edited it, read it with artifact_read",
                at + 1
            );
        }
        if found > 1 && edit["all"] != true {
            bail!(
                "edit {}: the text appears {found} times, nothing was changed. Give more context or set all",
                at + 1
            );
        }
        html = html.replace(old, new);
    }
    Ok((html, list.len()))
}

fn part(text: &str, wanted: usize) -> Result<String> {
    let chars: Vec<char> = text.chars().collect();
    let total = chars.len().div_ceil(PART).max(1);
    if wanted == 0 || wanted > total {
        bail!("there are {total} parts");
    }
    let body: String = chars.iter().skip((wanted - 1) * PART).take(PART).collect();
    Ok(match total {
        1 => body,
        _ => format!("(part {wanted} of {total})\n{body}"),
    })
}

pub async fn run(
    env: &Arc<Env>,
    call: &ToolCall,
    session: &Session,
    cancel: &CancellationToken,
) -> Result<Out> {
    let args = &call.args;
    let get = |key: &str| args[key].as_str().unwrap_or_default();
    let attached = session.messages.iter().rev().find_map(|msg| match msg {
        Msg::User { images, .. } if !images.is_empty() => Some(images.clone()),
        _ => None,
    });
    let find = |source: &str| -> Result<PathBuf> {
        if let Some(number) = source.strip_prefix("attached:") {
            let at: usize = number.trim().parse().unwrap_or(0);
            return attached
                .as_ref()
                .and_then(|list| list.get(at.checked_sub(1)?))
                .map(PathBuf::from)
                .with_context(|| format!("there is no attached picture {number}"));
        }
        if session.chat {
            bail!("a chat cannot open files, only pictures the user attached, such as attached:1");
        }
        let path = match source.strip_prefix("file://") {
            Some(_) => reqwest::Url::parse(source)?
                .to_file_path()
                .map_err(|_| anyhow!("{source} is not a file"))?,
            None => PathBuf::from(source),
        };
        tools::resolve(env, &path.to_string_lossy())
    };
    match call.name.as_str() {
        "artifact_guide" => Ok(Out::text(Kind::parse(get("kind"))?.guide().into())),
        "artifact_list" => {
            let query = get("query").to_lowercase();
            let lines: Vec<String> = list()
                .into_iter()
                .filter(|m| m.title.to_lowercase().contains(&query))
                .take(40)
                .map(|m| {
                    let here = if m.session.as_deref() == Some(&session.id) {
                        ", made here"
                    } else {
                        ""
                    };
                    format!(
                        "{} \"{}\" ({}, {}{here})",
                        m.id,
                        m.title,
                        m.kind.name(),
                        crate::session::age(m.updated)
                    )
                })
                .collect();
            Ok(Out::text(match lines.is_empty() {
                true => "There are no artifacts like that.".into(),
                false => lines.join("\n"),
            }))
        }
        "artifact_create" => {
            let kind = Kind::parse(get("kind"))?;
            let html = args["html"].as_str().context("missing html")?;
            let mut meta = create(get("title"), kind, html, Some(session.id.clone()), "bax")?;
            match take_files(&meta.id, html, &find) {
                Ok(done) if done != html => {
                    let path = folder(&meta.id)?.join(format!("v{}.html", meta.version()));
                    write_private(&path, &done)?;
                }
                Ok(_) => {}
                Err(error) => {
                    std::fs::remove_dir_all(folder(&meta.id)?).ok();
                    return Err(error);
                }
            }
            meta.touched = false;
            let count = check(kind, html)?;
            Ok(Out {
                note: parts(kind, count),
                ..Out::text(format!(
                    "Created `{}` with {}. The user sees it now.",
                    meta.id,
                    parts(kind, count)
                ))
            })
        }
        "artifact_edit" => {
            let mut meta = load(get("id"))?;
            let (html, count) = replace(html(&meta.id, None)?, &args["edits"])?;
            let html = take_files(&meta.id, &html, &find)?;
            check(meta.kind, &html)?;
            meta.touched = false;
            if meta.session.is_none() {
                meta.session = Some(session.id.clone());
            }
            let about = match get("about") {
                "" => "Changed",
                about => about,
            };
            add(&mut meta, &html, "bax", about)?;
            let version = meta.version();
            Ok(Out {
                note: format!("version {version}"),
                ..Out::text(format!(
                    "Made {count} replacements in `{}`, it is version {version} now.",
                    meta.id
                ))
            })
        }
        "artifact_read" => {
            let mut meta = load(get("id"))?;
            let text = match args["standalone"] == true {
                true => page(&meta.id, None)?,
                false => html(&meta.id, None)?,
            };
            if meta.touched {
                meta.touched = false;
                meta.store()?;
            }
            let wanted = args["part"].as_u64().unwrap_or(1) as usize;
            Ok(Out::text(part(&text, wanted)?))
        }
        "artifact_look" => {
            let meta = load(get("id"))?;
            let action = json!({"kind": "artifact", "id": meta.id, "name": args["name"]});
            let answer = browser::ask(env, action, cancel).await?;
            browser::look(&answer)
        }
        name => bail!("there is no tool called {name}"),
    }
}

fn parts(kind: Kind, count: usize) -> String {
    match count {
        1 => format!("1 {}", kind.part()),
        _ => format!("{count} {}s", kind.part()),
    }
}

pub fn news(session: &str, open: Option<&str>, told: &mut Option<String>) -> Option<String> {
    let mut lines = Vec::new();
    if let Some(open) = open
        && told.as_deref() != Some(open)
        && let Ok(meta) = load(open)
    {
        lines.push(format!(
            "[bax: the user has the artifact \"{}\" ({}, id {}) open next to this conversation]",
            meta.title,
            meta.kind.name(),
            meta.id
        ));
        *told = Some(open.into());
    }
    for mut meta in list() {
        let here = meta.session.as_deref() == Some(session) || Some(meta.id.as_str()) == open;
        if meta.touched && here {
            lines.push(format!(
                "[bax: the user changed the artifact {} by hand. Read it before you edit it, and keep the user's changes]",
                meta.id
            ));
            meta.touched = false;
            meta.store().ok();
        }
    }
    (!lines.is_empty()).then(|| lines.join("\n"))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn needs_screens_and_no_outside_scripts() {
        assert!(check(Kind::Design, "<body><div></div></body>").is_err());
        let two =
            "<section data-screen=\"A\"></section><section class=x data-screen='B'></section>";
        assert_eq!(check(Kind::Design, two).unwrap(), 2);
        assert!(check(Kind::Slides, two).is_err());
        assert!(
            check(
                Kind::Design,
                &format!("{two}<script defer src=\"https://x/y.js\">")
            )
            .is_err()
        );
    }

    #[test]
    fn edits_run_in_order_or_not_at_all() {
        let (html, count) = replace(
            "a b b".into(),
            &json!([{"old": "a", "new": "c"}, {"old": "b", "new": "d", "all": true}]),
        )
        .unwrap();
        assert_eq!((html.as_str(), count), ("c d d", 2));
        assert!(replace("a b b".into(), &json!([{"old": "b", "new": "d"}])).is_err());
        assert!(replace("a".into(), &json!([{"old": "x", "new": "d"}])).is_err());
    }

    #[test]
    fn finds_only_files_of_the_computer() {
        let html = "<img src=\"/a b.png\"><img src='//cdn/x.png'><img src=\"https://x/y.png\"><a href=\"#x\"></a><div style=\"background:url(attached:1)\">";
        let found: Vec<&str> = QUOTED
            .captures_iter(html)
            .map(|c| c.get(3).unwrap().as_str())
            .chain(
                CALLED
                    .captures_iter(html)
                    .map(|c| c.get(2).unwrap().as_str()),
            )
            .collect();
        assert_eq!(found, ["/a b.png", "attached:1"]);
    }

    #[test]
    fn finished_page_has_title_style_and_script() {
        let meta = Meta {
            id: "x".into(),
            title: "A & B".into(),
            kind: Kind::Slides,
            session: None,
            updated: 0,
            versions: Vec::new(),
            touched: false,
        };
        let page = standalone(&meta, "<html><head></head><body><p></p></body></html>");
        assert!(page.contains("<title>A &amp; B</title>"));
        assert!(page.find("dataset.kind = \"slides\"").unwrap() < page.find("</body>").unwrap());
        assert!(page.find("#bax-stage").unwrap() < page.find("</head>").unwrap());
    }

    #[test]
    fn long_text_is_split() {
        let text = "x".repeat(PART + 5);
        assert!(part(&text, 2).unwrap().ends_with("xxxxx"));
        assert!(part(&text, 3).is_err());
        assert_eq!(part("ab", 1).unwrap(), "ab");
    }
}
