use crate::config::{home, write_private};
use anyhow::{Context, Result, bail};
use chrono::{
    DateTime, Datelike, Days, Local, NaiveDate, NaiveTime, TimeDelta, TimeZone, Timelike,
};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard};

static GATE: Mutex<()> = Mutex::new(());
const LATE: TimeDelta = TimeDelta::days(7);

#[derive(Serialize, Deserialize, Clone, Copy, Debug, Default, PartialEq)]
#[serde(rename_all = "lowercase")]
pub enum Repeat {
    Once,
    Hourly,
    #[default]
    Daily,
    Weekdays,
    Weekly,
}

#[derive(Serialize, Deserialize, Clone, Debug, Default)]
#[serde(default)]
pub struct Task {
    pub id: String,
    pub name: String,
    pub prompt: String,
    pub repeat: Repeat,
    pub time: String,
    pub date: Option<String>,
    pub day: u32,
    pub chat: bool,
    pub cwd: String,
    pub worktree: bool,
    pub project: Option<String>,
    pub model: String,
    pub effort: String,
    pub mode: String,
    pub on: bool,
    pub last: i64,
    pub session: Option<String>,
    pub ran: Option<i64>,
    pub problem: Option<String>,
}

impl Task {
    fn next(&self, after: DateTime<Local>) -> Option<DateTime<Local>> {
        let time = NaiveTime::parse_from_str(&self.time, "%H:%M").ok()?;
        let at = |date: NaiveDate| {
            let wanted = date.and_time(time);
            Local
                .from_local_datetime(&wanted)
                .earliest()
                .or_else(|| {
                    Local
                        .from_local_datetime(&(wanted + TimeDelta::hours(1)))
                        .earliest()
                })
                .filter(|t| *t > after)
        };
        match self.repeat {
            Repeat::Once => at(NaiveDate::parse_from_str(self.date.as_deref()?, "%Y-%m-%d").ok()?),
            Repeat::Hourly => {
                let shift = i64::from(time.minute()) - i64::from(after.minute());
                let start = after.with_second(0)?.with_nanosecond(0)? + TimeDelta::minutes(shift);
                (0..=2)
                    .map(|h| start + TimeDelta::hours(h))
                    .find(|t| *t > after)
            }
            _ => (0..=8)
                .filter_map(|n| after.date_naive().checked_add_days(Days::new(n)))
                .filter(|date| {
                    let day = date.weekday().num_days_from_monday();
                    match self.repeat {
                        Repeat::Weekdays => day < 5,
                        Repeat::Weekly => day == self.day,
                        _ => true,
                    }
                })
                .find_map(at),
        }
    }

    fn since(&self) -> DateTime<Local> {
        Local
            .timestamp_opt(self.last, 0)
            .earliest()
            .unwrap_or_else(Local::now)
    }

    fn json(&self) -> Value {
        let mut out = json!(self);
        let next = self.next(self.since().max(Local::now()));
        out["next"] = json!(next.filter(|_| self.on).map(|t| t.timestamp()));
        out
    }

    pub fn params(&self) -> Value {
        json!({"text": self.prompt, "title": self.name, "chat": self.chat, "cwd": self.cwd,
            "worktree": self.worktree, "project": self.project, "model": self.model,
            "effort": self.effort, "mode": self.mode, "announce": true})
    }
}

fn file() -> PathBuf {
    home().join("tasks.json")
}

fn gate() -> MutexGuard<'static, ()> {
    GATE.lock().unwrap_or_else(|e| e.into_inner())
}

fn read() -> Result<Vec<Task>> {
    match std::fs::read_to_string(file()) {
        Ok(text) => serde_json::from_str(&text).context("cannot read tasks.json"),
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => Ok(Vec::new()),
        Err(e) => Err(e.into()),
    }
}

fn write(list: &[Task]) -> Result<()> {
    write_private(&file(), &serde_json::to_string_pretty(list)?)
}

fn shown(list: &[Task]) -> Value {
    json!(list.iter().map(Task::json).collect::<Vec<_>>())
}

pub fn list() -> Result<Value> {
    let _held = gate();
    Ok(shown(&read()?))
}

pub fn save(params: &Value) -> Result<Value> {
    let mut task: Task = serde_json::from_value(params.clone())?;
    task.name = crate::types::clip(task.name.trim(), 80);
    if task.name.is_empty() || task.prompt.trim().is_empty() {
        bail!("give the task a name and say what bax should do");
    }
    if task.model.is_empty() {
        bail!("choose a model");
    }
    if !task.chat && !std::path::Path::new(&task.cwd).is_dir() {
        bail!("choose the folder to work in");
    }
    let now = Local::now();
    task.last = now.timestamp();
    task.problem = None;
    if task.next(now).is_none() {
        bail!("that time has already passed");
    }
    let _held = gate();
    let mut list = read()?;
    match list
        .iter_mut()
        .find(|t| !task.id.is_empty() && t.id == task.id)
    {
        Some(old) => {
            (task.session, task.ran) = (old.session.clone(), old.ran);
            *old = task;
        }
        None => {
            task.id = uuid::Uuid::new_v4().simple().to_string()[..10].to_string();
            list.push(task);
        }
    }
    write(&list)?;
    Ok(shown(&list))
}

