use super::{Model, find};
use crate::config::home;
use serde::Serialize;
use serde_json::{Value, json};
use std::collections::BTreeMap;
use std::path::PathBuf;
use std::sync::LazyLock;

const GB: f64 = 1e9;
const Q4: f64 = 3.82;
const Q8: f64 = 7.16;
const TIERS: [&str; 4] = ["", "Pro", "Max", "Ultra"];

const CHIPS: [(u32, &str, u32, f64, f64); 27] = [
    (1, "", 7, 14.19, 7.92),
    (1, "", 8, 14.15, 7.91),
    (1, "Pro", 14, 35.52, 21.95),
    (1, "Pro", 16, 36.41, 22.34),
    (1, "Max", 24, 54.61, 37.81),
    (1, "Max", 32, 61.19, 40.2),
    (1, "Ultra", 48, 74.93, 55.69),
    (1, "Ultra", 64, 83.73, 59.87),
    (2, "", 10, 21.91, 12.21),
    (2, "Pro", 16, 37.87, 22.7),
    (2, "Pro", 19, 38.86, 23.01),
    (2, "Max", 30, 60.99, 39.97),
    (2, "Max", 38, 65.95, 41.83),
    (2, "Ultra", 60, 88.64, 62.14),
    (2, "Ultra", 76, 94.27, 66.64),
    (3, "", 10, 21.34, 12.27),
    (3, "Pro", 18, 30.74, 17.53),
    (3, "Max", 30, 56.58, 34.3),
    (3, "Max", 40, 66.31, 42.75),
    (3, "Ultra", 80, 92.14, 63.93),
    (4, "", 10, 24.11, 13.54),
    (4, "Pro", 20, 50.74, 30.69),
    (4, "Max", 40, 83.06, 54.05),
    (5, "", 10, 31.88, 18.42),
    (5, "Pro", 20, 66.33, 38.92),
    (5, "Max", 40, 119.92, 72.42),
    (5, "Ultra", 80, 179.1, 119.01),
];
const M6: (u32, &str, u32, f64, f64) = (6, "", 12, 35.74, 21.01);

#[derive(Clone, Debug)]
pub struct Mac {
    pub chip: String,
    pub cores: u32,
    pub memory: u64,
    pub limit: u64,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum Verdict {
    Fast,
    Good,
    Slow,
    Tight,
    No,
}

#[derive(Clone, Copy, Debug, Serialize)]
pub struct Fit {
    pub verdict: Verdict,
    pub speed: f64,
    pub measured: bool,
    pub need: u64,
    pub room: u64,
    pub context: u64,
}

fn sysctl(name: &str) -> Option<Vec<u8>> {
    let name = std::ffi::CString::new(name).ok()?;
    let mut data = vec![0u8; 256];
    let mut size = data.len();
    let code = unsafe {
        libc::sysctlbyname(
            name.as_ptr(),
            data.as_mut_ptr().cast(),
            &mut size,
            std::ptr::null_mut(),
            0,
        )
    };
    data.truncate(size);
    (code == 0).then_some(data)
}

fn number(name: &str) -> u64 {
    let data = sysctl(name).unwrap_or_default();
    let mut bytes = [0u8; 8];
    let size = data.len().min(8);
    bytes[..size].copy_from_slice(&data[..size]);
    u64::from_le_bytes(bytes)
}

fn gpu_cores() -> u32 {
    let out = std::process::Command::new("/usr/sbin/ioreg")
        .args(["-rc", "AGXAccelerator", "-d1"])
        .output();
    let text = out.map(|o| String::from_utf8_lossy(&o.stdout).into_owned());
    text.unwrap_or_default()
        .lines()
        .find_map(|l| l.split_once("\"gpu-core-count\" = ")?.1.trim().parse().ok())
        .unwrap_or(0)
}

static HERE: LazyLock<Mac> = LazyLock::new(|| {
    #[cfg(debug_assertions)]
    if let Ok(text) = std::env::var("BAX_MAC") {
        let parts: Vec<&str> = text.split(',').collect();
        if let [chip, cores, memory] = parts[..] {
            return Mac {
                chip: chip.into(),
                cores: cores.parse().unwrap_or(0),
                memory: memory.parse::<u64>().unwrap_or(0) << 30,
                limit: 0,
            };
        }
    }
    let chip = sysctl("machdep.cpu.brand_string").unwrap_or_default();
    Mac {
        chip: String::from_utf8_lossy(&chip)
            .trim_end_matches('\0')
            .to_string(),
        cores: gpu_cores(),
        memory: number("hw.memsize"),
        limit: number("iogpu.wired_limit_mb") << 20,
    }
});

impl Mac {
    pub fn here() -> &'static Mac {
        &HERE
    }

    pub fn supported(&self) -> bool {
        cfg!(target_os = "macos") && self.chip.starts_with("Apple M")
    }

    pub fn room(&self) -> u64 {
        match (self.limit, self.memory >> 30) {
            (0, 0..=36) => self.memory / 3 * 2,
            (0, _) => self.memory / 4 * 3,
            (limit, _) => limit.min(self.memory),
        }
    }

    pub fn json(&self) -> Value {
        json!({"chip": self.chip, "memory": self.memory, "room": self.room(), "supported": self.supported()})
    }

