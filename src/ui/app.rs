use super::editor::Editor;
use super::ghost::{self, Mood};
use super::live::Live;
use super::markdown::Markdown;
use super::picker::{Item, Picker, Purpose};
use super::screen::{Frame, Screen};
use super::text::{Row, added, bold, code, cut, dim, pad, red, removed, wrap};
use super::welcome::{PAGES, Welcome};
use crate::agent::{self, Agent, Approval, Decision, Env, LineKind, Out, UiEvent};
use crate::brain::{self, Brain};
use crate::commands::{self, Custom};
use crate::config::{Config, EFFORTS, Layout, Mode, expand_home, show_path};
use crate::crew::{News, Way};
use crate::mcp::Mcp;
use crate::provider::{self, ModelRef};
use crate::session::{self, Session};
use crate::types::{Delta, Msg, Usage, clip};
use crate::{migrate, prompt, secret, tools};
use anyhow::{Context, Result, bail};
use crossterm::event::{
    Event, EventStream, KeyCode, KeyEvent, KeyEventKind, KeyModifiers, MouseEventKind,
};
use futures::{FutureExt, StreamExt};
use ratatui::text::{Line, Span};
use std::collections::VecDeque;
use std::path::{Path, PathBuf};
use std::sync::Arc;
use std::sync::atomic::AtomicU8;
use std::time::{Duration, Instant};
use tokio::sync::{Mutex, OnceCell, mpsc};
use tokio_util::sync::CancellationToken;

const TICK: Duration = Duration::from_millis(120);
const SIDE: usize = 30;

const COMMANDS: [(&str, &str); 24] = [
    ("help", "show commands and keys"),
    ("model", "switch model, also mid-conversation"),
    ("login", "save an API key in the keychain"),
    ("logout", "remove a saved API key"),
    ("effort", "set how long the model thinks, turn on haunt"),
    ("research", "search the web widely and write a report"),
    ("mode", "how much bax may do without asking"),
    ("settings", "layout, mascot, mode and more"),
    ("system", "show, edit or reset the system prompt"),
    ("brain", "status, search, connect <folder>, local"),
    ("diff", "show everything changed in this conversation"),
    ("remember", "save a note in the brain"),
    ("mcp", "show connected MCP servers"),
    ("commands", "list your own commands"),
    ("migrate", "import CLAUDE.md, AGENTS.md and commands"),
    ("resume", "open an earlier conversation"),
    ("new", "start a new conversation"),
    ("clear", "same as /new"),
    ("compact", "shorten a long conversation"),
    ("copy", "copy the last answer"),
    ("layout", "switch between inline and full screen"),
    ("onboarding", "show the introduction again"),
    ("quit", "leave bax"),
    ("exit", "leave bax"),
];

enum Overlay {
    Pick(Picker),
    Approve {
        request: Approval,
        selected: usize,
        reason: Option<Editor>,
        armed: bool,
    },
    Secret {
        provider: String,
        value: String,
    },
    Keys {
        ask: secret::Ask,
        values: Vec<String>,
        problem: Option<String>,
        armed: bool,
    },
}

enum Loaded {
    Models(String, Result<Vec<String>, String>),
    Mcp,
}

struct Changed {
    path: PathBuf,
    name: String,
    old: Option<String>,
    note: String,
}

struct Busy {
    since: Instant,
    cancel: CancellationToken,
    label: String,
}

pub struct App {
    cfg: Config,
    cwd: PathBuf,
    mode: Arc<AtomicU8>,
    mcp: Arc<OnceCell<Mcp>>,
    agent: Arc<Mutex<Agent>>,
    model: ModelRef,
    ui: mpsc::UnboundedSender<UiEvent>,
    loaded: mpsc::UnboundedSender<Loaded>,
    rows: Vec<Row>,
    printed: usize,
    wrapped: Vec<Line<'static>>,
    wrapped_rows: usize,
    wrapped_width: usize,
    scroll: usize,
    page: usize,
    markdown: Markdown,
    thinking: String,
    speaking: bool,
    editor: Editor,
    history: Vec<String>,
    history_at: Option<usize>,
    popup_at: usize,
    overlay: Option<Overlay>,
    welcome: Option<Welcome>,
    waiting: VecDeque<Approval>,
    asks: VecDeque<secret::Ask>,
    queue: VecDeque<String>,
    haunt: bool,
    crew: Vec<(String, bool)>,
    busy: Option<Busy>,
    usage: Usage,
    answer: String,
    changed: Vec<Changed>,
    live: Live,
    custom: Vec<Custom>,
    brain_line: String,
    mood: (Mood, Instant),
    last_key: Instant,
    quit_armed: Option<Instant>,
    tick: u64,
    quit: bool,
    edit_system: bool,
    redraw: bool,
}

pub struct Start {
    pub cfg: Config,
    pub cwd: PathBuf,
    pub mode: Mode,
    pub model: Option<ModelRef>,
    pub session: Option<Session>,
    pub prompt: Option<String>,
    pub onboarding: bool,
}

pub async fn run(start: Start) -> Result<()> {
    let (ui, mut ui_rx) = mpsc::unbounded_channel();
    let (loaded, mut loaded_rx) = mpsc::unbounded_channel();
    let mode = Arc::new(AtomicU8::new(0));
    agent::set_mode(&mode, start.mode);
    let mcp = Arc::new(OnceCell::new());
    let env = Arc::new(Env::new(
        start.cwd.clone(),
        start.cfg.clone(),
        mode.clone(),
        mcp.clone(),
        ui.clone(),
    ));
    let model = start.model.clone().unwrap_or(ModelRef {
        provider: String::new(),
        model: String::new(),
    });
    let resumed = start.session.is_some();
    let session = start
        .session
        .unwrap_or_else(|| Session::new(start.cwd.clone(), model.to_string()));
    let past = session.messages.clone();
    let agent = Agent::new(env.clone(), model.clone(), session);
    let first = !start.cfg.onboarded && start.prompt.is_none() && !resumed;
    let mut app = App {
        welcome: (start.onboarding || first).then(Welcome::default),
        custom: commands::load(&start.cwd),
        cfg: start.cfg,
        cwd: start.cwd,
        mode,
        mcp,
        agent: Arc::new(Mutex::new(agent)),
        model,
        ui,
        loaded: loaded.clone(),
        rows: Vec::new(),
        printed: 0,
        wrapped: Vec::new(),
        wrapped_rows: 0,
        wrapped_width: 0,
        scroll: 0,
        page: 10,
        markdown: Markdown::default(),
        thinking: String::new(),
        speaking: false,
        editor: Editor::default(),
        history: Vec::new(),
        history_at: None,
        popup_at: 0,
        overlay: None,
        waiting: VecDeque::new(),
        asks: VecDeque::new(),
        queue: VecDeque::new(),
        haunt: false,
        crew: Vec::new(),
        busy: None,
        usage: Usage::default(),
        answer: String::new(),
        changed: Vec::new(),
        live: Live::default(),
        brain_line: String::new(),
        mood: (Mood::Idle, Instant::now()),
        last_key: Instant::now() - Duration::from_secs(5),
        quit_armed: None,
        tick: 0,
        quit: false,
        edit_system: false,
        redraw: false,
    };
    app.refresh_brain();
    app.banner();
    if resumed {
        app.replay(&past);
    }
    if app.model.provider.is_empty() && app.welcome.is_none() {
        app.info("No model yet. Run /login to add an API key.");
    }
    if !crate::studio::servers(&app.cfg).is_empty() {
        tokio::spawn(async move {
            env.mcp().await;
            loaded.send(Loaded::Mcp).ok();
        });
    }

    std::panic::set_hook(Box::new(|info| {
        super::screen::restore();
        let _ = crossterm::execute!(std::io::stdout(), crossterm::terminal::LeaveAlternateScreen);
        eprintln!("bax crashed: {info}");
    }));
    let mut screen = Screen::new(app.cfg.layout)?;
    let mut events = EventStream::new();
    let mut ticker = tokio::time::interval(TICK);
    ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
    if let Some(prompt) = start.prompt {
        app.submit(prompt);
    }
    let mut failure = None;
    while !app.quit && failure.is_none() {
        app.draw(&mut screen)?;
        tokio::select! {
            event = events.next() => match event {
                Some(Ok(event)) => {
                    app.event(event);
                    while !app.quit
                        && !app.edit_system
                        && let Some(Some(Ok(event))) = events.next().now_or_never()
                    {
                        app.event(event);
                    }
                }
                Some(Err(error)) => failure = Some(error),
                None => break,
            },
            Some(event) = ui_rx.recv() => {
                app.agent_event(event);
                while let Ok(event) = ui_rx.try_recv() {
                    app.agent_event(event);
                }
            }
            Some(event) = loaded_rx.recv() => app.loaded(event),
            _ = ticker.tick() => app.tick += 1,
        }
        if screen.layout() != app.cfg.layout {
            screen.switch(app.cfg.layout)?;
        }
        if std::mem::take(&mut app.redraw) {
            screen.clear()?;
            if screen.layout() == Layout::Inline {
                app.reprint();
            }
        }
        if std::mem::take(&mut app.edit_system) {
            drop(events);
            screen.suspend()?;
            app.open_system_prompt();
            screen.resume()?;
            events = EventStream::new();
        }
    }
    if let Some(busy) = &app.busy {
        busy.cancel.cancel();
        tokio::time::timeout(Duration::from_secs(2), app.agent.lock())
            .await
            .ok();
    }
    screen.suspend()?;
    match failure {
        Some(error) => Err(error).context("cannot read the keyboard"),
        None => {
            if app
                .agent
                .try_lock()
                .is_ok_and(|a| !a.session.messages.is_empty())
            {
                println!("Continue this conversation with: bax -c");
            }
            Ok(())
        }
    }
}

