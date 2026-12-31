use crate::brain::Brain;
use crate::config::{Config, Mode};
use crate::crew::{self, Job, Seat, Way};
use crate::mcp::Mcp;
use crate::prompt::Section;
use crate::provider::{self, ModelRef, Provider};
use crate::session::{Session, Setup};
use crate::types::{
    Delta, Msg, Native, Peer, Reply, Request, Stop, ToolCall, ToolResult, ToolSpec, Usage,
    has_pictures, hide_pictures,
};
use crate::{artifact, browser, computer, peers, project, prompt, secret, skills, tools, web};
use anyhow::{Result, anyhow, bail};
use std::collections::HashSet;
use std::path::PathBuf;
use std::sync::atomic::{AtomicU8, Ordering};
use std::sync::{Arc, Mutex};
use tokio::sync::{OnceCell, mpsc, oneshot};
use tokio_util::sync::CancellationToken;

const MAX_STEPS: usize = 200;
const COMPACT: &str = "Summarize this conversation so another session can continue it without seeing it. \
Cover the user's goal and preferences, decisions with reasons, files touched and how, what was verified, and what is left. \
Be specific with paths, names and commands. Reply with the summary only and call no tools.";

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum LineKind {
    Plain,
    Add,
    Del,
    Dim,
}

#[derive(Clone, Debug)]
pub struct Line {
    pub kind: LineKind,
    pub text: String,
}

#[derive(Debug)]
pub struct Change {
    pub path: PathBuf,
    pub old: Option<String>,
}

#[derive(Debug)]
pub struct Out {
    pub output: String,
    pub detail: Vec<Line>,
    pub note: String,
    pub change: Option<Change>,
    pub image: Option<String>,
}

impl Out {
    pub fn text(output: String) -> Out {
        Out {
            output,
            detail: Vec::new(),
            note: String::new(),
            change: None,
            image: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq)]
pub enum Decision {
    Once,
    Always,
    Deny(Option<String>),
}

pub struct Approval {
    pub title: String,
    pub body: Vec<Line>,
    pub always: Option<String>,
    pub reply: oneshot::Sender<Decision>,
}

pub enum UiEvent {
    Delta(Delta),
    StepEnd,
    ToolStart {
        name: String,
        summary: String,
        seat: Option<Seat>,
    },
    ToolEnd {
        depth: usize,
        name: String,
        summary: String,
        result: Result<Out, String>,
        seat: Option<Seat>,
    },
    Crew {
        crew: String,
        news: crew::News,
    },
    Approval(Approval),
    Secret(secret::Ask),
    Browser {
        action: serde_json::Value,
        reply: browser::Reply,
    },
    Peers {
        request: peers::Request,
        reply: peers::Reply,
    },
    Turn(usize),
    Usage(Usage),
    Info(String),
    Done(Result<bool, String>),
}

pub struct Env {
    pub cwd: PathBuf,
    pub cfg: Config,
    pub brain: Option<Brain>,
    pub ui: mpsc::UnboundedSender<UiEvent>,
    pub browser: Option<browser::Shared>,
    pub computer: Option<computer::Shared>,
    pub web: web::Web,
    mode: Arc<AtomicU8>,
    cap: Arc<AtomicU8>,
    allowed: Mutex<HashSet<String>>,
    mcp: Arc<OnceCell<Mcp>>,
}

impl Env {
    pub fn new(
        cwd: PathBuf,
        cfg: Config,
        mode: Arc<AtomicU8>,
        mcp: Arc<OnceCell<Mcp>>,
        ui: mpsc::UnboundedSender<UiEvent>,
    ) -> Env {
        let brain = Brain::open(&cfg).ok();
        Env {
            cwd,
            cfg,
            brain,
            ui,
            browser: None,
            computer: None,
            web: web::Web::default(),
            mode,
            cap: Arc::new(AtomicU8::new(FREE)),
            allowed: Mutex::default(),
            mcp,
        }
    }

    pub fn with_browser(mut self, seen: browser::Shared) -> Env {
        self.browser = Some(seen);
        self
    }

    pub fn with_computer(mut self, granted: computer::Shared) -> Env {
        self.computer = (self.cfg.computer != "never").then_some(granted);
        self
    }