pub fn change(id: &str, on: Option<bool>) -> Result<Value> {
    let _held = gate();
    let mut list = read()?;
    match on {
        None => list.retain(|t| t.id != id),
        Some(on) => {
            let task = list.iter_mut().find(|t| t.id == id).context("no task")?;
            task.last = Local::now().timestamp();
            if on && task.next(Local::now()).is_none() {
                bail!("that time has already passed. Edit the task to choose another one");
            }
            (task.on, task.problem) = (on, None);
        }
    }
    write(&list)?;
    Ok(shown(&list))
}

pub fn one(id: &str) -> Result<Task> {
    let _held = gate();
    let list = read()?;
    list.into_iter().find(|t| t.id == id).context("no task")
}

fn pick(list: &mut [Task], now: DateTime<Local>) -> Vec<Task> {
    let mut due = Vec::new();
    for task in list.iter_mut().filter(|t| t.on) {
        let Some(at) = task.next(task.since()).filter(|at| *at <= now) else {
            continue;
        };
        task.last = now.timestamp();
        let once = task.repeat == Repeat::Once;
        task.on = !once;
        if once && now - at > LATE {
            task.problem = Some("bax was not open at that time".into());
        } else {
            due.push(task.clone());
        }
    }
    due
}

pub fn due() -> Result<Vec<Task>> {
    let _held = gate();
    let mut list = read()?;
    let before = json!(list);
    let due = pick(&mut list, Local::now());
    if before != json!(list) {
        write(&list)?;
    }
    Ok(due)
}

pub fn ran(id: &str, outcome: &Result<String>) -> Result<()> {
    let _held = gate();
    let mut list = read()?;
    if let Some(task) = list.iter_mut().find(|t| t.id == id) {
        task.ran = Some(Local::now().timestamp());
        match outcome {
            Ok(session) => (task.session, task.problem) = (Some(session.clone()), None),
            Err(error) => task.problem = Some(format!("{error:#}")),
        }
    }
    write(&list)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn at(text: &str) -> DateTime<Local> {
        let naive = chrono::NaiveDateTime::parse_from_str(text, "%Y-%m-%d %H:%M").unwrap();
        Local.from_local_datetime(&naive).unwrap()
    }

    fn task(repeat: Repeat, time: &str) -> Task {
        Task {
            repeat,
            time: time.into(),
            on: true,
            ..Task::default()
        }
    }

    #[test]
    fn finds_the_next_time() {
        let next = |t: &Task, after: &str| {
            let found = t.next(at(after));
            found.map(|t| t.format("%Y-%m-%d %H:%M").to_string())
        };
        let daily = task(Repeat::Daily, "09:00");
        assert_eq!(
            next(&daily, "2026-12-30 08:59").unwrap(),
            "2026-12-30 09:00"
        );
        assert_eq!(
            next(&daily, "2026-12-30 09:00").unwrap(),
            "2026-12-31 09:00"
        );
        let weekdays = task(Repeat::Weekdays, "09:00");
        assert_eq!(
            next(&weekdays, "2027-01-01 10:00").unwrap(),
            "2027-01-04 09:00"
        );
        let mut weekly = task(Repeat::Weekly, "18:30");
        weekly.day = 2;
        assert_eq!(
            next(&weekly, "2026-12-30 19:00").unwrap(),
            "2027-01-06 18:30"
        );
        let hourly = task(Repeat::Hourly, "00:15");
        assert_eq!(
            next(&hourly, "2026-12-30 10:15").unwrap(),
            "2026-12-30 11:15"
        );
        assert_eq!(
            next(&hourly, "2026-12-30 10:40").unwrap(),
            "2026-12-30 11:15"
        );
        assert_eq!(
            next(&hourly, "2026-12-30 10:05").unwrap(),
            "2026-12-30 10:15"
        );
        let mut once = task(Repeat::Once, "12:00");
        once.date = Some("2026-12-31".into());
        assert_eq!(next(&once, "2026-12-30 10:00").unwrap(), "2026-12-31 12:00");
        assert_eq!(next(&once, "2026-12-31 12:00"), None);
    }

    #[test]
    fn a_missed_time_runs_once() {
        let mut daily = task(Repeat::Daily, "09:00");
        daily.last = at("2026-12-20 10:00").timestamp();
        let mut old = task(Repeat::Once, "12:00");
        old.date = Some("2026-12-10".into());
        old.last = at("2026-12-09 10:00").timestamp();
        let mut off = daily.clone();
        off.on = false;
        let mut list = [daily, old, off];
        let now = at("2026-12-30 11:00");
        assert_eq!(pick(&mut list, now).len(), 1);
        assert_eq!(pick(&mut list, now).len(), 0);
        assert!(!list[1].on && list[1].problem.is_some());
        assert_eq!(pick(&mut list, at("2026-12-31 09:00")).len(), 1);
    }
}
