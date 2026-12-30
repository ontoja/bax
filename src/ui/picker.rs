use super::text::{bold, dim};
use ratatui::text::{Line, Span};

#[derive(Clone, Debug, PartialEq)]
pub enum Purpose {
    Model,
    Resume,
    Settings,
    Effort,
    Mode,
    Login,
}

#[derive(Clone, Debug)]
pub struct Item {
    pub label: String,
    pub hint: String,
    pub value: String,
}

impl Item {
    pub fn new(
        label: impl Into<String>,
        hint: impl Into<String>,
        value: impl Into<String>,
    ) -> Item {
        Item {
            label: label.into(),
            hint: hint.into(),
            value: value.into(),
        }
    }
}

pub struct Picker {
    pub purpose: Purpose,
    pub title: String,
    pub items: Vec<Item>,
    pub query: String,
    pub selected: usize,
}

impl Picker {
    pub fn new(purpose: Purpose, title: &str, items: Vec<Item>) -> Picker {
        Picker {
            purpose,
            title: title.into(),
            items,
            query: String::new(),
            selected: 0,
        }
    }

    pub fn matches(&self) -> Vec<&Item> {
        let words: Vec<String> = self
            .query
            .to_lowercase()
            .split_whitespace()
            .map(str::to_string)
            .collect();
        self.items
            .iter()
            .filter(|i| {
                let text = format!("{} {}", i.label, i.hint).to_lowercase();
                words.iter().all(|w| text.contains(w))
            })
            .collect()
    }

    pub fn current(&self) -> Option<Item> {
        self.matches().get(self.selected).map(|i| (*i).clone())
    }

    pub fn step(&mut self, by: isize) {
        let count = self.matches().len();
        if count > 0 {
            self.selected = (self.selected as isize + by).rem_euclid(count as isize) as usize;
        }
    }

    pub fn select(&mut self, value: &str) {
        self.selected = self
            .matches()
            .iter()
            .position(|i| i.value == value)
            .unwrap_or(0);
    }

    pub fn lines(&self, height: usize) -> Vec<Line<'static>> {
        let mut out = vec![Line::from(vec![
            Span::styled(self.title.clone(), bold()),
            Span::styled(
                if self.query.is_empty() {
                    "  type to filter".to_string()
                } else {
                    format!("  {}", self.query)
                },
                dim(),
            ),
        ])];
        let items = self.matches();
        let room = height.saturating_sub(2).max(1);
        let start = self
            .selected
            .saturating_sub(room / 2)
            .min(items.len().saturating_sub(room));
        let widest = items
            .iter()
            .skip(start)
            .take(room)
            .map(|i| i.label.chars().count())
            .max()
            .unwrap_or(0);
        for (index, item) in items.iter().enumerate().skip(start).take(room) {
            let active = index == self.selected;
            out.push(Line::from(vec![
                Span::raw(if active { "› " } else { "  " }),
                Span::styled(
                    format!("{:<widest$}", item.label),
                    if active { bold() } else { Default::default() },
                ),
                Span::styled(format!("  {}", item.hint), dim()),
            ]));
        }
        if items.is_empty() {
            out.push(Line::from(Span::styled("  nothing matches", dim())));
        }
        out.push(Line::from(Span::styled(
            "↑↓ move · enter choose · esc close",
            dim(),
        )));
        out
    }
}