impl App {
    fn current_mode(&self) -> Mode {
        Mode::ALL[self.mode.load(std::sync::atomic::Ordering::Relaxed) as usize % Mode::ALL.len()]
    }

    fn info(&mut self, text: &str) {
        for line in text.lines() {
            self.rows
                .push(Row::new(Span::styled(format!("  {line}"), dim())).hang(2));
        }
    }

    fn error(&mut self, text: &str) {
        for (index, line) in text.lines().take(12).enumerate() {
            let mark = if index == 0 { "✕ " } else { "  " };
            self.rows
                .push(Row::new(Span::styled(format!("{mark}{line}"), red())).hang(2));
        }
    }

    fn gap(&mut self) {
        if self.rows.last().is_some_and(|r| !r.line.spans.is_empty()) {
            self.rows.push(Row::default());
        }
    }

    fn banner(&mut self) {
        let room = crossterm::terminal::size()
            .map_or(80, |(w, _)| w as usize)
            .saturating_sub(18)
            .max(8);
        let side = [
            String::new(),
            format!("bax {}", env!("CARGO_PKG_VERSION")),
            self.model_label(),
            tail(&show_path(&self.cwd), room),
            tail(&self.brain_line, room),
            String::new(),
        ];
        self.rows.push(Row::default());
        let ghost = if self.cfg.mascot {
            ghost::big(Mood::Idle, 0)
        } else {
            vec![String::new(); 6]
        };
        for (index, (body, side)) in ghost.into_iter().zip(side).enumerate() {
            if !self.cfg.mascot && side.is_empty() {
                continue;
            }
            let style = if index == 1 { bold() } else { dim() };
            self.rows.push(Row::new(Line::from(vec![
                Span::raw(format!(
                    " {body}{}",
                    if self.cfg.mascot { "   " } else { "" }
                )),
                Span::styled(side, style),
            ])));
        }
        self.rows.push(Row::default());
    }

    fn model_label(&self) -> String {
        if self.model.provider.is_empty() {
            "no model".into()
        } else {
            self.model.to_string()
        }
    }

    fn refresh_brain(&mut self) {
        self.brain_line = match Brain::open(&self.cfg) {
            Ok(brain) => {
                let name = if brain.own {
                    "own brain".into()
                } else {
                    show_path(&brain.root)
                };
                format!("{name}, {}", brain.count())
            }
            Err(_) => "brain unavailable, see /brain".into(),
        };
    }

    fn replay(&mut self, messages: &[Msg]) {
        for msg in messages {
            match msg {
                Msg::User { text, images, .. } => {
                    let count = match images.len() {
                        0 => String::new(),
                        1 => " [picture]".into(),
                        n => format!(" [{n} pictures]"),
                    };
                    self.show_user(format!("{text}{count}").trim());
                }
                Msg::Assistant { text, calls, .. } => {
                    if !text.trim().is_empty() {
                        self.gap();
                        let mut md = Markdown::default();
                        let mut rows = md.push(text);
                        rows.extend(md.finish());
                        self.rows.extend(rows);
                        self.answer = text.clone();
                    }
                    if !calls.is_empty() {
                        self.gap();
                    }
                    for call in calls {
                        let call = call.real();
                        let summary = tools::summary(&call);
                        self.rows.push(tool_row(0, &call.name, &summary, "", true));
                    }
                }
                Msg::Tools { .. } => {}
            }
        }
        self.gap();
        self.info("Conversation restored.");
    }

    fn show_user(&mut self, text: &str) {
        self.gap();
        for (index, line) in text.lines().enumerate() {
            let mark = if index == 0 { "> " } else { "  " };
            self.rows.push(
                Row::new(Line::from(vec![
                    Span::styled(mark, dim()),
                    Span::styled(line.to_string(), bold()),
                ]))
                .hang(2),
            );
        }
        self.rows.push(Row::default());
    }

    fn reprint(&mut self) {
        let (width, height) = crossterm::terminal::size().unwrap_or((80, 24));
        let mut used = 0;
        let mut from = self.rows.len();
        while from > 0 && used < height as usize {
            from -= 1;
            used += wrap(&self.rows[from], width as usize - 1).len();
        }
        self.printed = from;
    }

    fn event(&mut self, event: Event) {
        match event {
            Event::Key(key) if key.kind != KeyEventKind::Release => self.key(key),
            Event::Paste(text) => {
                self.last_key = Instant::now();
                match &mut self.overlay {
                    Some(Overlay::Secret { value, .. }) => {
                        value.extend(
                            text.chars()
                                .filter(|c| !c.is_whitespace() && !c.is_control()),
                        );
                    }
                    Some(Overlay::Keys { values, armed, .. }) => {
                        if let Some(value) = values.last_mut() {
                            value.push_str(text.trim());
                        }
                        *armed = true;
                    }
                    Some(Overlay::Pick(picker)) => {
                        picker.query.push_str(text.trim());
                        picker.selected = 0;
                    }
                    Some(Overlay::Approve {
                        reason: Some(editor),
                        ..
                    }) => editor.insert(&text),
                    Some(Overlay::Approve { .. }) => {}
                    None if self.welcome.is_some() => {}
                    None => self.editor.insert(&text),
                }
            }
            Event::Resize(..) => self.redraw = true,
            Event::Mouse(mouse) => match mouse.kind {
                MouseEventKind::ScrollUp => self.scroll += 3,
                MouseEventKind::ScrollDown => self.scroll = self.scroll.saturating_sub(3),
                _ => {}
            },
            _ => {}
        }
    }

    fn key(&mut self, key: KeyEvent) {
        let quiet = self.last_key.elapsed() > Duration::from_millis(700);
        self.last_key = Instant::now();
        let ctrl = key.modifiers.contains(KeyModifiers::CONTROL);
        if ctrl && key.code == KeyCode::Char('c') {
            return self.interrupt();
        }
        self.quit_armed = None;
        match self.overlay.take() {
            Some(Overlay::Pick(picker)) => self.key_pick(picker, key),
            Some(Overlay::Secret { provider, value }) => self.key_secret(provider, value, key),
            Some(Overlay::Approve {
                request,
                selected,
                reason,
                armed,
            }) => {
                if armed || quiet {
                    self.key_approve(request, selected, reason, key);
                } else {
                    self.overlay = Some(Overlay::Approve {
                        request,
                        selected,
                        reason,
                        armed,
                    });
                }
            }
            Some(Overlay::Keys {
                ask,
                values,
                problem,
                armed,
            }) => {
                if armed || quiet {
                    self.key_keys(ask, values, key);
                } else {
                    self.overlay = Some(Overlay::Keys {
                        ask,
                        values,
                        problem,
                        armed,
                    });
                }
            }
            None => match self.welcome.take() {
                Some(welcome) => self.key_welcome(welcome, key),
                None => self.key_edit(key, ctrl),
            },
        }
    }

    fn interrupt(&mut self) {
        let asked = matches!(
            self.overlay,
            Some(Overlay::Approve { .. } | Overlay::Keys { .. })
        );
        if self.overlay.is_some() && !asked {
            self.overlay = None;
        } else if self.welcome.take().is_some() {
            self.end_welcome();
        } else if self.busy.is_some() {
            self.stop();
        } else if !self.editor.is_empty() {
            self.editor.take();
        } else if self
            .quit_armed
            .is_some_and(|t| t.elapsed() < Duration::from_secs(2))
        {
            self.quit = true;
        } else {
            self.quit_armed = Some(Instant::now());
        }
    }

    fn stop(&mut self) {
        self.overlay = None;
        self.waiting.clear();
        self.asks.clear();
        self.queue.clear();
        if let Some(busy) = &mut self.busy {
            busy.cancel.cancel();
            busy.label = "stopping".into();
        }
    }

    fn key_welcome(&mut self, mut welcome: Welcome, key: KeyEvent) {
        let provider = welcome.provider();
        match key.code {
            KeyCode::Esc => return self.end_welcome(),
            KeyCode::Up => welcome.step(false),
            KeyCode::Down => welcome.step(true),
            KeyCode::Left | KeyCode::BackTab => welcome.turn(welcome.page.saturating_sub(1)),
            KeyCode::Char('o') if provider.is_some() => {
                if let Some(item) = provider
                    && let Err(error) = open_page(item.signup)
                {
                    self.gap();
                    self.error(&format!("Open {} yourself. {error:#}", item.signup));
                }
            }
            KeyCode::Enter if provider.is_some() => {
                self.gap();
                if let Some(item) = provider {
                    self.connect(item.name);
                }
            }
            KeyCode::Enter if welcome.page + 1 == PAGES => return self.end_welcome(),
            KeyCode::Enter | KeyCode::Right | KeyCode::Tab => welcome.turn(welcome.page + 1),
            _ => {}
        }
        self.welcome = Some(welcome);
    }

    fn connect(&mut self, provider: &str) {
        if !provider::is_ready(&self.cfg, provider) {
            self.login(provider);
        } else if provider::default_model(provider).is_some() {
            self.set_model(provider);
        } else {
            self.open_models(provider);
        }
    }

    fn end_welcome(&mut self) {
        self.cfg.onboarded = true;
        self.save_config();
        self.gap();
        if self.model.provider.is_empty() {
            self.info("No model yet. Add one with /login or bax -onboarding.");
        } else {
            self.info(
                "Ready. Write what you need. To see the introduction again, run bax -onboarding.",
            );
        }
    }

    fn key_pick(&mut self, mut picker: Picker, key: KeyEvent) {
        match key.code {
            KeyCode::Esc => return,
            KeyCode::Up => picker.step(-1),
            KeyCode::Down | KeyCode::Tab => picker.step(1),
            KeyCode::PageUp => picker.step(-8),
            KeyCode::PageDown => picker.step(8),
            KeyCode::Backspace => {
                picker.query.pop();
                picker.selected = 0;
            }
            KeyCode::Char(c) if !key.modifiers.contains(KeyModifiers::CONTROL) => {
                picker.query.push(c);
                picker.selected = 0;
            }
            KeyCode::Enter => {
                if let Some(item) = picker.current() {
                    return self.picked(picker, item);
                }
            }
            _ => {}
        }
        self.overlay = Some(Overlay::Pick(picker));
    }