    pub fn is_allowed(&self, rule: &str) -> bool {
        self.allowed.lock().is_ok_and(|a| a.contains(rule))
    }

    pub fn with_cap(mut self, cap: Arc<AtomicU8>) -> Env {
        self.cap = cap;
        self
    }

    pub fn mode(&self) -> Mode {
        let mode = get_mode(&self.mode);
        match self.cap.load(Ordering::Relaxed) {
            FREE => mode,
            _ => mode.at_most(get_mode(&self.cap)),
        }
    }

    fn send(&self, event: UiEvent) {
        self.ui.send(event).ok();
    }

    pub async fn mcp(&self) -> &Mcp {
        self.mcp
            .get_or_init(|| Mcp::connect(crate::studio::servers(&self.cfg), self.cwd.clone()))
            .await
    }

    pub async fn approve(
        &self,
        title: &str,
        body: Vec<Line>,
        always: Option<(String, String)>,
        depth: usize,
        cancel: &CancellationToken,
    ) -> Result<()> {
        if self.mode() == Mode::Auto {
            return Ok(());
        }
        if let Some((rule, _)) = &always
            && self.is_allowed(rule)
        {
            return Ok(());
        }
        let (reply, answer) = oneshot::channel();
        let body = hidden(body);
        let title = if depth > 0 {
            format!("{title} (delegated task)")
        } else {
            title.to_string()
        };
        self.send(UiEvent::Approval(Approval {
            title,
            body,
            always: always.as_ref().map(|a| a.1.clone()),
            reply,
        }));
        let decision = tokio::select! {
            _ = cancel.cancelled() => bail!("interrupted by the user"),
            answer = answer => answer.unwrap_or(Decision::Deny(None)),
        };
        match decision {
            Decision::Once => Ok(()),
            Decision::Always => {
                if let Some((rule, _)) = always {
                    if rule == "edits" {
                        set_mode(&self.mode, Mode::Edits);
                        self.cap.store(FREE, Ordering::Relaxed);
                    } else if let Ok(mut allowed) = self.allowed.lock() {
                        allowed.insert(rule);
                    }
                }
                Ok(())
            }
            decision => Err(tools::declined(decision)),
        }
    }
}

fn hidden(mut lines: Vec<Line>) -> Vec<Line> {
    for line in &mut lines {
        if let std::borrow::Cow::Owned(text) = secret::hide(&line.text) {
            line.text = text;
        }
    }
    lines
}

pub const FREE: u8 = u8::MAX;

pub fn get_mode(cell: &AtomicU8) -> Mode {
    Mode::ALL[cell.load(Ordering::Relaxed) as usize % Mode::ALL.len()]
}

pub fn set_mode(cell: &AtomicU8, mode: Mode) {
    let index = Mode::ALL.iter().position(|m| *m == mode).unwrap_or(0);
    cell.store(index as u8, Ordering::Relaxed);
}

pub struct Agent {
    pub env: Arc<Env>,
    pub model: ModelRef,
    pub effort: Option<String>,
    pub session: Session,
    pub usage: Usage,
    pub notice: Option<String>,
    pub answering: Option<Peer>,
    pub origin: Option<String>,
    pub attached: Vec<Attached>,
    pub way: Way,
    pub artifact: Option<String>,
    pub context: Option<String>,
    told_artifact: Option<String>,
    told_way: Way,
    helpers: usize,
    role: Option<(Job, Seat)>,
    sent: usize,
    provider: Option<Box<dyn Provider>>,
    checked: bool,
    told_mode: Mode,
    depth: usize,
    blind: bool,
}

enum Step {
    Reply(Box<Reply>),
    Cancelled(String),
}

async fn current_tools(
    env: Arc<Env>,
    chat: bool,
    depth: usize,
    job: Option<Job>,
    crew: bool,
) -> Vec<ToolSpec> {
    let mcp = env.mcp();
    if let Some(job) = job {
        let mut tools = tools::specs(false, false, false);
        tools.extend(web::specs());
        if job.allows("mcp__", chat) {
            tools.extend(mcp.await.specs());
        }
        tools.retain(|t| job.allows(&t.name, chat));
        return tools;
    }
    let app = env.browser.is_some();
    let mut tools = tools::specs(depth == 0 && !chat, app, app && depth == 0);
    if chat {
        let kept = ["brain_", "browser_", "sessions_", "artifact_", skills::TOOL];
        tools.retain(|t| kept.iter().any(|k| t.name.starts_with(k)));
    }
    if depth == 0 && env.computer.is_some() {
        tools.extend(computer::specs());
    }
    if crew {
        tools.extend(web::specs());
        tools.push(crew::spec());
    }
    tools.extend(mcp.await.specs());
    tools
}

fn same_tools(old: &[ToolSpec], new: &[ToolSpec]) -> bool {
    old.len() == new.len()
        && new.iter().all(|tool| {
            old.iter()
                .any(|t| t.name == tool.name && t.schema == tool.schema)
        })
}

fn is_stale_thinking(error: &anyhow::Error) -> bool {
    format!("{error:#}").contains("The block is bound to a different conversation")
}

pub struct Attached {
    pub path: String,
    pub file: Option<String>,
}

fn files_note(attached: &[Attached]) -> Option<String> {
    let lines: Vec<String> = attached
        .iter()
        .enumerate()
        .filter_map(|(at, a)| Some((at + 1, a.file.as_ref()?)))
        .map(|(at, file)| format!("[bax: picture {at} is the file {file}]"))
        .collect();
    (!lines.is_empty()).then(|| lines.join("\n"))
}

fn refuses_pictures(error: &anyhow::Error) -> bool {
    let text = format!("{error:#}").to_lowercase();
    [
        "image",
        "vision",
        "multimodal",
        "inline_data",
        "inlinedata",
        "must be a string",
    ]
    .iter()
    .any(|word| text.contains(word))
}

impl Agent {
    pub fn new(env: Arc<Env>, model: ModelRef, session: Session) -> Agent {
        let effort = env.cfg.effort().map(str::to_string);
        Agent {
            env,
            model,
            effort,
            session,
            usage: Usage::default(),
            notice: None,
            answering: None,
            origin: None,
            attached: Vec::new(),
            way: Way::Normal,
            artifact: None,
            context: None,
            told_artifact: None,
            told_way: Way::Normal,
            helpers: 0,
            role: None,
            sent: 0,
            provider: None,
            checked: false,
            told_mode: Mode::Ask,
            depth: 0,
            blind: false,
        }
    }

