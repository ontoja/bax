use super::text::{Row, bold, code, dim};
use ratatui::style::{Modifier, Style};
use ratatui::text::{Line, Span};
use unicode_width::UnicodeWidthStr;

#[derive(Clone, Default)]
pub struct Markdown {
    in_code: bool,
    table: Vec<String>,
    blank: bool,
    buffer: String,
}

impl Markdown {
    pub fn push(&mut self, text: &str) -> Vec<Row> {
        self.buffer.push_str(text);
        let mut rows = Vec::new();
        while let Some(end) = self.buffer.find('\n') {
            let line: String = self.buffer.drain(..=end).collect();
            rows.extend(self.line(line.trim_end_matches(['\n', '\r'])));
        }
        rows
    }

    pub fn preview(&self) -> Vec<Row> {
        let mut copy = self.clone();
        copy.finish()
    }

    pub fn finish(&mut self) -> Vec<Row> {
        let rest = std::mem::take(&mut self.buffer);
        let mut rows = if rest.trim().is_empty() {
            Vec::new()
        } else {
            self.line(&rest)
        };
        rows.extend(self.flush_table());
        *self = Markdown::default();
        rows
    }

    fn line(&mut self, line: &str) -> Vec<Row> {
        let trimmed = line.trim_start();
        if trimmed.starts_with("```") {
            let mut rows = self.flush_table();
            self.in_code = !self.in_code;
            if self.in_code && !self.blank {
                rows.push(Row::default());
            }
            self.blank = true;
            if !self.in_code {
                rows.push(Row::default());
            }
            return rows;
        }
        if self.in_code {
            self.blank = false;
            return vec![Row::new(Span::styled(format!("  {line}"), code())).hang(2)];
        }
        if trimmed.starts_with('|') {
            self.table.push(trimmed.to_string());
            return Vec::new();
        }
        let mut rows = self.flush_table();
        if trimmed.is_empty() {
            if !self.blank {
                rows.push(Row::default());
            }
            self.blank = true;
            return rows;
        }
        self.blank = false;
        let indent = line.len() - trimmed.len();
        let level = trimmed.chars().take_while(|c| *c == '#').count();
        if (1..=6).contains(&level) && trimmed[level..].starts_with(' ') {
            rows.push(Row::new(Line::from(inline(
                trimmed[level..].trim(),
                bold(),
            ))));
        } else if trimmed.len() >= 3 && trimmed.chars().all(|c| c == '-') {
            rows.push(Row::new(Span::styled("─".repeat(24), dim())));
        } else if let Some(rest) = trimmed.strip_prefix("> ") {
            let mut spans = vec![Span::styled("│ ", dim())];
            spans.extend(inline(rest, dim()));
            rows.push(Row::new(Line::from(spans)).hang(2));
        } else if let Some(rest) = ["- ", "* ", "+ "]
            .iter()
            .find_map(|p| trimmed.strip_prefix(p))
        {
            let (mark, rest) = if let Some(rest) = rest.strip_prefix("[ ] ") {
                ("☐ ", rest)
            } else if let Some(rest) = rest.strip_prefix("[x] ") {
                ("☑ ", rest)
            } else {
                ("• ", rest)
            };
            let mut spans = vec![Span::raw(" ".repeat(indent)), Span::styled(mark, dim())];
            spans.extend(inline(rest, Style::new()));
            rows.push(Row::new(Line::from(spans)).hang(indent + 2));
        } else {
            let digits = trimmed.chars().take_while(char::is_ascii_digit).count();
            let numbered = digits > 0 && trimmed[digits..].starts_with(". ");
            let mut spans = vec![Span::raw(" ".repeat(indent))];
            spans.extend(inline(trimmed, Style::new()));
            let hang = indent + if numbered { digits + 2 } else { 0 };
            rows.push(Row::new(Line::from(spans)).hang(hang));
        }
        rows
    }

