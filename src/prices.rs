use crate::config::{Config, home, write_private};
use crate::provider;
use anyhow::{Context, Result};
use serde_json::Value;
use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{LazyLock, RwLock};
use std::time::Duration;

type Table = BTreeMap<String, BTreeMap<String, Vec<[f64; 5]>>>;

const SOURCE: &str = "https://models.dev/api.json";
const NAMES: [(&str, &str); 8] = [
    ("anthropic", "anthropic"),
    ("openai", "openai"),
    ("google", "gemini"),
    ("openrouter", "openrouter"),
    ("groq", "groq"),
    ("deepseek", "deepseek"),
    ("xai", "xai"),
    ("mistral", "mistral"),
];
const FRESH: Duration = Duration::from_secs(7 * 24 * 3600);

static SHIPPED: LazyLock<Table> =
    LazyLock::new(|| serde_json::from_str(include_str!("prices.json")).unwrap_or_default());
static NEWER: LazyLock<RwLock<Table>> = LazyLock::new(|| {
    let read = || serde_json::from_str(&std::fs::read_to_string(path()).ok()?).ok();
    RwLock::new(if cfg!(test) { None } else { read() }.unwrap_or_default())
});
static ASKED: AtomicBool = AtomicBool::new(false);

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Tokens {
    pub fresh: u64,
    pub output: u64,
    pub cached: u64,
    pub written: u64,
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Cost {
    Included,
    Unknown,
    Dollars(f64),
}

fn path() -> std::path::PathBuf {
    home().join("prices.json")
}

pub fn is_paid(name: &str) -> bool {
    NAMES.iter().any(|(_, own)| *own == name)
}

pub fn cost(model: &str, tokens: Tokens) -> Cost {
    let Some((name, model)) = model.split_once('/').filter(|(name, _)| is_paid(name)) else {
        return Cost::Included;
    };
    let newer = NEWER.read().unwrap_or_else(|e| e.into_inner());
    match steps(&newer, name, model).or_else(|| steps(&SHIPPED, name, model)) {
        Some(steps) => Cost::Dollars(total(steps, tokens)),
        None if model.ends_with(":free") => Cost::Dollars(0.0),
        None => Cost::Unknown,
    }
}

fn steps<'a>(table: &'a Table, name: &str, model: &str) -> Option<&'a Vec<[f64; 5]>> {
    let models = table.get(name)?;
    let model = model.strip_prefix("models/").unwrap_or(model);
    let undated = model
        .rsplit_once('-')
        .filter(|(_, tail)| {
            *tail == "latest" || tail.len() == 8 && tail.bytes().all(|b| b.is_ascii_digit())
        })
        .map(|(head, _)| head);
    let plain = model
        .split_once(':')
        .filter(|(_, tail)| *tail != "free")
        .map(|(head, _)| head);
    [Some(model), undated, plain]
        .into_iter()
        .flatten()
        .find_map(|name| models.get(name))
}

fn total(steps: &[[f64; 5]], tokens: Tokens) -> f64 {
    let size = (tokens.fresh + tokens.cached + tokens.written) as f64;
    let step = steps
        .iter()
        .rev()
        .find(|step| step[0] == 0.0 || size > step[0]);
    let Some([_, input, output, read, write]) = step else {
        return 0.0;
    };
    (tokens.fresh as f64 * input
        + tokens.output as f64 * output
        + tokens.cached as f64 * read
        + tokens.written as f64 * write)
        / 1_000_000.0
}

pub async fn refresh(cfg: &Config) {
    let keyed = NAMES
        .iter()
        .any(|(_, name)| provider::is_ready(cfg, name) && !cfg.providers.contains_key(*name));
    let fresh = std::fs::metadata(path())
        .and_then(|m| m.modified())
        .is_ok_and(|at| at.elapsed().is_ok_and(|age| age < FRESH));
    if !keyed || fresh || ASKED.swap(true, Ordering::Relaxed) {
        return;
    }
    if let Ok(table) = fetch().await
        && let Ok(text) = serde_json::to_string(&table)
    {
        write_private(&path(), &text).ok();
        *NEWER.write().unwrap_or_else(|e| e.into_inner()) = table;
    }
}

