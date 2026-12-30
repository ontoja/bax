use crate::config::{Config, home};
use crate::prices::{self, Cost, Tokens};
use crate::provider::ModelRef;
use crate::types::Usage;
use anyhow::{Result, bail};
use chrono::{DateTime, Local};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::collections::{BTreeMap, BTreeSet};
use std::io::{Read, Seek, SeekFrom, Write};
use std::os::unix::fs::OpenOptionsExt;
use std::sync::Mutex;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct Line {
    t: i64,
    m: String,
    i: u64,
    o: u64,
    c: u64,
    #[serde(default, skip_serializing_if = "is_zero")]
    w: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    d: Option<f64>,
}

fn is_zero(count: &u64) -> bool {
    *count == 0
}

impl Line {
    fn cost(&self) -> Cost {
        match self.d {
            Some(dollars) => Cost::Dollars(dollars),
            None => prices::cost(
                &self.m,
                Tokens {
                    fresh: self.i.saturating_sub(self.w),
                    output: self.o,
                    cached: self.c,
                    written: self.w,
                },
            ),
        }
    }
}

#[derive(Default)]
struct Meter {
    month: String,
    offset: u64,
    spent: f64,
}

static METER: Mutex<Meter> = Mutex::new(Meter {
    month: String::new(),
    offset: 0,
    spent: 0.0,
});

fn path() -> std::path::PathBuf {
    home().join("usage.jsonl")
}

fn day(t: i64) -> Option<String> {
    let when = DateTime::from_timestamp(t, 0)?.with_timezone(&Local);
    Some(when.format("%Y-%m-%d").to_string())
}

pub fn month() -> String {
    Local::now().format("%Y-%m").to_string()
}

pub fn record(model: &str, usage: Usage) {
    if cfg!(test) || usage == Usage::default() {
        return;
    }
    let mut line = Line {
        t: chrono::Utc::now().timestamp(),
        m: model.to_string(),
        i: usage.input.saturating_sub(usage.cached),
        o: usage.output,
        c: usage.cached,
        w: usage.written,
        d: None,
    };
    if let Cost::Dollars(dollars) = line.cost() {
        line.d = Some(dollars);
    }
    let Ok(text) = serde_json::to_string(&line) else {
        return;
    };
    let file = std::fs::OpenOptions::new()
        .create(true)
        .append(true)
        .mode(0o600)
        .open(path());
    if let Ok(mut file) = file {
        file.write_all(format!("{text}\n").as_bytes()).ok();
    }
}

impl Meter {
    fn follow(&mut self, month: &str, file: &mut (impl Read + Seek)) -> Result<f64> {
        let size = file.seek(SeekFrom::End(0))?;
        if self.month != month || size < self.offset {
            *self = Meter {
                month: month.to_string(),
                ..Meter::default()
            };
        }
        file.seek(SeekFrom::Start(self.offset))?;
        let mut bytes = Vec::new();
        file.read_to_end(&mut bytes)?;
        let whole = bytes
            .iter()
            .rposition(|b| *b == b'\n')
            .map_or(0, |at| at + 1);
        for line in String::from_utf8_lossy(&bytes[..whole]).lines() {
            let Ok(line) = serde_json::from_str::<Line>(line) else {
                continue;
            };
            if let Cost::Dollars(dollars) = line.cost()
                && day(line.t).is_some_and(|day| day.starts_with(month))
            {
                self.spent += dollars;
            }
        }
        self.offset += whole as u64;
        Ok(self.spent)
    }
}

pub fn spent() -> f64 {
    let Ok(mut file) = std::fs::File::open(path()) else {
        return 0.0;
    };
    let mut meter = METER.lock().unwrap_or_else(|e| e.into_inner());
    meter.follow(&month(), &mut file).unwrap_or(meter.spent)
}

pub fn level(spent: f64, budget: f64) -> u8 {
    match budget {
        _ if budget <= 0.0 => 0,
        _ if spent >= budget => 2,
        _ if spent >= budget * 0.8 => 1,
        _ => 0,
    }
}

pub fn allow(cfg: &Config, model: &ModelRef) -> Result<()> {
    if cfg.budget_stop
        && prices::is_paid(&model.provider)
        && !cfg!(test)
        && level(spent(), cfg.budget) == 2
    {
        bail!(
            "This month's ${} for API keys is used up. Raise the limit in Settings, under Usage, or pick a free or local model",
            cfg.budget
        );
    }
    Ok(())
}

pub fn read() -> Result<Value> {
    let text = match std::fs::read_to_string(path()) {
        Ok(text) => text,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => String::new(),
        Err(error) => return Err(error.into()),
    };
    let cfg = Config::load()?;
    let mut sum = tally(&text, &month(), day);
    sum["budget"] = json!(cfg.budget);
    sum["stop"] = json!(cfg.budget_stop);
    Ok(sum)
}

#[derive(Default)]
struct Day {
    parts: [u64; 4],
    cost: f64,
}

