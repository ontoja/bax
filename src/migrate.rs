use crate::commands::markdown_files;
use crate::config::{home, show_path};
use anyhow::Result;
use std::path::{Path, PathBuf};

const PROJECT_FILES: [&str; 4] = ["CLAUDE.md", "CLAUDE.local.md", "AGENTS.md", "GEMINI.md"];

pub fn run(cwd: &Path) -> Result<Vec<String>> {
    let user = dirs::home_dir().unwrap_or_default();
    let mut report = Vec::new();
    let project: Vec<PathBuf> = PROJECT_FILES.iter().map(|f| cwd.join(f)).collect();
    let global = [
        user.join(".claude/CLAUDE.md"),
        user.join(".codex/AGENTS.md"),
        user.join(".gemini/GEMINI.md"),
    ];
    if cwd != home() {
        merge(&project, &cwd.join("BAX.md"), &mut report)?;
    }
    merge(&global, &home().join("BAX.md"), &mut report)?;
    copy_commands(
        &cwd.join(".claude/commands"),
        &cwd.join(".bax/commands"),
        &mut report,
    )?;
    copy_commands(
        &user.join(".claude/commands"),
        &home().join("commands"),
        &mut report,
    )?;
    for (from, to) in [
        (cwd.join(".claude/skills"), cwd.join(".bax/skills")),
        (user.join(".claude/skills"), crate::skills::global()),
    ] {
        for name in crate::skills::import(&from, &to)? {
            report.push(format!("skill {name} -> {}", show_path(&to.join(&name))));
        }
    }
    if report.is_empty() {
        report.push(
            "Nothing to migrate: no new CLAUDE.md, AGENTS.md, GEMINI.md, commands or skills found."
                .into(),
        );
    }
    Ok(report)
}

fn merge(sources: &[PathBuf], target: &Path, report: &mut Vec<String>) -> Result<()> {
    let mut text = std::fs::read_to_string(target).unwrap_or_default();
    let mut bodies: Vec<String> = Vec::new();
    let mut changed = false;
    for source in sources {
        let Ok(content) = std::fs::read_to_string(source) else {
            continue;
        };
        let body = content.trim().to_string();
        let marker = format!("<!-- migrated from {} -->", show_path(source));
        if body.is_empty()
            || text.contains(&marker)
            || text.contains(&body)
            || bodies.contains(&body)
        {
            continue;
        }
        if !text.is_empty() {
            text = format!("{}\n\n", text.trim_end());
        }
        text.push_str(&format!("{marker}\n{body}\n"));
        report.push(format!("{} -> {}", show_path(source), show_path(target)));
        for line in body.lines().filter(|l| l.trim_start().starts_with('@')) {
            report.push(format!("  not followed: import {}", line.trim()));
        }
        bodies.push(body);
        changed = true;
    }
    if changed {
        if let Some(parent) = target.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::write(target, text)?;
    }
    Ok(())
}

fn copy_commands(from: &Path, to: &Path, report: &mut Vec<String>) -> Result<()> {
    for source in markdown_files(from) {
        let target = to.join(source.strip_prefix(from)?);
        if target.exists() {
            continue;
        }
        if let Some(parent) = target.parent() {
            std::fs::create_dir_all(parent)?;
        }
        std::fs::copy(&source, &target)?;
        report.push(format!("{} -> {}", show_path(&source), show_path(&target)));
    }
    Ok(())
}
