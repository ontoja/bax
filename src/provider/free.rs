use super::BUILTIN;
use crate::config::Config;
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::sync::LazyLock;
use std::time::Duration;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum Group {
    Open,
    Plan,
    Local,
    Credit,
    Small,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "lowercase")]
enum Pick {
    All,
    Marked,
    Listed,
}

#[derive(Deserialize)]
pub struct Free {
    pub name: String,
    pub about: String,
    pub url: String,
    pub signup: String,
    pub group: Group,
    pub limit: String,
    pub need: Option<String>,
    #[serde(default)]
    pub chat: bool,
    pub models: Vec<String>,
    pick: Pick,
}

pub static CATALOG: LazyLock<Vec<Free>> =
    LazyLock::new(|| serde_json::from_str(include_str!("free.json")).expect("a valid catalog"));

pub fn find(name: &str) -> Option<&'static Free> {
    CATALOG.iter().find(|f| f.name == name)
}

impl Free {
    pub fn keyless(&self) -> bool {
        matches!(self.group, Group::Open | Group::Local)
    }

    pub fn builtin(&self) -> bool {
        BUILTIN.iter().any(|b| b.name == self.name)
    }

    pub fn needs_account(&self) -> bool {
        self.url.contains("{account}")
    }

    pub fn endpoint(&self, cfg: &Config) -> String {
        let account = cfg.free.get(&self.name).map_or("", String::as_str);
        self.url.replace("{account}", account)
    }

    pub fn ready(&self, cfg: &Config) -> bool {
        let on = cfg.free.contains_key(&self.name);
        match self.keyless() {
            true => on,
            false => cfg.has_key(&self.name) && (on || !self.needs_account()),
        }
    }

    pub fn choose(&self, live: Vec<String>) -> Vec<String> {
        let known = |m: &&String| live.is_empty() || live.contains(m);
        let mut models: Vec<String> = self.models.iter().filter(known).cloned().collect();
        models.extend(
            live.iter()
                .filter(|m| match self.pick {
                    Pick::All => true,
                    Pick::Marked => m.to_lowercase().ends_with("free"),
                    Pick::Listed => false,
                })
                .filter(|m| !self.models.contains(m))
                .cloned(),
        );
        models
    }

    pub async fn turn_on(&self, cfg: &mut Config) -> Result<()> {
        if !self.keyless() {
            bail!("{} needs an API key", self.about);
        }
        if self.group == Group::Local {
            let url = reqwest::Url::parse(&self.url)?;
            let port = url.port().context("the address has no port")?;
            let open = tokio::net::TcpStream::connect(("localhost", port));
            if !matches!(
                tokio::time::timeout(Duration::from_secs(2), open).await,
                Ok(Ok(_))
            ) {
                bail!(
                    "{} is not running on port {port}. Start it, then turn it on here",
                    self.about
                );
            }
        }
        cfg.free.insert(self.name.clone(), String::new());
        cfg.save()
    }
}

pub fn set_account(cfg: &mut Config, provider: &str, account: &str) -> Result<()> {
    let account = account.trim();
    if account.is_empty() || !account.chars().all(|c| c.is_ascii_alphanumeric()) {
        bail!("that does not look like an account ID");
    }
    cfg.free.insert(provider.to_string(), account.to_string());
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::provider::{ModelRef, endpoint, is_ready, pick_default, provider_names};

    #[test]
    fn the_catalog_is_complete() {
        assert!(CATALOG.len() > 80);
        for (at, free) in CATALOG.iter().enumerate() {
            let name = &free.name;
            assert!(!CATALOG[..at].iter().any(|f| f.name == *name), "{name}");
            assert!(crate::check_name(name).is_ok(), "{name}");
            assert!(!free.limit.is_empty(), "{name}");
            if free.builtin() {
                assert!(free.url.is_empty(), "{name}");
                continue;
            }
            assert!(free.signup.starts_with("https://"), "{name}");
            let local = free.group == Group::Local;
            assert_eq!(local, free.url.starts_with("http://localhost:"), "{name}");
            assert!(local || free.url.starts_with("https://"), "{name}");
            assert!(!free.url.ends_with('/'), "{name}");
            assert!(free.pick == Pick::All || !free.models.is_empty(), "{name}");
        }
    }

    #[test]
    fn free_providers_stay_off_until_they_are_turned_on() {
        let mut cfg = Config::default();
        assert!(!is_ready(&cfg, "kilo"));
        assert!(!provider_names(&cfg).contains(&"kilo".to_string()));
        assert!(ModelRef::parse("kilo/kilo-auto/free", &cfg).is_ok());

        cfg.free.insert("kilo".into(), String::new());
        assert!(is_ready(&cfg, "kilo"));
        assert!(provider_names(&cfg).contains(&"kilo".to_string()));
        cfg.free.insert("tensornet".into(), String::new());
        let model = pick_default(&cfg).unwrap();
        assert!(model.provider != "tensornet");
    }

    #[test]
    fn cloudflare_needs_an_account_and_a_key() {
        let mut cfg = Config::default();
        cfg.keys.push("cloudflare".into());
        assert!(!is_ready(&cfg, "cloudflare"));
        assert!(set_account(&mut cfg, "cloudflare", "../x").is_err());
        set_account(&mut cfg, "cloudflare", " abc123 ").unwrap();
        assert!(is_ready(&cfg, "cloudflare"));
        let (_, url) = endpoint(&cfg, "cloudflare").unwrap();
        assert_eq!(
            url,
            "https://api.cloudflare.com/client/v4/accounts/abc123/ai/v1"
        );
    }

    #[test]
    fn paid_models_of_mixed_gateways_are_hidden() {
        let list = |items: &[&str]| items.iter().map(|m| m.to_string()).collect::<Vec<_>>();
        let kilo = find("kilo").unwrap();
        let live = list(&["openai/gpt-6", "a/b:free", "kilo-auto/free"]);
        assert_eq!(kilo.choose(live), ["kilo-auto/free", "a/b:free"]);
        let vercel = find("vercel").unwrap();
        assert_eq!(vercel.choose(Vec::new()), vercel.models);
        let live = list(&["openai/gpt-oss-120b", "openai/gpt-6"]);
        assert_eq!(vercel.choose(live), ["openai/gpt-oss-120b"]);
        let live = list(&["new", "gpt-oss-120b"]);
        assert_eq!(
            find("cerebras").unwrap().choose(live),
            ["gpt-oss-120b", "new"]
        );
    }
}
