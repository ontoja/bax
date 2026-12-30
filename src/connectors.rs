use crate::config::{Config, McpConfig, home};
use anyhow::{Context, Result, anyhow, bail};
use async_trait::async_trait;
use rmcp::transport::auth::{
    AuthError, AuthorizationManager, CredentialRefreshGuard, CredentialStore,
    InMemoryCredentialStore, OAuthClientConfig, StoredCredentials,
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::collections::{BTreeMap, BTreeSet};
use std::fs::File;
use std::io::Read;
use std::path::{Path, PathBuf};
use std::time::Duration;
use tokio::io::{AsyncReadExt, AsyncWriteExt};
use tokio::net::{TcpListener, TcpStream};
use tokio_util::sync::CancellationToken;

pub const SIGN_IN: &str = "Sign in to use this server";
pub const GOOGLE_SETUP: &str = "https://console.cloud.google.com/auth/overview/personal?apis=ws,wsmcp&clientType=desktop&isAgent=true";
pub const NEEDS_GOOGLE: &str = "google";
pub const NEEDS_TOKEN: &str = "token";
pub const SETUP: &str = "setup";
pub const SIGNING: &str = "sign_in";

#[derive(Clone, Copy, PartialEq)]
pub enum Access {
    Browser,
    Google(&'static [&'static str]),
    GitHub,
    Open,
}

pub struct Connector {
    pub id: &'static str,
    pub title: &'static str,
    pub about: &'static str,
    pub url: &'static str,
    pub access: Access,
}

const fn browser(
    id: &'static str,
    title: &'static str,
    about: &'static str,
    url: &'static str,
) -> Connector {
    Connector {
        id,
        title,
        about,
        url,
        access: Access::Browser,
    }
}

