use crate::agent::{Env, Out, UiEvent};
use crate::config::{home, write_private};
use crate::tools::{self, flag, spec, text};
use crate::types::{ToolSpec, clip};
use anyhow::{Context, Result, anyhow, bail};
use serde_json::{Value, json};
use std::borrow::Cow;
use std::collections::{BTreeMap, BTreeSet};
use std::ops::Range;
use std::path::{Path, PathBuf};
use std::process::Command;
use std::sync::{Arc, LazyLock, Mutex, MutexGuard};
use tokio::sync::oneshot;
use tokio_util::sync::CancellationToken;

pub const TOOL: &str = "secret_ask";
const MOST: usize = 8;
const LONGEST: usize = 64 * 1024;
const SHORTEST: usize = 8;
const START: usize = 16;
const PART: usize = 24;

type Known = BTreeSet<(String, String)>;

static SEEN: LazyLock<Mutex<Known>> = LazyLock::new(Mutex::default);
static SAVING: Mutex<()> = Mutex::new(());
static MARK: LazyLock<regex::Regex> = LazyLock::new(|| {
    regex::Regex::new("«([A-Za-z_][A-Za-z0-9_]*) hidden by bax»").expect("a valid pattern")
});

fn lock<T>(cell: &Mutex<T>) -> MutexGuard<'_, T> {
    cell.lock().unwrap_or_else(|e| e.into_inner())
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Git {
    None,
    Ignored,
    Open,
    Tracked,
}

impl Git {
    pub fn name(self) -> &'static str {
        match self {
            Git::None => "none",
            Git::Ignored => "ignored",
            Git::Open => "open",
            Git::Tracked => "tracked",
        }
    }
}

#[derive(Clone, Debug)]
pub struct Key {
    pub name: String,
    pub about: String,
    pub link: Option<String>,
    pub exists: bool,
}

pub enum Answer {
    Saved { names: Vec<String>, ignored: bool },
    Skipped(Option<String>),
}

pub struct Ask {
    pub file: String,
    pub path: PathBuf,
    pub git: Git,
    pub keys: Vec<Key>,
    reply: oneshot::Sender<Answer>,
}

pub fn tool() -> ToolSpec {
    let mut key =
        json!({"type": "object", "additionalProperties": false, "required": ["name", "about"]});
    key["properties"] = json!({
        "name": text("Variable name, such as OPENAI_API_KEY"),
        "about": text("What it is and where to find it, in one short sentence, in the user's language"),
        "link": text("https address of the page where the user gets it, only if you are sure of it"),
    });
    spec(
        TOOL,
        "Ask the user for API keys, tokens or passwords the project needs. A window opens where they paste the values, and bax writes them to an env file as NAME=value. You never see the values. Always use this instead of asking for a key in the conversation or telling the user to edit the file. Ask for all the keys you need at once.",
        json!({
            "keys": {"type": "array", "items": key, "description": "The keys to ask for, at most 8"},
            "file": text("Env file the project reads them from, such as .env, .env.local or .dev.vars. Default: .env"),
            "replace": flag("Ask again for keys the file already has, for example because one does not work"),
        }),
        &["keys"],
    )
}

pub fn summary(args: &Value) -> String {
    let names: Vec<&str> = args["keys"]
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(|k| k["name"].as_str())
        .collect();
    names.join(", ")
}

fn is_name(name: &str) -> bool {
    name.len() <= 100
        && name.starts_with(|c: char| c.is_ascii_alphabetic() || c == '_')
        && name.chars().all(|c| c.is_ascii_alphanumeric() || c == '_')
}

fn check_file(path: &Path) -> Result<()> {
    let name = path
        .file_name()
        .and_then(|n| n.to_str())
        .unwrap_or_default()
        .to_lowercase();
    let env = name == ".env"
        || name.starts_with(".env.")
        || name.ends_with(".env")
        || name.starts_with(".dev.vars");
    if !env {
        bail!(
            "keys can only go to an env file, such as .env, .env.local or .dev.vars. Let the code read them from there"
        );
    }
    if ["example", "sample", "template", "dist"]
        .iter()
        .any(|word| name.split('.').any(|part| part == *word))
    {
        bail!("{name} is a template that others can see. Use the real env file");
    }
    if path.is_dir() {
        bail!("{} is a folder", path.display());
    }
    Ok(())
}