    fn picked(&mut self, picker: Picker, item: Item) {
        match picker.purpose {
            Purpose::Model => {
                if let Some(provider) = item.value.strip_prefix("login:") {
                    self.login(provider);
                } else {
                    self.set_model(&item.value);
                }
            }
            Purpose::Resume => self.resume(&item.value),
            Purpose::Effort => self.set_effort(&item.value),
            Purpose::Mode => {
                if let Some(mode) = Mode::parse(&item.value) {
                    agent::set_mode(&self.mode, mode);
                }
            }
            Purpose::Login => self.login(&item.value),
            Purpose::Settings => {
                self.cycle_setting(&item.value);
                if self.overlay.is_none() {
                    self.open_settings(&item.value);
                }
            }
        }
    }

    fn key_secret(&mut self, provider: String, mut value: String, key: KeyEvent) {
        match key.code {
            KeyCode::Esc => return,
            KeyCode::Backspace => {
                value.pop();
            }
            KeyCode::Char(c) if !key.modifiers.contains(KeyModifiers::CONTROL) => value.push(c),
            KeyCode::Enter => {
                match self.cfg.set_key(&provider, &value) {
                    Ok(()) => {
                        self.info(&format!("Saved the {provider} key in the keychain."));
                        self.apply_config();
                        if self.model.provider.is_empty()
                            && provider::default_model(&provider).is_some()
                        {
                            self.set_model(&provider);
                        } else {
                            self.open_models(&provider);
                        }
                    }
                    Err(error) => self.error(&format!("{error:#}")),
                }
                return;
            }
            _ => {}
        }
        self.overlay = Some(Overlay::Secret { provider, value });
    }

    fn key_keys(&mut self, ask: secret::Ask, mut values: Vec<String>, key: KeyEvent) {
        let mut problem = None;
        match key.code {
            KeyCode::Esc => {
                ask.skip(None);
                return self.next_approval();
            }
            KeyCode::Backspace => {
                if let Some(value) = values.last_mut() {
                    value.pop();
                }
            }
            KeyCode::Up if values.len() > 1 => {
                values.pop();
            }
            KeyCode::Char(c) if !key.modifiers.contains(KeyModifiers::CONTROL) => {
                if let Some(value) = values.last_mut() {
                    value.push(c);
                }
            }
            KeyCode::Enter if values.len() < ask.keys.len() => values.push(String::new()),
            KeyCode::Enter => {
                let names = ask.keys.iter().map(|k| k.name.clone());
                match ask.save(&names.zip(values.iter().cloned()).collect(), true) {
                    Ok(answer) => {
                        ask.finish(answer);
                        return self.next_approval();
                    }
                    Err(error) => {
                        problem = Some(format!("{error:#}"));
                        values = vec![String::new()];
                    }
                }
            }
            _ => {}
        }
        self.overlay = Some(Overlay::Keys {
            ask,
            values,
            problem,
            armed: true,
        });
    }

    fn key_approve(
        &mut self,
        request: Approval,
        mut selected: usize,
        reason: Option<Editor>,
        key: KeyEvent,
    ) {
        if let Some(mut editor) = reason {
            match key.code {
                KeyCode::Enter => {
                    let text = editor.take();
                    let text = (!text.trim().is_empty()).then(|| text.trim().to_string());
                    return self.answer_approval(request, Decision::Deny(text));
                }
                KeyCode::Esc => {
                    self.overlay = Some(Overlay::Approve {
                        request,
                        selected,
                        reason: None,
                        armed: true,
                    });
                    return;
                }
                KeyCode::Backspace => editor.backspace(),
                KeyCode::Left => editor.left(),
                KeyCode::Right => editor.right(),
                KeyCode::Char(c) if !key.modifiers.contains(KeyModifiers::CONTROL) => {
                    editor.insert(&c.to_string())
                }
                _ => {}
            }
            self.overlay = Some(Overlay::Approve {
                request,
                selected,
                reason: Some(editor),
                armed: true,
            });
            return;
        }
        let always = request.always.is_some();
        let count = if always { 3 } else { 2 };
        let mut reason = None;
        let mut choose = |choice: usize, request: Approval, app: &mut App| match (choice, always) {
            (0, _) => {
                app.answer_approval(request, Decision::Once);
                None
            }
            (1, true) => {
                app.answer_approval(request, Decision::Always);
                None
            }
            _ => {
                reason = Some(Editor::default());
                Some(request)
            }
        };
        let left = match key.code {
            KeyCode::Up => {
                selected = (selected + count - 1) % count;
                Some(request)
            }
            KeyCode::Down | KeyCode::Tab => {
                selected = (selected + 1) % count;
                Some(request)
            }
            KeyCode::Enter => choose(selected, request, self),
            KeyCode::Char('y' | '1') => choose(0, request, self),
            KeyCode::Char('a') if always => choose(1, request, self),
            KeyCode::Char('n') => choose(2, request, self),
            KeyCode::Char('2') => choose(1, request, self),
            KeyCode::Char('3') if always => choose(2, request, self),
            KeyCode::Char('v') => {
                self.gap();
                for line in &request.body {
                    self.rows.push(detail_row(line.kind, &line.text, 2));
                }
                Some(request)
            }
            KeyCode::Esc => {
                self.answer_approval(request, Decision::Deny(None));
                self.stop();
                return;
            }
            _ => Some(request),
        };
        if let Some(request) = left {
            self.overlay = Some(Overlay::Approve {
                request,
                selected,
                reason,
                armed: true,
            });
        }
    }

    fn answer_approval(&mut self, request: Approval, decision: Decision) {
        request.reply.send(decision).ok();
        self.next_approval();
    }

    fn next_approval(&mut self) {
        if self.overlay.is_none()
            && let Some(request) = self.waiting.pop_front()
        {
            let armed = self.last_key.elapsed() > Duration::from_millis(700);
            self.overlay = Some(Overlay::Approve {
                request,
                selected: 0,
                reason: None,
                armed,
            });
        }
        if self.overlay.is_none()
            && let Some(ask) = self.asks.pop_front()
        {
            self.overlay = Some(Overlay::Keys {
                ask,
                values: vec![String::new()],
                problem: None,
                armed: self.last_key.elapsed() > Duration::from_millis(700),
            });
        }
    }

    fn popup(&self) -> Vec<(String, String)> {
        let text = self.editor.text();
        let Some(typed) = text.strip_prefix('/') else {
            return Vec::new();
        };
        if typed.contains(char::is_whitespace) {
            return Vec::new();
        }
        let typed = typed.to_lowercase();
        let builtin = COMMANDS.iter().map(|(n, a)| (n.to_string(), a.to_string()));
        let custom = self
            .custom
            .iter()
            .map(|c| (c.name.clone(), c.about.clone()));
        builtin
            .chain(custom)
            .filter(|(name, _)| name.starts_with(&typed))
            .collect()
    }

    fn key_edit(&mut self, key: KeyEvent, ctrl: bool) {
        let alt = key.modifiers.contains(KeyModifiers::ALT);
        let popup = self.popup();
        let before = self.editor.text();
        match key.code {
            KeyCode::Esc => {
                if self.busy.is_some() {
                    self.stop();
                } else if !popup.is_empty() {
                    self.editor.take();
                }
            }
            KeyCode::BackTab => {
                let mode = self.current_mode().next();
                agent::set_mode(&self.mode, mode);
            }
            KeyCode::Tab => {
                if let Some((name, _)) = popup.get(self.popup_at.min(popup.len().saturating_sub(1)))
                {
                    self.editor.set(&format!("/{name} "));
                }
            }
            KeyCode::Enter if alt || key.modifiers.contains(KeyModifiers::SHIFT) => {
                self.editor.insert("\n")
            }
            KeyCode::Char('j') if ctrl => self.editor.insert("\n"),
            KeyCode::Enter if self.editor.before_cursor() == Some('\\') => {
                self.editor.backspace();
                self.editor.insert("\n");
            }
            KeyCode::Enter => {
                let mut text = self.editor.take();
                if let Some((name, _)) = popup.get(self.popup_at) {
                    text = format!("/{name}");
                }
                self.popup_at = 0;
                self.submit(text);
                return;
            }
            KeyCode::Up if !popup.is_empty() => {
                self.popup_at = (self.popup_at + popup.len() - 1) % popup.len();
                return;
            }
            KeyCode::Down if !popup.is_empty() => {
                self.popup_at = (self.popup_at + 1) % popup.len();
                return;
            }
            KeyCode::Up => {
                if !self.editor.up() {
                    self.recall(-1);
                }
            }
            KeyCode::Down => {
                if !self.editor.down() {
                    self.recall(1);
                }
            }
            KeyCode::PageUp => self.scroll += self.page,
            KeyCode::PageDown => self.scroll = self.scroll.saturating_sub(self.page),
            KeyCode::Left if alt || ctrl => self.editor.word_left(),
            KeyCode::Right if alt || ctrl => self.editor.word_right(),
            KeyCode::Left => self.editor.left(),
            KeyCode::Right => self.editor.right(),
            KeyCode::Home => self.editor.home(),
            KeyCode::End => self.editor.end(),
            KeyCode::Delete => self.editor.delete(),
            KeyCode::Backspace if alt => self.editor.delete_word(),
            KeyCode::Backspace => self.editor.backspace(),
            KeyCode::Char('b') if alt => self.editor.word_left(),
            KeyCode::Char('f') if alt => self.editor.word_right(),
            KeyCode::Char('a') if ctrl => self.editor.home(),
            KeyCode::Char('e') if ctrl => self.editor.end(),
            KeyCode::Char('u') if ctrl => self.editor.cut_to_start(),
            KeyCode::Char('k') if ctrl => self.editor.cut_to_end(),
            KeyCode::Char('w') if ctrl => self.editor.delete_word(),
            KeyCode::Char('l') if ctrl => self.redraw = true,
            KeyCode::Char('d') if ctrl && self.editor.is_empty() && self.busy.is_none() => {
                self.quit = true
            }
            KeyCode::Char(c) if !ctrl => self.editor.insert(&c.to_string()),
            _ => {}
        }
        if self.editor.text() != before {
            self.popup_at = 0;
        }
    }