pub const ALL: &[Connector] = &[
    Connector {
        id: "gmail",
        title: "Gmail",
        about: "Read, search and draft email",
        url: "https://gmailmcp.googleapis.com/mcp/v1",
        access: Access::Google(&[
            "https://www.googleapis.com/auth/gmail.readonly",
            "https://www.googleapis.com/auth/gmail.compose",
            "https://www.googleapis.com/auth/gmail.modify",
        ]),
    },
    Connector {
        id: "google-calendar",
        title: "Google Calendar",
        about: "See and plan events",
        url: "https://calendarmcp.googleapis.com/mcp/v1",
        access: Access::Google(&[
            "https://www.googleapis.com/auth/calendar.calendarlist.readonly",
            "https://www.googleapis.com/auth/calendar.events.freebusy",
            "https://www.googleapis.com/auth/calendar.events",
        ]),
    },
    Connector {
        id: "google-drive",
        title: "Google Drive",
        about: "Find and read files",
        url: "https://drivemcp.googleapis.com/mcp/v1",
        access: Access::Google(&[
            "https://www.googleapis.com/auth/drive.readonly",
            "https://www.googleapis.com/auth/drive.file",
        ]),
    },
    browser(
        "higgsfield",
        "Higgsfield",
        "Generate images, video and audio",
        "https://mcp.higgsfield.ai/mcp",
    ),
    Connector {
        id: "github",
        title: "GitHub",
        about: "Repositories, issues and pull requests",
        url: "https://api.githubcopilot.com/mcp/",
        access: Access::GitHub,
    },
    browser(
        "notion",
        "Notion",
        "Pages and databases",
        "https://mcp.notion.com/mcp",
    ),
    browser(
        "linear",
        "Linear",
        "Issues and projects",
        "https://mcp.linear.app/mcp",
    ),
    browser(
        "canva",
        "Canva",
        "Create and edit designs",
        "https://mcp.canva.com/mcp",
    ),
    browser(
        "supabase",
        "Supabase",
        "Databases and edge functions",
        "https://mcp.supabase.com/mcp",
    ),
    browser(
        "vercel",
        "Vercel",
        "Deployments and logs",
        "https://mcp.vercel.com",
    ),
    browser(
        "cloudflare",
        "Cloudflare",
        "Workers, storage and DNS",
        "https://mcp.cloudflare.com/mcp",
    ),
    browser(
        "netlify",
        "Netlify",
        "Sites and deploys",
        "https://netlify-mcp.netlify.app/mcp",
    ),
    browser(
        "neon",
        "Neon",
        "Postgres databases",
        "https://mcp.neon.tech/mcp",
    ),
    browser(
        "sentry",
        "Sentry",
        "Errors and performance",
        "https://mcp.sentry.dev/mcp",
    ),
    browser(
        "posthog",
        "PostHog",
        "Product analytics",
        "https://mcp.posthog.com/mcp",
    ),
    browser(
        "hugging-face",
        "Hugging Face",
        "Models, datasets and papers",
        "https://huggingface.co/mcp",
    ),
    Connector {
        id: "context7",
        title: "Context7",
        about: "Current docs for libraries",
        url: "https://mcp.context7.com/mcp",
        access: Access::Open,
    },
    Connector {
        id: "deepwiki",
        title: "DeepWiki",
        about: "Questions about public repositories",
        url: "https://mcp.deepwiki.com/mcp",
        access: Access::Open,
    },
    browser(
        "todoist",
        "Todoist",
        "Tasks and projects",
        "https://ai.todoist.net/mcp",
    ),
    browser(
        "airtable",
        "Airtable",
        "Bases and records",
        "https://mcp.airtable.com/mcp",
    ),
    browser(
        "dropbox",
        "Dropbox",
        "Files and sharing",
        "https://mcp.dropbox.com/mcp",
    ),
    browser(
        "atlassian",
        "Atlassian",
        "Jira and Confluence",
        "https://mcp.atlassian.com/v1/mcp",
    ),
    browser(
        "clickup",
        "ClickUp",
        "Tasks and docs",
        "https://mcp.clickup.com/mcp",
    ),
    browser(
        "monday",
        "monday.com",
        "Boards and items",
        "https://mcp.monday.com/mcp",
    ),
    browser("miro", "Miro", "Boards", "https://mcp.miro.com/"),
    browser(
        "webflow",
        "Webflow",
        "Sites and content",
        "https://mcp.webflow.com/mcp",
    ),
    browser(
        "zapier",
        "Zapier",
        "Actions in thousands of apps",
        "https://mcp.zapier.com/api/mcp/mcp",
    ),
];

pub const GROUPS: &[(&str, &[&str])] = &[
    ("Communication", &["gmail", "google-calendar"]),
    (
        "Files and notes",
        &["google-drive", "dropbox", "notion", "airtable"],
    ),
    (
        "Projects and tasks",
        &["linear", "todoist", "atlassian", "clickup", "monday"],
    ),
    (
        "Design and media",
        &["higgsfield", "canva", "miro", "webflow"],
    ),
    (
        "Development",
        &[
            "github",
            "supabase",
            "vercel",
            "cloudflare",
            "netlify",
            "neon",
            "sentry",
            "posthog",
        ],
    ),
    ("Knowledge", &["context7", "deepwiki", "hugging-face"]),
    ("Automation", &["zapier"]),
];

pub fn grouped() -> impl Iterator<Item = (&'static str, Vec<&'static Connector>)> {
    GROUPS
        .iter()
        .map(|(title, ids)| (*title, ids.iter().filter_map(|id| find(id)).collect()))
}

pub fn find(id: &str) -> Option<&'static Connector> {
    ALL.iter().find(|c| c.id == id)
}

#[derive(Clone, Serialize, Deserialize)]
pub struct Client {
    pub id: String,
    pub secret: Option<String>,
}