fn tally(text: &str, month: &str, day: impl Fn(i64) -> Option<String>) -> Value {
    let mut days: BTreeMap<String, Day> = BTreeMap::new();
    let mut models: BTreeMap<String, (u64, Option<f64>)> = BTreeMap::new();
    let mut monthly: BTreeMap<String, f64> = BTreeMap::new();
    let mut unknown = BTreeSet::new();
    for line in text.lines() {
        let Ok(line) = serde_json::from_str::<Line>(line) else {
            continue;
        };
        let Some(day) = day(line.t) else { continue };
        let now = day.starts_with(month);
        let sum = days.entry(day).or_default();
        for (at, part) in [line.i, line.o, line.c, 1].into_iter().enumerate() {
            sum.parts[at] += part;
        }
        let model = models.entry(line.m.clone()).or_default();
        model.0 += line.i + line.o;
        match line.cost() {
            Cost::Dollars(dollars) => {
                sum.cost += dollars;
                *model.1.get_or_insert(0.0) += dollars;
                if now {
                    *monthly.entry(line.m).or_default() += dollars;
                }
            }
            Cost::Unknown if now => {
                unknown.insert(line.m.clone());
            }
            _ => {}
        }
    }
    let mut models: Vec<_> = models.into_iter().collect();
    models.sort_by_key(|(_, (tokens, _))| std::cmp::Reverse(*tokens));
    let mut monthly: Vec<_> = monthly.into_iter().collect();
    monthly.sort_by(|a, b| b.1.total_cmp(&a.1));
    json!({
        "days": days.iter().map(|(day, Day { parts: [input, output, cached, replies], cost })| json!({
            "day": day, "input": input, "output": output, "cached": cached, "replies": replies, "cost": cost
        })).collect::<Vec<_>>(),
        "models": models.iter().map(|(model, (tokens, cost))| json!({
            "model": model, "tokens": tokens, "cost": cost
        })).collect::<Vec<_>>(),
        "spent": monthly.iter().fold(0.0, |all, (_, cost)| all + cost),
        "bills": monthly.iter().map(|(model, cost)| json!({
            "model": model, "cost": cost
        })).collect::<Vec<_>>(),
        "unknown": unknown,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn adds_up_the_tokens_of_each_day() {
        let text = [
            r#"{"t":1,"m":"mine/a","i":10,"o":5,"c":100}"#,
            r#"{"t":1,"m":"mine/b","i":1,"o":1,"c":0}"#,
            "broken",
            r#"{"t":2,"m":"mine/b","i":40,"o":2,"c":7}"#,
        ]
        .join("\n");
        let sum = tally(&text, "day2", |t| Some(format!("day{t}")));
        assert_eq!(
            sum["days"][0],
            json!({"day": "day1", "input": 11, "output": 6, "cached": 100, "replies": 2, "cost": 0.0})
        );
        assert_eq!(sum["days"][1]["input"], 40);
        assert_eq!(sum["models"][0]["tokens"], 44);
    }

    const PAID: &str = r#"{"t":1,"m":"anthropic/claude-opus-5-6","i":1000000,"o":0,"c":0}
{"t":2,"m":"anthropic/claude-opus-5-6","i":1000000,"o":100000,"c":0,"w":1000000}
{"t":2,"m":"openai/x","i":5,"o":5,"c":0,"d":0.5}
{"t":2,"m":"openai/new","i":5,"o":5,"c":0}
{"t":2,"m":"mine/llama","i":5,"o":5,"c":0}
"#;

    #[test]
    fn only_api_keys_cost_money_and_only_this_month_counts() {
        let sum = tally(PAID, "day2", |t| Some(format!("day{t}")));
        assert!((sum["spent"].as_f64().unwrap() - 7.5).abs() < 1e-9, "{sum}");
        assert_eq!(sum["bills"][0]["cost"], 7.0);
        assert_eq!(sum["bills"].as_array().unwrap().len(), 2);
        assert_eq!(sum["days"][0]["cost"], 4.0);
        assert_eq!(sum["unknown"].as_array().unwrap().len(), 1);
        let own = |name: &str| {
            let models = sum["models"].as_array().unwrap();
            let found = models
                .iter()
                .find(|m| m["model"].as_str().unwrap().starts_with(name));
            found.unwrap()["cost"].clone()
        };
        assert!(own("mine/").is_null());
    }

    #[test]
    fn the_meter_reads_only_what_is_new() {
        let month = day(1).unwrap()[..7].to_string();
        let mut file = std::io::Cursor::new(PAID.as_bytes().to_vec());
        let mut meter = Meter::default();
        assert!((meter.follow(&month, &mut file).unwrap() - 11.5).abs() < 1e-9);
        let more = r#"{"t":3,"m":"openai/x","i":1,"o":1,"c":0,"d":1.0}"#;
        file.get_mut().extend_from_slice(more.as_bytes());
        assert!((meter.follow(&month, &mut file).unwrap() - 11.5).abs() < 1e-9);
        file.get_mut().push(b'\n');
        assert!((meter.follow(&month, &mut file).unwrap() - 12.5).abs() < 1e-9);
        assert_eq!(meter.follow("2999-01", &mut file).unwrap(), 0.0);
    }

    #[test]
    fn warns_before_the_limit_and_at_it() {
        assert_eq!([7.9, 8.0, 10.0].map(|s| level(s, 10.0)), [0, 1, 2]);
        assert_eq!(level(99.0, 0.0), 0);
    }
}
