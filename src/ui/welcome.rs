use super::text::{Row, bold, cut, dim, wrap};
use crate::config::Config;
use crate::provider::{self, BUILTIN, Builtin};
use ratatui::text::{Line, Span};

pub const PAGES: usize = 3;
pub const CONNECT: usize = 1;

const ABOUT: [(&str, &str); 5] = [
    (
        "Works for you",
        "I read and edit files and run commands in the folder you start me in.",
    ),
    (
        "Any model",
        "I use your API keys, free providers, or a model on this Mac. Switch in the middle of a conversation.",
    ),
    (
        "Remembers",
        "I keep a second brain: plain Markdown notes with decisions and fixes. I can use your own notes folder too.",
    ),
    (
        "You decide",
        "I ask before I change a file or run a command. Shift+Tab changes how much I may do.",
    ),
    (
        "Private",
        "Notes, conversations and settings stay on this computer in ~/.bax. The model you pick receives what it needs to answer.",
    ),
];

const COMMANDS: [(&str, &str); 14] = [
    ("/model", "switch model"),
    ("/login", "add an API key"),
    ("/diff", "see everything I changed"),
    ("/settings", "layout, mascot, mode and more"),
    ("/brain connect <folder>", "use the notes you already have"),
    ("/remember <text>", "save something in the brain"),
    ("/migrate", "import CLAUDE.md, AGENTS.md and commands"),
    ("/resume", "open an earlier conversation"),
    ("/help", "all commands and keys"),
    ("shift+tab", "how much I may do without asking"),
    ("esc", "stop the current task"),
    ("ctrl+c twice", "quit"),
    ("bax -c", "continue the latest conversation"),
    ("bax -onboarding", "show this again"),
];

#[derive(Default)]
pub struct Welcome {
    pub page: usize,
    pub selected: usize,
}

impl Welcome {
    pub fn turn(&mut self, page: usize) {
        self.page = page.min(PAGES - 1);
        self.selected = 0;
    }

    pub fn step(&mut self, down: bool) {
        self.selected = match (self.page, down) {
            (CONNECT, true) => (self.selected + 1) % BUILTIN.len(),
            (CONNECT, false) => (self.selected + BUILTIN.len() - 1) % BUILTIN.len(),
            (_, true) => self.selected + 1,
            (_, false) => self.selected.saturating_sub(1),
        };
    }

    pub fn provider(&self) -> Option<&'static Builtin> {
        (self.page == CONNECT).then(|| &BUILTIN[self.selected])
    }

    pub fn lines(&mut self, cfg: &Config, width: usize, height: usize) -> Vec<Line<'static>> {
        let (title, body, note) = match self.page {
            0 => (
                "Hi, I'm bax, an agent that lives in your terminal",
                about(width),
                None,
            ),
            CONNECT => (
                "Connect a model, one is enough",
                self.providers(cfg),
                Some(self.action(cfg)),
            ),
            _ => ("What you can type", commands(), None),
        };
        let mut head = vec![Line::from(Span::styled(title, bold())), Line::default()];
        let mut foot = vec![Line::default()];
        foot.extend(note.map(Line::from));
        let next = match self.page {
            CONNECT => "→ next",
            p if p + 1 == PAGES => "enter start",
            _ => "enter next",
        };
        let back = if self.page > 0 { " · ← back" } else { "" };
        let keys = format!("{} of {PAGES} · {next}{back} · esc skip", self.page + 1);
        foot.push(Line::from(Span::styled(keys, dim())));

        let room = height.saturating_sub(head.len() + foot.len()).max(1);
        let last = body.len().saturating_sub(room);
        let start = if self.page == CONNECT {
            self.selected.saturating_sub(room / 2).min(last)
        } else {
            self.selected = self.selected.min(last);
            self.selected
        };
        head.extend(body.into_iter().skip(start).take(room));
        head.append(&mut foot);
        head.iter().map(|line| cut(line, width)).collect()
    }

    fn providers(&self, cfg: &Config) -> Vec<Line<'static>> {
        BUILTIN
            .iter()
            .enumerate()
            .map(|(index, item)| {
                let active = index == self.selected;
                let state = match (item.kind, provider::is_ready(cfg, item.name)) {
                    (_, true) => "API key, added",
                    (_, false) => "API key, missing",
                };
                let page = item.signup.trim_start_matches("https://");
                Line::from(vec![
                    Span::raw(if active { "› " } else { "  " }),
                    Span::styled(
                        format!("{:<12}", item.name),
                        if active { bold() } else { Default::default() },
                    ),
                    Span::styled(format!("{state:<25}{page}"), dim()),
                ])
            })
            .collect()
    }

    fn action(&self, cfg: &Config) -> &'static str {
        let item = &BUILTIN[self.selected];
        match (item.kind, provider::is_ready(cfg, item.name)) {
            (_, true) => "enter use it · o open the page",
            _ => "o open the page to sign up and get a key · enter paste the key",
        }
    }
}

fn about(width: usize) -> Vec<Line<'static>> {
    ABOUT
        .iter()
        .flat_map(|(name, text)| {
            let row = Line::from(vec![
                Span::styled(format!("{name:<15}"), bold()),
                Span::styled(*text, dim()),
            ]);
            wrap(&Row::new(row).hang(15), width)
        })
        .collect()
}

fn commands() -> Vec<Line<'static>> {
    COMMANDS
        .iter()
        .map(|(name, text)| {
            Line::from(vec![
                Span::raw(format!("{name:<25}")),
                Span::styled(*text, dim()),
            ])
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_page_fits_a_small_terminal() {
        let cfg = Config::default();
        let mut welcome = Welcome::default();
        for page in 0..PAGES {
            for (width, height) in [(75, 18), (40, 10), (16, 5)] {
                welcome.turn(page);
                for _ in 0..30 {
                    let lines = welcome.lines(&cfg, width, height);
                    assert!(
                        lines.len() <= height.max(6),
                        "page {page} at {width}x{height}"
                    );
                    if page == CONNECT {
                        let name = welcome.provider().unwrap().name;
                        assert!(
                            lines
                                .iter()
                                .any(|l| l.to_string().contains(&format!("› {name}")))
                        );
                    }
                    welcome.step(true);
                }
            }
        }
    }

    #[test]
    fn every_provider_has_a_page() {
        assert!(BUILTIN.iter().all(|b| b.signup.starts_with("https://")));
    }
}