impl Client {
    pub fn parse(id: &str, secret: &str) -> Result<Client> {
        let (id, secret) = (id.trim(), secret.trim());
        if id.starts_with('{') {
            let file: Value = serde_json::from_str(id).context("that is not a client file")?;
            let client = ["installed", "web"]
                .iter()
                .find_map(|kind| file.get(kind))
                .context("that is not a client file")?;
            let text = |key: &str| client[key].as_str().unwrap_or_default().to_string();
            return Client::parse(&text("client_id"), &text("client_secret"));
        }
        if !id.ends_with(".apps.googleusercontent.com") || id.contains(char::is_whitespace) {
            bail!("a Google client ID ends with .apps.googleusercontent.com");
        }
        if secret.is_empty() {
            bail!("the client secret is missing");
        }
        Ok(Client {
            id: id.to_string(),
            secret: Some(secret.to_string()),
        })
    }
}

#[derive(Clone, Serialize, Deserialize)]
struct Login {
    client: Client,
    redirect: String,
    stored: Option<StoredCredentials>,
}

#[derive(Default, Serialize, Deserialize)]
#[serde(default)]
struct Vault {
    google: Option<Client>,
    logins: BTreeMap<String, Login>,
    tokens: BTreeMap<String, String>,
}

fn entry() -> Result<keyring::Entry> {
    let account = match std::env::var_os("BAX_HOME") {
        Some(_) => format!("connectors {}", home().display()),
        None => "connectors".into(),
    };
    Ok(keyring::Entry::new("bax", &account)?)
}

fn lock(name: &str) -> Result<File> {
    let folder = home().join("run");
    std::fs::create_dir_all(&folder)?;
    let file = File::create(folder.join(format!("{name}.lock")))?;
    file.lock()?;
    Ok(file)
}

fn vault() -> Result<Vault> {
    match entry()?.get_password() {
        Ok(text) => serde_json::from_str(&text).context("the saved sign-ins are damaged"),
        Err(keyring::Error::NoEntry) => Ok(Vault::default()),
        Err(error) => Err(error).context("cannot read the sign-ins from the keychain"),
    }
}

fn change<T>(work: impl FnOnce(&mut Vault) -> T) -> Result<T> {
    let _guard = lock("connectors")?;
    let mut vault = vault()?;
    let result = work(&mut vault);
    if vault.google.is_none() && vault.logins.is_empty() && vault.tokens.is_empty() {
        match entry()?.delete_credential() {
            Ok(()) | Err(keyring::Error::NoEntry) => {}
            Err(error) => return Err(error.into()),
        }
    } else {
        entry()?
            .set_password(&serde_json::to_string(&vault)?)
            .context("cannot save the sign-in in the keychain")?;
    }
    Ok(result)
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
) -> Result<T> {
    tokio::task::spawn_blocking(work).await?
}

struct Keep(String);

impl Keep {
    async fn run<T: Send + 'static>(
        &self,
        work: impl FnOnce(String) -> Result<T> + Send + 'static,
    ) -> Result<T, AuthError> {
        let name = self.0.clone();
        blocking(move || work(name))
            .await
            .map_err(|e| AuthError::CredentialStoreError(format!("{e:#}")))
    }
}

#[async_trait]
impl CredentialStore for Keep {
    async fn load(&self) -> Result<Option<StoredCredentials>, AuthError> {
        self.run(|name| Ok(vault()?.logins.remove(&name).and_then(|l| l.stored)))
            .await
    }

    async fn save(&self, credentials: StoredCredentials) -> Result<(), AuthError> {
        self.run(|name| {
            change(|vault| {
                if let Some(login) = vault.logins.get_mut(&name) {
                    login.stored = Some(credentials);
                }
            })
        })
        .await
    }

    async fn clear(&self) -> Result<(), AuthError> {
        self.run(|name| {
            change(|vault| {
                if let Some(login) = vault.logins.get_mut(&name) {
                    login.stored = None;
                }
            })
        })
        .await
    }

    async fn acquire_refresh_guard(&self) -> Result<Option<CredentialRefreshGuard>, AuthError> {
        let file = self.run(|name| lock(&format!("connector-{name}"))).await?;
        Ok(Some(CredentialRefreshGuard::new(file)))
    }
}