fn wanted(args: &Value) -> Result<Vec<Key>> {
    let list = args["keys"]
        .as_array()
        .filter(|l| !l.is_empty())
        .context("`keys` has to name at least one key")?;
    if list.len() > MOST {
        bail!("ask for at most {MOST} keys at once");
    }
    let mut keys: Vec<Key> = Vec::new();
    for item in list {
        let name = item["name"].as_str().unwrap_or_default().trim();
        if !is_name(name) {
            bail!("\"{}\" is not a variable name", clip(name, 60));
        }
        if keys.iter().any(|k| k.name == name) {
            continue;
        }
        let words = |key: &str| {
            let text = item[key].as_str().unwrap_or_default();
            text.split_whitespace().collect::<Vec<_>>().join(" ")
        };
        let link = reqwest::Url::parse(&words("link"))
            .ok()
            .filter(|url| url.scheme() == "https" && url.username().is_empty())
            .map(String::from);
        keys.push(Key {
            name: name.into(),
            about: clip(&words("about"), 240),
            link,
            exists: false,
        });
    }
    Ok(keys)
}

pub async fn run(env: &Arc<Env>, args: &Value, cancel: &CancellationToken) -> Result<Out> {
    let file = args["file"].as_str().filter(|f| !f.trim().is_empty());
    let path = tools::resolve(env, file.unwrap_or(".env"))?;
    check_file(&path)?;
    let path = tools::real_path(&path);
    check_file(&path)?;
    let mut keys = wanted(args)?;
    let current = read(&path)?;
    let old = entries(&current);
    for key in &mut keys {
        key.exists = old
            .iter()
            .any(|e| e.name == key.name && !e.value.is_empty());
    }
    let mut kept = Vec::new();
    if !args["replace"].as_bool().unwrap_or(false) {
        kept = keys
            .extract_if(.., |k| k.exists)
            .map(|k| k.name)
            .collect::<Vec<_>>();
        remember(&path, &kept)?;
    }
    let cwd = tools::real_path(&env.cwd);
    let file = path
        .strip_prefix(&cwd)
        .unwrap_or(&path)
        .display()
        .to_string();
    let there = (!kept.is_empty()).then(|| {
        format!(
            "{file} already has {}. Set replace to true only if a key does not work.",
            kept.join(", ")
        )
    });
    if keys.is_empty() {
        return Ok(Out::text(there.unwrap_or_default()));
    }
    let names: Vec<String> = keys.iter().map(|k| k.name.clone()).collect();
    let state = {
        let path = path.clone();
        tokio::task::spawn_blocking(move || git_state(&path)).await?
    };
    let (reply, answer) = oneshot::channel();
    let ask = Ask {
        file: file.clone(),
        path,
        git: state,
        keys,
        reply,
    };
    env.ui.send(UiEvent::Secret(ask)).ok();
    let answer = tokio::select! {
        _ = cancel.cancelled() => bail!("interrupted by the user"),
        answer = answer => answer.unwrap_or(Answer::Skipped(None)),
    };
    let (saved, ignored) = match answer {
        Answer::Saved { names, ignored } => (names, ignored),
        Answer::Skipped(note) => {
            let said = note.map(|n| format!(" and said: {n}")).unwrap_or_default();
            bail!(
                "the user declined to give {}{said}. Do not ask for it again on your own. Finish what works without it and say what is missing",
                names.join(", ")
            );
        }
    };
    let mut lines = vec![format!(
        "The user pasted {} and bax saved it in {file}. You cannot see the value: wherever it appears you get «{} hidden by bax» instead. Read it in code from the environment, and never try to print, copy or decode it.",
        saved.join(", "),
        saved[0]
    )];
    let skipped: Vec<&str> = names
        .iter()
        .filter(|n| !saved.contains(n))
        .map(String::as_str)
        .collect();
    if !skipped.is_empty() {
        lines.push(format!("Left empty by the user: {}.", skipped.join(", ")));
    }
    lines.extend(there);
    match state {
        Git::Open if ignored => lines.push(format!("bax also added {file} to .gitignore.")),
        Git::Open => lines.push(format!("{file} is not in .gitignore. Do not commit it.")),
        Git::Tracked => lines.push(format!(
            "Git already tracks {file}, so the key would go into the next commit. Tell the user."
        )),
        _ => {}
    }
    Ok(Out {
        note: format!("saved in {file}"),
        ..Out::text(lines.join("\n"))
    })
}

