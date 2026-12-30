use anyhow::{Context, Result, anyhow, bail};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;
use std::path::{Path, PathBuf};

pub const EFFORTS: [&str; 6] = ["auto", "low", "medium", "high", "xhigh", "max"];

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq, Default)]
#[serde(rename_all = "lowercase")]
pub enum Layout {
    #[default]
    Inline,
    Full,
}

#[derive(Serialize, Deserialize, Clone, Copy, Debug, PartialEq, Eq, Default)]
#[serde(rename_all = "lowercase")]
pub enum Mode {
    #[default]
    Ask,
    Edits,
    Plan,
    Auto,
}

impl Mode {
    pub const ALL: [Mode; 4] = [Mode::Ask, Mode::Edits, Mode::Plan, Mode::Auto];

    pub fn name(self) -> &'static str {
        match self {
            Mode::Ask => "ask",
            Mode::Edits => "edits",
            Mode::Plan => "plan",
            Mode::Auto => "auto",
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Mode::Ask => "knock first",
            Mode::Edits => "take the pen",
            Mode::Plan => "just looking",
            Mode::Auto => "no brakes",
        }
    }

    pub fn about(self) -> &'static str {
        match self {
            Mode::Ask => "asks before every change and command",
            Mode::Edits => "edits files freely, asks before commands",
            Mode::Plan => "reads and plans, changes nothing",
            Mode::Auto => "never asks, does everything on its own",
        }
    }

    pub fn next(self) -> Mode {
        let index = Mode::ALL.iter().position(|m| *m == self).unwrap_or(0);
        Mode::ALL[(index + 1) % Mode::ALL.len()]
    }

    pub fn freedom(self) -> u8 {
        match self {
            Mode::Plan => 0,
            Mode::Ask => 1,
            Mode::Edits => 2,
            Mode::Auto => 3,
        }
    }

    pub fn at_most(self, other: Mode) -> Mode {
        if self.freedom() <= other.freedom() {
            self
        } else {
            other
        }
    }

    pub fn parse(text: &str) -> Option<Mode> {
        Mode::ALL
            .into_iter()
            .find(|m| m.name() == text || m.label() == text)
    }
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(default)]
pub struct BrainConfig {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub path: Option<PathBuf>,
    pub exclude: Vec<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(default)]
pub struct McpConfig {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub command: Option<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub args: Vec<String>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub env: BTreeMap<String, String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub url: Option<String>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub headers: BTreeMap<String, String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub auth: Option<String>,
    #[serde(skip_serializing_if = "std::ops::Not::not")]
    pub disabled: bool,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default, PartialEq)]
#[serde(default)]
pub struct CustomProvider {
    pub url: String,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub key_env: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
#[serde(default)]
pub struct Config {
    #[serde(skip_serializing_if = "Option::is_none")]
    pub model: Option<String>,
    pub layout: Layout,
    pub mode: Mode,
    pub effort: String,
    pub helper: String,
    pub mascot: bool,
    pub onboarded: bool,
    pub compact_at: u64,
    pub suggest: bool,
    pub budget: f64,
    pub budget_stop: bool,
    pub computer: String,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub computer_apps: BTreeMap<String, String>,
    pub keys: Vec<String>,
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub skills_off: Vec<String>,
    pub brain: BrainConfig,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub providers: BTreeMap<String, CustomProvider>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub free: BTreeMap<String, String>,
    #[serde(skip_serializing_if = "BTreeMap::is_empty")]
    pub mcp: BTreeMap<String, McpConfig>,
}

impl Default for Config {
    fn default() -> Self {
        Config {
            model: None,
            layout: Layout::Inline,
            mode: Mode::Ask,
            effort: "auto".into(),
            helper: "auto".into(),
            mascot: true,
            onboarded: false,
            compact_at: 150_000,
            suggest: true,
            budget: 0.0,
            budget_stop: false,
            computer: "app".into(),
            computer_apps: BTreeMap::new(),
            keys: Vec::new(),
            skills_off: Vec::new(),
            brain: BrainConfig::default(),
            providers: BTreeMap::new(),
            free: BTreeMap::new(),
            mcp: BTreeMap::new(),
        }
    }
}

pub fn home() -> PathBuf {
    std::env::var_os("BAX_HOME")
        .map(PathBuf::from)
        .or_else(|| dirs::home_dir().map(|h| h.join(".bax")))
        .unwrap_or_else(|| PathBuf::from(".bax"))
}

pub fn ensure_home() -> Result<()> {
    let root = home();
    for dir in ["sessions", "commands", "run"] {
        std::fs::create_dir_all(root.join(dir))
            .with_context(|| format!("cannot create {}", root.join(dir).display()))?;
    }
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&root, std::fs::Permissions::from_mode(0o700))?;
    }
    Ok(())
}