    pub fn helper(env: Arc<Env>, model: ModelRef, session: Session, job: Job, seat: Seat) -> Agent {
        let mut agent = Agent::new(env, model, session);
        agent.depth = 1;
        agent.role = Some((job, seat));
        agent
    }

    pub fn set_model(&mut self, model: ModelRef) {
        self.model = model;
        self.blind = false;
        self.provider = None;
        self.session.model = self.model.to_string();
    }

    pub fn reload(&mut self, env: Arc<Env>) {
        self.env = env;
        self.effort = self.env.cfg.effort().map(str::to_string);
        self.checked = false;
        self.provider = None;
    }

    pub fn start_over(&mut self) {
        self.session = Session::new(self.env.cwd.clone(), self.model.to_string());
        self.usage = Usage::default();
        self.provider = None;
        self.checked = false;
        self.told_mode = Mode::Ask;
        self.told_way = Way::Normal;
        self.told_artifact = None;
    }

    async fn prepare(&mut self) -> Result<()> {
        if !self.checked || self.session.setup.is_none() {
            let job = self.role.as_ref().map(|r| r.0);
            let (chat, crew) = (self.session.chat, self.session.crew);
            let mut tools = current_tools(self.env.clone(), chat, self.depth, job, crew).await;
            if self.session.project.is_some() {
                tools.push(project::tool());
            }
            match &mut self.session.setup {
                Some(setup) if same_tools(&setup.tools, &tools) => {}
                Some(setup) => {
                    setup.tools = tools;
                    self.session.drop_thinking = true;
                }
                None => {
                    let told = self.sections();
                    let folders = self.env.brain.as_ref().map(|b| b.folders());
                    self.session.setup = Some(Setup {
                        system: prompt::render(&told, folders),
                        tools,
                        told,
                    });
                }
            }
            self.checked = true;
        }
        if self.provider.is_none() {
            self.provider = Some(provider::build(&self.env.cfg, &self.model)?);
        }
        Ok(())
    }