    fn pace(&self) -> (f64, f64) {
        let name = self.chip.trim_start_matches("Apple M");
        let (generation, tier) = name.split_once(' ').unwrap_or((name, ""));
        let generation: u32 = generation.parse().unwrap_or(1);
        let tier = TIERS.iter().find(|t| **t == tier).unwrap_or(&"");
        let same = CHIPS.iter().chain([&M6]).filter(|c| c.1 == *tier);
        let best = same.min_by_key(|c| {
            let newer = if c.0 > generation { 100 } else { 0 };
            (generation.abs_diff(c.0) + newer, c.2.abs_diff(self.cores))
        });
        best.map_or((14.0, 7.9), |c| (c.3, c.4))
    }

    pub fn speed(&self, weights: u64, active: Option<f64>) -> f64 {
        let (small, large) = self.pace();
        let per_gb = (1.0 / large - 1.0 / small) / (Q8 - Q4);
        let fixed = 1.0 / small - Q4 * per_gb;
        let share = active.map_or(1.0, |a| (a * 1.6).min(1.0));
        1.0 / (fixed + weights as f64 / GB * share * per_gb)
    }

    pub fn fit(&self, model: &Model) -> Fit {
        let size = model.size;
        let weights = size.weights() as f64;
        let eyes = size.eyes.as_ref().map_or(0, |e| e.bytes) as f64;
        let word = 58_000.0 * (weights / GB).max(1.0).sqrt();
        let base = weights * 1.05 + eyes + 0.6 * GB;
        let room = self.room();
        let least = size.context.min(8192);
        let need = (base + word * least as f64) as u64;
        let most = match self.memory >> 30 {
            0..=18 => 24_576,
            19..=36 => 32_768,
            37..=64 => 65_536,
            _ => 131_072,
        };
        let spare = ((room as f64 * 0.95 - base) / word).max(0.0) as u64;
        let context = (spare.min(most) / 1024 * 1024).max(least).min(size.context);
        let speed = self.speed(size.weights(), size.active);
        let verdict = if need > room || !self.supported() {
            Verdict::No
        } else if need as f64 > room as f64 * 0.85 {
            Verdict::Tight
        } else {
            grade(speed)
        };
        Fit {
            verdict,
            speed,
            measured: false,
            need,
            room,
            context,
        }
    }
}

fn grade(speed: f64) -> Verdict {
    match speed {
        s if s >= 30.0 => Verdict::Fast,
        s if s >= 12.0 => Verdict::Good,
        _ => Verdict::Slow,
    }
}

pub fn check(model: &Model) -> Fit {
    let mut fit = Mac::here().fit(model);
    if let Some(speed) = speeds().get(&model.id()) {
        fit.speed = *speed;
        fit.measured = true;
        if !matches!(fit.verdict, Verdict::Tight | Verdict::No) {
            fit.verdict = grade(*speed);
        }
    }
    fit
}

fn speeds_file() -> PathBuf {
    home().join("models").join("speeds.json")
}

fn speeds() -> BTreeMap<String, f64> {
    let text = std::fs::read_to_string(speeds_file()).unwrap_or_default();
    serde_json::from_str(&text).unwrap_or_default()
}

pub fn record(id: &str, timings: &Value) {
    let (Some(speed), Some(words)) = (
        timings["predicted_per_second"].as_f64(),
        timings["predicted_n"].as_u64(),
    ) else {
        return;
    };
    if words < 24 || find(id).is_none() {
        return;
    }
    let mut all = speeds();
    all.insert(id.to_string(), (speed * 10.0).round() / 10.0);
    if let Ok(text) = serde_json::to_string(&all) {
        crate::config::write_private(&speeds_file(), &text).ok();
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn mac(chip: &str, cores: u32, memory: u64) -> Mac {
        Mac {
            chip: chip.into(),
            cores,
            memory: memory << 30,
            limit: 0,
        }
    }

    #[test]
    fn every_mac_gets_its_own_answer() {
        let verdict = |mac: &Mac, id: &str| mac.fit(&find(id).unwrap()).verdict;
        let small = mac("Apple M4", 10, 16);
        let studio = mac("Apple M3 Ultra", 80, 256);
        assert_eq!(verdict(&small, "qwen3.5-9b"), Verdict::Good);
        assert_eq!(verdict(&small, "gemma4-31b"), Verdict::No);
        assert_eq!(verdict(&studio, "gemma4-31b"), Verdict::Fast);
        assert_eq!(verdict(&studio, "gpt-oss-120b"), Verdict::Fast);
        assert_eq!(verdict(&studio, "deepseek-r1-671b"), Verdict::No);
        assert_eq!(verdict(&mac("Apple M1", 8, 8), "qwen3.5-9b"), Verdict::No);
        let intel = mac("Intel(R) Core(TM) i7", 0, 64);
        assert_eq!(verdict(&intel, "llama3.2-1b"), Verdict::No);
    }

    #[test]
    fn the_estimate_matches_a_measured_model() {
        let speed = mac("Apple M4", 10, 16).speed(5_680_522_464, None);
        assert!((speed - 18.1).abs() < 2.0, "{speed}");
        let unknown = mac("Apple M9 Max", 40, 128).speed(5_680_522_464, None);
        let known = mac("Apple M5 Max", 40, 128).speed(5_680_522_464, None);
        assert_eq!(unknown, known);
    }

    #[test]
    fn the_context_stays_inside_the_memory() {
        let mac = mac("Apple M4", 10, 16);
        let context = |id: &str| mac.fit(&find(id).unwrap()).context;
        assert_eq!(context("qwen3.5-4b"), 24_576);
        assert!(context("phi4-14b") >= 8192);
        assert_eq!(context("bielik-1.5b"), 8192);
    }
}