pub async fn manager(name: &str, url: &str) -> Result<AuthorizationManager> {
    let key = name.to_string();
    let login = blocking(move || Ok(vault()?.logins.remove(&key)))
        .await?
        .filter(|l| l.stored.is_some())
        .ok_or_else(|| anyhow!(SIGN_IN))?;
    let mut manager = AuthorizationManager::new(url).await?;
    manager.set_credential_store(Keep(name.to_string()));
    if !manager.initialize_from_store().await? {
        bail!(SIGN_IN);
    }
    manager.configure_client(config(&login.client, &login.redirect))?;
    Ok(manager)
}

fn config(client: &Client, redirect: &str) -> OAuthClientConfig {
    let config = OAuthClientConfig::new(&client.id, redirect);
    match &client.secret {
        Some(secret) => config.with_client_secret(secret),
        None => config,
    }
}

pub async fn token(name: &str) -> Result<String> {
    let name = name.to_string();
    blocking(move || vault()?.tokens.remove(&name).context(SIGN_IN)).await
}

pub async fn github_token() -> Option<String> {
    let run = tokio::process::Command::new("gh")
        .args(["auth", "token"])
        .stdin(std::process::Stdio::null())
        .kill_on_drop(true)
        .output();
    let output = tokio::time::timeout(Duration::from_secs(10), run)
        .await
        .ok()?
        .ok()?;
    let token = String::from_utf8(output.stdout).ok()?.trim().to_string();
    (output.status.success() && !token.is_empty()).then_some(token)
}

pub fn forget(name: &str, server: &McpConfig) -> Result<()> {
    if server.auth.is_none() {
        return Ok(());
    }
    change(|vault| {
        vault.logins.remove(name);
        vault.tokens.remove(name);
    })
}

pub fn forget_google() -> Result<()> {
    change(|vault| vault.google = None)
}

#[derive(Default)]
pub struct Answers {
    pub google: Option<Client>,
    pub watch: bool,
    pub token: Option<String>,
}

fn client_files(folder: &Path) -> std::io::Result<BTreeSet<PathBuf>> {
    let mut found = BTreeSet::new();
    for entry in std::fs::read_dir(folder)? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().into_owned();
        if name.starts_with("client_secret")
            && name.ends_with(".json")
            && entry.file_type()?.is_file()
        {
            found.insert(entry.path());
        }
    }
    Ok(found)
}

fn read_client(path: &Path) -> Result<Client> {
    let mut text = String::new();
    File::open(path)?.take(65_536).read_to_string(&mut text)?;
    Client::parse(&text, "")
}

fn downloads() -> PathBuf {
    if cfg!(debug_assertions)
        && let Some(folder) = std::env::var_os("BAX_DOWNLOADS")
    {
        return folder.into();
    }
    PathBuf::from(std::env::var_os("HOME").unwrap_or_default()).join("Downloads")
}

async fn discard(path: &Path) {
    if cfg!(test) {
        std::fs::remove_file(path).ok();
        return;
    }
    tokio::process::Command::new("/usr/bin/trash")
        .arg(path)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .await
        .ok();
}

async fn new_client(folder: &Path, before: &BTreeSet<PathBuf>) -> Result<Client> {
    loop {
        for path in client_files(folder)?.difference(before) {
            if let Ok(client) = read_client(path) {
                discard(path).await;
                return Ok(client);
            }
        }
        tokio::time::sleep(Duration::from_millis(700)).await;
    }
}

async fn set_up_google(open: &impl Fn(&str), cancel: &CancellationToken) -> Result<Client> {
    let folder = downloads();
    let before = client_files(&folder)
        .context("bax cannot look in your Downloads folder, so choose the file yourself")?;
    open(GOOGLE_SETUP);
    tokio::select! {
        _ = cancel.cancelled() => bail!("sign-in was cancelled"),
        result = tokio::time::timeout(Duration::from_secs(900), new_client(&folder, &before)) => {
            result.map_err(|_| anyhow!("no file from Google arrived within 15 minutes"))?
        }
    }
}