    fn flush_table(&mut self) -> Vec<Row> {
        let table = std::mem::take(&mut self.table);
        if table.is_empty() {
            return Vec::new();
        }
        self.blank = false;
        let cells: Vec<Vec<String>> = table
            .iter()
            .map(|l| {
                l.trim()
                    .trim_matches('|')
                    .split('|')
                    .map(|c| c.trim().to_string())
                    .collect()
            })
            .collect();
        let is_rule = |row: &Vec<String>| {
            row.iter()
                .all(|c| !c.is_empty() && c.chars().all(|c| matches!(c, '-' | ':' | ' ')))
        };
        let columns = cells.iter().map(Vec::len).max().unwrap_or(0);
        let plain = |cell: &str| {
            inline(cell, Style::new())
                .iter()
                .map(|s| s.content.width())
                .sum::<usize>()
        };
        let widths: Vec<usize> = (0..columns)
            .map(|i| {
                cells
                    .iter()
                    .filter(|r| !is_rule(r))
                    .filter_map(|r| r.get(i))
                    .map(|c| plain(c))
                    .max()
                    .unwrap_or(0)
            })
            .collect();
        let headed = cells.get(1).is_some_and(is_rule);
        cells
            .iter()
            .enumerate()
            .map(|(index, row)| {
                if is_rule(row) {
                    let rule: Vec<String> = widths.iter().map(|w| "─".repeat(*w)).collect();
                    return Row::new(Span::styled(rule.join("  "), dim()));
                }
                let style = if headed && index == 0 {
                    bold()
                } else {
                    Style::new()
                };
                let mut spans = Vec::new();
                for (i, cell) in row.iter().enumerate() {
                    spans.extend(inline(cell, style));
                    if i + 1 < row.len() {
                        spans.push(Span::raw(
                            " ".repeat(widths[i].saturating_sub(plain(cell)) + 2),
                        ));
                    }
                }
                Row::new(Line::from(spans)).hang(2)
            })
            .collect()
    }
}

pub fn inline(text: &str, base: Style) -> Vec<Span<'static>> {
    let mut spans = Vec::new();
    let mut plain = String::new();
    let mut rest = text;
    let mut previous = ' ';
    while let Some(c) = rest.chars().next() {
        let found = if c == '`' {
            rest[1..]
                .find('`')
                .filter(|e| *e > 0)
                .map(|e| (&rest[1..=e], code(), e + 2))
        } else if let Some(bolded) = rest.strip_prefix("**") {
            bolded
                .find("**")
                .filter(|e| *e > 0)
                .map(|e| (&rest[2..e + 2], bold(), e + 4))
        } else if c == '*' && !previous.is_alphanumeric() {
            rest[1..]
                .find('*')
                .filter(|e| *e > 0 && !rest[1..].starts_with(' ') && !rest[..=*e].ends_with(' '))
                .map(|e| {
                    (
                        &rest[1..=e],
                        Style::new().add_modifier(Modifier::ITALIC),
                        e + 2,
                    )
                })
        } else {
            None
        };
        if let Some((body, style, used)) = found {
            if !plain.is_empty() {
                spans.push(Span::styled(std::mem::take(&mut plain), base));
            }
            if c == '`' {
                spans.push(Span::styled(body.to_string(), base.patch(style)));
            } else {
                spans.extend(inline(body, base.patch(style)));
            }
            previous = ' ';
            rest = &rest[used..];
            continue;
        }
        if c == '['
            && let Some(middle) = rest.find("](")
            && !rest[1..middle].contains('[')
            && let Some(end) = rest[middle..].find(')')
        {
            let (label, url) = (&rest[1..middle], &rest[middle + 2..middle + end]);
            if !plain.is_empty() {
                spans.push(Span::styled(std::mem::take(&mut plain), base));
            }
            spans.extend(inline(label, base));
            if label != url {
                spans.push(Span::styled(format!(" ({url})"), base.patch(dim())));
            }
            rest = &rest[middle + end + 1..];
            continue;
        }
        plain.push(c);
        previous = c;
        rest = &rest[c.len_utf8()..];
    }
    if !plain.is_empty() {
        spans.push(Span::styled(plain, base));
    }
    spans
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain(rows: &[Row]) -> Vec<String> {
        rows.iter()
            .map(|r| r.line.spans.iter().map(|s| s.content.as_ref()).collect())
            .collect()
    }

    #[test]
    fn renders_while_streaming() {
        let mut md = Markdown::default();
        let mut rows = md.push("# Ti");
        assert!(rows.is_empty());
        assert_eq!(plain(&md.preview()), ["Ti"]);
        rows.extend(md.push("tle\n\n\n- **a** `b*c*`\n```rs\nlet *x*;\n```\nend"));
        rows.extend(md.finish());
        assert_eq!(
            plain(&rows),
            ["Title", "", "• a b*c*", "", "  let *x*;", "", "end"]
        );
    }

    #[test]
    fn aligns_tables() {
        let mut md = Markdown::default();
        let mut rows = md.push("| a | bb |\n|---|---|\n| ccc | d |\n");
        rows.extend(md.finish());
        assert_eq!(plain(&rows), ["a    bb", "───  ──", "ccc  d"]);
    }

    #[test]
    fn inline_survives_odd_input() {
        for text in [
            "**",
            "*",
            "`",
            "[",
            "[a](",
            "a * b * c",
            "**ż",
            "2*3*4",
            "[ż](ź)",
            "``",
            "****",
            "*ż*",
        ] {
            inline(text, Style::new());
        }
        assert_eq!(inline("2*3*4", Style::new()).len(), 1);
    }
}