impl Ask {
    pub fn is_open(&self) -> bool {
        !self.reply.is_closed()
    }

    pub fn skip(self, note: Option<String>) {
        self.reply.send(Answer::Skipped(note)).ok();
    }

    pub fn save(&self, values: &BTreeMap<String, String>, ignore: bool) -> Result<Answer> {
        let mut pasted = Vec::new();
        for key in &self.keys {
            let value = clean(
                &key.name,
                values.get(&key.name).map(String::as_str).unwrap_or(""),
            )?;
            if !value.is_empty() {
                pasted.push((key.name.clone(), value));
            }
        }
        if pasted.is_empty() {
            bail!("Paste a key first");
        }
        let _one = lock(&SAVING);
        let ignored = ignore && self.git == Git::Open;
        if ignored {
            keep_out_of_git(&self.path)?;
        }
        let names: Vec<String> = pasted.iter().map(|(name, _)| name.clone()).collect();
        lock(&SEEN).extend(pasted.iter().cloned());
        remember(&self.path, &names)?;
        let mut content = read(&self.path)?;
        for (name, value) in &pasted {
            content = put(&content, name, value);
        }
        store(&self.path, &content)?;
        Ok(Answer::Saved { names, ignored })
    }

    pub fn finish(self, answer: Answer) {
        self.reply.send(answer).ok();
    }
}

fn clean(name: &str, pasted: &str) -> Result<String> {
    let text = pasted.replace("\r\n", "\n");
    let mut text = text.trim();
    let own = entries(text);
    if let [only] = own.as_slice()
        && only.name == name
        && only.range == (0..text.len())
    {
        return Ok(only.value.clone());
    }
    for quote in ['"', '\''] {
        if let Some(inner) = text
            .strip_prefix(quote)
            .and_then(|t| t.strip_suffix(quote))
            .filter(|t| !t.contains(quote))
        {
            text = inner;
        }
    }
    if text.len() > LONGEST {
        bail!("{name} is too long to be a key");
    }
    if text.chars().any(|c| c.is_control() && c != '\n') {
        bail!("{name} has characters that cannot be in a key. Copy it again");
    }
    if MARK.is_match(text) {
        bail!("{name} is only the placeholder bax shows instead of the key");
    }
    Ok(text.to_string())
}