pub async fn connect(
    name: &str,
    answers: Answers,
    open: impl Fn(&str),
    step: impl Fn(&str),
    cancel: &CancellationToken,
) -> Result<Option<&'static str>> {
    let cfg = Config::load()?;
    let known = find(name);
    let (url, access) = match (cfg.mcp.get(name), known) {
        (Some(server), Some(known)) if server.url.as_deref() == Some(known.url) => {
            (known.url.to_string(), known.access)
        }
        (Some(server), _) => {
            let url = server
                .url
                .clone()
                .with_context(|| format!("there is already a server called {name}"))?;
            (crate::config::expand_vars(&url)?, Access::Browser)
        }
        (None, Some(known)) => (known.url.to_string(), known.access),
        (None, None) => bail!("there is no connector called {name}"),
    };
    let auth = match access {
        Access::Open => None,
        Access::Browser => {
            step(SIGNING);
            sign_in(name, &url, None, &[], open, cancel).await?;
            Some("browser")
        }
        Access::Google(scopes) => {
            let known = blocking(|| Ok(vault()?.google)).await?;
            let given = match (answers.google, &known) {
                (Some(client), _) => Some(client),
                (None, None) if answers.watch => {
                    step(SETUP);
                    Some(set_up_google(&open, cancel).await?)
                }
                _ => None,
            };
            if let Some(client) = given.clone() {
                blocking(move || change(|vault| vault.google = Some(client))).await?;
            }
            let Some(client) = given.or(known) else {
                return Ok(Some(NEEDS_GOOGLE));
            };
            step(SIGNING);
            sign_in(name, &url, Some(client), scopes, open, cancel).await?;
            Some("browser")
        }
        Access::GitHub => match answers.token {
            Some(token) => {
                let token = token.trim().to_string();
                if token.is_empty() || token.contains(char::is_whitespace) {
                    bail!("that does not look like a token");
                }
                let name = name.to_string();
                blocking(move || change(|vault| vault.tokens.insert(name, token))).await?;
                Some("token")
            }
            None if github_token().await.is_some() => Some("gh"),
            None => return Ok(Some(NEEDS_TOKEN)),
        },
    };
    let mut cfg = Config::load()?;
    let server = cfg.mcp.entry(name.to_string()).or_default();
    if server.url.is_none() {
        server.url = Some(url);
    }
    server.auth = auth.map(str::to_string);
    server.disabled = false;
    cfg.save()?;
    Ok(None)
}