async fn fetch() -> Result<Table> {
    let answer = provider::http()?
        .get(SOURCE)
        .timeout(Duration::from_secs(60))
        .send()
        .await?
        .error_for_status()?;
    let table = squeeze(&answer.json().await?);
    table
        .get("anthropic")
        .filter(|models| !models.is_empty())
        .context("the price list is empty")?;
    Ok(table)
}

fn squeeze(found: &Value) -> Table {
    let rate = |cost: &Value, from: f64| {
        let input = cost["input"].as_f64()?;
        let or_input = |key: &str| cost[key].as_f64().unwrap_or(input);
        Some([
            from,
            input,
            cost["output"].as_f64()?,
            or_input("cache_read"),
            or_input("cache_write"),
        ])
    };
    let mut table = Table::new();
    for (source, name) in NAMES {
        let mut models = BTreeMap::new();
        for (model, about) in found[source]["models"].as_object().into_iter().flatten() {
            let cost = &about["cost"];
            let Some(base) = rate(cost, 0.0) else {
                continue;
            };
            let mut steps = vec![base];
            for tier in cost["tiers"].as_array().into_iter().flatten() {
                if tier["tier"]["type"] == "context" {
                    steps.extend(tier["tier"]["size"].as_f64().and_then(|s| rate(tier, s)));
                }
            }
            models.insert(model.clone(), steps);
        }
        table.insert(name.to_string(), models);
    }
    table
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;

    fn tokens(fresh: u64, output: u64, cached: u64, written: u64) -> Tokens {
        Tokens {
            fresh,
            output,
            cached,
            written,
        }
    }

    fn dollars(model: &str, tokens: Tokens) -> f64 {
        match cost(model, tokens) {
            Cost::Dollars(sum) => sum,
            other => panic!("{model}: {other:?}"),
        }
    }

    #[test]
    fn every_kind_of_token_has_its_price() {
        let sum = dollars(
            "anthropic/claude-opus-5-6",
            tokens(1_000_000, 100_000, 1_000_000, 200_000),
        );
        assert!((sum - (4.0 + 2.0 + 0.2 + 1.0)).abs() < 1e-9, "{sum}");
    }

    #[test]
    fn long_prompts_use_the_higher_price() {
        let short = dollars("anthropic/claude-haiku-5-5", tokens(100_000, 0, 0, 0));
        let long = dollars("anthropic/claude-haiku-5-5", tokens(20_000, 0, 100_000, 0));
        assert!((short - 0.01).abs() < 1e-9, "{short}");
        assert!((long - (0.01 + 0.005)).abs() < 1e-9, "{long}");
    }

    #[test]
    fn names_with_dates_and_free_models_are_found() {
        let some = tokens(1000, 1000, 0, 0);
        assert!(dollars("anthropic/claude-haiku-4-5-20251001", some) > 0.0);
        assert_eq!(dollars("openrouter/who/knows:free", some), 0.0);
        assert_eq!(cost("openai/not-a-model", some), Cost::Unknown);
        assert_eq!(cost("mine/llama", some), Cost::Included);
    }

    #[test]
    fn the_public_list_is_read() {
        let table = squeeze(&json!({"google": {"models": {
            "g": {"cost": {"input": 1, "output": 2, "cache_read": 0.1, "tiers": [
                {"input": 2, "output": 4, "tier": {"type": "context", "size": 200000}}]}},
            "song": {}
        }}}));
        assert_eq!(
            table["gemini"]["g"],
            [[0.0, 1.0, 2.0, 0.1, 1.0], [200000.0, 2.0, 4.0, 2.0, 2.0]]
        );
        assert!(!table["gemini"].contains_key("song"));
    }
}