    fn recall(&mut self, step: isize) {
        if self.history.is_empty() {
            return;
        }
        let at = self.history_at.unwrap_or(self.history.len()) as isize + step;
        if at < 0 {
            return;
        }
        if at as usize >= self.history.len() {
            if self.history_at.take().is_some() {
                self.editor.take();
            }
            return;
        }
        self.history_at = Some(at as usize);
        let text = self.history[at as usize].clone();
        self.editor.set(&text);
    }

    fn submit(&mut self, text: String) {
        let text = text.trim().to_string();
        if text.is_empty() {
            return;
        }
        self.scroll = 0;
        self.history_at = None;
        if self.history.last() != Some(&text) {
            self.history.push(text.clone());
        }
        if let Some(command) = text.strip_prefix('/') {
            let (name, args) = command
                .split_once(char::is_whitespace)
                .unwrap_or((command, ""));
            let known = COMMANDS.iter().any(|(n, _)| *n == name);
            let custom = self.custom.iter().find(|c| c.name == name).cloned();
            if known {
                if self.busy.is_some()
                    && !matches!(
                        name,
                        "help" | "mode" | "diff" | "copy" | "layout" | "quit" | "exit"
                    )
                {
                    self.info("Wait until the current task ends, or press esc to stop it.");
                    return;
                }
                self.gap();
                if let Err(error) = self.command(name, args.trim()) {
                    self.error(&format!("{error:#}"));
                }
                return;
            }
            if let Some(custom) = custom {
                return self.send(commands::expand(&custom.body, args.trim()));
            }
            let skills = crate::skills::load(Some(&self.cwd), &self.cfg.skills_off);
            if let Some(skill) = skills.iter().find(|s| s.on && s.name == name) {
                return self.send(crate::skills::ask(skill, args.trim()));
            }
            if !name.contains('/') {
                self.error(&format!("Unknown command /{name}. Type / to see the list."));
                return;
            }
        }
        self.send(text);
    }

    fn send(&mut self, text: String) {
        let way = if self.haunt { Way::Haunt } else { Way::Normal };
        self.send_as(text, way);
    }

    fn send_as(&mut self, text: String, way: Way) {
        if self.busy.is_some() {
            self.queue.push_back(text);
            return;
        }
        if self.model.provider.is_empty() {
            self.editor.set(&text);
            self.open_models("");
            return;
        }
        self.show_user(&text);
        self.start("thinking", move |agent, cancel| {
            Box::pin(async move {
                agent.way = way;
                agent.run(text, &cancel).await
            })
        });
    }