async fn sign_in(
    name: &str,
    url: &str,
    client: Option<Client>,
    scopes: &[&str],
    open: impl Fn(&str),
    cancel: &CancellationToken,
) -> Result<()> {
    let listener = TcpListener::bind("127.0.0.1:0").await?;
    let redirect = format!(
        "http://127.0.0.1:{}/callback",
        listener.local_addr()?.port()
    );
    let kept = InMemoryCredentialStore::new();
    let prepare = async {
        let mut manager = AuthorizationManager::new(url).await?;
        manager.set_credential_store(kept.clone());
        manager.set_allow_missing_response_issuer(true);
        let metadata = manager.resolve_metadata().await?.metadata;
        manager.set_metadata(metadata);
        let scopes = match scopes {
            [] => manager.select_initial_scopes(&[]).await,
            _ => scopes.iter().map(|s| s.to_string()).collect(),
        };
        let scopes: Vec<&str> = scopes.iter().map(String::as_str).collect();
        let client = match client {
            Some(client) => {
                manager.configure_client(config(&client, &redirect))?;
                client
            }
            None => {
                let made = manager.register_client("Bax", &redirect, &scopes).await?;
                Client {
                    id: made.client_id,
                    secret: made.client_secret,
                }
            }
        };
        let page = manager.get_authorization_url(&scopes).await?;
        anyhow::Ok((manager, client, page))
    };
    let (manager, client, page) = tokio::select! {
        _ = cancel.cancelled() => bail!("sign-in was cancelled"),
        result = tokio::time::timeout(Duration::from_secs(40), prepare) => {
            result.map_err(|_| anyhow!("no answer within 40 s"))??
        }
    };
    let state = query(&page, "state").context("the sign-in page has no state")?;
    open(&page);
    let (mut stream, target) = tokio::select! {
        _ = cancel.cancelled() => bail!("sign-in was cancelled"),
        result = tokio::time::timeout(Duration::from_secs(300), callback(&listener, &state)) => {
            result.map_err(|_| anyhow!("nobody signed in within 5 minutes"))??
        }
    };
    let finish = async {
        if let Some(error) = query(&target, "error") {
            let about = query(&target, "error_description").unwrap_or(error);
            bail!("the service refused: {}", crate::types::clip(&about, 200));
        }
        let code = query(&target, "code").context("the service sent no code")?;
        let issuer = query(&target, "iss");
        manager
            .exchange_code_for_token_with_issuer(&code, &state, issuer.as_deref())
            .await?;
        let login = Login {
            client,
            redirect,
            stored: kept.load().await?,
        };
        let name = name.to_string();
        blocking(move || change(|vault| vault.logins.insert(name, login))).await?;
        Ok(())
    };
    let result = tokio::time::timeout(Duration::from_secs(60), finish)
        .await
        .unwrap_or_else(|_| Err(anyhow!("no answer within 60 s")));
    let (title, text) = match &result {
        Ok(()) => (
            "You are signed in",
            "You can close this page and go back to bax.",
        ),
        Err(_) => ("Sign-in did not work", "Go back to bax to see why."),
    };
    respond(&mut stream, "200 OK", &message(title, text)).await;
    result
}

fn query(url: &str, key: &str) -> Option<String> {
    reqwest::Url::parse(url)
        .ok()?
        .query_pairs()
        .find(|(name, _)| name == key)
        .map(|(_, value)| value.into_owned())
}

async fn callback(listener: &TcpListener, state: &str) -> Result<(TcpStream, String)> {
    loop {
        let (mut stream, _) = listener.accept().await?;
        let line = tokio::time::timeout(Duration::from_secs(5), request(&mut stream)).await;
        let target = line.ok().flatten().unwrap_or_default();
        let url = format!("http://127.0.0.1{target}");
        if target.starts_with("/callback?") && query(&url, "state").as_deref() == Some(state) {
            return Ok((stream, url));
        }
        respond(&mut stream, "404 Not Found", "").await;
    }
}

async fn request(stream: &mut TcpStream) -> Option<String> {
    let mut data = Vec::new();
    let mut part = [0u8; 4096];
    while !data.windows(4).any(|w| w == b"\r\n\r\n") {
        let size = stream.read(&mut part).await.ok()?;
        if size == 0 || data.len() > 64_000 {
            return None;
        }
        data.extend_from_slice(&part[..size]);
    }
    let text = String::from_utf8_lossy(&data);
    let mut words = text.lines().next()?.split(' ');
    (words.next()? == "GET").then(|| words.next().map(str::to_string))?
}

async fn respond(stream: &mut TcpStream, status: &str, body: &str) {
    let head = format!(
        "HTTP/1.1 {status}\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: {}\r\nCache-Control: no-store\r\nReferrer-Policy: no-referrer\r\nConnection: close\r\n\r\n",
        body.len()
    );
    stream.write_all(head.as_bytes()).await.ok();
    stream.write_all(body.as_bytes()).await.ok();
    stream.shutdown().await.ok();
}

fn message(title: &str, text: &str) -> String {
    format!(
        "<!doctype html><meta charset=utf-8><meta name=color-scheme content=\"light dark\"><title>bax</title>\
         <style>body{{font:16px/1.5 -apple-system,sans-serif;display:grid;place-content:center;height:90vh;text-align:center}}\
         h1{{font:34px/1.2 ui-serif,serif;margin:0 0 8px}}p{{margin:0;opacity:.65}}</style><h1>{title}</h1><p>{text}</p>"
    )
}