    fn sections(&self) -> Vec<Section> {
        let brain = self.env.brain.as_ref();
        if let Some((job, _)) = &self.role {
            let cwd = (!self.session.chat).then_some(self.env.cwd.as_path());
            return prompt::helper(job.role(), cwd, brain);
        }
        let mut own = Vec::new();
        let cwd = (!self.session.chat).then_some(self.env.cwd.as_path());
        if let Some(text) = skills::overview(cwd, &self.env.cfg) {
            own.push(prompt::section("Skills", text));
        }
        let project = self.session.project.as_deref();
        if let Some(project) = project.and_then(|id| project::load(id).ok()) {
            own.push(prompt::section("Project", project.section()));
        }
        if let Some(tree) = &self.session.worktree {
            own.push(prompt::section("Worktree", crate::worktree::section(tree)));
        }
        if self.depth == 0 && self.env.computer.is_some() {
            own.push(prompt::section("Computer", computer::ABOUT));
        }
        if self.session.chat {
            let mut out = prompt::chat(brain, self.env.browser.is_some());
            out.extend(own);
            return out;
        }
        let ready: Vec<String> = if self.depth == 0 {
            provider::provider_names(&self.env.cfg)
                .into_iter()
                .filter(|name| provider::is_ready(&self.env.cfg, name))
                .collect()
        } else {
            Vec::new()
        };
        let mut out = prompt::code(&self.env.cwd, brain, &ready, self.env.browser.is_some());
        out.extend(own);
        out
    }

    pub fn set_project(&mut self, project: Option<String>) {
        self.session.project = project;
        self.checked = false;
    }

    fn news(&mut self) -> Option<String> {
        let now = self.sections();
        let setup = self.session.setup.as_mut()?;
        let changes = prompt::changes(&setup.told, &now);
        setup.told = now;
        changes
    }

    fn save(&mut self) {
        if self.depth == 0
            && let Err(error) = self.session.save()
        {
            self.env.send(UiEvent::Info(format!(
                "Could not save the session: {error:#}"
            )));
        }
    }

    async fn step(
        &mut self,
        extra: Option<&Msg>,
        quiet: bool,
        cancel: &CancellationToken,
    ) -> Result<Step> {
        match self.attempt(extra, quiet, cancel).await {
            Err(error) if !self.session.drop_thinking && is_stale_thinking(&error) => {
                self.session.drop_thinking = true;
                self.save();
                self.attempt(extra, quiet, cancel).await
            }
            Err(error)
                if !self.blind
                    && has_pictures(&self.session.messages)
                    && refuses_pictures(&error) =>
            {
                self.blind = true;
                let own = |msg: &Msg| matches!(msg, Msg::User { images, .. } if !images.is_empty());
                if self.depth == 0 && self.session.messages.iter().any(own) {
                    self.env.send(UiEvent::Info(format!(
                        "{} cannot see pictures, so it only gets the text",
                        self.model.model
                    )));
                }
                self.attempt(extra, quiet, cancel).await
            }
            result => result,
        }
    }