    fn start<F>(&mut self, label: &str, work: F)
    where
        F: for<'a> FnOnce(
                &'a mut Agent,
                CancellationToken,
            )
                -> std::pin::Pin<Box<dyn Future<Output = Result<bool>> + Send + 'a>>
            + Send
            + 'static,
    {
        let cancel = CancellationToken::new();
        self.busy = Some(Busy {
            since: Instant::now(),
            cancel: cancel.clone(),
            label: label.into(),
        });
        self.thinking.clear();
        let agent = self.agent.clone();
        let ui = self.ui.clone();
        tokio::spawn(async move {
            let task = tokio::spawn(async move {
                let mut agent = agent.lock().await;
                work(&mut agent, cancel).await
            });
            let result = match task.await {
                Ok(result) => result.map_err(|e| format!("{e:#}")),
                Err(error) => Err(format!("internal error: {error}")),
            };
            ui.send(UiEvent::Done(result)).ok();
        });
    }

    fn flush_text(&mut self) {
        let rows = self.markdown.finish();
        self.rows.extend(rows);
        self.speaking = false;
    }

    fn agent_event(&mut self, event: UiEvent) {
        match event {
            UiEvent::Delta(Delta::Thinking(text)) => {
                self.thinking.push_str(&text);
                if self.thinking.len() > 4000 {
                    self.thinking = self.thinking.chars().skip(1000).collect();
                }
                self.label("thinking");
            }
            UiEvent::Delta(Delta::Text(text)) => {
                if !self.speaking {
                    if text.trim().is_empty() {
                        return;
                    }
                    self.gap();
                    self.speaking = true;
                    self.answer.clear();
                }
                self.label("writing");
                self.answer.push_str(&text);
                let rows = self.markdown.push(&text);
                self.rows.extend(rows);
            }
            UiEvent::Delta(Delta::Call { name, text }) => {
                self.live.push(&name, &text);
                self.label("writing");
            }
            UiEvent::StepEnd => {
                self.live.clear();
                self.flush_text();
                self.thinking.clear();
                self.label("thinking");
            }
            UiEvent::ToolStart { seat: Some(_), .. } => {}
            UiEvent::ToolStart { name, summary, .. } => {
                self.label(&format!("{name}  {}", clip(&summary, 60)));
            }
            UiEvent::ToolEnd {
                summary,
                result,
                seat: Some(_),
                ..
            } => {
                if let Ok(Out {
                    change: Some(change),
                    ..
                }) = result
                {
                    self.remember_change(change.path, &summary, change.old);
                }
            }
            UiEvent::ToolEnd { name, .. } if name == crate::crew::NAME => {
                self.crew.clear();
                self.label("thinking");
            }
            UiEvent::Crew { news, .. } => self.crew_news(news),
            UiEvent::ToolEnd {
                depth,
                name,
                summary,
                result,
                ..
            } => {
                self.show_tool(depth, &name, &summary, result);
                self.label("thinking");
            }
            UiEvent::Browser { .. } | UiEvent::Peers { .. } | UiEvent::Turn(_) => {}
            UiEvent::Approval(request) => {
                if self.busy.as_ref().is_some_and(|b| !b.cancel.is_cancelled()) {
                    self.waiting.push_back(request);
                    self.next_approval();
                }
            }
            UiEvent::Secret(ask) => {
                if self.busy.as_ref().is_some_and(|b| !b.cancel.is_cancelled()) {
                    self.asks.push_back(ask);
                    self.next_approval();
                }
            }
            UiEvent::Usage(usage) => self.usage = usage,
            UiEvent::Info(text) => {
                self.gap();
                self.info(&text);
            }
            UiEvent::Done(result) => {
                self.live.clear();
                self.crew.clear();
                self.flush_text();
                self.overlay = None;
                self.waiting.clear();
                self.asks.clear();
                self.busy = None;
                self.thinking.clear();
                match result {
                    Ok(true) => self.mood = (Mood::Happy, Instant::now()),
                    Ok(false) => {
                        self.gap();
                        self.info("Stopped.");
                        self.mood = (Mood::Idle, Instant::now());
                    }
                    Err(error) => {
                        self.gap();
                        self.error(&error);
                        self.mood = (Mood::Error, Instant::now());
                        self.queue.clear();
                    }
                }
                if let Ok(agent) = self.agent.try_lock()
                    && agent.usage == Usage::default()
                {
                    self.usage = Usage::default();
                }
                self.refresh_brain();
                if let Some(next) = self.queue.pop_front() {
                    self.send(next);
                }
            }
        }
    }

    fn crew_news(&mut self, news: News) {
        match news {
            News::Start { phase, members } => {
                self.gap();
                let count = format!("{} helpers", members.len());
                self.rows.push(tool_row(0, &phase, &count, "", true));
                self.crew = members.into_iter().map(|m| (m.name, false)).collect();
            }
            News::End { at, result } => {
                if let Some((name, done)) = self.crew.get_mut(at) {
                    *done = true;
                    let row = tool_row(1, name, "", "", result.is_ok());
                    self.rows.push(row);
                }
                if let Err(error) = result {
                    let line = clip(error.lines().next().unwrap_or_default(), 200);
                    self.rows.push(detail_row(LineKind::Dim, &line, 4));
                }
            }
        }
        let done = self.crew.iter().filter(|(_, done)| *done).count();
        self.label(&format!("{done} of {} helpers done", self.crew.len()));
    }

    fn label(&mut self, text: &str) {
        if let Some(busy) = &mut self.busy
            && !busy.cancel.is_cancelled()
        {
            busy.label = text.to_string();
        }
    }

    fn show_tool(&mut self, depth: usize, name: &str, summary: &str, result: Result<Out, String>) {
        let grouped = self.rows.last().is_some_and(|r| {
            r.line
                .spans
                .first()
                .is_some_and(|s| s.content.contains('●'))
        });
        if !grouped {
            self.gap();
        }
        let indent = 2 + depth * 2;
        match result {
            Ok(out) => {
                if let Some(change) = out.change {
                    self.remember_change(change.path, summary, change.old);
                }
                let shown = if name == "brain_write" { "" } else { summary };
                let label = if name == "brain_write" { "brain" } else { name };
                self.rows
                    .push(tool_row(depth, label, shown, &out.note, true));
                let limit = match name {
                    "bash" => 5,
                    "edit" | "write" => 80,
                    _ => 16,
                };
                for line in out.detail.iter().take(limit) {
                    self.rows.push(detail_row(line.kind, &line.text, indent));
                }
                if out.detail.len() > limit {
                    let hint = if limit == 80 {
                        ", /diff shows everything"
                    } else {
                        ""
                    };
                    let more = format!("… {} more lines{hint}", out.detail.len() - limit);
                    self.rows.push(detail_row(LineKind::Dim, &more, indent));
                }
            }
            Err(error) => {
                self.rows.push(tool_row(depth, name, summary, "", false));
                for line in error.lines().take(6) {
                    self.rows.push(detail_row(LineKind::Dim, line, indent));
                }
            }
        }
    }

    fn remember_change(&mut self, path: PathBuf, name: &str, old: Option<String>) {
        let known = self.changed.iter().position(|c| c.path == path);
        let mut change = match known {
            Some(at) => self.changed.remove(at),
            None => Changed {
                path,
                name: name.to_string(),
                old,
                note: String::new(),
            },
        };
        let now = std::fs::read_to_string(&change.path).unwrap_or_default();
        let (_, added, removed) = tools::diff(change.old.as_deref().unwrap_or_default(), &now);
        change.note = format!("+{added} -{removed}");
        self.changed.push(change);
    }

    fn show_changes(&mut self, filter: &str) {
        let mut rows = Vec::new();
        for change in self.changed.iter().filter(|c| c.name.contains(filter)) {
            let now = std::fs::read_to_string(&change.path);
            let gone = now.is_err();
            let old = change.old.as_deref().unwrap_or_default();
            let (lines, added, removed) = tools::diff(old, &now.unwrap_or_default());
            let state = match (&change.old, gone) {
                (_, true) => ", no longer there",
                (None, _) => ", new file",
                _ if lines.is_empty() => ", back to the original",
                _ => "",
            };
            rows.push(Row::default());
            rows.push(tool_row(
                0,
                &change.name,
                &format!("+{added} -{removed}{state}"),
                "",
                true,
            ));
            rows.extend(lines.iter().map(|l| detail_row(l.kind, &l.text, 2)));
        }
        if rows.is_empty() {
            let text = if self.changed.is_empty() {
                "No edits in this conversation yet. Changes made by shell commands are not listed here."
            } else {
                "No changed file matches."
            };
            return self.info(text);
        }
        self.rows.extend(rows);
    }

    fn loaded(&mut self, event: Loaded) {
        match event {
            Loaded::Mcp => {
                let errors = self.mcp.get().map(|m| m.errors.clone()).unwrap_or_default();
                for (name, error) in errors {
                    self.error(&format!("MCP server {name}: {error}"));
                }
            }
            Loaded::Models(provider, result) => {
                let Some(Overlay::Pick(picker)) = &mut self.overlay else {
                    return;
                };
                if picker.purpose != Purpose::Model {
                    return;
                }
                let at = picker
                    .items
                    .iter()
                    .position(|i| i.value == format!("loading:{provider}"));
                let Some(at) = at else { return };
                let current = picker.current().map(|i| i.value);
                let items: Vec<Item> = match result {
                    Ok(models) => models
                        .into_iter()
                        .map(|m| {
                            Item::new(format!("{provider}/{m}"), "", format!("{provider}/{m}"))
                        })
                        .collect(),
                    Err(error) => vec![Item::new(
                        provider.clone(),
                        format!("cannot list models: {}", clip(&error, 80)),
                        format!("login:{provider}"),
                    )],
                };
                picker.items.splice(at..=at, items);
                if let Some(current) = current {
                    picker.select(&current);
                }
            }
        }
    }

    fn agent_now(&self) -> Result<tokio::sync::MutexGuard<'_, Agent>> {
        self.agent
            .try_lock()
            .map_err(|_| anyhow::anyhow!("the agent is still working"))
    }

    fn apply_config(&mut self) {
        let env = Env::new(
            self.cwd.clone(),
            self.cfg.clone(),
            self.mode.clone(),
            self.mcp.clone(),
            self.ui.clone(),
        );
        if let Ok(mut agent) = self.agent.try_lock() {
            agent.reload(Arc::new(env));
        }
        self.refresh_brain();
    }

    fn save_config(&mut self) {
        if let Err(error) = self.cfg.save() {
            self.error(&format!("Could not save the settings: {error:#}"));
        }
    }

    fn set_model(&mut self, text: &str) {
        let model = match ModelRef::parse(text, &self.cfg) {
            Ok(model) => model,
            Err(error) => return self.error(&format!("{error:#}")),
        };
        if !provider::is_ready(&self.cfg, &model.provider) {
            return self.login(&model.provider);
        }
        let agent = self.agent.clone();
        let Ok(mut agent) = agent.try_lock() else {
            return self.error("The agent is still working.");
        };
        agent.set_model(model.clone());
        self.model = model;
        self.cfg.model = Some(self.model.to_string());
        self.save_config();
        self.info(&format!("Model: {}", self.model));
    }

    fn set_effort(&mut self, value: &str) {
        if let Some(rest) = value.strip_prefix("haunt") {
            self.haunt = match rest.trim() {
                "off" => false,
                "on" => true,
                _ => !self.haunt,
            };
            return self.info(if self.haunt {
                "Haunt: on. Helpers explore, build and check in parallel, which uses more tokens."
            } else {
                "Haunt: off"
            });
        }
        if !EFFORTS.contains(&value) {
            return self.error(&format!(
                "Effort is one of: {}. Turn on helpers with: haunt",
                EFFORTS.join(", ")
            ));
        }
        self.cfg.effort = value.into();
        self.save_config();
        let effort = self.cfg.effort().map(str::to_string);
        if let Ok(mut agent) = self.agent.try_lock() {
            agent.effort = effort;
        }
        let levels = provider::efforts(&self.model.provider, &self.model.model);
        let model = self.model_label();
        match provider::fit_effort(value, levels) {
            _ if value == "auto" => self.info("Effort: auto"),
            Some(used) if used == value => self.info(&format!("Effort: {value}")),
            Some(used) => self.info(&format!("Effort: {value}. {model} will use {used}.")),
            None => self.info(&format!("Effort: {value}. {model} has no effort setting.")),
        }
    }

    fn login(&mut self, provider: &str) {
        if provider::catalog(&self.cfg, provider).is_some_and(|f| f.keyless() || f.needs_account())
        {
            return self.info(&format!(
                "Run bax login {provider} in the terminal, then start bax again."
            ));
        }
        match provider::endpoint(&self.cfg, provider) {
            None => self.error(&format!("Unknown provider {provider}.")),
            Some(_) => {
                self.overlay = Some(Overlay::Secret {
                    provider: provider.into(),
                    value: String::new(),
                })
            }
        }
    }

    fn open_models(&mut self, filter: &str) {
        let mut items = Vec::new();
        for name in provider::provider_names(&self.cfg) {
            let about = provider::BUILTIN
                .iter()
                .find(|b| b.name == name)
                .map(|b| b.about)
                .unwrap_or("custom");
            if provider::is_ready(&self.cfg, &name) {
                items.push(Item::new(
                    format!("{name}/…"),
                    "loading models",
                    format!("loading:{name}"),
                ));
                let (cfg, sender) = (self.cfg.clone(), self.loaded.clone());
                tokio::spawn(async move {
                    let result = provider::list_models(&cfg, &name)
                        .await
                        .map_err(|e| format!("{e:#}"));
                    sender.send(Loaded::Models(name, result)).ok();
                });
            } else {
                let hint = format!("{about}, enter to add a key");
                items.push(Item::new(name.clone(), hint, format!("login:{name}")));
            }
        }
        let mut picker = Picker::new(Purpose::Model, "Model", items);
        picker.query = filter.to_string();
        self.overlay = Some(Overlay::Pick(picker));
    }

    fn open_settings(&mut self, at: &str) {
        let on = |v: bool| if v { "on" } else { "off" };
        let layout = match self.cfg.layout {
            Layout::Inline => "inline, in the terminal history",
            Layout::Full => "full screen with a side panel",
        };
        let compact = match self.cfg.compact_at {
            0 => "never".to_string(),
            limit => format!("at {}k tokens", limit / 1000),
        };
        let items = vec![
            Item::new("Layout", layout, "layout"),
            Item::new("Mascot", on(self.cfg.mascot), "mascot"),
            Item::new("Default mode", self.cfg.mode.label(), "mode"),
            Item::new("Effort", self.cfg.effort.clone(), "effort"),
            Item::new("Compact automatically", compact, "compact"),
            Item::new("Model", self.model_label(), "model"),
            Item::new(
                "System prompt",
                if prompt::is_custom() {
                    "custom"
                } else {
                    "built in"
                },
                "system",
            ),
            Item::new("Brain", self.brain_line.clone(), "brain"),
        ];
        let mut picker = Picker::new(Purpose::Settings, "Settings", items);
        picker.select(at);
        self.overlay = Some(Overlay::Pick(picker));
    }

    fn cycle_setting(&mut self, name: &str) {
        match name {
            "layout" => self.toggle_layout(),
            "mascot" => self.cfg.mascot = !self.cfg.mascot,
            "mode" => {
                self.cfg.mode = self.cfg.mode.next();
                agent::set_mode(&self.mode, self.cfg.mode);
            }
            "effort" => {
                let at = EFFORTS
                    .iter()
                    .position(|e| *e == self.cfg.effort)
                    .unwrap_or(0);
                self.cfg.effort = EFFORTS[(at + 1) % EFFORTS.len()].into();
                let effort = self.cfg.effort().map(str::to_string);
                if let Ok(mut agent) = self.agent.try_lock() {
                    agent.effort = effort;
                }
            }
            "compact" => {
                let steps = [150_000, 400_000, 800_000, 0, 60_000];
                let at = steps
                    .iter()
                    .position(|s| *s == self.cfg.compact_at)
                    .unwrap_or(steps.len() - 1);
                self.cfg.compact_at = steps[(at + 1) % steps.len()];
                self.apply_config();
            }
            "model" => return self.open_models(""),
            "system" => {
                self.edit_system = true;
                return;
            }
            _ => {}
        }
        self.save_config();
    }

    fn toggle_layout(&mut self) {
        self.cfg.layout = match self.cfg.layout {
            Layout::Inline => Layout::Full,
            Layout::Full => Layout::Inline,
        };
    }

    fn resume(&mut self, id: &str) {
        let session = match Session::load(id) {
            Ok(session) => session,
            Err(error) => return self.error(&format!("{error:#}")),
        };
        let past = session.messages.clone();
        let agent = self.agent.clone();
        let Ok(mut agent) = agent.try_lock() else {
            return self.error("The agent is still working.");
        };
        agent.start_over();
        agent.session = session;
        let model = agent.model.clone();
        agent.set_model(model);
        self.usage = Usage::default();
        self.changed.clear();
        self.replay(&past);
    }

    fn open_system_prompt(&mut self) {
        let path = prompt::custom_path();
        let result = (|| -> Result<()> {
            if !prompt::is_custom() {
                std::fs::write(&path, prompt::DEFAULT)?;
            }
            let editor = std::env::var("VISUAL")
                .or_else(|_| std::env::var("EDITOR"))
                .unwrap_or("nano".into());
            let status = std::process::Command::new("/bin/sh")
                .args(["-c", &format!("{editor} \"$1\""), "sh"])
                .arg(&path)
                .status()?;
            if !status.success() {
                bail!("{editor} exited with {status}");
            }
            if std::fs::read_to_string(&path).is_ok_and(|t| t.trim() == prompt::DEFAULT.trim()) {
                std::fs::remove_file(&path)?;
            }
            Ok(())
        })();
        match result {
            Ok(()) => {
                let state = if prompt::is_custom() {
                    "custom"
                } else {
                    "built in"
                };
                self.info(&format!("System prompt: {state}."));
                self.apply_config();
            }
            Err(error) => self.error(&format!("{error:#}")),
        }
    }

    fn command(&mut self, name: &str, args: &str) -> Result<()> {
        match name {
            "help" => {
                self.gap();
                for (name, about) in COMMANDS {
                    self.rows.push(Row::new(Line::from(vec![
                        Span::raw(format!("  /{name:<10}")),
                        Span::styled(about, dim()),
                    ])));
                }
                self.rows.push(Row::default());
                self.info("enter send · alt+enter, ctrl+j or \\ then enter for a new line");
                self.info("shift+tab change mode · esc stop · ctrl+c twice to quit");
                self.info("pageup and pagedown scroll in the full screen layout");
            }
            "model" => match ModelRef::parse(args, &self.cfg) {
                _ if args.is_empty() => self.open_models(""),
                Ok(_) => self.set_model(args),
                Err(_) => self.open_models(args),
            },
            "login" if args.is_empty() => {
                let items = provider::provider_names(&self.cfg)
                    .into_iter()
                    .map(|n| {
                        let hint = if self.cfg.has_key(&n) {
                            "key saved"
                        } else {
                            ""
                        };
                        Item::new(n.clone(), hint, n)
                    })
                    .collect();
                self.overlay = Some(Overlay::Pick(Picker::new(
                    Purpose::Login,
                    "Add an API key",
                    items,
                )));
            }
            "login" => self.login(args),
            "logout" => {
                self.cfg.remove_key(args)?;
                self.apply_config();
                self.info(&format!("Removed the {args} key."));
            }
            "effort" if args.is_empty() => {
                let levels = provider::efforts(&self.model.provider, &self.model.model);
                let hint = |level: &str| match level {
                    "auto" => "the model's own default",
                    "low" => "quick answers and small changes",
                    "medium" => "everyday work with a clear goal",
                    "high" => "tricky work where details matter",
                    "xhigh" => "deeper thinking, uses more tokens",
                    _ => "the hardest problems, slowest",
                };
                let mut items: Vec<Item> = std::iter::once(&"auto")
                    .chain(levels)
                    .map(|e| Item::new(*e, hint(e), *e))
                    .collect();
                let (state, next) = match self.haunt {
                    true => ("on, pick to turn it off", "haunt off"),
                    false => (
                        "off, helpers work in parallel and check each other",
                        "haunt on",
                    ),
                };
                items.push(Item::new("haunt", state, next));
                let mut picker = Picker::new(Purpose::Effort, "Effort", items);
                picker.select(provider::fit_effort(&self.cfg.effort, levels).unwrap_or("auto"));
                self.overlay = Some(Overlay::Pick(picker));
            }
            "effort" => self.set_effort(args),
            "research" if args.is_empty() => {
                bail!("write what to look into, for example /research best e-ink monitors")
            }
            "research" => self.send_as(args.to_string(), Way::Research),
            "mode" if args.is_empty() => {
                let items = Mode::ALL
                    .iter()
                    .map(|m| Item::new(m.label(), m.about(), m.name()))
                    .collect();
                let mut picker = Picker::new(Purpose::Mode, "Mode", items);
                picker.select(self.current_mode().name());
                self.overlay = Some(Overlay::Pick(picker));
            }
            "mode" => match Mode::parse(args) {
                Some(mode) => agent::set_mode(&self.mode, mode),
                None => bail!("mode is one of: ask, edits, plan, auto"),
            },
            "settings" => self.open_settings("layout"),
            "layout" => {
                self.toggle_layout();
                self.save_config();
            }
            "system" => match args {
                "" => {
                    let state = if prompt::is_custom() {
                        format!("custom, from {}", show_path(&prompt::custom_path()))
                    } else {
                        "built in".into()
                    };
                    self.info(&format!(
                        "System prompt: {state}. Use /system edit or /system reset."
                    ));
                    for file in prompt::instruction_files(&self.cwd) {
                        self.info(&format!("Also included: {}", show_path(&file)));
                    }
                    self.gap();
                    for line in prompt::base().lines() {
                        self.rows
                            .push(Row::new(Span::styled(format!("  {line}"), code())).hang(2));
                    }
                }
                "edit" => self.edit_system = true,
                "reset" => {
                    let path = prompt::custom_path();
                    if path.exists() {
                        std::fs::rename(&path, path.with_extension("md.bak"))?;
                        self.info(&format!(
                            "Back to the built in prompt. Yours is kept in {}",
                            show_path(&path.with_extension("md.bak"))
                        ));
                        self.apply_config();
                    } else {
                        self.info("The built in prompt is already in use.");
                    }
                }
                _ => bail!("use /system, /system edit or /system reset"),
            },
            "brain" => self.brain_command(args)?,
            "diff" => self.show_changes(args),
            "remember" => {
                if args.is_empty() {
                    bail!("write what to remember, for example /remember I deploy with Cloudflare");
                }
                self.send(format!("Save this in my second brain, following its rules. Search for a fitting note first:\n\n{args}"));
            }
            "mcp" => {
                if crate::studio::servers(&self.cfg).is_empty() {
                    self.info(
                        "No MCP servers. Add one in the shell: bax mcp add <name> -- <command>",
                    );
                } else if let Some(mcp) = self.mcp.get() {
                    let lines: Vec<String> = mcp
                        .status()
                        .into_iter()
                        .map(|(name, tools)| format!("{name}: connected, {tools} tools"))
                        .chain(
                            mcp.errors
                                .iter()
                                .map(|(name, error)| format!("{name}: {error}")),
                        )
                        .collect();
                    self.info(&lines.join("\n"));
                } else {
                    self.info("Still connecting.");
                }
            }
            "commands" => {
                self.custom = commands::load(&self.cwd);
                if self.custom.is_empty() {
                    self.info("No commands yet. Put a Markdown file in ~/.bax/commands or .bax/commands, $ARGUMENTS is replaced by what you type.");
                }
                for command in self.custom.clone() {
                    self.info(&format!("/{}  {}", command.name, command.about));
                }
            }
            "migrate" => {
                for line in migrate::run(&self.cwd)? {
                    self.info(&line);
                }
                self.custom = commands::load(&self.cwd);
                self.apply_config();
            }
            "resume" => {
                let mut sessions = session::list();
                sessions.retain(|s| s.members.is_empty());
                if sessions.is_empty() {
                    bail!("there are no saved conversations yet");
                }
                let items = sessions
                    .into_iter()
                    .map(|s| {
                        Item::new(
                            s.title,
                            format!("{}, {}", session::age(s.updated), show_path(&s.cwd)),
                            s.id,
                        )
                    })
                    .collect();
                self.overlay = Some(Overlay::Pick(Picker::new(Purpose::Resume, "Resume", items)));
            }
            "new" | "clear" => {
                self.agent_now()?.start_over();
                self.usage = Usage::default();
                self.changed.clear();
                self.answer.clear();
                self.rows.clear();
                self.printed = 0;
                self.wrapped_rows = usize::MAX;
                self.redraw = true;
                self.banner();
            }
            "compact" => {
                self.start("compacting", |agent, cancel| {
                    Box::pin(async move {
                        let done = agent.compact(&cancel).await?;
                        if done {
                            agent
                                .env
                                .ui
                                .send(UiEvent::Info("Conversation compacted.".into()))
                                .ok();
                        }
                        Ok(done)
                    })
                });
            }
            "copy" => {
                if self.answer.trim().is_empty() {
                    bail!("there is no answer to copy yet");
                }
                copy(self.answer.trim())?;
                self.info("Copied.");
            }
            "onboarding" => self.welcome = Some(Welcome::default()),
            "quit" | "exit" => self.quit = true,
            _ => {}
        }
        Ok(())
    }

    fn brain_command(&mut self, args: &str) -> Result<()> {
        let (action, rest) = args.split_once(char::is_whitespace).unwrap_or((args, ""));
        match action {
            "" | "status" => {
                let brain = Brain::open(&self.cfg)?;
                self.info(&format!(
                    "{} ({})",
                    self.brain_line.clone(),
                    show_path(&brain.root)
                ));
                if !brain.excluded().is_empty() {
                    self.info(&format!("Off limits: {}", brain.excluded().join(", ")));
                }
                self.info("/brain search <words> · /brain connect <folder> · /brain local");
            }
            "search" => {
                let hits = Brain::open(&self.cfg)?.search(rest, 8);
                if hits.is_empty() {
                    self.info("No notes match.");
                }
                for hit in hits {
                    self.gap();
                    self.rows.push(Row::new(Line::from(vec![
                        Span::styled(format!("  {}", hit.heading), bold()),
                        Span::styled(format!("  {}", hit.path), dim()),
                    ])));
                    self.info(&hit.snippet);
                }
            }
            "connect" => {
                if rest.trim().is_empty() {
                    bail!("name the folder, for example /brain connect ~/Notes");
                }
                let path = expand_home(rest.trim().trim_matches(['"', '\'']));
                let path = if path.is_absolute() {
                    path
                } else {
                    self.cwd.join(path)
                };
                let private = brain::connect(&mut self.cfg, &path)?;
                self.apply_config();
                self.info(&format!("Connected: {}", self.brain_line.clone()));
                if !private.is_empty() {
                    self.info(&format!(
                        "Off limits: {}. Change it in ~/.bax/config.toml",
                        private.join(", ")
                    ));
                }
            }
            "local" => {
                self.cfg.brain = Default::default();
                self.save_config();
                self.apply_config();
                self.info(&format!("Using {}", self.brain_line.clone()));
            }
            _ => bail!("use /brain, /brain search, /brain connect <folder> or /brain local"),
        }
        Ok(())
    }

    fn mood_now(&self) -> Mood {
        if matches!(
            self.overlay,
            Some(Overlay::Approve { .. } | Overlay::Keys { .. })
        ) {
            return Mood::Ask;
        }
        if let Some(busy) = &self.busy {
            return if busy.label == "thinking" {
                Mood::Think
            } else {
                Mood::Work
            };
        }
        let (mood, since) = self.mood;
        if mood != Mood::Idle && since.elapsed() < Duration::from_secs(4) {
            return mood;
        }
        if self.last_key.elapsed() > Duration::from_secs(120)
            && since.elapsed() > Duration::from_secs(120)
        {
            return Mood::Sleep;
        }
        Mood::Idle
    }

    fn effort_line(&self) -> String {
        let haunt = if self.haunt { ", haunt" } else { "" };
        format!("effort {}{haunt}", self.cfg.effort)
    }

    fn status(&self) -> (String, String) {
        if let Some(busy) = &self.busy {
            let seconds = busy.since.elapsed().as_secs();
            let queued = match self.queue.len() {
                0 => String::new(),
                n => format!(" · {n} queued"),
            };
            let thought = self
                .thinking
                .lines()
                .rev()
                .find(|l| !l.trim().is_empty())
                .unwrap_or_default();
            let first = format!("{} · {seconds} s · esc to stop{queued}", busy.label);
            return (first, clip(thought.trim().trim_matches('*'), 120));
        }
        if self
            .quit_armed
            .is_some_and(|t| t.elapsed() < Duration::from_secs(2))
        {
            return ("press ctrl+c again to quit".into(), String::new());
        }
        if self.welcome.is_some() {
            return ("nice to meet you".into(), String::new());
        }
        match self.mood_now() {
            Mood::Sleep => ("zzz".into(), String::new()),
            Mood::Happy => ("done".into(), String::new()),
            Mood::Error => ("that did not work".into(), String::new()),
            _ if self.haunt => ("ready, haunt is on".into(), "type / for commands".into()),
            _ => ("ready".into(), "type / for commands".into()),
        }
    }

    fn bottom(&mut self, width: usize, height: usize, ghost: bool) -> Frame {
        let mut lines: Vec<Line<'static>> = Vec::new();
        let mut cursor = None;
        if ghost && self.cfg.mascot {
            let (first, second) = self.status();
            let sides = [String::new(), first, second];
            for (body, (index, side)) in ghost::small(self.mood_now(), self.tick)
                .into_iter()
                .zip(sides.into_iter().enumerate())
            {
                let row = Row::new(Line::from(vec![
                    Span::raw(format!(" {body}  ")),
                    Span::styled(
                        side,
                        if index == 1 {
                            Default::default()
                        } else {
                            dim()
                        },
                    ),
                ]));
                lines.push(cut(&row.line, width));
            }
        } else if self.busy.is_some() || self.quit_armed.is_some() {
            let row = Row::new(Span::styled(format!("  {}", self.status().0), dim()));
            lines.push(cut(&row.line, width));
        }
        let room = height.saturating_sub(lines.len() + 2).max(4);
        match &self.overlay {
            Some(Overlay::Pick(picker)) => {
                let rows = picker.lines(room.min(14));
                lines.extend(boxed(rows, width));
            }
            Some(Overlay::Secret { provider, value }) => {
                let rows = vec![
                    Line::from(Span::styled(format!("API key for {provider}"), bold())),
                    Line::from("•".repeat(value.chars().count().min(width.saturating_sub(6)))),
                    Line::from(Span::styled(
                        "paste the key · enter save in the keychain · esc cancel",
                        dim(),
                    )),
                ];
                lines.extend(boxed(rows, width));
            }
            Some(Overlay::Keys {
                ask,
                values,
                problem,
                ..
            }) => {
                let inner = width.saturating_sub(4);
                let at = values.len() - 1;
                let key = &ask.keys[at];
                let count = match ask.keys.len() {
                    1 => String::new(),
                    all => format!(" ({} of {all})", at + 1),
                };
                let mut rows = vec![Line::from(Span::styled(
                    format!("Paste {}{count}", key.name),
                    bold(),
                ))];
                rows.extend(wrap(&Row::new(Span::raw(key.about.clone())), inner));
                if let Some(link) = &key.link {
                    rows.extend(wrap(&Row::new(Span::raw(link.clone())), inner));
                }
                let typed = values[at].chars().count().min(inner.saturating_sub(2));
                rows.push(Line::from(format!("> {}", "•".repeat(typed))));
                let place = match ask.git {
                    secret::Git::Open => format!("{} (and adds it to .gitignore)", ask.file),
                    secret::Git::Tracked => format!("{} (git tracks this file!)", ask.file),
                    _ => ask.file.clone(),
                };
                let help = format!("bax saves it in {place}. The model never sees it");
                rows.extend(wrap(&Row::new(Span::styled(help, dim())), inner));
                if let Some(problem) = problem {
                    rows.extend(wrap(&Row::new(Span::raw(problem.clone())), inner));
                }
                let step = if values.len() < ask.keys.len() {
                    "enter next"
                } else {
                    "enter save"
                };
                rows.push(Line::from(Span::styled(
                    format!("{step} · esc do not give it"),
                    dim(),
                )));
                lines.extend(boxed(rows, width));
            }
            Some(Overlay::Approve {
                request,
                selected,
                reason,
                ..
            }) => {
                let mut rows = vec![Line::from(Span::styled(request.title.clone(), bold()))];
                let space = room.saturating_sub(8).max(2);
                let inner = width.saturating_sub(4);
                let mut body: Vec<Line> = Vec::new();
                for line in request.body.iter().take(space + 1) {
                    body.extend(wrap(&detail_row(line.kind, &line.text, 0), inner));
                }
                if body.len() > space || request.body.len() > space {
                    body.truncate(space.saturating_sub(1));
                    let more = format!(
                        "… {} lines in total, press v to see everything",
                        request.body.len()
                    );
                    body.push(Line::from(Span::styled(more, dim())));
                }
                rows.extend(body);
                rows.push(Line::default());
                if let Some(editor) = reason {
                    let (text, _, column) = editor.layout(inner.saturating_sub(18));
                    let shown = text.last().cloned().unwrap_or_default();
                    cursor = Some((lines.len() + rows.len() + 1, 2 + 18 + column));
                    rows.push(Line::from(vec![
                        Span::styled("What to do instead ", dim()),
                        Span::raw(shown),
                    ]));
                } else {
                    let mut options = vec!["Yes".to_string()];
                    if let Some(always) = &request.always {
                        options.push(format!("Yes, and allow {always} until bax closes"));
                    }
                    options.push("No, and say what to do instead".into());
                    for (index, option) in options.into_iter().enumerate() {
                        let active = index == *selected;
                        rows.push(Line::from(vec![
                            Span::raw(if active { "› " } else { "  " }),
                            Span::styled(
                                format!("{}. {option}", index + 1),
                                if active { bold() } else { dim() },
                            ),
                        ]));
                    }
                }
                lines.extend(boxed(rows, width));
            }
            None if self.welcome.is_some() => {
                if let Some(welcome) = &mut self.welcome {
                    let rows = welcome.lines(&self.cfg, width.saturating_sub(4), room);
                    lines.extend(boxed(rows, width));
                }
            }
            None => {
                let inner = width.saturating_sub(6);
                let (text, row, column) = self.editor.layout(inner);
                let limit = room.saturating_sub(2).clamp(1, 10);
                let from = row.saturating_sub(limit - 1);
                cursor = Some((lines.len() + 1 + row - from, 4 + column));
                let rows = text
                    .iter()
                    .enumerate()
                    .skip(from)
                    .take(limit)
                    .map(|(index, line)| {
                        Line::from(vec![
                            Span::styled(if index == 0 { "> " } else { "  " }, dim()),
                            Span::raw(line.clone()),
                        ])
                    })
                    .collect();
                lines.extend(boxed(rows, width));
            }
        }
        let popup = if self.overlay.is_none() {
            self.popup()
        } else {
            Vec::new()
        };
        if popup.is_empty() {
            let mut parts = vec![self.current_mode().label().to_string(), self.model_label()];
            if self.usage.input > 0 {
                parts.push(format!(
                    "{} tokens",
                    short(self.usage.input + self.usage.output)
                ));
            }
            let row = Row::new(Span::styled(format!("  {}", parts.join(" · ")), dim()));
            lines.push(cut(&row.line, width));
        } else {
            let space = height.saturating_sub(lines.len()).clamp(1, 8);
            let from = self.popup_at.saturating_sub(space - 1);
            for (index, (name, about)) in popup.into_iter().enumerate().skip(from).take(space) {
                let active = index == self.popup_at;
                let row = Row::new(Line::from(vec![
                    Span::raw(if active { "  › " } else { "    " }),
                    Span::styled(
                        format!("/{name:<12}"),
                        if active { bold() } else { Default::default() },
                    ),
                    Span::styled(about, dim()),
                ]));
                lines.push(cut(&row.line, width));
            }
        }
        Frame { lines, cursor }
    }

    fn draw(&mut self, screen: &mut Screen) -> Result<()> {
        let (width, height) = crossterm::terminal::size().unwrap_or((80, 24));
        let (width, height) = ((width as usize).max(20), (height as usize).max(8));
        match screen.layout() {
            Layout::Inline => self.draw_inline(screen, width - 1, height),
            Layout::Full => self.draw_full(screen, width, height),
        }
    }

    fn live_lines(&self, width: usize, room: usize) -> Vec<Line<'static>> {
        let rows = self.live.rows(room.min(24));
        let Some(head) = rows.first() else {
            return Vec::new();
        };
        let body: Vec<Line> = rows[1..].iter().flat_map(|r| wrap(r, width)).collect();
        let skip = body.len().saturating_sub(room);
        let mut lines = vec![Line::default(), cut(&head.line, width)];
        lines.extend(body.into_iter().skip(skip));
        lines
    }

    fn draw_inline(&mut self, screen: &mut Screen, width: usize, height: usize) -> Result<()> {
        let mut commit = Vec::new();
        for row in &self.rows[self.printed.min(self.rows.len())..] {
            commit.extend(wrap(row, width));
        }
        self.printed = self.rows.len();
        let mut frame = self.bottom(width, height - 1, true);
        let mut above: Vec<Line> = self
            .markdown
            .preview()
            .iter()
            .flat_map(|r| wrap(r, width))
            .collect();
        let room = (height - 1).saturating_sub(frame.lines.len());
        above.extend(self.live_lines(width, room.saturating_sub(3)));
        above.push(Line::default());
        let skip = above.len().saturating_sub(room);
        above.drain(..skip);
        if let Some((row, _)) = &mut frame.cursor {
            *row += above.len();
        }
        above.append(&mut frame.lines);
        if above.len() > height - 1 {
            let extra = above.len() - (height - 1);
            above.drain(..extra);
            if let Some((row, _)) = &mut frame.cursor {
                *row = row.saturating_sub(extra);
            }
        }
        screen.draw(
            &commit,
            Frame {
                lines: above,
                cursor: frame.cursor,
            },
        )
    }

    fn draw_full(&mut self, screen: &mut Screen, width: usize, height: usize) -> Result<()> {
        let side = width >= 90;
        let main = if side { width - SIDE - 3 } else { width };
        let bottom = self.bottom(main, height.saturating_sub(4), !side);
        if self.wrapped_width != main || self.wrapped_rows > self.rows.len() {
            self.wrapped.clear();
            self.wrapped_rows = 0;
            self.wrapped_width = main;
        }
        for row in &self.rows[self.wrapped_rows..] {
            self.wrapped.extend(wrap(row, main));
        }
        self.wrapped_rows = self.rows.len();
        let view = height.saturating_sub(bottom.lines.len() + 1);
        let mut preview: Vec<Line> = self
            .markdown
            .preview()
            .iter()
            .flat_map(|r| wrap(r, main))
            .collect();
        preview.extend(self.live_lines(main, view.saturating_sub(4)));
        self.page = view.saturating_sub(2).max(1);
        let total = self.wrapped.len() + preview.len();
        self.scroll = self.scroll.min(total.saturating_sub(view));
        let start = total.saturating_sub(view + self.scroll);
        let mut lines: Vec<Line> = self
            .wrapped
            .iter()
            .chain(&preview)
            .skip(start)
            .take(view)
            .cloned()
            .collect();
        lines.resize(view, Line::default());
        let note = if self.scroll > 0 {
            format!("  {} lines below", self.scroll)
        } else {
            String::new()
        };
        lines.push(Line::from(Span::styled(note, dim())));
        let offset = lines.len();
        lines.extend(bottom.lines);
        let cursor = bottom.cursor.map(|(row, column)| (row + offset, column));
        if side {
            let panel = self.panel(height);
            lines = lines
                .into_iter()
                .zip(panel.into_iter().chain(std::iter::repeat(Line::default())))
                .map(|(left, right)| {
                    let mut line = pad(left, main);
                    line.spans.push(Span::styled(" │ ", dim()));
                    line.spans.extend(right.spans);
                    line
                })
                .collect();
        }
        screen.draw(&[], Frame { lines, cursor })
    }

    fn panel(&self, height: usize) -> Vec<Line<'static>> {
        let mut rows: Vec<Row> = vec![Row::default()];
        if self.cfg.mascot {
            for line in ghost::big(self.mood_now(), self.tick) {
                rows.push(Row::new(format!("{:^width$}", line, width = SIDE)));
            }
            rows.push(Row::default());
        }
        let (first, second) = self.status();
        rows.push(Row::new(clip(&first, SIDE * 2)));
        rows.push(Row::new(Span::styled(clip(&second, SIDE * 3), dim())));
        let mut section = |title: &str, lines: Vec<String>| {
            rows.push(Row::default());
            rows.push(Row::new(Span::styled(title.to_string(), bold())));
            rows.extend(lines.into_iter().map(|l| Row::new(Span::styled(l, dim()))));
        };
        section("Model", vec![self.model_label(), self.effort_line()]);
        section("Folder", vec![show_path(&self.cwd)]);
        section("Brain", vec![self.brain_line.clone()]);
        if !self.changed.is_empty() {
            let recent = self.changed.iter().rev().take(8);
            section(
                "Changed files",
                recent
                    .map(|change| {
                        let note = &change.note;
                        let name = Path::new(&change.name)
                            .file_name()
                            .unwrap_or_default()
                            .to_string_lossy();
                        format!("{name} {note}")
                    })
                    .collect(),
            );
        }
        let mut lines: Vec<Line> = rows.iter().flat_map(|r| wrap(r, SIDE)).collect();
        lines.truncate(height);
        lines
    }
}