pub fn write_private(path: &Path, content: &str) -> Result<()> {
    use std::io::Write;
    let parent = path.parent().ok_or_else(|| anyhow!("no parent folder"))?;
    std::fs::create_dir_all(parent)?;
    let temp = parent.join(format!(".{}.tmp", uuid::Uuid::new_v4().simple()));
    let mut options = std::fs::OpenOptions::new();
    options.write(true).create_new(true);
    #[cfg(unix)]
    {
        use std::os::unix::fs::OpenOptionsExt;
        options.mode(0o600);
    }
    let mut file = options.open(&temp)?;
    file.write_all(content.as_bytes())?;
    drop(file);
    std::fs::rename(&temp, path)?;
    Ok(())
}

pub fn expand_home(path: &str) -> PathBuf {
    if path == "~" {
        return dirs::home_dir().unwrap_or_else(|| PathBuf::from(path));
    }
    match path.strip_prefix("~/") {
        Some(rest) => dirs::home_dir()
            .map(|h| h.join(rest))
            .unwrap_or_else(|| PathBuf::from(path)),
        None => PathBuf::from(path),
    }
}

pub fn show_path(path: &Path) -> String {
    if let Some(home) = dirs::home_dir()
        && let Ok(rest) = path.strip_prefix(&home)
    {
        return if rest.as_os_str().is_empty() {
            "~".into()
        } else {
            format!("~/{}", rest.display())
        };
    }
    path.display().to_string()
}

impl Config {
    pub fn path() -> PathBuf {
        home().join("config.toml")
    }

    pub fn load() -> Result<Config> {
        let path = Config::path();
        if !path.exists() {
            return Ok(Config::default());
        }
        let text = std::fs::read_to_string(&path)?;
        toml::from_str(&text).with_context(|| format!("invalid config in {}", path.display()))
    }

    pub fn save(&self) -> Result<()> {
        write_private(&Config::path(), &toml::to_string_pretty(self)?)
    }

    pub fn effort(&self) -> Option<&str> {
        (self.effort != "auto").then_some(self.effort.as_str())
    }

    pub fn brain_path(&self) -> PathBuf {
        self.brain
            .path
            .clone()
            .unwrap_or_else(|| home().join("brain"))
    }

    pub fn has_key(&self, provider: &str) -> bool {
        env_key(self, provider).is_some() || self.keys.iter().any(|k| k == provider)
    }

    pub fn key(&self, provider: &str) -> Result<String> {
        if let Some(key) = env_key(self, provider) {
            return Ok(key);
        }
        if !self.keys.iter().any(|k| k == provider) {
            bail!("no API key for {provider}. Run /login {provider}");
        }
        keyring::Entry::new("bax", provider)?
            .get_password()
            .with_context(|| {
                format!("cannot read the {provider} key from the keychain. Run /login {provider}")
            })
    }

    pub fn set_key(&mut self, provider: &str, key: &str) -> Result<()> {
        let key = key.trim();
        if key.is_empty() || key.chars().any(|c| c.is_whitespace() || c.is_control()) {
            bail!("that does not look like an API key");
        }
        keyring::Entry::new("bax", provider)?
            .set_password(key)
            .context("cannot save the key in the keychain")?;
        if !self.keys.iter().any(|k| k == provider) {
            self.keys.push(provider.to_string());
        }
        self.save()
    }

    pub fn remove_key(&mut self, provider: &str) -> Result<()> {
        if !self.keys.iter().any(|k| k == provider) {
            bail!("no saved key for {provider}");
        }
        match keyring::Entry::new("bax", provider)?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => {}
            Err(error) => return Err(error.into()),
        }
        self.keys.retain(|k| k != provider);
        self.free.remove(provider);
        self.save()
    }
}

fn env_key(cfg: &Config, provider: &str) -> Option<String> {
    let names: Vec<String> = match (cfg.providers.get(provider), provider) {
        (Some(custom), _) => custom.key_env.clone().into_iter().collect(),
        (None, "gemini") => vec!["GEMINI_API_KEY".into(), "GOOGLE_API_KEY".into()],
        (None, other) => vec![format!("{}_API_KEY", other.to_uppercase())],
    };
    names
        .iter()
        .find_map(|n| std::env::var(n).ok().filter(|v| !v.is_empty()))
}

pub fn expand_vars(text: &str) -> Result<String> {
    let pattern = regex::Regex::new(r"\$\{([A-Za-z_][A-Za-z0-9_]*)\}")?;
    let mut missing = None;
    let out = pattern.replace_all(text, |caps: &regex::Captures| {
        std::env::var(&caps[1]).unwrap_or_else(|_| {
            missing = Some(caps[1].to_string());
            String::new()
        })
    });
    match missing {
        Some(name) => bail!("environment variable {name} is not set"),
        None => Ok(out.into_owned()),
    }
}