    async fn attempt(
        &mut self,
        extra: Option<&Msg>,
        quiet: bool,
        cancel: &CancellationToken,
    ) -> Result<Step> {
        crate::stats::allow(&self.env.cfg, &self.model)?;
        let setup = self
            .session
            .setup
            .as_ref()
            .ok_or_else(|| anyhow!("the conversation is not ready"))?;
        let mut messages = std::borrow::Cow::Borrowed(self.session.messages.as_slice());
        if let Some(extra) = extra {
            messages.to_mut().push(extra.clone());
        }
        if self.blind && has_pictures(&messages) {
            hide_pictures(messages.to_mut());
        }
        let levels = provider::efforts(&self.model.provider, &self.model.model);
        let request = Request {
            model: &self.model.model,
            effort: self
                .effort
                .as_deref()
                .and_then(|effort| provider::fit_effort(effort, levels)),
            system: &setup.system,
            tools: &setup.tools,
            messages: &messages,
            drop_thinking: self.session.drop_thinking,
        };
        let provider = self
            .provider
            .as_mut()
            .ok_or_else(|| anyhow!("no provider"))?;
        let (tx, mut rx) = mpsc::unbounded_channel();
        let mut partial = String::new();
        let env = self.env.clone();
        let mut forward = |delta: Delta| {
            if let Delta::Text(text) = &delta {
                partial.push_str(text);
            }
            if !quiet {
                env.send(UiEvent::Delta(delta));
            }
        };
        let result = {
            let turn = provider.turn(&request, &tx);
            tokio::pin!(turn);
            loop {
                tokio::select! {
                    biased;
                    _ = cancel.cancelled() => break None,
                    Some(delta) = rx.recv() => forward(delta),
                    result = &mut turn => break Some(result),
                }
            }
        };
        while let Ok(delta) = rx.try_recv() {
            forward(delta);
        }
        match result {
            None => Ok(Step::Cancelled(partial)),
            Some(reply) => {
                let reply = reply?;
                crate::stats::record(&self.model.to_string(), reply.usage);
                Ok(Step::Reply(Box::new(reply)))
            }
        }
    }

    pub fn rewind(&mut self, at: usize) -> Result<Vec<Msg>> {
        if at >= self.session.messages.len() {
            bail!("this message is not in the conversation any more");
        }
        let gone = self.session.messages.split_off(at);
        self.usage = Usage::default();
        self.session.used = 0;
        self.provider = None;
        self.told_mode = match self.env.mode() {
            Mode::Ask => Mode::Edits,
            _ => Mode::Ask,
        };
        self.told_way = Way::Normal;
        self.told_artifact = None;
        self.session.updated = chrono::Utc::now().timestamp();
        self.session.store()?;
        Ok(gone)
    }

    pub async fn compact(&mut self, cancel: &CancellationToken) -> Result<bool> {
        if self.session.messages.len() < 2 {
            bail!("there is nothing to compact yet");
        }
        self.prepare().await?;
        let ask = Msg::user(COMPACT);
        let Step::Reply(reply) = self.step(Some(&ask), true, cancel).await? else {
            return Ok(false);
        };
        if reply.stop != Stop::End || reply.text.trim().is_empty() {
            bail!("the model did not return a summary, the conversation is unchanged");
        }
        let title = self.session.title.clone();
        let (chat, crew) = (self.session.chat, self.session.crew);
        self.session = Session::new(self.env.cwd.clone(), self.model.to_string());
        self.session.title = title;
        self.session.chat = chat;
        self.session.crew = crew;
        self.session.messages = vec![
            Msg::user(format!(
                "Summary of our conversation so far:\n\n{}",
                reply.text.trim()
            )),
            Msg::Assistant {
                text: "Got it. I will continue from here.".into(),
                calls: Vec::new(),
                native: None,
            },
        ];
        self.usage = Usage::default();
        self.provider = None;
        self.told_mode = Mode::Ask;
        self.told_way = Way::Normal;
        self.told_artifact = None;
        self.save();
        Ok(true)
    }