fn read(path: &Path) -> Result<String> {
    match std::fs::read(path) {
        Ok(bytes) => {
            String::from_utf8(bytes).map_err(|_| anyhow!("{} is not a text file", path.display()))
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(String::new()),
        Err(error) => Err(error).with_context(|| format!("cannot read {}", path.display())),
    }
}

fn store(path: &Path, content: &str) -> Result<()> {
    let rights = std::fs::metadata(path).map(|m| m.permissions()).ok();
    write_private(path, content).with_context(|| format!("cannot write {}", path.display()))?;
    if let Some(rights) = rights {
        std::fs::set_permissions(path, rights)?;
    }
    Ok(())
}

#[derive(Debug, PartialEq)]
struct Entry {
    name: String,
    value: String,
    raw: String,
    range: Range<usize>,
}

fn entries(text: &str) -> Vec<Entry> {
    let mut found = Vec::new();
    let mut at = 0;
    while at < text.len() {
        let end = text[at..].find('\n').map_or(text.len(), |n| at + n);
        let line = text[at..end].trim_end_matches('\r');
        let mut next = end + 1;
        if let Some((left, right)) = line.split_once('=') {
            let name = left.trim();
            let name = name.strip_prefix("export ").unwrap_or(name).trim();
            if is_name(name) {
                let from = at + left.len() + 1 + (right.len() - right.trim_start().len());
                let mut stop = at + line.len();
                let quote = text[from..stop].chars().next();
                let quoted = quote
                    .filter(|q| matches!(q, '"' | '\'' | '`'))
                    .and_then(|q| Some((q, closing(&text[from + 1..], q)?)));
                let (raw, value) = match quoted {
                    Some((quote, length)) => {
                        let close = from + 1 + length;
                        if close >= stop {
                            let tail = text[close..].find('\n').map_or(text.len(), |n| close + n);
                            stop = close + text[close..tail].trim_end_matches('\r').len();
                            next = tail + 1;
                        }
                        let raw = &text[from + 1..close];
                        let value = match quote {
                            '"' => raw.replace("\\n", "\n").replace("\\\"", "\""),
                            _ => raw.to_string(),
                        };
                        (raw, value)
                    }
                    None => {
                        let raw = text[from..stop].split(" #").next().unwrap_or_default();
                        (raw.trim(), raw.trim().to_string())
                    }
                };
                found.push(Entry {
                    name: name.into(),
                    value,
                    raw: raw.into(),
                    range: at..stop,
                });
            }
        }
        at = next;
    }
    found
}

fn closing(text: &str, quote: char) -> Option<usize> {
    let mut escaped = false;
    text.char_indices().find_map(|(at, c)| {
        let ends = c == quote && !escaped;
        escaped = c == '\\' && !escaped && quote == '"';
        ends.then_some(at)
    })
}

fn quoted(value: &str) -> String {
    let plain = |c: char| c.is_ascii_alphanumeric() || "_-./:+=@%,~".contains(c);
    if value.chars().all(plain) {
        value.to_string()
    } else if !value.contains(['\'', '\n']) {
        format!("'{value}'")
    } else {
        format!("\"{}\"", value.replace('"', "\\\"").replace('\n', "\\n"))
    }
}

fn put(content: &str, name: &str, value: &str) -> String {
    let line = format!("{name}={}", quoted(value));
    if let Some(old) = entries(content).into_iter().rfind(|e| e.name == name) {
        let export = content[old.range.clone()]
            .trim_start()
            .starts_with("export ");
        let line = if export {
            format!("export {line}")
        } else {
            line
        };
        return format!(
            "{}{line}{}",
            &content[..old.range.start],
            &content[old.range.end..]
        );
    }
    let end = if content.contains("\r\n") {
        "\r\n"
    } else {
        "\n"
    };
    let gap = if content.is_empty() || content.ends_with('\n') {
        ""
    } else {
        end
    };
    format!("{content}{gap}{line}{end}")
}

fn git(folder: &Path, args: &[&str]) -> Option<(bool, String)> {
    let output = Command::new("git")
        .arg("-C")
        .arg(folder)
        .args(args)
        .output()
        .ok()?;
    let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
    Some((output.status.success(), text))
}

fn top(path: &Path) -> Option<PathBuf> {
    let folder = path.ancestors().skip(1).find(|dir| dir.is_dir())?;
    let (ok, top) = git(folder, &["rev-parse", "--show-toplevel"])?;
    ok.then(|| PathBuf::from(top))
}

fn git_state(path: &Path) -> Git {
    let Some(top) = top(path) else {
        return Git::None;
    };
    let own = path.display().to_string();
    let says = |args: &[&str]| git(&top, args).is_some_and(|(ok, _)| ok);
    if says(&["ls-files", "--error-unmatch", "--", &own]) {
        Git::Tracked
    } else if says(&["check-ignore", "-q", "--", &own]) {
        Git::Ignored
    } else {
        Git::Open
    }
}

fn keep_out_of_git(path: &Path) -> Result<()> {
    let top = top(path).context("the git repository is gone")?;
    let own = path.strip_prefix(&top).unwrap_or(path);
    let list = top.join(".gitignore");
    let content = read(&list)?;
    let gap = if content.is_empty() || content.ends_with('\n') {
        ""
    } else {
        "\n"
    };
    let line = format!("{content}{gap}/{}\n", own.display());
    std::fs::write(&list, line).with_context(|| format!("cannot write {}", list.display()))
}

fn list() -> PathBuf {
    if cfg!(test) {
        return std::env::temp_dir().join(format!("bax-secrets-{}.json", std::process::id()));
    }
    home().join("secrets.json")
}

fn listed() -> BTreeMap<PathBuf, BTreeSet<String>> {
    std::fs::read_to_string(list())
        .ok()
        .and_then(|text| serde_json::from_str(&text).ok())
        .unwrap_or_default()
}

fn remember(path: &Path, names: &[String]) -> Result<()> {
    let mut all = listed();
    let own = all.entry(path.to_path_buf()).or_default();
    let before = own.len();
    own.extend(names.iter().cloned());
    if own.len() > before {
        write_private(&list(), &serde_json::to_string_pretty(&all)?)?;
    }
    Ok(())
}

fn known() -> Known {
    let mut seen = lock(&SEEN);
    for (path, names) in listed() {
        let Ok(content) = std::fs::read_to_string(&path) else {
            continue;
        };
        for entry in entries(&content) {
            if names.contains(&entry.name) && !entry.value.is_empty() {
                seen.insert((entry.name.clone(), entry.raw));
                seen.insert((entry.name, entry.value));
            }
        }
    }
    seen.clone()
}

pub fn hide(text: &str) -> Cow<'_, str> {
    let known = known();
    if known.is_empty() {
        return Cow::Borrowed(text);
    }
    cover(text, &known)
}

