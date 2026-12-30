use super::text::ansi;
use crate::config::Layout;
use anyhow::Result;
use crossterm::{cursor, event, execute, queue, terminal};
use ratatui::backend::CrosstermBackend;
use ratatui::layout::Rect;
use ratatui::text::{Line, Text};
use ratatui::widgets::Paragraph;
use ratatui::{Terminal, TerminalOptions, Viewport};
use std::io::{Stdout, Write, stdout};

#[derive(Clone, Default, PartialEq)]
pub struct Frame {
    pub lines: Vec<Line<'static>>,
    pub cursor: Option<(usize, usize)>,
}

pub struct Screen {
    layout: Layout,
    full: Option<Terminal<CrosstermBackend<Stdout>>>,
    last: Frame,
    active: bool,
}

pub fn restore() {
    let _ = execute!(
        stdout(),
        event::DisableMouseCapture,
        event::DisableBracketedPaste,
        cursor::Show
    );
    let _ = terminal::disable_raw_mode();
}

fn blank() -> Result<Terminal<CrosstermBackend<Stdout>>> {
    let (width, height) = terminal::size()?;
    execute!(stdout(), terminal::Clear(terminal::ClearType::All))?;
    let viewport = Viewport::Fixed(Rect::new(0, 0, width, height));
    Ok(Terminal::with_options(
        CrosstermBackend::new(stdout()),
        TerminalOptions { viewport },
    )?)
}

impl Screen {
    pub fn new(layout: Layout) -> Result<Screen> {
        let mut screen = Screen {
            layout,
            full: None,
            last: Frame::default(),
            active: false,
        };
        screen.resume()?;
        Ok(screen)
    }

    pub fn layout(&self) -> Layout {
        self.layout
    }

    pub fn resume(&mut self) -> Result<()> {
        terminal::enable_raw_mode()?;
        execute!(stdout(), event::EnableBracketedPaste)?;
        if self.layout == Layout::Full {
            execute!(
                stdout(),
                terminal::EnterAlternateScreen,
                event::EnableMouseCapture
            )?;
            self.full = Some(blank()?);
        }
        self.last = Frame::default();
        self.active = true;
        Ok(())
    }

    pub fn suspend(&mut self) -> Result<()> {
        if !self.active {
            return Ok(());
        }
        self.active = false;
        if self.full.take().is_some() {
            execute!(
                stdout(),
                event::DisableMouseCapture,
                terminal::LeaveAlternateScreen
            )?;
        } else {
            let mut out = stdout();
            self.erase(&mut out)?;
            out.flush()?;
        }
        restore();
        Ok(())
    }

    pub fn switch(&mut self, layout: Layout) -> Result<()> {
        self.suspend()?;
        self.layout = layout;
        self.resume()
    }

    fn erase(&mut self, out: &mut impl Write) -> Result<()> {
        let up = self
            .last
            .cursor
            .map_or(self.last.lines.len().saturating_sub(1), |c| c.0);
        if up > 0 {
            queue!(out, cursor::MoveUp(up as u16))?;
        }
        queue!(
            out,
            cursor::MoveToColumn(0),
            terminal::Clear(terminal::ClearType::FromCursorDown)
        )?;
        self.last = Frame::default();
        Ok(())
    }

    pub fn clear(&mut self) -> Result<()> {
        if self.full.is_some() {
            self.full = Some(blank()?);
        } else {
            execute!(
                stdout(),
                terminal::Clear(terminal::ClearType::All),
                cursor::MoveTo(0, 0)
            )?;
        }
        self.last = Frame::default();
        Ok(())
    }

    pub fn draw(&mut self, commit: &[Line<'static>], frame: Frame) -> Result<()> {
        if let Some(full) = &mut self.full {
            if frame == self.last {
                return Ok(());
            }
            full.draw(|f| {
                f.render_widget(Paragraph::new(Text::from(frame.lines.clone())), f.area());
                if let Some((row, column)) = frame.cursor {
                    f.set_cursor_position((column as u16, row as u16));
                }
            })?;
            self.last = frame;
            return Ok(());
        }
        if commit.is_empty() && frame == self.last {
            return Ok(());
        }
        let mut out = Vec::new();
        queue!(out, terminal::BeginSynchronizedUpdate, cursor::Hide)?;
        self.erase(&mut out)?;
        for line in commit {
            write!(out, "{}\r\n", ansi(line))?;
        }
        for (index, line) in frame.lines.iter().enumerate() {
            if index > 0 {
                write!(out, "\r\n")?;
            }
            write!(out, "{}", ansi(line))?;
        }
        if let Some((row, column)) = frame.cursor {
            let up = frame.lines.len().saturating_sub(1).saturating_sub(row);
            if up > 0 {
                queue!(out, cursor::MoveUp(up as u16))?;
            }
            queue!(out, cursor::MoveToColumn(column as u16), cursor::Show)?;
        }
        queue!(out, terminal::EndSynchronizedUpdate)?;
        let mut stdout = stdout();
        stdout.write_all(&out)?;
        stdout.flush()?;
        self.last = frame;
        Ok(())
    }
}

impl Drop for Screen {
    fn drop(&mut self) {
        self.suspend().ok();
    }
}