fn tail(text: &str, room: usize) -> String {
    let count = text.chars().count();
    if count <= room {
        return text.to_string();
    }
    format!(
        "…{}",
        text.chars().skip(count - room + 1).collect::<String>()
    )
}

fn short(count: u64) -> String {
    match count {
        0..1000 => count.to_string(),
        1000..1_000_000 => format!("{:.1}k", count as f64 / 1000.0),
        _ => format!("{:.2}M", count as f64 / 1_000_000.0),
    }
}

pub fn tool_row(depth: usize, name: &str, summary: &str, note: &str, ok: bool) -> Row {
    let indent = "  ".repeat(depth);
    let mark = if ok {
        Span::raw(format!("{indent}● "))
    } else {
        Span::styled(format!("{indent}● "), red())
    };
    let mut spans = vec![mark, Span::styled(name.to_string(), bold())];
    for (text, gap) in [(summary, "  "), (note, "  ")] {
        if !text.is_empty() {
            spans.push(Span::styled(format!("{gap}{text}"), dim()));
        }
    }
    if !ok {
        spans.push(Span::styled("  failed", red()));
    }
    Row::new(Line::from(spans)).hang(depth * 2 + 2)
}

pub fn detail_row(kind: LineKind, text: &str, indent: usize) -> Row {
    let text = format!("{}{text}", " ".repeat(indent));
    match kind {
        LineKind::Plain => Row::new(text),
        LineKind::Add => Row::new(text).fill(added()),
        LineKind::Del => Row::new(text).fill(removed()),
        LineKind::Dim => Row::new(Span::styled(text, dim())),
    }
    .hang(indent + 2)
}