pub fn open_page(url: &str) {
    if !url.starts_with("https://") && !url.starts_with("http://127.0.0.1") {
        return;
    }
    let program = std::env::var("BAX_BROWSER").unwrap_or_else(|_| {
        if cfg!(target_os = "macos") {
            "/usr/bin/open".into()
        } else {
            "xdg-open".into()
        }
    });
    std::process::Command::new(program)
        .arg(url)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .spawn()
        .ok();
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_service_has_one_group() {
        let mut grouped: Vec<&str> = GROUPS
            .iter()
            .flat_map(|(_, ids)| ids.iter().copied())
            .collect();
        let mut all: Vec<&str> = ALL.iter().map(|c| c.id).collect();
        grouped.sort_unstable();
        all.sort_unstable();
        assert_eq!(grouped, all);
    }

    #[test]
    fn catalog_has_unique_names_and_safe_addresses() {
        let mut ids: Vec<&str> = ALL.iter().map(|c| c.id).collect();
        ids.sort();
        ids.dedup();
        assert_eq!(ids.len(), ALL.len());
        for connector in ALL {
            assert!(connector.url.starts_with("https://"), "{}", connector.id);
            assert!(crate::check_name(connector.id).is_ok(), "{}", connector.id);
        }
    }

    #[test]
    fn google_client_comes_from_fields_or_a_file() {
        let id = "1-a.apps.googleusercontent.com";
        let file = format!(r#"{{"installed":{{"client_id":"{id}","client_secret":"s"}}}}"#);
        assert_eq!(Client::parse(&file, "").unwrap().id, id);
        assert_eq!(Client::parse(id, " s ").unwrap().secret.unwrap(), "s");
        assert!(Client::parse(id, "").is_err());
        assert!(Client::parse("someone@gmail.com", "s").is_err());
        assert!(Client::parse("{}", "").is_err());
    }

    #[tokio::test]
    async fn a_new_client_file_is_picked_up() {
        let folder = std::env::temp_dir().join(format!("bax-google-{}", std::process::id()));
        std::fs::create_dir_all(&folder).unwrap();
        let path = |name: &str| folder.join(name);
        let file = |id: &str| {
            format!(
                r#"{{"installed":{{"client_id":"{id}.apps.googleusercontent.com","client_secret":"s"}}}}"#
            )
        };
        std::fs::write(path("client_secret_old.json"), file("old")).unwrap();
        let before = client_files(&folder).unwrap();
        assert_eq!(before.len(), 1);
        std::fs::write(path("client_secret_half.json"), "{\"inst").unwrap();
        std::fs::write(path("other.json"), file("other")).unwrap();
        std::os::unix::fs::symlink(path("other.json"), path("client_secret_link.json")).unwrap();
        std::fs::write(path("client_secret_new.json"), file("new")).unwrap();
        let wait = new_client(&folder, &before);
        let client = tokio::time::timeout(Duration::from_secs(5), wait)
            .await
            .unwrap()
            .unwrap();
        assert!(client.id.starts_with("new."));
        assert!(!path("client_secret_new.json").exists());
        std::fs::remove_dir_all(&folder).unwrap();
    }

    #[tokio::test]
    async fn callback_ignores_requests_with_another_state() {
        let listener = TcpListener::bind("127.0.0.1:0").await.unwrap();
        let address = listener.local_addr().unwrap();
        let send = |path: &'static str| async move {
            let mut stream = TcpStream::connect(address).await.unwrap();
            let text = format!("GET {path} HTTP/1.1\r\nHost: x\r\n\r\n");
            stream.write_all(text.as_bytes()).await.unwrap();
            stream
        };
        let _first = send("/favicon.ico").await;
        let _second = send("/callback?code=bad&state=other").await;
        let _third = send("/callback?code=good%201&state=mine&iss=x").await;
        let (_, url) = callback(&listener, "mine").await.unwrap();
        assert_eq!(query(&url, "code").unwrap(), "good 1");
        assert_eq!(query(&url, "iss").unwrap(), "x");
    }
}
