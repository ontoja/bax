use unicode_width::UnicodeWidthChar;

#[derive(Default, Clone)]
pub struct Editor {
    chars: Vec<char>,
    cursor: usize,
}

impl Editor {
    pub fn text(&self) -> String {
        self.chars.iter().collect()
    }

    pub fn is_empty(&self) -> bool {
        self.chars.is_empty()
    }

    pub fn set(&mut self, text: &str) {
        self.chars = text.chars().collect();
        self.cursor = self.chars.len();
    }

    pub fn take(&mut self) -> String {
        self.cursor = 0;
        std::mem::take(&mut self.chars).into_iter().collect()
    }

    pub fn insert(&mut self, text: &str) {
        let text = text
            .replace("\r\n", "\n")
            .replace('\r', "\n")
            .replace('\t', "    ");
        let clean: Vec<char> = text
            .chars()
            .filter(|c| *c == '\n' || !c.is_control())
            .collect();
        let count = clean.len();
        self.chars.splice(self.cursor..self.cursor, clean);
        self.cursor += count;
    }

    pub fn backspace(&mut self) {
        if self.cursor > 0 {
            self.cursor -= 1;
            self.chars.remove(self.cursor);
        }
    }

    pub fn delete(&mut self) {
        if self.cursor < self.chars.len() {
            self.chars.remove(self.cursor);
        }
    }

    pub fn before_cursor(&self) -> Option<char> {
        self.cursor.checked_sub(1).map(|i| self.chars[i])
    }

    pub fn left(&mut self) {
        self.cursor = self.cursor.saturating_sub(1);
    }

    pub fn right(&mut self) {
        self.cursor = (self.cursor + 1).min(self.chars.len());
    }

    fn line_start(&self) -> usize {
        self.chars[..self.cursor]
            .iter()
            .rposition(|c| *c == '\n')
            .map_or(0, |i| i + 1)
    }

    fn line_end(&self) -> usize {
        self.chars[self.cursor..]
            .iter()
            .position(|c| *c == '\n')
            .map_or(self.chars.len(), |i| self.cursor + i)
    }

    pub fn home(&mut self) {
        self.cursor = self.line_start();
    }

    pub fn end(&mut self) {
        self.cursor = self.line_end();
    }

    pub fn word_left(&mut self) {
        while self.cursor > 0 && !self.chars[self.cursor - 1].is_alphanumeric() {
            self.cursor -= 1;
        }
        while self.cursor > 0 && self.chars[self.cursor - 1].is_alphanumeric() {
            self.cursor -= 1;
        }
    }

    pub fn word_right(&mut self) {
        while self.cursor < self.chars.len() && !self.chars[self.cursor].is_alphanumeric() {
            self.cursor += 1;
        }
        while self.cursor < self.chars.len() && self.chars[self.cursor].is_alphanumeric() {
            self.cursor += 1;
        }
    }

    pub fn delete_word(&mut self) {
        let end = self.cursor;
        self.word_left();
        self.chars.drain(self.cursor..end);
    }

    pub fn cut_to_start(&mut self) {
        let start = self.line_start();
        self.chars.drain(start..self.cursor);
        self.cursor = start;
    }

    pub fn cut_to_end(&mut self) {
        let end = self.line_end();
        self.chars.drain(self.cursor..end);
    }

    pub fn up(&mut self) -> bool {
        let start = self.line_start();
        if start == 0 {
            return false;
        }
        let column = self.cursor - start;
        self.cursor = start - 1;
        let previous = self.line_start();
        self.cursor = (previous + column).min(start - 1);
        true
    }

    pub fn down(&mut self) -> bool {
        let end = self.line_end();
        if end == self.chars.len() {
            return false;
        }
        let column = self.cursor - self.line_start();
        self.cursor = end + 1;
        self.cursor = (self.cursor + column).min(self.line_end());
        true
    }

    pub fn layout(&self, width: usize) -> (Vec<String>, usize, usize) {
        let width = width.max(2);
        let mut lines = vec![String::new()];
        let mut used = 0;
        let mut at = (0, 0);
        for (index, c) in self.chars.iter().enumerate() {
            let w = c.width().unwrap_or(0);
            if *c != '\n' && used + w > width {
                lines.push(String::new());
                used = 0;
            }
            if index == self.cursor {
                at = (lines.len() - 1, used);
            }
            if *c == '\n' {
                lines.push(String::new());
                used = 0;
            } else {
                if let Some(line) = lines.last_mut() {
                    line.push(*c);
                }
                used += w;
            }
        }
        if self.cursor == self.chars.len() {
            if used >= width {
                lines.push(String::new());
                used = 0;
            }
            at = (lines.len() - 1, used);
        }
        (lines, at.0, at.1)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn moves_between_lines() {
        let mut editor = Editor::default();
        editor.insert("abc\nde\nfghi");
        assert!(editor.up());
        assert!(editor.up());
        assert!(!editor.up());
        editor.insert("X");
        assert_eq!(editor.text(), "abXc\nde\nfghi");
        assert!(editor.down());
        assert!(editor.down());
        assert!(!editor.down());
        editor.delete_word();
        assert_eq!(editor.text(), "abXc\nde\nhi");
    }

    #[test]
    fn layout_tracks_the_cursor() {
        let mut editor = Editor::default();
        editor.insert("abcd");
        assert_eq!(editor.layout(4), (vec!["abcd".into(), "".into()], 1, 0));
        editor.left();
        assert_eq!(editor.layout(4).2, 3);
    }
}