pub fn curtain() -> impl Fn(&str) -> String {
    let known = known();
    move |text| cover(text, &known).into_owned()
}

fn cover<'a>(text: &'a str, known: &Known) -> Cow<'a, str> {
    let mut forms: BTreeSet<(std::cmp::Reverse<usize>, String, String)> = BTreeSet::new();
    let mut add = |before: &str, form: &str, name: &str| {
        let form = format!("{before}{form}");
        if !is_marked(&form) {
            let mark = format!("{before}«{name} hidden by bax»");
            forms.insert((std::cmp::Reverse(form.len()), form, mark));
        }
    };
    for (name, value) in known {
        if value.len() < SHORTEST {
            for quote in ["", "\"", "'"] {
                add(&format!("{name}={quote}"), value, name);
            }
            continue;
        }
        add("", value, name);
        let json = json!(value).to_string();
        add("", &json[1..json.len() - 1], name);
        for line in value.lines() {
            if line.len() >= PART && !line.starts_with("-----") {
                add("", line, name);
            }
        }
    }
    let mut out = Cow::Borrowed(text);
    for (_, form, mark) in &forms {
        if out.contains(form.as_str()) {
            out = Cow::Owned(out.replace(form.as_str(), mark));
        }
        if let Some(cut) = parts(&out, form, mark) {
            out = Cow::Owned(cut);
        }
    }
    out
}

fn parts(text: &str, form: &str, mark: &str) -> Option<String> {
    if form.len() <= PART {
        return None;
    }
    let start = form
        .char_indices()
        .map(|(at, _)| at)
        .find(|at| *at >= START)?;
    let mut out = String::new();
    let mut from = 0;
    let mut at = 0;
    while let Some(found) = text[at..].find(&form[..start]) {
        let begin = at + found;
        let same: usize = text[begin..]
            .chars()
            .zip(form.chars())
            .take_while(|(a, b)| a == b)
            .map(|(a, _)| a.len_utf8())
            .sum();
        if same >= PART {
            out.push_str(&text[from..begin]);
            out.push_str(mark);
            from = begin + same;
        }
        at = begin + same;
    }
    (from > 0).then(|| out + &text[from..])
}

pub fn is_marked(text: &str) -> bool {
    MARK.is_match(text)
}