fn boxed(rows: Vec<Line<'static>>, width: usize) -> Vec<Line<'static>> {
    let inner = width.saturating_sub(4);
    let edge = |left: &str, right: &str| {
        Line::from(Span::styled(
            format!("{left}{}{right}", "─".repeat(width.saturating_sub(2))),
            dim(),
        ))
    };
    let mut out = vec![edge("╭", "╮")];
    for row in rows {
        let line = cut(&row, inner);
        let mut line = pad(line, inner);
        line.spans.insert(0, Span::styled("│ ", dim()));
        line.spans.push(Span::styled(" │", dim()));
        out.push(line);
    }
    out.push(edge("╰", "╯"));
    out
}

fn open_page(address: &str) -> Result<()> {
    let tool = if cfg!(target_os = "macos") {
        "open"
    } else {
        "xdg-open"
    };
    let status = std::process::Command::new(tool)
        .arg(address)
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status()
        .with_context(|| format!("{tool} is missing"))?;
    if !status.success() {
        bail!("{tool} exited with {status}");
    }
    Ok(())
}

fn copy(text: &str) -> Result<()> {
    use std::io::Write;
    let tools: [&[&str]; 3] = [
        &["pbcopy"],
        &["wl-copy"],
        &["xclip", "-selection", "clipboard"],
    ];
    for tool in tools {
        let child = std::process::Command::new(tool[0])
            .args(&tool[1..])
            .stdin(std::process::Stdio::piped())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null())
            .spawn();
        if let Ok(mut child) = child {
            if let Some(mut stdin) = child.stdin.take() {
                stdin.write_all(text.as_bytes())?;
            }
            child.wait()?;
            return Ok(());
        }
    }
    bail!("no clipboard tool found")
}
