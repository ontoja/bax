use crate::config::home;
use anyhow::{Context, Result, bail};
use serde::{Deserialize, Serialize};
use std::path::{Path, PathBuf};
use std::process::Command;

#[derive(Serialize, Deserialize, Clone, Debug, PartialEq)]
pub struct Worktree {
    pub root: PathBuf,
    pub path: PathBuf,
    pub branch: String,
}

fn git(cwd: &Path, args: &[&str]) -> Result<String> {
    let output = Command::new("git").arg("-C").arg(cwd).args(args).output()?;
    if !output.status.success() {
        let error = String::from_utf8_lossy(&output.stderr);
        bail!("{}", error.trim().trim_start_matches("fatal: "));
    }
    Ok(String::from_utf8_lossy(&output.stdout)
        .trim_end()
        .to_string())
}

fn slug(text: &str) -> String {
    let mut out = String::new();
    for c in text.to_lowercase().chars() {
        let c = match c {
            'ą' => 'a',
            'ć' => 'c',
            'ę' => 'e',
            'ł' => 'l',
            'ń' => 'n',
            'ó' => 'o',
            'ś' => 's',
            'ź' | 'ż' => 'z',
            c if c.is_ascii_alphanumeric() => c,
            _ => '-',
        };
        if c != '-' || !out.is_empty() && !out.ends_with('-') {
            out.push(c);
        }
        if out.len() >= 28 {
            break;
        }
    }
    let out = out.trim_matches('-');
    if out.is_empty() { "work" } else { out }.to_string()
}

pub fn make(cwd: &Path, about: &str) -> Result<(PathBuf, Worktree)> {
    let cwd = cwd.canonicalize()?;
    let root = git(&cwd, &["rev-parse", "--show-toplevel"])
        .context("a separate copy needs a git repository")?;
    let root = PathBuf::from(root);
    git(&root, &["rev-parse", "--verify", "HEAD"])
        .context("make a first commit, then a separate copy can start from it")?;
    let inside = cwd.strip_prefix(&root).unwrap_or(Path::new("")).to_owned();
    let tail = &uuid::Uuid::new_v4().simple().to_string()[..4];
    let name = format!("{}-{tail}", slug(about));
    let repo = root.file_name().unwrap_or_default().to_string_lossy();
    let folder = home().join("worktrees");
    std::fs::create_dir_all(&folder)?;
    let path = folder
        .canonicalize()?
        .join(format!("{}-{name}", slug(&repo)));
    let branch = format!("bax/{name}");
    let target = path.to_string_lossy().into_owned();
    git(&root, &["worktree", "add", "-b", &branch, &target, "HEAD"])?;
    let work = path.join(inside);
    let start = if work.is_dir() { work } else { path.clone() };
    Ok((start, Worktree { root, path, branch }))
}

pub fn clean(tree: &Worktree) -> bool {
    git(&tree.path, &["status", "--porcelain"]).is_ok_and(|t| t.is_empty())
}

pub fn undo(tree: &Worktree) -> Result<()> {
    git(
        &tree.root,
        &["worktree", "remove", &tree.path.to_string_lossy()],
    )?;
    git(&tree.root, &["branch", "-d", &tree.branch])?;
    Ok(())
}

pub fn end(root: &Path, branch: &str) -> Result<bool> {
    if !branch.starts_with("bax/") {
        bail!("not a branch bax made");
    }
    git(root, &["worktree", "prune"])?;
    Ok(git(root, &["branch", "-d", branch]).is_ok())
}

pub fn section(tree: &Worktree) -> String {
    format!(
        "You work in a separate git worktree on the branch {}, made for this conversation. The user's own copy of the repository is {} and must stay as it is. Commit your work here when it is done, so it is not lost. Bring it into the user's copy, by merging the branch there, only when the user asks for it. Files that git ignores, such as .env or installed packages, are not in the worktree: install what you need again.",
        tree.branch,
        tree.root.display()
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn names_are_short_and_plain() {
        assert_eq!(slug("Popraw żółty koszyk!"), "popraw-zolty-koszyk");
        assert_eq!(slug("  ??? "), "work");
        assert!(slug(&"ab ".repeat(40)).len() <= 28);
    }
}