pub fn restore(text: &str, current: &str) -> Result<String> {
    if !is_marked(text) {
        return Ok(text.to_string());
    }
    let known = known();
    let mut out = String::new();
    let mut at = 0;
    for found in MARK.captures_iter(text) {
        let (whole, name) = (found.get(0).context("no match")?, &found[1]);
        let value = known
            .iter()
            .filter(|(own, value)| own == name && current.contains(value.as_str()))
            .map(|(_, value)| value)
            .max_by_key(|value| value.len())
            .with_context(|| {
                format!("{name} is hidden from you, so it cannot be copied into another place. Use {TOOL} with the file that needs it")
            })?;
        out.push_str(&text[at..whole.start()]);
        out.push_str(value);
        at = whole.end();
    }
    out.push_str(&text[at..]);
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn known_as(pairs: &[(&str, &str)]) -> Known {
        pairs
            .iter()
            .map(|(name, value)| (name.to_string(), value.to_string()))
            .collect()
    }

    fn folder() -> PathBuf {
        let path = std::env::temp_dir().join(format!("bax-secret-{}", uuid::Uuid::new_v4()));
        std::fs::create_dir_all(&path).unwrap();
        path.canonicalize().unwrap()
    }

    fn ask(path: &Path, names: &[&str], git: Git) -> (Ask, oneshot::Receiver<Answer>) {
        let (reply, answer) = oneshot::channel();
        let keys = names
            .iter()
            .map(|name| Key {
                name: name.to_string(),
                about: String::new(),
                link: None,
                exists: false,
            })
            .collect();
        let ask = Ask {
            file: ".env".into(),
            path: path.to_path_buf(),
            git,
            keys,
            reply,
        };
        (ask, answer)
    }

    fn given(pairs: &[(&str, &str)]) -> BTreeMap<String, String> {
        known_as(pairs).into_iter().collect()
    }

    #[test]
    fn puts_a_key_in_its_place_and_leaves_the_rest() {
        assert_eq!(put("", "A", "1"), "A=1\n");
        assert_eq!(put("B=2", "A", "1"), "B=2\nA=1\n");
        assert_eq!(
            put("# A=0\nA=old # note\nB=2\n", "A", "new"),
            "# A=0\nA=new\nB=2\n"
        );
        assert_eq!(
            put("export A='x y'\r\nB=2\r\n", "A", "z"),
            "export A=z\r\nB=2\r\n"
        );
        assert_eq!(put("A=\"one\ntwo\"\nB=2\n", "A", "z"), "A=z\nB=2\n");
        assert_eq!(put("A=1\nA=2\n", "A", "3"), "A=1\nA=3\n");
    }

    #[test]
    fn what_is_written_reads_back_the_same() {
        for value in [
            "sk-ant-api03_x.y/z+=",
            "with space # and hash",
            "p$ss\"word",
            "it's",
            "-----BEGIN KEY-----\nabc\ndef\n-----END KEY-----",
            "{\"type\": \"service_account\", \"key\": \"a\\nb\"}",
            "zażółć",
        ] {
            let text = put("X=1\n", "KEY", value);
            let all = entries(&text);
            assert_eq!(all.len(), 2, "{text}");
            assert_eq!(all[1].value, value, "{text}");
        }
    }

    #[test]
    fn cleans_what_people_paste() {
        assert_eq!(clean("KEY", "  abc\n").unwrap(), "abc");
        assert_eq!(clean("KEY", "KEY=abc").unwrap(), "abc");
        assert_eq!(clean("KEY", "export KEY=\"abc\"\n").unwrap(), "abc");
        assert_eq!(clean("KEY", "\"abc\"").unwrap(), "abc");
        assert_eq!(clean("KEY", "abc==").unwrap(), "abc==");
        assert!(clean("KEY", "a\u{1b}[31m").is_err());
        assert!(clean("KEY", "«KEY hidden by bax»").is_err());
    }

    #[test]
    fn covers_every_form_of_a_key() {
        let key = "sk-proj-0123456789abcdefghijklmnop";
        let known = known_as(&[
            ("KEY", key),
            ("PIN", "1234"),
            ("LONG", "one\"two\nthree-three-three-three-three"),
        ]);
        let sees = |text: &str| cover(text, &known).into_owned();
        assert_eq!(sees(&format!("KEY={key}\n")), "KEY=«KEY hidden by bax»\n");
        assert_eq!(
            sees(&format!("Bearer {key}, {key}")),
            "Bearer «KEY hidden by bax», «KEY hidden by bax»"
        );
        assert_eq!(
            sees(&format!("cut {}…", &key[..28])),
            "cut «KEY hidden by bax»…"
        );
        assert_eq!(
            sees("PIN=1234 and 1234"),
            "PIN=«PIN hidden by bax» and 1234"
        );
        assert!(
            !sees(&json!("one\"two\nthree-three-three-three-three").to_string()).contains("two")
        );
        assert!(!sees("x three-three-three-three-three").contains("three"));
        assert_eq!(sees("sk-proj-0123 is not it"), "sk-proj-0123 is not it");
        assert_eq!(
            sees(&sees(&format!("KEY={key}"))),
            "KEY=«KEY hidden by bax»"
        );
    }

    #[test]
    fn saves_hides_and_survives_an_edit() {
        let root = folder();
        let path = root.join(".env");
        std::fs::write(&path, "PORT=3000\n").unwrap();
        let (ask, mut answer) = ask(&path, &["SAVE_KEY", "OTHER_KEY"], Git::None);
        assert!(ask.save(&given(&[("SAVE_KEY", " ")]), true).is_err());
        let saved = ask
            .save(
                &given(&[("SAVE_KEY", "tok_live_998877665544"), ("WRONG", "x")]),
                true,
            )
            .unwrap();
        ask.finish(saved);
        assert!(
            matches!(answer.try_recv(), Ok(Answer::Saved { names, .. }) if names == ["SAVE_KEY"])
        );
        let real = std::fs::read_to_string(&path).unwrap();
        assert_eq!(real, "PORT=3000\nSAVE_KEY=tok_live_998877665544\n");
        let seen = hide(&real).into_owned();
        assert_eq!(seen, "PORT=3000\nSAVE_KEY=«SAVE_KEY hidden by bax»\n");
        let edited = restore(&seen.replace("3000", "4000"), &real).unwrap();
        assert_eq!(edited, real.replace("3000", "4000"));
        assert!(restore(&seen, "const key = 1;").is_err());

        std::fs::write(&path, "SAVE_KEY=changed_by_hand_1234\n").unwrap();
        assert_eq!(hide("changed_by_hand_1234"), "«SAVE_KEY hidden by bax»");
        let registry = std::fs::read_to_string(list()).unwrap();
        assert!(!registry.contains("tok_live") && !registry.contains("changed_by"));
        std::fs::remove_dir_all(root).ok();
    }

    #[test]
    fn a_new_file_is_private_and_stays_out_of_git() {
        use std::os::unix::fs::PermissionsExt;
        let root = folder();
        assert_eq!(git_state(&root.join(".env")), Git::None);
        git(&root, &["init", "-q"]).unwrap();
        std::fs::create_dir(root.join("web")).unwrap();
        std::fs::write(root.join(".gitignore"), "node_modules").unwrap();
        let path = root.join("web/.env.local");
        assert_eq!(git_state(&path), Git::Open);
        let (ask, _answer) = ask(&path, &["GIT_KEY"], Git::Open);
        ask.save(&given(&[("GIT_KEY", "abcdefgh12345678")]), true)
            .unwrap();
        assert_eq!(git_state(&path), Git::Ignored);
        assert_eq!(
            std::fs::read_to_string(root.join(".gitignore")).unwrap(),
            "node_modules\n/web/.env.local\n"
        );
        let rights = std::fs::metadata(&path).unwrap().permissions().mode();
        assert_eq!(rights & 0o777, 0o600);
        git(&root, &["add", "-f", "web/.env.local"]).unwrap();
        assert_eq!(git_state(&path), Git::Tracked);
        std::fs::remove_dir_all(root).ok();
    }

    #[test]
    fn only_env_files_and_real_names() {
        for good in [
            ".env",
            ".env.local",
            "prod.env",
            ".dev.vars",
            ".dev.vars.staging",
        ] {
            assert!(check_file(&Path::new("/x").join(good)).is_ok(), "{good}");
        }
        for bad in [
            ".env.example",
            "config.json",
            ".zshrc",
            "env",
            "main.rs",
            ".env.sample",
        ] {
            assert!(check_file(&Path::new("/x").join(bad)).is_err(), "{bad}");
        }
        let keys = wanted(&json!({"keys": [
            {"name": "A_KEY", "about": "one\n two", "link": "https://example.com/keys"},
            {"name": "A_KEY", "about": ""},
            {"name": "B_KEY", "about": "", "link": "javascript:alert(1)"}
        ]}))
        .unwrap();
        assert_eq!(keys.len(), 2);
        assert_eq!(keys[0].about, "one two");
        assert!(keys[0].link.is_some() && keys[1].link.is_none());
        assert!(wanted(&json!({"keys": [{"name": "A=B\nC"}]})).is_err());
        assert!(wanted(&json!({"keys": []})).is_err());
    }
}
