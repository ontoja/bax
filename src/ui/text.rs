use ratatui::style::{Color, Modifier, Style};
use ratatui::text::{Line, Span};
use unicode_width::UnicodeWidthChar;

#[derive(Clone, Debug, Default)]
pub struct Row {
    pub line: Line<'static>,
    pub hang: usize,
    pub fill: Option<Style>,
}

impl Row {
    pub fn new(line: impl Into<Line<'static>>) -> Row {
        Row {
            line: line.into(),
            hang: 0,
            fill: None,
        }
    }

    pub fn fill(mut self, style: Style) -> Row {
        self.fill = Some(style);
        self
    }

    pub fn hang(mut self, hang: usize) -> Row {
        self.hang = hang;
        self
    }
}

pub fn dim() -> Style {
    Style::new().add_modifier(Modifier::DIM)
}

pub fn bold() -> Style {
    Style::new().add_modifier(Modifier::BOLD)
}

pub fn code() -> Style {
    Style::new().fg(Color::Indexed(245))
}

pub fn red() -> Style {
    Style::new().fg(Color::Red)
}

pub fn added() -> Style {
    Style::new().fg(Color::Indexed(255)).bg(Color::Indexed(22))
}

pub fn removed() -> Style {
    Style::new().fg(Color::Indexed(255)).bg(Color::Indexed(52))
}

pub fn width(line: &Line) -> usize {
    line.spans
        .iter()
        .flat_map(|s| s.content.chars())
        .map(|c| c.width().unwrap_or(0))
        .sum()
}

pub fn pad(mut line: Line<'static>, to: usize) -> Line<'static> {
    let missing = to.saturating_sub(width(&line));
    line.spans.push(Span::raw(" ".repeat(missing)));
    line
}

pub fn cut(line: &Line<'static>, limit: usize) -> Line<'static> {
    let chars = clean(line);
    let total: usize = chars.iter().map(|(c, _)| c.width().unwrap_or(0)).sum();
    let room = if total > limit {
        limit.saturating_sub(1)
    } else {
        limit
    };
    let mut spans: Vec<Span<'static>> = Vec::new();
    let mut used = 0;
    for (c, style) in chars {
        used += c.width().unwrap_or(0);
        if used > room {
            spans.push(Span::styled("…", style));
            break;
        }
        match spans.last_mut() {
            Some(span) if span.style == style => span.content.to_mut().push(c),
            _ => spans.push(Span::styled(c.to_string(), style)),
        }
    }
    Line::from(spans)
}

fn clean(line: &Line) -> Vec<(char, Style)> {
    let mut out = Vec::new();
    for span in &line.spans {
        let style = line.style.patch(span.style);
        for c in span.content.chars() {
            match c {
                '\t' => out.extend([(' ', style); 4]),
                c if c.is_control()
                    || matches!(c, '\u{202a}'..='\u{202e}' | '\u{2066}'..='\u{2069}') => {}
                c => out.push((c, style)),
            }
        }
    }
    out
}

fn join(chars: &[(char, Style)], indent: usize) -> Line<'static> {
    let mut spans: Vec<Span<'static>> = Vec::new();
    if indent > 0 {
        spans.push(Span::raw(" ".repeat(indent)));
    }
    let mut current = String::new();
    let mut style = Style::new();
    for (c, s) in chars {
        if *s != style && !current.is_empty() {
            spans.push(Span::styled(std::mem::take(&mut current), style));
        }
        style = *s;
        current.push(*c);
    }
    if !current.is_empty() {
        spans.push(Span::styled(current, style));
    }
    Line::from(spans)
}

pub fn wrap(row: &Row, limit: usize) -> Vec<Line<'static>> {
    let limit = limit.max(4);
    let hang = if row.hang + 8 > limit { 0 } else { row.hang };
    let chars = clean(&row.line);
    let mut out = Vec::new();
    let mut start = 0;
    while start < chars.len() || out.is_empty() {
        let indent = if out.is_empty() { 0 } else { hang };
        let mut used = indent;
        let mut end = start;
        let mut space = None;
        while end < chars.len() {
            let w = chars[end].0.width().unwrap_or(0);
            if used + w > limit {
                break;
            }
            used += w;
            if chars[end].0 == ' ' {
                space = Some(end);
            }
            end += 1;
        }
        if end >= chars.len() {
            out.push(join(&chars[start..], indent));
            break;
        }
        let leading = chars[start..end]
            .iter()
            .take_while(|(c, _)| *c == ' ')
            .count();
        let (cut, next) = match space {
            _ if chars[end].0 == ' ' => (end, end + 1),
            Some(at) if at >= start + leading && at > start => (at, at + 1),
            _ => (end.max(start + 1), end.max(start + 1)),
        };
        out.push(join(&chars[start..cut], indent));
        start = next;
        if start >= chars.len() {
            break;
        }
    }
    if let Some(fill) = row.fill {
        for line in &mut out {
            for span in &mut line.spans {
                span.style = fill.patch(span.style);
            }
            let missing = limit.saturating_sub(width(line));
            line.spans.push(Span::styled(" ".repeat(missing), fill));
        }
    }
    out
}

pub fn ansi(line: &Line) -> String {
    let mut out = String::new();
    for span in &line.spans {
        let style = line.style.patch(span.style);
        let mut codes: Vec<String> = Vec::new();
        for (modifier, code) in [
            (Modifier::BOLD, "1"),
            (Modifier::DIM, "2"),
            (Modifier::ITALIC, "3"),
            (Modifier::UNDERLINED, "4"),
            (Modifier::REVERSED, "7"),
        ] {
            if style.add_modifier.contains(modifier) {
                codes.push(code.into());
            }
        }
        match style.fg {
            Some(Color::Red) => codes.push("31".into()),
            Some(Color::Green) => codes.push("32".into()),
            Some(Color::Indexed(i)) => codes.push(format!("38;5;{i}")),
            _ => {}
        }
        if let Some(Color::Indexed(i)) = style.bg {
            codes.push(format!("48;5;{i}"));
        }
        if codes.is_empty() {
            out.push_str(&span.content);
        } else {
            out.push_str(&format!("\x1b[{}m{}\x1b[0m", codes.join(";"), span.content));
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    fn plain(lines: Vec<Line>) -> Vec<String> {
        lines
            .iter()
            .map(|l| l.spans.iter().map(|s| s.content.as_ref()).collect())
            .collect()
    }

    #[test]
    fn wraps_words_with_hanging_indent() {
        let row = Row::new("• one two three four five").hang(2);
        assert_eq!(
            plain(wrap(&row, 14)),
            ["• one two", "  three four", "  five"]
        );
    }

    #[test]
    fn wraps_long_words_and_strips_escapes() {
        assert_eq!(
            plain(wrap(&Row::new("abcdefghij"), 4)),
            ["abcd", "efgh", "ij"]
        );
        assert_eq!(plain(wrap(&Row::new("a\x1b[2Jb"), 20)), ["a[2Jb"]);
        assert_eq!(plain(wrap(&Row::new(""), 20)), [""]);
        assert_eq!(plain(wrap(&Row::new("世界世界"), 5)), ["世界", "世界"]);
    }

    #[test]
    fn no_line_is_wider_than_the_limit() {
        let text =
            "    let x = some_function(argument_one, argument_two); zażółć gęślą jaźń 👻👻👻";
        for limit in 4..60 {
            for hang in [0, 2, 6] {
                let lines = wrap(&Row::new(text).hang(hang), limit);
                assert!(lines.iter().all(|l| width(l) <= limit), "{limit} {hang}");
            }
        }
    }
}
