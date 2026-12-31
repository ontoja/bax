use crate::config::{home, write_private};
use crate::session::Session;
use anyhow::Result;
use serde::{Deserialize, Serialize};
use std::path::PathBuf;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Kept {
    pub path: PathBuf,
    pub name: String,
    pub old: Option<String>,
    pub new: Option<String>,
}

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
struct Point {
    at: usize,
    files: Vec<Kept>,
}

#[derive(Debug, Default, PartialEq)]
pub struct Plan {
    pub back: Vec<Kept>,
    pub later: Vec<String>,
}

fn file(session: &str) -> Result<PathBuf> {
    Session::file(session)?;
    Ok(home().join("checkpoints").join(format!("{session}.jsonl")))
}

fn load(session: &str) -> Vec<Point> {
    let text = file(session)
        .and_then(|p| Ok(std::fs::read_to_string(p)?))
        .unwrap_or_default();
    text.lines()
        .filter_map(|line| serde_json::from_str(line).ok())
        .collect()
}

fn store(session: &str, points: &[Point]) -> Result<()> {
    let path = file(session)?;
    if points.is_empty() {
        std::fs::remove_file(path).ok();
        return Ok(());
    }
    let lines: Vec<String> = points
        .iter()
        .map(serde_json::to_string)
        .collect::<Result<_, _>>()?;
    write_private(&path, &(lines.join("\n") + "\n"))
}

pub fn note(session: &str, at: usize, files: Vec<Kept>) -> Result<()> {
    if files.is_empty() {
        return Ok(());
    }
    let mut points = load(session);
    points.push(Point { at, files });
    store(session, &points)
}

pub fn drop_last(session: &str) -> Result<()> {
    let mut points = load(session);
    points.pop();
    store(session, &points)
}

pub fn forget(session: &str) {
    store(session, &[]).ok();
}

pub fn plan(session: &str, at: usize) -> Plan {
    sort(&load(session), at, |path| {
        std::fs::read_to_string(path).ok()
    })
}

pub fn edits(session: &str) -> Vec<Kept> {
    merge(&load(session), 0)
}

fn merge(points: &[Point], at: usize) -> Vec<Kept> {
    let mut merged: Vec<Kept> = Vec::new();
    for kept in points.iter().filter(|p| p.at >= at).flat_map(|p| &p.files) {
        match merged.iter_mut().find(|m| m.path == kept.path) {
            Some(known) => known.new = kept.new.clone(),
            None => merged.push(kept.clone()),
        }
    }
    merged
}

fn sort(points: &[Point], at: usize, now: impl Fn(&PathBuf) -> Option<String>) -> Plan {
    let mut plan = Plan::default();
    for kept in merge(points, at) {
        let now = now(&kept.path);
        if now == kept.old {
            continue;
        }
        if now == kept.new {
            plan.back.push(kept);
        } else {
            plan.later.push(kept.name);
        }
    }
    plan
}

pub fn restore(files: &[Kept]) -> Result<()> {
    for kept in files {
        match &kept.old {
            Some(old) => {
                if let Some(parent) = kept.path.parent() {
                    std::fs::create_dir_all(parent)?;
                }
                std::fs::write(&kept.path, old)?;
            }
            None => std::fs::remove_file(&kept.path)?,
        }
    }
    Ok(())
}

pub fn cut(session: &str, at: usize) -> Result<()> {
    let points: Vec<Point> = load(session).into_iter().filter(|p| p.at < at).collect();
    store(session, &points)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn kept(name: &str, old: Option<&str>, new: Option<&str>) -> Kept {
        Kept {
            path: name.into(),
            name: name.into(),
            old: old.map(String::from),
            new: new.map(String::from),
        }
    }

    #[test]
    fn goes_back_over_several_turns_and_leaves_later_edits_alone() {
        let points = [
            Point {
                at: 0,
                files: vec![kept("a", None, Some("1"))],
            },
            Point {
                at: 4,
                files: vec![
                    kept("a", Some("1"), Some("2")),
                    kept("b", Some("x"), Some("y")),
                ],
            },
            Point {
                at: 8,
                files: vec![
                    kept("a", Some("2"), Some("3")),
                    kept("c", None, Some("new")),
                ],
            },
        ];
        let now = |path: &PathBuf| match path.to_str() {
            Some("a") => Some("3".into()),
            Some("b") => Some("mine".into()),
            _ => None,
        };
        let plan = sort(&points, 4, now);
        assert_eq!(plan.back, [kept("a", Some("1"), Some("3"))]);
        assert_eq!(plan.later, ["b"]);
        assert_eq!(sort(&points, 0, now).back[0].old, None);
        assert_eq!(sort(&points, 9, now), Plan::default());
        let whole = merge(&points, 0);
        assert_eq!(whole.len(), 3);
        assert_eq!(whole[0], kept("a", None, Some("3")));
    }
}
