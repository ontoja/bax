use super::app::{detail_row, tool_row};
use super::text::Row;
use crate::agent::{Line, LineKind};

pub struct View {
    pub name: String,
    pub target: String,
    pub lines: Vec<Line>,
}

#[derive(Default)]
pub struct Live {
    name: String,
    raw: String,
}

impl Live {
    pub fn push(&mut self, name: &str, text: &str) {
        if !name.is_empty() {
            self.name = name.to_string();
            self.raw.clear();
        }
        self.raw.push_str(text);
    }

    pub fn clear(&mut self) {
        self.name.clear();
        self.raw.clear();
    }

    pub fn view(&self) -> Option<View> {
        if self.name.is_empty() {
            return None;
        }
        let (name, body) = (self.name.as_str(), self.raw.as_str());
        let fields = fields(body);
        let get = |key: &str| {
            fields
                .iter()
                .find(|(k, _)| k == key)
                .map(|(_, v)| v.as_str())
                .unwrap_or_default()
        };
        let mut lines = Vec::new();
        match name {
            "edit" => {
                lines.extend(
                    get("old")
                        .lines()
                        .map(|l| (LineKind::Del, format!("- {l}"))),
                );
                lines.extend(
                    get("new")
                        .lines()
                        .map(|l| (LineKind::Add, format!("+ {l}"))),
                );
            }
            "write" | "brain_write" => {
                let numbered = get("content").lines().enumerate();
                lines.extend(numbered.map(|(i, l)| (LineKind::Add, format!("{:>5} + {l}", i + 1))));
            }
            "artifact_create" => {
                let numbered = get("html").lines().enumerate();
                lines.extend(numbered.map(|(i, l)| (LineKind::Add, format!("{:>5} + {l}", i + 1))));
            }
            "bash" => {
                lines.extend(
                    get("command")
                        .lines()
                        .map(|l| (LineKind::Plain, l.to_string())),
                );
            }
            _ => {}
        }
        Some(View {
            name: name.to_string(),
            target: [get("path"), get("note"), get("title")].concat(),
            lines: lines
                .into_iter()
                .map(|(kind, text): (LineKind, String)| Line {
                    kind,
                    text: text.replace('\t', "    "),
                })
                .collect(),
        })
    }

    pub fn rows(&self, limit: usize) -> Vec<Row> {
        let Some(view) = self.view() else {
            return Vec::new();
        };
        let note = match view.lines.len() {
            0 => "…".to_string(),
            1 => "1 line so far".to_string(),
            count => format!("{count} lines so far"),
        };
        let mut rows = vec![tool_row(0, &view.name, &view.target, &note, true)];
        let skip = view.lines.len().saturating_sub(limit);
        let lines = view.lines[skip..].iter();
        rows.extend(lines.map(|l| detail_row(l.kind, &l.text, 2)));
        rows
    }
}

fn fields(raw: &str) -> Vec<(String, String)> {
    let raw = raw.trim_start();
    if raw.starts_with('<') {
        return parameters(raw);
    }
    let mut out = Vec::new();
    let Some(mut rest) = raw.strip_prefix('{') else {
        return out;
    };
    loop {
        rest = rest.trim_start_matches(|c: char| c.is_whitespace() || c == ',');
        let Some((key, tail)) = rest.strip_prefix('"').and_then(string) else {
            return out;
        };
        let Some(value) = tail.trim_start().strip_prefix(':') else {
            return out;
        };
        let value = value.trim_start();
        if let Some(text) = value.strip_prefix('"') {
            let Some((text, tail)) = string(text) else {
                return out;
            };
            out.push((key, text));
            rest = tail;
        } else {
            let Some(end) = value.find([',', '}']) else {
                return out;
            };
            rest = &value[end..];
        }
    }
}

fn string(text: &str) -> Option<(String, &str)> {
    let mut out = String::new();
    let mut units: Vec<u16> = Vec::new();
    let mut chars = text.char_indices();
    while let Some((at, c)) = chars.next() {
        let escaped = if c == '\\' {
            chars.next().map(|(_, e)| e)
        } else {
            None
        };
        if escaped == Some('u') {
            let code: String = chars.by_ref().take(4).map(|(_, h)| h).collect();
            if let (4, Ok(unit)) = (code.len(), u16::from_str_radix(&code, 16)) {
                units.push(unit);
            }
            continue;
        }
        out.push_str(&String::from_utf16_lossy(&units));
        units.clear();
        match (c, escaped) {
            ('"', _) => return Some((out, &text[at + 1..])),
            ('\\', None) => break,
            ('\\', Some('n')) => out.push('\n'),
            ('\\', Some('t')) => out.push('\t'),
            ('\\', Some('r' | 'b' | 'f')) => {}
            ('\\', Some(other)) => out.push(other),
            _ => out.push(c),
        }
    }
    Some((out, ""))
}

fn parameters(raw: &str) -> Vec<(String, String)> {
    const CLOSE: &str = "</parameter>";
    raw.split("<parameter name=")
        .skip(1)
        .filter_map(|part| part.split_once('>'))
        .map(|(name, value)| {
            let value = match value.find(CLOSE) {
                Some(end) => &value[..end],
                None => {
                    let open = (1..CLOSE.len())
                        .rev()
                        .find(|n| value.ends_with(&CLOSE[..*n]));
                    &value[..value.len() - open.unwrap_or(0)]
                }
            };
            (
                name.trim().trim_matches(['"', '\'']).to_string(),
                value.to_string(),
            )
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn shown(live: &Live, limit: usize) -> String {
        live.rows(limit)
            .iter()
            .map(|r| r.line.to_string() + "\n")
            .collect()
    }

    #[test]
    fn unfinished_json_never_breaks_and_grows() {
        let full = r#"{"path":"a.rs","all":true,"old":"x\ty","new":"zażółć \"q\" \u0105 \ud83d\udc7b\nline 2\\"}"#;
        for end in (0..=full.len()).filter(|e| full.is_char_boundary(*e)) {
            fields(&full[..end]);
        }
        let fields = fields(full);
        assert_eq!(fields[1].1, "x\ty");
        assert_eq!(fields[2].1, "zażółć \"q\" ą 👻\nline 2\\");
    }

    #[test]
    fn shows_the_end_of_the_newest_call() {
        let mut live = Live::default();
        live.push("write", "{\"path\":\"a.txt\",\"content\":\"one\\ntwo\\nthr");
        assert_eq!(
            shown(&live, 2),
            "● write  a.txt  3 lines so far\n      2 + two\n      3 + thr\n"
        );
        live.push("edit", "{\"path\":\"b\",\"old\":\"q\",\"new\":\"w\"}");
        assert_eq!(shown(&live, 9), "● edit  b  2 lines so far\n  - q\n  + w\n");
        live.clear();
        assert!(live.rows(5).is_empty());
    }
}