    pub async fn run(&mut self, input: String, cancel: &CancellationToken) -> Result<bool> {
        let attached = std::mem::take(&mut self.attached);
        let way = self.way_for(&input);
        if way != Way::Normal && !self.session.crew {
            self.session.crew = true;
            self.checked = false;
        }
        self.prepare().await?;
        let limit = crate::provider::compact_at(&self.env.cfg, &self.model);
        if self.depth == 0
            && limit > 0
            && self.usage.input > limit
            && self.session.messages.len() > 1
        {
            self.env.send(UiEvent::Info(
                "The conversation is long, compacting it first".into(),
            ));
            if !self.compact(cancel).await? {
                return Ok(false);
            }
            self.prepare().await?;
        }
        let mode = self.env.mode();
        let note = (mode != self.told_mode).then(|| {
            let rule = match mode {
                Mode::Ask => "the user confirms every change and command",
                Mode::Edits => {
                    "file edits in the working directory need no confirmation, commands do"
                }
                Mode::Plan => "read only: explore and propose a plan, change nothing",
                Mode::Auto => "nothing needs confirmation, so be careful",
            };
            format!("[bax: permission mode is now \"{}\", {rule}]", mode.label())
        });
        self.told_mode = mode;
        let news = self.news();
        let origin = self.origin.take();
        let origin = origin.or_else(|| self.answering.as_ref().map(peers::note));
        self.sent = 0;
        self.helpers = 0;
        let plan = way.note(self.told_way);
        self.told_way = way;
        let files = files_note(&attached);
        let open = self.artifact.take();
        let artifacts = (self.env.browser.is_some() && self.depth == 0)
            .then(|| artifact::news(&self.session.id, open.as_deref(), &mut self.told_artifact))
            .flatten();
        let context = self.context.take();
        let input = secret::hide(&input).into_owned();
        let notes: Vec<String> = [
            self.notice.take(),
            news,
            note,
            plan,
            origin,
            files,
            artifacts,
            context,
        ]
        .into_iter()
        .flatten()
        .collect();
        let note = (!notes.is_empty()).then(|| secret::hide(&notes.join("\n")).into_owned());
        if self.depth == 0 {
            let at = self.session.messages.len();
            self.env.send(UiEvent::Turn(at));
        }
        self.session.messages.push(Msg::User {
            text: input,
            note,
            from: self.answering.clone(),
            images: attached.into_iter().map(|a| a.path).collect(),
        });
        if self.session.crew && self.depth == 0 {
            for msg in &self.session.messages {
                if let Msg::User {
                    text, from: None, ..
                } = msg
                {
                    self.env.web.learn_from(text);
                }
            }
        }
        self.save();

        for _ in 0..MAX_STEPS {
            let reply = match self.step(None, self.depth > 0, cancel).await? {
                Step::Reply(reply) => *reply,
                Step::Cancelled(partial) => {
                    if !partial.trim().is_empty() {
                        self.push_reply(partial, Vec::new(), None);
                    }
                    self.save();
                    return Ok(false);
                }
            };
            if reply.usage != Usage::default() {
                self.usage = reply.usage;
                self.session.used = reply.usage.input;
                if self.depth == 0 {
                    self.env.send(UiEvent::Usage(reply.usage));
                }
            }
            if self.depth == 0 {
                self.env.send(UiEvent::StepEnd);
            }
            match reply.stop {
                Stop::End | Stop::Pause => {}
                stop => {
                    if !reply.text.trim().is_empty() {
                        self.push_reply(reply.text, Vec::new(), None);
                    }
                    self.save();
                    match stop {
                        Stop::Refused(reason) => bail!("{reason}"),
                        _ => bail!(
                            "the reply hit the length limit. Say \"continue\", or run /compact"
                        ),
                    }
                }
            }
            let native = reply.native.map(|data| Native {
                provider: self.model.provider.clone(),
                model: self.model.model.clone(),
                data,
            });
            if reply.text.trim().is_empty() && reply.calls.is_empty() && native.is_none() {
                self.save();
                bail!("the model returned an empty reply");
            }
            self.push_reply(reply.text, reply.calls.clone(), native);
            if reply.calls.is_empty() {
                self.save();
                if reply.stop == Stop::Pause {
                    continue;
                }
                return Ok(true);
            }
            let mut results = Vec::new();
            for call in &reply.calls {
                results.push(self.call(call, cancel).await);
            }
            self.session.messages.push(Msg::Tools { results });
            self.save();
            if cancel.is_cancelled() {
                return Ok(false);
            }
        }
        bail!("stopped after {MAX_STEPS} steps. Say \"continue\" to go on")
    }

    fn way_for(&self, input: &str) -> Way {
        let alone = self.depth > 0 || self.answering.is_some();
        match self.way {
            _ if alone => Way::Normal,
            Way::Haunt if self.session.chat => Way::Normal,
            Way::Normal if !self.session.chat && Way::asked_in(input) => Way::Haunt,
            way => way,
        }
    }

    fn push_reply(&mut self, text: String, calls: Vec<ToolCall>, native: Option<Native>) {
        self.session.messages.push(Msg::Assistant {
            text,
            calls,
            native,
        });
    }

    async fn call(&mut self, call: &ToolCall, cancel: &CancellationToken) -> ToolResult {
        let make = |output: String, error: bool| ToolResult {
            id: call.id.clone(),
            name: call.name.clone(),
            output,
            error,
            image: None,
        };
        if cancel.is_cancelled() {
            return make("not run, interrupted by the user".into(), true);
        }
        let real = call.real();
        let (name, summary, depth) = (real.name.clone(), tools::summary(&real), self.depth);
        let seat = self.role.as_ref().map(|r| r.1.clone());
        self.env.send(UiEvent::ToolStart {
            name: name.clone(),
            summary: summary.clone(),
            seat: seat.clone(),
        });
        let known = self
            .session
            .setup
            .as_ref()
            .is_some_and(|s| s.tools.iter().any(|t| t.name == call.name));
        let result = if !known {
            Err(anyhow!("there is no tool called {} here", call.name))
        } else if call.name == "delegate" && self.depth == 0 {
            self.delegate(call, cancel).await
        } else if call.name == crew::NAME && self.depth == 0 {
            self.crew(call, cancel).await
        } else if call.name.starts_with("sessions_") {
            let answering = self.answering.as_ref();
            peers::run(&self.env, call, answering, &mut self.sent, cancel).await
        } else if call.name == project::TOOL {
            project::read(self.session.project.as_deref(), &call.args)
        } else if call.name.starts_with("artifact_") {
            artifact::run(&self.env, call, &self.session, cancel).await
        } else {
            tools::run(&self.env, &real, self.session.chat, self.depth, cancel).await
        };
        let result = result
            .map(|out| Out {
                output: secret::hide(&out.output).into_owned(),
                detail: hidden(out.detail),
                ..out
            })
            .map_err(|error| secret::hide(&format!("{error:#}")).into_owned());
        let answer = match &result {
            Ok(out) => ToolResult {
                image: out.image.clone(),
                ..make(out.output.clone(), false)
            },
            Err(error) => make(error.clone(), true),
        };
        self.env.send(UiEvent::ToolEnd {
            depth,
            name,
            summary,
            result,
            seat,
        });
        answer
    }

    async fn crew(&mut self, call: &ToolCall, cancel: &CancellationToken) -> Result<Out> {
        if self.told_way == Way::Normal {
            bail!("Deep research and Haunt are off, so work alone");
        }
        let wanted = crew::tasks(&call.args, self.session.chat)?.len();
        if self.helpers + wanted > crew::LIMIT {
            bail!(
                "one message can start up to {} helpers and {} already ran. Finish with what you have",
                crew::LIMIT,
                self.helpers
            );
        }
        self.helpers += wanted;
        let lead = crew::Lead {
            env: self.env.clone(),
            model: self.model.clone(),
            effort: self.effort.clone(),
            chat: self.session.chat,
        };
        crew::run(lead, call, cancel).await
    }

    async fn delegate(&mut self, call: &ToolCall, cancel: &CancellationToken) -> Result<Out> {
        let task = call.args["task"].as_str().filter(|t| !t.trim().is_empty());
        let task = task.ok_or_else(|| anyhow!("missing text argument \"task\""))?;
        let model = ModelRef::parse(
            call.args["model"].as_str().unwrap_or_default(),
            &self.env.cfg,
        )?;
        let body = task
            .lines()
            .map(|l| Line {
                kind: LineKind::Plain,
                text: l.into(),
            })
            .collect();
        let rule = (
            format!("delegate:{}", model.provider),
            format!("tasks for {}", model.provider),
        );
        self.env
            .approve(
                &format!("Hand a task to {model}"),
                body,
                Some(rule),
                0,
                cancel,
            )
            .await?;
        let session = Session::new(self.env.cwd.clone(), model.to_string());
        let mut child = Agent::new(self.env.clone(), model.clone(), session);
        child.depth = 1;
        let finished = Box::pin(child.run(task.to_string(), cancel)).await?;
        if !finished {
            bail!("interrupted by the user");
        }
        match child.session.messages.last() {
            Some(Msg::Assistant { text, .. }) if !text.trim().is_empty() => Ok(Out {
                output: text.clone(),
                detail: Vec::new(),
                note: format!("{model} answered"),
                change: None,
                image: None,
            }),
            _ => bail!("{model} returned no answer"),
        }
    }
}
