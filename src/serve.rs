use crate::agent::{self, Agent, Approval, Attached, Decision, Env, Line, LineKind, Out, UiEvent};
use crate::artifact;
use crate::aside;
use crate::brain::{self, Brain};
use crate::config::{Config, CustomProvider, McpConfig, Mode, home, show_path};
use crate::connectors;
use crate::crew::{self, News, Way};
use crate::group;
use crate::local;
use crate::mcp::Mcp;
use crate::peers;
use crate::provider::{self, Kind, ModelRef};
use crate::session::{self, Session};
use crate::studio;
use crate::types::{Delta, Msg, Peer, Usage, all_pictures, clip, shots};
use crate::ui::live::Live;
use crate::worktree::Worktree;
use crate::{
    commands, migrate, project, prompt, rewind, secret, ship, skills, stats, tasks, tools, voice,
    worktree,
};
use anyhow::{Context, Result, anyhow, bail};
use serde_json::{Value, json};
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicBool, AtomicU8, AtomicU64, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::Duration;
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use tokio::sync::{OnceCell, mpsc, oneshot};
use tokio_util::sync::CancellationToken;

const FILES: usize = 200;
const LINES: usize = 400;

enum Job {
    Say {
        text: String,
        model: ModelRef,
        effort: Option<String>,
        way: Way,
        attached: Vec<Attached>,
        artifact: Option<String>,
        context: Option<String>,
    },
    Compact {
        model: ModelRef,
    },
    Ask {
        text: String,
        from: Peer,
        origin: Option<String>,
        attached: Vec<Attached>,
        reply: oneshot::Sender<Result<String, String>>,
    },
    Rename(String),
    Archive(bool),
    Rewind {
        at: usize,
        files: bool,
        reply: oneshot::Sender<Result<Value, String>>,
    },
    Project(Option<String>),
    Members(Vec<String>),
    Notice(String),
}

struct Letter {
    from: Peer,
    text: String,
    origin: Option<String>,
    attached: Vec<Attached>,
}

struct Edited {
    path: PathBuf,
    name: String,
    old: Option<String>,
    end: End,
}

enum End {
    Now,
    Was(Option<String>),
}

struct Undo {
    path: PathBuf,
    name: String,
    old: Option<String>,
    new: String,
}

struct Talk {
    id: Mutex<String>,
    cwd: PathBuf,
    jobs: mpsc::UnboundedSender<Job>,
    mode: Arc<AtomicU8>,
    cap: Arc<AtomicU8>,
    asking: AtomicBool,
    busy: AtomicBool,
    cancel: Mutex<CancellationToken>,
    edited: Mutex<Vec<Edited>>,
    undo: Mutex<Vec<Undo>>,
}

struct Server {
    out: mpsc::UnboundedSender<Value>,
    talks: Mutex<HashMap<String, Arc<Talk>>>,
    moved: Mutex<HashMap<String, String>>,
    mcp: Mutex<HashMap<PathBuf, Arc<OnceCell<Mcp>>>>,
    approvals: Mutex<HashMap<u64, (String, Approval)>>,
    secrets: Mutex<HashMap<u64, (String, secret::Ask)>>,
    signing: Mutex<HashMap<String, CancellationToken>>,
    browsing: Mutex<HashMap<u64, crate::browser::Reply>>,
    asides: Mutex<HashMap<String, CancellationToken>>,
    pulls: Mutex<HashMap<String, CancellationToken>>,
    warned: Mutex<Option<(String, u8)>>,
    next: AtomicU64,
}

fn lock<T>(cell: &Mutex<T>) -> MutexGuard<'_, T> {
    cell.lock().unwrap_or_else(|e| e.into_inner())
}

pub async fn run() -> Result<()> {
    let (out, mut lines) = mpsc::unbounded_channel::<Value>();
    let writer = tokio::spawn(async move {
        let mut stdout = tokio::io::stdout();
        while let Some(line) = lines.recv().await {
            let text = format!("{line}\n");
            if stdout.write_all(text.as_bytes()).await.is_err() || stdout.flush().await.is_err() {
                break;
            }
        }
    });
    let server = Arc::new(Server {
        out,
        talks: Mutex::default(),
        moved: Mutex::default(),
        mcp: Mutex::default(),
        approvals: Mutex::default(),
        secrets: Mutex::default(),
        signing: Mutex::default(),
        browsing: Mutex::default(),
        asides: Mutex::default(),
        pulls: Mutex::default(),
        warned: Mutex::default(),
        next: AtomicU64::new(1),
    });
    let watcher = tokio::spawn(server.clone().watch());
    let mut input = BufReader::new(tokio::io::stdin()).lines();
    while let Some(line) = input.next_line().await? {
        let Ok(request) = serde_json::from_str::<Value>(&line) else {
            continue;
        };
        let server = server.clone();
        tokio::spawn(async move {
            let method = request["method"].as_str().unwrap_or_default();
            let answer = match server.handle(method, &request["params"]).await {
                Ok(result) => json!({"id": request["id"], "result": result}),
                Err(error) => json!({"id": request["id"], "error": format!("{error:#}")}),
            };
            server.out.send(answer).ok();
        });
    }
    watcher.abort();
    let talks: Vec<_> = lock(&server.talks).values().cloned().collect();
    talks.iter().for_each(|t| lock(&t.cancel).cancel());
    for _ in 0..30 {
        if !talks.iter().any(|t| t.busy.load(Ordering::SeqCst)) {
            break;
        }
        tokio::time::sleep(Duration::from_millis(100)).await;
    }
    writer.abort();
    Ok(())
}

fn text<'a>(params: &'a Value, key: &str) -> Result<&'a str> {
    params[key].as_str().ok_or_else(|| anyhow!("missing {key}"))
}

fn folder_at(params: &Value, key: &str) -> Result<PathBuf> {
    Ok(PathBuf::from(text(params, key)?))
}

fn folder(params: &Value) -> PathBuf {
    params["cwd"]
        .as_str()
        .filter(|p| !p.is_empty())
        .map(crate::config::expand_home)
        .unwrap_or_else(|| home().join("run"))
}

async fn blocking<T: Send + 'static>(
    work: impl FnOnce() -> Result<T> + Send + 'static,
) -> Result<T> {
    tokio::task::spawn_blocking(work).await?
}

impl Server {
    async fn handle(self: &Arc<Self>, method: &str, params: &Value) -> Result<Value> {
        match method {
            "hello" => {
                self.weigh();
                hello()
            }
            "sessions" => blocking(|| Ok(json!(sessions()))).await,
            "open" => {
                let id = text(params, "session")?.to_string();
                let talk = self.live(&id);
                blocking(move || {
                    let session = Session::load(&id)?;
                    let mut body = history(&session);
                    let (used, guess) = session.context();
                    body["used"] = json!(used);
                    body["guess"] = json!(guess);
                    body["changed"] = match talk {
                        Some(talk) => changes(&lock(&talk.edited), false),
                        None => changes(&edited(&id), false),
                    };
                    Ok(body)
                })
                .await
            }
            "send" => match params["session"].as_str().filter(|id| group::is_group(id)) {
                Some(id) => self.say_in_group(id, params),
                None => self.start(params).await,
            },
            "group" => self.group(params),
            "compact" => {
                let talk = self.talk(text(params, "session")?, params)?;
                let model = ready(text(params, "model")?)?;
                self.queue(&talk, Job::Compact { model })
            }
            "stop" => {
                if let Some(talk) = self.live(text(params, "session")?) {
                    lock(&talk.cancel).cancel();
                }
                Ok(Value::Null)
            }
            "mode" => {
                let mode = Mode::parse(text(params, "mode")?).context("unknown mode")?;
                if let Some(talk) = self.live(text(params, "session")?) {
                    agent::set_mode(&talk.mode, mode);
                    talk.cap.store(agent::FREE, Ordering::Relaxed);
                }
                Ok(Value::Null)
            }
            "approve" => self.approve(params),
            "secret" => {
                let (server, params) = (self.clone(), params.clone());
                blocking(move || server.secret(&params)).await
            }
            "browser" => {
                let ask = params["ask"].as_u64().context("missing ask")?;
                if let Some(reply) = lock(&self.browsing).remove(&ask) {
                    let answer = match params["error"].as_str() {
                        Some(error) => Err(error.to_string()),
                        None => Ok(params["result"].clone()),
                    };
                    reply.send(answer).ok();
                }
                Ok(Value::Null)
            }
            "rename" => self.rename(text(params, "session")?, text(params, "title")?),
            "archive" => {
                let on = params["on"].as_bool().unwrap_or(true);
                let ids = params["sessions"].as_array().context("missing sessions")?;
                for id in ids.iter().filter_map(Value::as_str) {
                    self.archive(id, on)?;
                }
                Ok(Value::Null)
            }
            "peek" => {
                let id = text(params, "session")?.to_string();
                let query = params["query"].as_str().unwrap_or_default().to_string();
                blocking(move || Ok(peek(&Session::load(&id)?, &query))).await
            }
            "forget" => {
                let id = text(params, "session")?;
                if let Some(talk) = lock(&self.talks).remove(id) {
                    lock(&talk.cancel).cancel();
                }
                let session = Session::load(id)?;
                rewind::forget(id);
                let pictures = all_pictures(&session.messages);
                let mut out = json!({"path": Session::file(id)?, "pictures": pictures});
                if let Some(tree) = session.worktree.filter(|t| t.path.is_dir()) {
                    let shared = session::list()
                        .iter()
                        .any(|s| s.id != id && s.cwd.starts_with(&tree.path));
                    out["worktree"] = json!(tree);
                    out["free"] = json!(!shared && worktree::clean(&tree));
                }
                Ok(out)
            }
            "worktree_end" => {
                let (root, branch) = (folder_at(params, "root")?, text(params, "branch")?);
                let branch = branch.to_string();
                blocking(move || Ok(json!(worktree::end(&root, &branch)?))).await
            }
            "tasks" => tasks::list(),
            "task_save" => tasks::save(params),
            "task_change" => tasks::change(text(params, "id")?, params["on"].as_bool()),
            "task_run" => {
                let task = tasks::one(text(params, "id")?)?;
                let session = self.run_task(&task).await?;
                Ok(json!(session))
            }
            "changes" => {
                let id = text(params, "session")?.to_string();
                let talk = self.live(&id);
                blocking(move || match talk {
                    Some(talk) => Ok(changes(&lock(&talk.edited), true)),
                    None => Ok(changes(&edited(&id), true)),
                })
                .await
            }
            "uncommitted" => {
                let cwd = folder(params);
                blocking(move || uncommitted(&cwd)).await
            }
            "files" => {
                let cwd = folder(params);
                blocking(move || Ok(json!(files(&cwd)))).await
            }
            "rewind_plan" => {
                let id = text(params, "session")?.to_string();
                let at = params["at"].as_u64().context("missing at")? as usize;
                blocking(move || {
                    let plan = rewind::plan(&id, at);
                    let back: Vec<&String> = plan.back.iter().map(|k| &k.name).collect();
                    Ok(json!({"back": back, "later": plan.later}))
                })
                .await
            }
            "rewind" => {
                let talk = self.talk(text(params, "session")?, params)?;
                let at = params["at"].as_u64().context("missing at")? as usize;
                let (reply, answer) = oneshot::channel();
                let files = params["files"] == true;
                self.queue(&talk, Job::Rewind { at, files, reply })?;
                let answer = answer.await.map_err(|_| anyhow!("engine stopped"))?;
                answer.map_err(|e| anyhow!("{e}"))
            }
            "fork" => {
                let id = text(params, "session")?.to_string();
                let at = params["at"].as_u64().context("missing at")? as usize;
                blocking(move || fork(&id, at)).await
            }
            "stats" => {
                renew_prices();
                blocking(stats::read).await
            }
            "git" => {
                let cwd = folder(params);
                blocking(move || {
                    let mut state = ship::state(&cwd)?;
                    state["risky"] = json!(ship::risky(&cwd)?);
                    Ok(state)
                })
                .await
            }
            "git_draft" => {
                let model = ready(text(params, "model")?)?;
                let pull = params["pull"] == true;
                let cfg = Config::load()?;
                ship::draft(&cfg, &model, folder(params), pull, names(params)).await
            }
            "git_commit" => {
                let (cwd, params) = (folder(params), params.clone());
                blocking(move || {
                    let body = params["body"].as_str().unwrap_or_default();
                    let title = text(&params, "title")?;
                    ship::commit(
                        &cwd,
                        &names(&params),
                        title,
                        body,
                        params["branch"].as_str(),
                    )
                })
                .await
            }
            "git_pull" => {
                let (cwd, params) = (folder(params), params.clone());
                blocking(move || {
                    let body = params["body"].as_str().unwrap_or_default();
                    let title = text(&params, "title")?;
                    let draft = params["draft"] == true;
                    ship::pull(&cwd, title, body, params["branch"].as_str(), draft)
                })
                .await
            }
            "speak" => {
                let voice = params["voice"].as_str().unwrap_or("marin");
                let (_, url) = provider::endpoint(&Config::load()?, "openai")
                    .context("OpenAI is not set up")?;
                let key = Config::load()?.key("openai")?;
                Ok(json!(
                    voice::speak(&url, &key, text(params, "text")?, voice).await?
                ))
            }
            "undo" => {
                let talk = self
                    .live(text(params, "session")?)
                    .context("there is nothing to undo")?;
                undo(&talk)
            }
            "place" => {
                let cwd = folder(params);
                blocking(move || Ok(place(&cwd))).await
            }
            "models" => models().await,
            "efforts" => {
                let (provider, model) = text(params, "model")?.split_once('/').unwrap_or_default();
                Ok(json!(crate::provider::efforts(provider, model)))
            }
            "providers" => Ok(json!(providers(&Config::load()?))),
            "login" => {
                let mut cfg = Config::load()?;
                if let Some(account) = params["account"].as_str() {
                    provider::free::set_account(&mut cfg, text(params, "provider")?, account)?;
                }
                cfg.set_key(text(params, "provider")?, text(params, "key")?)?;
                Ok(json!(providers(&cfg)))
            }
            "logout" => {
                let mut cfg = Config::load()?;
                cfg.remove_key(text(params, "provider")?)?;
                Ok(json!(providers(&cfg)))
            }
            "free_on" => {
                let mut cfg = Config::load()?;
                let free = provider::free::find(text(params, "name")?)
                    .context("there is no such free provider")?;
                free.turn_on(&mut cfg).await?;
                Ok(json!(providers(&cfg)))
            }
            "free_off" => {
                let mut cfg = Config::load()?;
                cfg.free.remove(text(params, "name")?);
                cfg.save()?;
                Ok(json!(providers(&cfg)))
            }
            "library" => blocking(|| Ok(local::shelf())).await,
            "library_pull" => self.pull(text(params, "id")?).await,
            "library_pause" => {
                if let Some(cancel) = lock(&self.pulls).get(text(params, "id")?) {
                    cancel.cancel();
                }
                Ok(Value::Null)
            }
            "library_remove" => {
                let model = local::find(text(params, "id")?).context("unknown model")?;
                let id = model.id();
                if lock(&self.pulls).contains_key(&id) {
                    bail!("pause the download first");
                }
                local::engine::stop(&id).await;
                blocking(move || {
                    model.remove()?;
                    Ok(model.json())
                })
                .await
            }
            "provider_add" => provider_add(params),
            "provider_remove" => {
                let mut cfg = Config::load()?;
                cfg.providers.remove(text(params, "name")?);
                cfg.save()?;
                Ok(json!(providers(&cfg)))
            }
            "configure" => {
                let answer = configure(params)?;
                if !params["budget"].is_null() {
                    *lock(&self.warned) = None;
                    self.weigh();
                }
                Ok(answer)
            }
            "brain" => blocking(|| brain_info(&Config::load()?)).await,
            "brain_graph" => blocking(|| Ok(json!(Brain::open(&Config::load()?)?.graph()))).await,
            "brain_read" => {
                let path = text(params, "path")?.to_string();
                blocking(move || {
                    let brain = Brain::open(&Config::load()?)?;
                    let path = brain.find(&path)?;
                    let relative = path.strip_prefix(&brain.root).unwrap_or(&path);
                    Ok(json!({"path": relative, "file": path, "text": std::fs::read_to_string(&path)?}))
                })
                .await
            }
            "brain_connect" => {
                let path = PathBuf::from(text(params, "path")?);
                blocking(move || {
                    let mut cfg = Config::load()?;
                    brain::connect(&mut cfg, &path)?;
                    brain_info(&cfg)
                })
                .await
            }
            "brain_local" => {
                let mut cfg = Config::load()?;
                cfg.brain = Default::default();
                cfg.save()?;
                blocking(move || brain_info(&cfg)).await
            }
            "search" => {
                let query = text(params, "query")?.to_string();
                blocking(move || Ok(search(&query))).await
            }
            "commands" => {
                let cwd = folder(params);
                Ok(json!(
                    commands::load(&cwd)
                        .iter()
                        .map(|c| json!({"name": c.name, "about": c.about, "body": c.body, "path": c.path}))
                        .collect::<Vec<_>>()
                ))
            }
            "command_save" => command_save(params),
            "skills" | "skill_save" | "skill_toggle" | "skill_import" => {
                let (method, params) = (method.to_string(), params.clone());
                blocking(move || skill(&method, &params)).await
            }
            "projects" => {
                blocking(|| {
                    let list = project::list();
                    Ok(json!(list.iter().map(|p| p.json()).collect::<Vec<_>>()))
                })
                .await
            }
            "project_save" => project::save(params),
            "project_add" => {
                let id = text(params, "id")?.to_string();
                let paths = params["paths"].as_array().into_iter().flatten();
                let paths: Vec<PathBuf> = paths.filter_map(|p| Some(p.as_str()?.into())).collect();
                blocking(move || project::add(&id, &paths)).await
            }
            "project_file" => {
                let path = project::file(text(params, "id")?, text(params, "name")?)?;
                Ok(json!(path))
            }
            "session_project" => {
                let id = text(params, "session")?;
                let project = params["project"].as_str().map(str::to_string);
                if let Some(project) = &project {
                    project::load(project)?;
                }
                match self.live(id) {
                    Some(talk) => {
                        talk.jobs.send(Job::Project(project)).ok();
                    }
                    None => {
                        let mut session = Session::load(id)?;
                        session.project = project;
                        session.store()?;
                    }
                }
                Ok(Value::Null)
            }
            "migrate" => {
                let cwd = folder(params);
                blocking(move || Ok(json!(migrate::run(&cwd)?))).await
            }
            "mcp" => Ok(json!(servers(&Config::load()?))),
            "mcp_check" => {
                let mcp = self.mcp_for(&folder(params));
                let config = studio::servers(&Config::load()?);
                let mcp = mcp
                    .get_or_init(|| Mcp::connect(config, folder(params)))
                    .await;
                let places = mcp.studios().await;
                let ready = mcp.status().into_iter();
                let failed = mcp.errors.iter();
                Ok(json!(
                    ready
                        .map(|(name, tools)| {
                            let open = places.as_ref().filter(|_| name == studio::ID);
                            json!({"name": name, "tools": tools, "open": open})
                        })
                        .chain(failed.map(|(name, error)| json!({
                            "name": name,
                            "error": error,
                            "sign_in": error == connectors::SIGN_IN,
                        })))
                        .collect::<Vec<_>>()
                ))
            }
            "connectors" => Ok(json!({
                "list": connectors::grouped()
                    .flat_map(|(group, list)| list.into_iter().map(move |c| json!({"id": c.id,
                        "title": c.title, "about": c.about, "url": c.url, "group": group})))
                    .collect::<Vec<_>>(),
            })),
            "mcp_connect" => self.connect(params).await,
            "mcp_cancel" => {
                if let Some(cancel) = lock(&self.signing).remove(text(params, "name")?) {
                    cancel.cancel();
                }
                Ok(Value::Null)
            }
            "google_forget" => {
                blocking(connectors::forget_google).await?;
                Ok(Value::Null)
            }
            "aside" => self.aside(params).await,
            "aside_stop" => {
                if let Some(cancel) = lock(&self.asides).remove(text(params, "id")?) {
                    cancel.cancel();
                }
                Ok(Value::Null)
            }
            "suggest" => {
                let cfg = Config::load()?;
                if !cfg.suggest {
                    return Ok(Value::Null);
                }
                let session = Session::load(text(params, "session")?)?;
                let model = ready(text(params, "model")?)?;
                Ok(json!(aside::suggest(&cfg, &model, &session).await?))
            }
            "artifacts" => {
                blocking(|| {
                    Ok(json!(
                        artifact::list()
                            .iter()
                            .map(|m| m.json())
                            .collect::<Vec<_>>()
                    ))
                })
                .await
            }
            "artifact" | "artifact_page" | "artifact_save" | "artifact_new"
            | "artifact_restore" | "artifact_rename" | "artifact_copy" | "artifact_file"
            | "artifact_pptx" => {
                let (method, params) = (method.to_string(), params.clone());
                blocking(move || artifacts(&method, &params)).await
            }
            "mcp_add" | "mcp_remove" | "mcp_toggle" => {
                let list = mcp_change(method, params)?;
                lock(&self.mcp).clear();
                Ok(list)
            }
            _ => bail!("unknown method {method}"),
        }
    }

    fn emit(&self, session: &str, event: &str, mut body: Value) {
        body["event"] = json!(event);
        body["session"] = json!(session);
        self.out.send(body).ok();
    }

    fn live(&self, id: &str) -> Option<Arc<Talk>> {
        lock(&self.talks).get(id).cloned()
    }

    async fn connect(&self, params: &Value) -> Result<Value> {
        let name = text(params, "name")?.to_string();
        let google = match params["client"].as_str() {
            Some(id) => Some(connectors::Client::parse(
                id,
                params["secret"].as_str().unwrap_or_default(),
            )?),
            None => None,
        };
        let answers = connectors::Answers {
            google,
            watch: params["watch"] == true,
            token: params["token"].as_str().map(str::to_string),
        };
        let cancel = CancellationToken::new();
        if let Some(old) = lock(&self.signing).insert(name.clone(), cancel.clone()) {
            old.cancel();
        }
        let step = |step: &str| self.emit("", "connecting", json!({"name": name, "text": step}));
        let result =
            connectors::connect(&name, answers, connectors::open_page, step, &cancel).await;
        if !cancel.is_cancelled() {
            lock(&self.signing).remove(&name);
        }
        let needs = result?;
        if needs.is_none() {
            lock(&self.mcp).clear();
        }
        Ok(json!({"needs": needs}))
    }

    async fn pull(&self, id: &str) -> Result<Value> {
        let model = local::find(id).context("unknown model")?;
        if local::fit::check(&model).verdict == local::fit::Verdict::No {
            bail!("{} does not fit in the memory of this Mac", model.title());
        }
        let id = model.id();
        let cancel = CancellationToken::new();
        {
            let mut pulls = lock(&self.pulls);
            if pulls.contains_key(&id) {
                bail!("{} is already being downloaded", model.title());
            }
            pulls.insert(id.clone(), cancel.clone());
        }
        let (out, name) = (self.out.clone(), id.clone());
        let tell = move |p: local::pull::Progress| {
            out.send(json!({"event": "pull", "session": "", "name": name,
                "received": p.received, "total": p.total, "rate": p.rate}))
                .ok();
        };
        let result = local::pull::pull(&model, &cancel, &tell).await;
        lock(&self.pulls).remove(&id);
        if !cancel.is_cancelled() {
            result?;
        }
        blocking(move || Ok(model.json())).await
    }

    async fn aside(&self, params: &Value) -> Result<Value> {
        let id = text(params, "id")?.to_string();
        let model = ready(text(params, "model")?)?;
        let session = params["session"].as_str().map(Session::load).transpose()?;
        let earlier = params["earlier"].as_array().cloned().unwrap_or_default();
        let messages = aside::question(session.as_ref(), &earlier, text(params, "text")?);
        let cancel = CancellationToken::new();
        lock(&self.asides).insert(id.clone(), cancel.clone());
        let effort = params["effort"].as_str().filter(|e| *e != "auto");
        let answer = aside::ask(
            &Config::load()?,
            &model,
            effort,
            aside::answer_system(),
            &messages,
            &cancel,
            |text| self.emit(&id, "aside", json!({"text": text})),
        )
        .await;
        lock(&self.asides).remove(&id);
        self.weigh();
        Ok(json!(answer?))
    }

    fn mcp_for(&self, cwd: &Path) -> Arc<OnceCell<Mcp>> {
        lock(&self.mcp)
            .entry(cwd.to_path_buf())
            .or_default()
            .clone()
    }

    async fn start(self: &Arc<Self>, params: &Value) -> Result<Value> {
        if params["session"].is_string() || params["worktree"] != true || params["chat"] == true {
            return self.send(params, None);
        }
        ready(text(params, "model")?)?;
        let cwd = folder(params);
        let about = params["title"].as_str().or(params["text"].as_str());
        let about = about.unwrap_or_default().to_string();
        let (cwd, tree) = blocking(move || worktree::make(&cwd, &about)).await?;
        let mut params = params.clone();
        params["cwd"] = json!(cwd);
        let started = self.send(&params, Some(tree.clone()));
        if started.is_err() {
            blocking(move || worktree::undo(&tree)).await.ok();
        }
        started
    }

    async fn run_task(self: &Arc<Self>, task: &tasks::Task) -> Result<String> {
        let started = self.start(&task.params()).await;
        let outcome = started.map(|s| s["session"].as_str().unwrap_or_default().to_string());
        tasks::ran(&task.id, &outcome)?;
        outcome
    }

    async fn watch(self: Arc<Self>) {
        let first = tokio::time::Instant::now() + Duration::from_secs(4);
        let mut tick = tokio::time::interval_at(first, Duration::from_secs(20));
        tick.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Delay);
        loop {
            tick.tick().await;
            for task in tasks::due().unwrap_or_default() {
                let before = task.session.as_deref().and_then(|id| self.live(id));
                if before.is_some_and(|t| t.busy.load(Ordering::SeqCst)) {
                    continue;
                }
                if let Err(error) = self.run_task(&task).await {
                    let body = json!({"title": task.name, "error": format!("{error:#}")});
                    self.emit("", "task_failed", body);
                }
            }
        }
    }

    fn send(self: &Arc<Self>, params: &Value, tree: Option<Worktree>) -> Result<Value> {
        let mut input = text(params, "text")?.trim().to_string();
        let images = params["images"].as_array().cloned().unwrap_or_default();
        if input.is_empty() && images.is_empty() {
            bail!("the message is empty");
        }
        let model = ready(text(params, "model")?)?;
        let talk = match params["session"].as_str() {
            Some(id) => self.talk(id, params)?,
            None => {
                let chat = params["chat"].as_bool().unwrap_or(false);
                let cwd = if chat {
                    home().join("run")
                } else {
                    folder(params)
                };
                let cwd = cwd
                    .canonicalize()
                    .with_context(|| format!("the folder is missing: {}", cwd.display()))?;
                let mut session = Session::new(cwd, model.to_string());
                session.chat = chat;
                if let Some(id) = params["project"].as_str() {
                    session.project = Some(project::load(id)?.id);
                }
                session.worktree = tree;
                session.title = params["title"].as_str().unwrap_or_default().to_string();
                self.begin(session, params)
            }
        };
        if let Some(rest) = input.strip_prefix('/') {
            let (name, args) = rest.split_once(char::is_whitespace).unwrap_or((rest, ""));
            let custom = commands::load(&talk.cwd);
            if let Some(custom) = custom.iter().find(|c| c.name == name) {
                input = commands::expand(&custom.body, args.trim());
            } else {
                let off = Config::load()?.skills_off;
                let cwd = home().join("run") != talk.cwd;
                let list = skills::load(cwd.then_some(talk.cwd.as_path()), &off);
                if let Some(skill) = list.iter().find(|s| s.on && s.name == name) {
                    input = skills::ask(skill, args.trim());
                }
            }
        }
        if crate::prices::is_paid(&model.provider) {
            renew_prices();
        }
        let effort = params["effort"].as_str().filter(|e| *e != "auto");
        let attached = keep(&images)?;
        let kept: Vec<String> = attached.iter().map(|a| a.path.clone()).collect();
        let job = Job::Say {
            text: input,
            model,
            effort: effort.map(str::to_string),
            way: Way::parse(params["way"].as_str().unwrap_or_default()),
            attached,
            artifact: params["artifact"].as_str().map(str::to_string),
            context: params["context"].as_str().map(|c| clip(c, 8000)),
        };
        if params["announce"] == true {
            let id = lock(&talk.id).clone();
            let mut body = params.clone();
            body["cwd"] = json!(talk.cwd);
            self.emit(&id, "asked", body);
        }
        match self.queue(&talk, job) {
            Ok(mut started) => {
                started["images"] = json!(kept);
                Ok(started)
            }
            Err(error) => {
                discard(&kept);
                Err(error)
            }
        }
    }

    fn queue(&self, talk: &Talk, job: Job) -> Result<Value> {
        if talk.busy.swap(true, Ordering::SeqCst) {
            bail!("this conversation is still working");
        }
        *lock(&talk.cancel) = CancellationToken::new();
        talk.jobs.send(job).map_err(|_| anyhow!("engine stopped"))?;
        Ok(json!({"session": *lock(&talk.id), "cwd": talk.cwd}))
    }

    fn talk(self: &Arc<Self>, id: &str, params: &Value) -> Result<Arc<Talk>> {
        if let Some(talk) = self.live(id) {
            if let Some(mode) = params["mode"].as_str().and_then(Mode::parse) {
                agent::set_mode(&talk.mode, mode);
            }
            return Ok(talk);
        }
        let session = Session::load(id)?;
        if !session.cwd.is_dir() {
            bail!("the folder is missing: {}", session.cwd.display());
        }
        Ok(self.begin(session, params))
    }

    fn begin(self: &Arc<Self>, session: Session, params: &Value) -> Arc<Talk> {
        let mode = Arc::new(AtomicU8::new(0));
        let wanted = params["mode"].as_str().and_then(Mode::parse);
        agent::set_mode(&mode, wanted.unwrap_or_default());
        let (jobs, inbox) = mpsc::unbounded_channel();
        let talk = Arc::new(Talk {
            id: Mutex::new(session.id.clone()),
            cwd: session.cwd.clone(),
            jobs,
            mode,
            cap: Arc::new(AtomicU8::new(agent::FREE)),
            asking: AtomicBool::new(false),
            busy: AtomicBool::new(false),
            cancel: Mutex::default(),
            edited: Mutex::new(edited(&session.id)),
            undo: Mutex::default(),
        });
        lock(&self.talks).insert(session.id.clone(), talk.clone());
        let weak = Arc::downgrade(&talk);
        if session.members.is_empty() {
            tokio::spawn(work(self.clone(), weak, session, inbox));
        } else {
            tokio::spawn(gather(self.clone(), weak, session, inbox));
        }
        talk
    }

    async fn peers(self: &Arc<Self>, from: &Arc<Talk>, request: peers::Request) -> Result<Value> {
        let me = lock(&from.id).clone();
        match request {
            peers::Request::List { query } => {
                let working: Vec<String> = lock(&self.talks)
                    .iter()
                    .filter(|(_, talk)| talk.busy.load(Ordering::SeqCst))
                    .map(|(id, _)| id.clone())
                    .collect();
                blocking(move || Ok(peers::list(&me, &query, &working))).await
            }
            peers::Request::Read { session } => {
                let id = self.current(session);
                blocking(move || peers::read(&id)).await
            }
            peers::Request::Ask {
                session,
                message,
                mode,
                cancel,
            } => {
                let id = self.current(session);
                if id == me {
                    bail!("that is this session");
                }
                from.asking.store(true, Ordering::SeqCst);
                let letter = Letter {
                    from: peers::peer(&me),
                    text: message,
                    origin: None,
                    attached: Vec::new(),
                };
                let answer = self.ask(letter, &id, mode, &cancel).await;
                from.asking.store(false, Ordering::SeqCst);
                Ok(json!({"text": answer?}))
            }
        }
    }

    fn current(&self, mut id: String) -> String {
        let moved = lock(&self.moved);
        while let Some(next) = moved.get(&id) {
            id = next.clone();
        }
        id
    }

    async fn ask(
        self: &Arc<Self>,
        letter: Letter,
        id: &str,
        mode: Mode,
        cancel: &CancellationToken,
    ) -> Result<String> {
        if group::is_group(id) {
            bail!("that is a group chat. Write to one of its sessions instead");
        }
        let known = self.live(id).is_some();
        let mut params = Value::Null;
        if !known {
            params = json!({"mode": Config::load()?.mode.name()});
        }
        let talk = self.talk(id, &params)?;
        let to = peers::peer(id);
        let tell = |state: &str| {
            self.emit(
                &letter.from.id,
                "peer",
                json!({"peer": to, "text": letter.text, "state": state}),
            );
        };
        let mut waited = false;
        while talk.busy.swap(true, Ordering::SeqCst) {
            if talk.asking.load(Ordering::SeqCst) {
                bail!("that session is itself waiting for another session. Try again later");
            }
            if !waited {
                tell("waiting");
                waited = true;
            }
            tokio::select! {
                _ = cancel.cancelled() => bail!("interrupted by the user"),
                _ = tokio::time::sleep(Duration::from_millis(150)) => {}
            }
        }
        *lock(&talk.cancel) = cancel.child_token();
        agent::set_mode(&talk.cap, mode);
        let own = agent::get_mode(&talk.mode);
        if letter.from.group {
            agent::set_mode(&talk.mode, mode);
        }
        tell("asked");
        let id = lock(&talk.id).clone();
        let pictures: Vec<&String> = letter.attached.iter().map(|a| &a.path).collect();
        let mut body = json!({"peer": letter.from, "text": letter.text, "title": to.title,
            "cwd": talk.cwd, "mode": own.name(), "images": pictures});
        if let Some(about) = session::summary(&id) {
            body["chat"] = json!(about.chat);
            body["model"] = json!(about.model);
        }
        if !known && let Ok(session) = Session::load(&id) {
            body["items"] = history(&session)["items"].take();
        }
        self.emit(&id, "asked", body);
        let (reply, answer) = oneshot::channel();
        let job = Job::Ask {
            text: letter.text,
            from: letter.from.clone(),
            origin: letter.origin,
            attached: letter.attached,
            reply,
        };
        talk.jobs.send(job).map_err(|_| anyhow!("engine stopped"))?;
        let answer = answer.await;
        if letter.from.group {
            let now = agent::get_mode(&talk.mode);
            if now != mode {
                self.emit(&letter.from.id, "mode", json!({"mode": now.name()}));
                if let Some(group) = self.live(&letter.from.id) {
                    agent::set_mode(&group.mode, now);
                }
            }
            agent::set_mode(&talk.mode, own);
        }
        match answer {
            Ok(Ok(text)) => Ok(text),
            Ok(Err(error)) => bail!("{error}"),
            Err(_) => bail!("the other session did not answer"),
        }
    }

    fn approve(&self, params: &Value) -> Result<Value> {
        let id = params["approval"].as_u64().context("missing approval")?;
        let (session, approval) = lock(&self.approvals)
            .remove(&id)
            .context("this question is no longer waiting")?;
        let note = params["note"].as_str().map(str::trim).unwrap_or_default();
        let decision = match text(params, "decision")? {
            "once" => Decision::Once,
            "always" => Decision::Always,
            _ => Decision::Deny((!note.is_empty()).then(|| note.to_string())),
        };
        let edits = decision == Decision::Always
            && approval.always.as_deref() == Some("edits in this folder");
        approval.reply.send(decision).ok();
        if edits {
            self.emit(&session, "mode", json!({"mode": Mode::Edits.name()}));
        }
        Ok(Value::Null)
    }

    fn secret(&self, params: &Value) -> Result<Value> {
        let id = params["ask"].as_u64().context("missing ask")?;
        let (session, ask) = lock(&self.secrets)
            .remove(&id)
            .filter(|(_, ask)| ask.is_open())
            .context("bax is no longer waiting for this key")?;
        if params["skip"].as_bool().unwrap_or(false) {
            let note = params["note"].as_str().map(str::trim).unwrap_or_default();
            ask.skip((!note.is_empty()).then(|| note.to_string()));
            return Ok(Value::Null);
        }
        let values = serde_json::from_value(params["values"].clone())
            .map_err(|_| anyhow!("the keys did not arrive"))?;
        match ask.save(&values, params["ignore"].as_bool().unwrap_or(true)) {
            Ok(answer) => ask.finish(answer),
            Err(error) => {
                lock(&self.secrets).insert(id, (session, ask));
                return Err(error);
            }
        }
        Ok(Value::Null)
    }

    fn archive(&self, id: &str, on: bool) -> Result<()> {
        match self.live(id) {
            Some(talk) => {
                talk.jobs.send(Job::Archive(on)).ok();
            }
            None => {
                let mut session = Session::load(id)?;
                session.archived = on;
                session.store()?;
            }
        }
        Ok(())
    }

    fn weigh(&self) {
        let Ok(cfg) = Config::load() else { return };
        if cfg.budget <= 0.0 {
            return;
        }
        let spent = stats::spent();
        let now = (stats::month(), stats::level(spent, cfg.budget));
        let before = lock(&self.warned).replace(now.clone());
        let known = before.map(|(month, level)| if month == now.0 { level } else { 0 });
        if known.is_some_and(|level| level < now.1) {
            let body = json!({"spent": spent, "budget": cfg.budget, "stop": cfg.budget_stop});
            self.emit("", "budget", body);
        }
    }

    fn rename(&self, id: &str, title: &str) -> Result<Value> {
        let title = clip(title.trim(), 120);
        if title.is_empty() {
            bail!("the name is empty");
        }
        if let Some(talk) = self.live(id) {
            talk.jobs.send(Job::Rename(title)).ok();
        } else {
            let mut session = Session::load(id)?;
            session.title = title;
            session.store()?;
        }
        Ok(Value::Null)
    }
}

fn finish(server: &Server, talk: &Talk, result: Result<bool>) {
    let id = lock(&talk.id).clone();
    server.weigh();
    talk.busy.store(false, Ordering::SeqCst);
    let (stopped, error) = match result {
        Ok(finished) => (!finished, None),
        Err(error) => (false, Some(format!("{error:#}"))),
    };
    let body = json!({"stopped": stopped, "error": error, "files": []});
    server.emit(&id, "done", body);
}

async fn gather(
    server: Arc<Server>,
    talk: std::sync::Weak<Talk>,
    mut session: Session,
    mut inbox: mpsc::UnboundedReceiver<Job>,
) {
    while let Some(job) = inbox.recv().await {
        let Some(talk) = talk.upgrade() else { return };
        if let Ok(disk) = Session::load(&session.id) {
            session.members = disk.members;
        }
        match job {
            Job::Say { text, attached, .. } => {
                session.archived = false;
                session.messages.push(Msg::User {
                    text,
                    note: None,
                    from: None,
                    images: attached.into_iter().map(|a| a.path).collect(),
                });
                let cancel = lock(&talk.cancel).clone();
                let result = server.round(&talk, &mut session, &cancel).await;
                finish(&server, &talk, result);
            }
            Job::Archive(on) => {
                session.archived = on;
                session.store().ok();
            }
            Job::Rename(title) => {
                session.title = title;
                session.store().ok();
            }
            Job::Members(ids) => {
                let automatic = session.title == group::title(&session.members);
                let old = std::mem::take(&mut session.members);
                session.members = ids
                    .into_iter()
                    .map(|id| {
                        let heard = old.iter().find(|m| m.id == id).map_or(0, |m| m.heard);
                        group::Member { id, heard }
                    })
                    .collect();
                if automatic {
                    session.title = group::title(&session.members);
                }
                session.store().ok();
                talk.busy.store(false, Ordering::SeqCst);
            }
            Job::Compact { .. } => finish(
                &server,
                &talk,
                Err(anyhow!("a group chat does not need compacting")),
            ),
            Job::Ask { reply, .. } => {
                reply.send(Err("a group chat cannot answer".into())).ok();
            }
            Job::Rewind { reply, .. } => {
                talk.busy.store(false, Ordering::SeqCst);
                reply.send(Err("a group chat cannot go back".into())).ok();
            }
            Job::Notice(_) | Job::Project(_) => {}
        }
    }
}

impl Server {
    fn group(self: &Arc<Self>, params: &Value) -> Result<Value> {
        let ids: Vec<String> = serde_json::from_value(params["members"].clone())
            .context("members must be a list of sessions")?;
        let ids: Vec<String> = ids.into_iter().map(|id| self.current(id)).collect();
        let members = group::check(&ids)?;
        if let Some(id) = params["session"].as_str() {
            let talk = self.talk(id, &Value::Null)?;
            self.queue(&talk, Job::Members(ids))?;
            return Ok(json!({"session": id, "members": group::describe(&members)}));
        }
        let mut session = Session::new(home().join("run").canonicalize()?, String::new());
        session.chat = true;
        session.title = group::title(&members);
        session.updated = chrono::Utc::now().timestamp();
        session.members = members;
        session.store()?;
        Ok(json!({"session": session.id, "members": group::describe(&session.members)}))
    }

    fn say_in_group(self: &Arc<Self>, id: &str, params: &Value) -> Result<Value> {
        let input = text(params, "text")?.trim().to_string();
        let images = params["images"].as_array().cloned().unwrap_or_default();
        if input.is_empty() && images.is_empty() {
            bail!("the message is empty");
        }
        let talk = self.talk(id, params)?;
        let attached = keep(&images)?;
        let kept: Vec<String> = attached.iter().map(|a| a.path.clone()).collect();
        let job = Job::Say {
            text: input,
            model: ModelRef {
                provider: String::new(),
                model: String::new(),
            },
            effort: None,
            way: Way::Normal,
            attached,
            artifact: None,
            context: None,
        };
        let mut started = self.queue(&talk, job).inspect_err(|_| discard(&kept))?;
        started["images"] = json!(kept);
        Ok(started)
    }

    async fn round(
        self: &Arc<Self>,
        talk: &Arc<Talk>,
        session: &mut Session,
        cancel: &CancellationToken,
    ) -> Result<bool> {
        for member in &mut session.members {
            member.id = self.current(member.id.clone());
        }
        let before = session.members.len();
        session
            .members
            .retain(|m| session::summary(&m.id).is_some());
        session.save()?;
        if session.members.len() < before {
            let text = "A chat that was deleted left the group";
            self.emit(&session.id, "info", json!({"text": text}));
        }
        if session.members.is_empty() {
            bail!("all chats of this group were deleted");
        }
        let roll = group::roll(&session.members);
        let names: Vec<String> = roll.iter().map(|(name, _)| name.clone()).collect();
        let asked = match session.messages.last() {
            Some(Msg::User { text, .. }) => group::called(text, &names),
            _ => Vec::new(),
        };
        let mut line: std::collections::VecDeque<usize> = match asked.is_empty() {
            true => (0..names.len()).collect(),
            false => asked.into(),
        };
        let from = Peer {
            id: session.id.clone(),
            title: session.title.clone(),
            group: true,
        };
        let (mut said, mut turns) = (0, 0);
        while let Some(at) = line.pop_front() {
            if said == group::MESSAGES || turns == group::TURNS {
                let text = format!("Stopped after {said} messages. Write again to go on");
                self.emit(&session.id, "info", json!({"text": text}));
                break;
            }
            turns += 1;
            let (heard, pictures) = group::unheard(&session.messages, &session.members[at]);
            let pictures: Vec<Value> = pictures.iter().map(|p| json!({"path": p})).collect();
            let letter = Letter {
                from: from.clone(),
                text: heard,
                origin: Some(group::note(&session.title, &names[at], &roll)),
                attached: keep(&pictures).unwrap_or_default(),
            };
            let id = session.members[at].id.clone();
            let mode = agent::get_mode(&talk.mode);
            let answer = self.ask(letter, &id, mode, cancel).await;
            if cancel.is_cancelled() {
                return Ok(false);
            }
            let peer = Peer {
                id,
                title: names[at].clone(),
                group: false,
            };
            let text = match answer {
                Ok(text) => text,
                Err(error) => {
                    let text = format!("{error:#}");
                    let body = json!({"peer": peer, "text": text, "state": "failed"});
                    self.emit(&session.id, "said", body);
                    continue;
                }
            };
            if group::passed(&text) {
                session.members[at].heard = session.messages.len();
                session.save()?;
                self.emit(
                    &session.id,
                    "said",
                    json!({"peer": peer, "state": "silent"}),
                );
                continue;
            }
            for next in group::called(&text, &names) {
                if next != at && !line.contains(&next) {
                    line.push_back(next);
                }
            }
            self.emit(
                &session.id,
                "said",
                json!({"peer": peer, "text": text, "state": "said"}),
            );
            session.messages.push(Msg::User {
                text,
                note: None,
                from: Some(peer),
                images: Vec::new(),
            });
            session.members[at].heard = session.messages.len();
            session.save()?;
            said += 1;
        }
        Ok(true)
    }
}

fn keep(images: &[Value]) -> Result<Vec<Attached>> {
    let folder = shots();
    let mut kept: Vec<Attached> = Vec::new();
    for image in images {
        let copied = (|| {
            let source = text(image, "path")?;
            let bytes = std::fs::read(source).with_context(|| format!("cannot read {source}"))?;
            if !bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
                bail!("a picture must be a JPEG file");
            }
            std::fs::create_dir_all(&folder)?;
            let path = folder.join(format!("{}.jpg", uuid::Uuid::new_v4().simple()));
            std::fs::write(&path, bytes)?;
            Ok(path.to_string_lossy().into_owned())
        })();
        match copied {
            Ok(path) => kept.push(Attached {
                path,
                file: image["file"].as_str().map(str::to_string),
            }),
            Err(error) => {
                discard(&kept.into_iter().map(|a| a.path).collect::<Vec<_>>());
                return Err(error);
            }
        }
    }
    Ok(kept)
}

fn discard(paths: &[String]) {
    for path in paths {
        std::fs::remove_file(path).ok();
    }
}

fn freshen(agent: &mut Agent) {
    if let Ok(disk) = Session::load(&agent.session.id)
        && disk.updated > agent.session.updated
    {
        agent.session = disk;
    }
}

async fn work(
    server: Arc<Server>,
    talk: std::sync::Weak<Talk>,
    session: Session,
    mut inbox: mpsc::UnboundedReceiver<Job>,
) {
    let (ui, events) = mpsc::unbounded_channel();
    tokio::spawn(pump(server.clone(), talk.clone(), events));
    let mut agent: Option<Agent> = None;
    let seen = crate::browser::Shared::default();
    let granted = crate::computer::Shared::default();
    let mut session = Some(session);
    while let Some(job) = inbox.recv().await {
        let Some(talk) = talk.upgrade() else { return };
        let done = |result| {
            ui.send(UiEvent::Done(result)).ok();
        };
        let cfg = match Config::load() {
            Ok(cfg) => cfg,
            Err(error) => {
                done(Err(format!("{error:#}")));
                continue;
            }
        };
        let env = |cfg: Config| {
            let env = Env::new(
                talk.cwd.clone(),
                cfg,
                talk.mode.clone(),
                server.mcp_for(&talk.cwd),
                ui.clone(),
            );
            Arc::new(
                env.with_browser(seen.clone())
                    .with_computer(granted.clone())
                    .with_cap(talk.cap.clone()),
            )
        };
        if agent.is_none()
            && let Some(session) = session.take()
        {
            let model = ModelRef::parse(&session.model, &cfg).unwrap_or(ModelRef {
                provider: String::new(),
                model: String::new(),
            });
            agent = Some(Agent::new(env(cfg.clone()), model, session));
        }
        let Some(agent) = &mut agent else { return };
        if agent.env.cfg != cfg {
            agent.reload(env(cfg));
        }
        let cancel = lock(&talk.cancel).clone();
        let result = match job {
            Job::Say {
                text,
                model,
                effort,
                way,
                attached,
                artifact,
                context,
            } => {
                freshen(agent);
                agent.session.archived = false;
                agent.artifact = artifact;
                agent.context = context;
                if agent.model != model || agent.session.model != model.to_string() {
                    agent.set_model(model);
                }
                agent.effort = effort;
                agent.attached = attached;
                agent.way = way;
                agent.run(text, &cancel).await
            }
            Job::Compact { model } => {
                if agent.model != model {
                    agent.set_model(model);
                }
                agent.compact(&cancel).await
            }
            Job::Ask {
                text,
                from,
                origin,
                attached,
                reply,
            } => {
                freshen(agent);
                agent.session.archived = false;
                agent.effort = agent.env.cfg.effort().map(str::to_string);
                agent.answering = Some(from);
                agent.origin = origin;
                agent.attached = attached;
                let result = agent.run(text, &cancel).await;
                agent.answering = None;
                talk.cap.store(agent::FREE, Ordering::Relaxed);
                let answer = match &result {
                    Ok(true) => peers::answer(&agent.session).map_err(|e| format!("{e:#}")),
                    Ok(false) => Err("the other session was stopped before it answered".into()),
                    Err(error) => Err(format!("the other session failed: {error:#}")),
                };
                reply.send(answer).ok();
                result
            }
            Job::Project(project) => {
                agent.set_project(project);
                agent.session.store().ok();
                continue;
            }
            Job::Archive(on) => {
                agent.session.archived = on;
                agent.session.store().ok();
                continue;
            }
            Job::Rename(title) => {
                agent.session.title = title;
                agent.session.store().ok();
                continue;
            }
            Job::Members(_) => continue,
            Job::Rewind { at, files, reply } => {
                freshen(agent);
                let result = go_back(agent, &talk, at, files);
                talk.busy.store(false, Ordering::SeqCst);
                reply.send(result.map_err(|e| format!("{e:#}"))).ok();
                continue;
            }
            Job::Notice(notice) => {
                agent.notice = Some(notice);
                continue;
            }
        };
        let old = lock(&talk.id).clone();
        let new = agent.session.id.clone();
        if old != new {
            *lock(&talk.id) = new.clone();
            lock(&server.moved).insert(old.clone(), new.clone());
            let mut talks = lock(&server.talks);
            if let Some(entry) = talks.remove(&old) {
                talks.insert(new.clone(), entry);
            }
            drop(talks);
            if let Ok(mut before) = Session::load(&old) {
                before.title = format!("{} (before compacting)", before.title);
                before.store().ok();
            }
            group::renamed(&old, &new);
            artifact::moved(&old, &new);
            server.emit(&old, "moved", json!({"to": new}));
        }
        done(result.map_err(|e| format!("{e:#}")));
    }
}

async fn pump(
    server: Arc<Server>,
    talk: std::sync::Weak<Talk>,
    mut events: mpsc::UnboundedReceiver<UiEvent>,
) {
    let mut live = Live::default();
    let mut turn: Vec<Edited> = Vec::new();
    let mut turn_at = 0;
    while let Some(first) = events.recv().await {
        let Some(talk) = talk.upgrade() else { return };
        let id = lock(&talk.id).clone();
        let mut batch = vec![first];
        while let Ok(event) = events.try_recv() {
            batch.push(event);
        }
        let mut said = String::new();
        let mut thought = String::new();
        let mut typing = false;
        let mut streamed = false;
        for event in batch {
            if !matches!(event, UiEvent::Delta(_)) {
                flush(&server, &id, &mut said, &mut thought);
            }
            match event {
                UiEvent::Delta(delta) => {
                    streamed = true;
                    match delta {
                        Delta::Text(text) => said.push_str(&text),
                        Delta::Thinking(text) => thought.push_str(&text),
                        Delta::Call { name, text } => {
                            live.push(&name, &text);
                            typing = true;
                        }
                    }
                }
                UiEvent::StepEnd => {
                    live.clear();
                    typing = false;
                    server.emit(&id, "step", json!({}));
                }
                UiEvent::ToolStart {
                    name,
                    summary,
                    seat: Some(seat),
                } => {
                    let step =
                        json!({"crew": seat.crew, "at": seat.at, "name": name, "summary": summary});
                    server.emit(&id, "crew_step", step);
                }
                UiEvent::Crew { crew, news } => match news {
                    News::Start { phase, members } => {
                        let members: Vec<Value> = members
                            .iter()
                            .map(|m| json!({"name": m.name, "job": m.job.name(), "model": m.model}))
                            .collect();
                        let body = json!({"crew": crew, "title": phase, "members": members});
                        server.emit(&id, "crew", body);
                    }
                    News::End { at, result } => {
                        let ok = result.is_ok();
                        let text = result.unwrap_or_else(|error| error);
                        let body = json!({"crew": crew, "at": at, "ok": ok, "text": text});
                        server.emit(&id, "crew_end", body);
                    }
                },
                UiEvent::ToolStart { name, summary, .. } => {
                    server.emit(&id, "tool_start", json!({"name": name, "summary": summary}));
                }
                UiEvent::ToolEnd {
                    depth,
                    name,
                    summary,
                    result,
                    seat,
                } => {
                    let changed = result.as_ref().is_ok_and(|o| o.change.is_some());
                    if seat.is_none() {
                        let mut item =
                            tool(&name, &summary, result.as_ref().map_err(String::as_str));
                        item["depth"] = json!(depth);
                        if let Ok(out) = &result
                            && let Some(id) = artifact::made(&name, &out.output)
                        {
                            item["artifact"] = json!(id);
                        }
                        server.emit(&id, "tool", json!({"item": item}));
                    }
                    if let Ok(Out {
                        change: Some(change),
                        ..
                    }) = result
                    {
                        remember(&mut turn, &change.path, &summary, change.old.clone());
                        remember(&mut lock(&talk.edited), &change.path, &summary, change.old);
                    }
                    if changed {
                        let files = changes(&lock(&talk.edited), false);
                        server.emit(&id, "changed", json!({"files": files}));
                    }
                }
                UiEvent::Approval(approval) => {
                    let number = server.next.fetch_add(1, Ordering::Relaxed);
                    let body = json!({"approval": number, "title": approval.title,
                        "always": approval.always, "lines": rows(&approval.body)});
                    lock(&server.approvals).insert(number, (id.clone(), approval));
                    server.emit(&id, "approval", body);
                }
                UiEvent::Secret(ask) => {
                    let number = server.next.fetch_add(1, Ordering::Relaxed);
                    let keys: Vec<Value> = ask
                        .keys
                        .iter()
                        .map(|k| json!({"name": k.name, "about": k.about, "link": k.link, "exists": k.exists}))
                        .collect();
                    let body = json!({"ask": number, "file": ask.file, "git": ask.git.name(), "keys": keys});
                    lock(&server.secrets).insert(number, (id.clone(), ask));
                    server.emit(&id, "secret", body);
                }
                UiEvent::Browser { action, reply } => {
                    let number = server.next.fetch_add(1, Ordering::Relaxed);
                    {
                        let mut browsing = lock(&server.browsing);
                        browsing.retain(|_, reply| !reply.is_closed());
                        browsing.insert(number, reply);
                    }
                    server.emit(&id, "browser", json!({"ask": number, "action": action}));
                }
                UiEvent::Peers { request, reply } => {
                    let (server, talk) = (server.clone(), talk.clone());
                    tokio::spawn(async move {
                        let answer = server.peers(&talk, request).await;
                        reply.send(answer.map_err(|e| format!("{e:#}"))).ok();
                    });
                }
                UiEvent::Turn(at) => {
                    turn_at = at;
                    server.emit(&id, "turn", json!({"at": at}));
                }
                UiEvent::Usage(usage) => server.emit(&id, "usage", usage_json(usage)),
                UiEvent::Info(text) => server.emit(&id, "info", json!({"text": text})),
                UiEvent::Done(result) => {
                    server.weigh();
                    live.clear();
                    typing = false;
                    lock(&server.approvals).retain(|_, (session, _)| *session != id);
                    lock(&server.secrets).retain(|_, (session, _)| *session != id);
                    let files = changes(&turn, false);
                    let kept = turn.iter().map(|e| rewind::Kept {
                        path: e.path.clone(),
                        name: e.name.clone(),
                        old: e.old.clone(),
                        new: std::fs::read_to_string(&e.path).ok(),
                    });
                    let own = lock(&talk.id).clone();
                    if let Err(error) = rewind::note(&own, turn_at, kept.collect()) {
                        let text = format!(
                            "Going back to this message will not bring files back: {error:#}"
                        );
                        server.emit(&id, "info", json!({"text": text}));
                    }
                    *lock(&talk.undo) = turn
                        .drain(..)
                        .filter_map(|e| {
                            let new = std::fs::read_to_string(&e.path).ok()?;
                            Some(Undo {
                                path: e.path,
                                name: e.name,
                                old: e.old,
                                new,
                            })
                        })
                        .collect();
                    talk.busy.store(false, Ordering::SeqCst);
                    let (stopped, error) = match result {
                        Ok(finished) => (!finished, None),
                        Err(error) => (false, Some(error)),
                    };
                    let body = json!({"stopped": stopped, "error": error, "files": files});
                    server.emit(&id, "done", body);
                }
            }
        }
        flush(&server, &id, &mut said, &mut thought);
        if typing && let Some(view) = live.view() {
            let skip = view.lines.len().saturating_sub(24);
            let body = json!({"name": view.name, "target": view.target,
                "count": view.lines.len(), "lines": rows(&view.lines[skip..])});
            server.emit(&id, "live", body);
        }
        if streamed {
            tokio::time::sleep(Duration::from_millis(40)).await;
        }
    }
}

fn flush(server: &Server, id: &str, said: &mut String, thought: &mut String) {
    if !thought.is_empty() {
        server.emit(id, "thinking", json!({"text": std::mem::take(thought)}));
    }
    if !said.is_empty() {
        server.emit(id, "text", json!({"text": std::mem::take(said)}));
    }
}

fn remember(list: &mut Vec<Edited>, path: &Path, name: &str, old: Option<String>) {
    match list.iter_mut().find(|e| e.path == path) {
        Some(known) => known.end = End::Now,
        None => list.push(Edited {
            path: path.to_path_buf(),
            name: name.to_string(),
            old,
            end: End::Now,
        }),
    }
}

fn edited(session: &str) -> Vec<Edited> {
    let kept = rewind::edits(session).into_iter();
    kept.map(|k| Edited {
        path: k.path,
        name: k.name,
        old: k.old,
        end: End::Was(k.new),
    })
    .collect()
}

fn usage_json(usage: Usage) -> Value {
    json!({"input": usage.input, "output": usage.output, "cached": usage.cached})
}

fn rows(lines: &[Line]) -> Vec<Value> {
    let is_diff = lines
        .iter()
        .any(|l| matches!(l.kind, LineKind::Add | LineKind::Del));
    lines
        .iter()
        .take(LINES)
        .map(|line| {
            let kind = match line.kind {
                LineKind::Add => "add",
                LineKind::Del => "del",
                LineKind::Dim | LineKind::Plain => "same",
            };
            if !is_diff {
                return json!({"k": kind, "t": line.text});
            }
            if line.text.trim() == "⋯" {
                return json!({"k": "gap", "t": ""});
            }
            let digits = line.text.trim_start();
            let end = digits
                .find(|c: char| !c.is_ascii_digit())
                .unwrap_or(digits.len());
            match digits[..end].parse::<usize>() {
                Ok(number) => {
                    json!({"k": kind, "n": number, "t": digits[end..].get(3..).unwrap_or_default()})
                }
                Err(_) => json!({"k": kind, "t": line.text.get(2..).unwrap_or_default()}),
            }
        })
        .collect()
}

fn tool(name: &str, summary: &str, result: Result<&Out, &str>) -> Value {
    match result {
        Ok(out) => {
            let shown = if out.detail.is_empty() {
                clip(&out.output, 6000)
            } else {
                String::new()
            };
            json!({"kind": "tool", "name": name, "summary": summary, "ok": true, "note": out.note,
                "lines": rows(&out.detail), "more": out.detail.len().saturating_sub(LINES), "output": shown, "image": out.image})
        }
        Err(error) => json!({"kind": "tool", "name": name, "summary": summary, "ok": false,
            "note": "", "lines": [], "more": 0, "output": clip(error, 6000)}),
    }
}

fn history(session: &Session) -> Value {
    let mut items: Vec<Value> = Vec::new();
    for (at, msg) in session.messages.iter().enumerate() {
        match msg {
            Msg::User {
                text, from, images, ..
            } => {
                let kind = match from {
                    Some(_) if !session.members.is_empty() => "said",
                    _ => "user",
                };
                items.push(
                    json!({"kind": kind, "text": text, "peer": from, "images": images, "at": at}),
                );
            }
            Msg::Tools { .. } => {}
            Msg::Assistant { text, calls, .. } => {
                if !text.trim().is_empty() {
                    items.push(json!({"kind": "text", "text": text}));
                }
                let results = match session.messages.get(at + 1) {
                    Some(Msg::Tools { results }) => results.as_slice(),
                    _ => &[],
                };
                for call in calls {
                    let result = results.iter().find(|r| r.id == call.id);
                    let failed = result.is_none_or(|r| r.error);
                    let output = result.map(|r| r.output.clone()).unwrap_or_default();
                    let get = |key: &str| call.args[key].as_str().unwrap_or_default();
                    let edit = match call.name.as_str() {
                        "edit" => Some(tools::diff(get("old"), get("new"))),
                        "write" => Some(tools::diff("", get("content"))),
                        _ => None,
                    };
                    let mut out = Out::text(output.clone());
                    out.image = result.and_then(|r| r.image.clone());
                    if let Some((lines, added, removed)) = edit {
                        out.detail = lines;
                        out.note = format!("+{added} -{removed}");
                    }
                    let result = if failed {
                        Err(output.as_str())
                    } else {
                        Ok(&out)
                    };
                    let mut item = tool(&call.real().name, &tools::summary(&call.real()), result);
                    if call.name == "edit" {
                        for line in item["lines"].as_array_mut().into_iter().flatten() {
                            line["n"] = Value::Null;
                        }
                    }
                    if call.name == peers::ASK {
                        item["peer"] = json!(peers::peer(get("session")));
                        item["text"] = json!(get("message"));
                    }
                    if !failed && let Some(id) = artifact::made(&call.name, &output) {
                        item["artifact"] = json!(id);
                    }
                    if call.name == crew::NAME {
                        item["members"] = members(&call.args, &output, session.chat);
                    }
                    items.push(item);
                }
            }
        }
    }
    json!({"id": session.id, "title": session.title, "cwd": session.cwd, "model": &session.model,
        "chat": session.chat, "updated": session.updated, "items": items,
        "members": group::describe(&session.members)})
}

fn members(args: &Value, output: &str, chat: bool) -> Value {
    let reports = crew::reports(output);
    let tasks = crew::tasks(args, chat).unwrap_or_default();
    json!(
        tasks
            .iter()
            .map(|task| {
                let report = reports.iter().find(|(name, _)| *name == task.name);
                let (ok, text) = match report {
                    Some((_, Ok(text))) => (true, text.as_str()),
                    Some((_, Err(text))) => (false, text.as_str()),
                    None => (false, "stopped before it finished"),
                };
                json!({"name": task.name, "job": task.job.name(), "ok": ok, "text": text})
            })
            .collect::<Vec<_>>()
    )
}

fn change(
    path: &Path,
    name: &str,
    old: Option<&str>,
    now: Option<String>,
    full: bool,
) -> Option<Value> {
    let gone = now.is_none();
    let (lines, added, removed) = tools::diff(old.unwrap_or_default(), &now.unwrap_or_default());
    let same = lines.is_empty() && !gone && old.is_some();
    if same || (gone && old.is_none()) {
        return None;
    }
    let mut file = json!({"path": path, "name": name, "added": added,
        "removed": removed, "created": old.is_none(), "gone": gone});
    if full {
        file["lines"] = json!(rows(&lines));
        file["more"] = json!(lines.len().saturating_sub(LINES));
    }
    Some(file)
}

fn changes(list: &[Edited], full: bool) -> Value {
    list.iter()
        .filter_map(|e| {
            let now = match &e.end {
                End::Now => std::fs::read_to_string(&e.path).ok(),
                End::Was(text) => text.clone(),
            };
            change(&e.path, &e.name, e.old.as_deref(), now, full)
        })
        .collect()
}

fn git(cwd: &Path, args: &[&str]) -> Option<Vec<u8>> {
    let output = std::process::Command::new("git")
        .arg("-C")
        .arg(cwd)
        .args(args)
        .env("GIT_OPTIONAL_LOCKS", "0")
        .stderr(std::process::Stdio::null())
        .output()
        .ok()?;
    output.status.success().then_some(output.stdout)
}

fn uncommitted(cwd: &Path) -> Result<Value> {
    let root = git(cwd, &["rev-parse", "--show-toplevel"]).context("this folder is not in git")?;
    let root = PathBuf::from(String::from_utf8(root)?.trim_end());
    let list = git(
        cwd,
        &["status", "--porcelain=v1", "-z", "-uall", "--no-renames"],
    )
    .context("git could not list the changes")?;
    let list = String::from_utf8_lossy(&list).into_owned();
    let mut found = Vec::new();
    for entry in list.split('\0').filter(|e| e.len() > 3).take(FILES) {
        let name = &entry[3..];
        let path = root.join(name);
        let old = git(&root, &["show", &format!("HEAD:{name}")]);
        let large = std::fs::metadata(&path).is_ok_and(|m| m.len() > 1_000_000 || m.is_dir());
        let text = match &old {
            Some(bytes) => std::str::from_utf8(bytes).ok().map(str::to_string),
            None => Some(String::new()),
        };
        let binary = path.exists() && std::fs::read_to_string(&path).is_err();
        match text {
            Some(text) if !large && !binary => {
                let now = std::fs::read_to_string(&path).ok();
                found.extend(change(&path, name, old.as_ref().map(|_| &*text), now, true));
            }
            _ => found.push(json!({"path": path, "name": name, "added": 0, "removed": 0,
                "created": old.is_none(), "gone": !path.exists(), "lines": [], "more": 0})),
        }
    }
    Ok(json!(found))
}

fn files(cwd: &Path) -> Vec<String> {
    let mut list: Vec<String> = ignore::WalkBuilder::new(cwd)
        .hidden(false)
        .filter_entry(|e| e.file_name() != ".git" && e.file_name() != "node_modules")
        .build()
        .filter_map(Result::ok)
        .filter(|e| e.file_type().is_some_and(|t| t.is_file()))
        .filter_map(|e| Some(e.path().strip_prefix(cwd).ok()?.to_str()?.to_string()))
        .take(20_000)
        .collect();
    list.sort();
    list
}

fn names(params: &Value) -> Vec<String> {
    let list = params["files"].as_array().into_iter().flatten();
    list.filter_map(|f| f.as_str().map(str::to_string))
        .collect()
}

fn go_back(agent: &mut Agent, talk: &Talk, at: usize, files: bool) -> Result<Value> {
    let id = agent.session.id.clone();
    if !matches!(
        agent.session.messages.get(at),
        Some(Msg::User { from: None, .. })
    ) {
        bail!("this message is not in the conversation any more");
    }
    let plan = rewind::plan(&id, at);
    if files {
        rewind::restore(&plan.back)?;
    }
    let gone = agent.rewind(at)?;
    for entry in lock(&talk.edited).iter_mut() {
        let back = plan.back.iter().any(|k| k.path == entry.path);
        if back || plan.later.contains(&entry.name) {
            entry.end = End::Now;
        }
    }
    rewind::cut(&id, at)?;
    let pictures: Vec<String> = all_pictures(&gone).into_iter().cloned().collect();
    discard(&pictures);
    lock(&talk.undo).clear();
    let left = if files {
        !plan.later.is_empty()
    } else {
        !plan.back.is_empty()
    };
    if left {
        agent.notice = Some(
            "[bax: the user went back to an earlier point of the conversation, but some files keep changes made after it. Read files again before you edit them]".into(),
        );
    }
    let changed = changes(&lock(&talk.edited), false);
    Ok(
        json!({"changed": changed, "back": if files { plan.back.len() } else { 0 }, "later": plan.later}),
    )
}

fn fork(id: &str, at: usize) -> Result<Value> {
    let mut session = Session::load(id)?;
    if at > session.messages.len() || !session.members.is_empty() {
        bail!("this message is not in the conversation any more");
    }
    let fresh = Session::new(session.cwd.clone(), session.model.clone());
    session.id = fresh.id;
    session.updated = chrono::Utc::now().timestamp();
    session.messages.truncate(at);
    let (name, number) = match session.title.rsplit_once(" (version ") {
        Some((name, rest)) => (
            name.to_string(),
            rest.trim_end_matches(')').parse().unwrap_or(1),
        ),
        None => (session.title.clone(), 1),
    };
    session.title = format!("{name} (version {})", number + 1);
    for msg in &mut session.messages {
        let copy = |path: &mut String| {
            let to = shots().join(format!("{}.jpg", uuid::Uuid::new_v4().simple()));
            if std::fs::copy(&*path, &to).is_ok() {
                *path = to.to_string_lossy().into_owned();
            }
        };
        match msg {
            Msg::User { images, .. } => images.iter_mut().for_each(copy),
            Msg::Tools { results } => results
                .iter_mut()
                .filter_map(|r| r.image.as_mut())
                .for_each(copy),
            Msg::Assistant { .. } => {}
        }
    }
    session.store()?;
    Ok(json!(session.id))
}

fn undo(talk: &Talk) -> Result<Value> {
    if talk.busy.load(Ordering::SeqCst) {
        bail!("wait until the work is finished");
    }
    let mut list = lock(&talk.undo);
    if list.is_empty() {
        bail!("there is nothing to undo");
    }
    for entry in list.iter() {
        if std::fs::read_to_string(&entry.path).ok().as_deref() != Some(&entry.new) {
            bail!("{} changed since then, so nothing was undone", entry.name);
        }
    }
    let mut names = Vec::new();
    for entry in list.drain(..) {
        match &entry.old {
            Some(old) => std::fs::write(&entry.path, old)?,
            None => std::fs::remove_file(&entry.path)?,
        }
        names.push(entry.name);
    }
    rewind::drop_last(&lock(&talk.id))?;
    let names = names.join(", ");
    let notice = format!("[bax: the user undid your last changes to {names}]");
    talk.jobs.send(Job::Notice(notice)).ok();
    Ok(changes(&lock(&talk.edited), false))
}

fn hello() -> Result<Value> {
    let cfg = Config::load()?;
    let model = cfg
        .model
        .as_deref()
        .and_then(|m| ModelRef::parse(m, &cfg).ok())
        .filter(|m| provider::is_ready(&cfg, &m.provider))
        .or_else(|| provider::pick_default(&cfg));
    Ok(json!({
        "version": env!("CARGO_PKG_VERSION"),
        "home": home(),
        "model": model.map(|m| m.to_string()),
        "effort": cfg.effort,
        "helper": cfg.helper,
        "web": crate::web::ready(&cfg),
        "mode": cfg.mode.name(),
        "compact_at": cfg.compact_at,
        "suggest": cfg.suggest,
        "budget": cfg.budget,
        "budget_stop": cfg.budget_stop,
        "computer": cfg.computer,
        "computer_apps": cfg.computer_apps.iter().map(|(id, name)| json!({"id": id, "name": name})).collect::<Vec<_>>(),
        "providers": providers(&cfg),
    }))
}

fn sessions() -> Vec<Value> {
    session::list()
        .into_iter()
        .map(|s| {
            json!({"id": s.id, "title": s.title, "cwd": s.cwd, "folder": show_path(&s.cwd),
                "updated": s.updated, "chat": s.chat, "model": &s.model,
                "members": s.members.iter().map(|m| &m.id).collect::<Vec<_>>(),
                "project": s.project, "archived": s.archived, "root": s.worktree.map(|t| t.root)})
        })
        .collect()
}

fn ready(name: &str) -> Result<ModelRef> {
    let cfg = Config::load()?;
    let model = ModelRef::parse(name, &cfg)?;
    if let Some((Kind::Local, _)) = provider::endpoint(&cfg, &model.provider) {
        let found = local::find(&model.model).context("this model is not in the Library")?;
        if !found.ready() {
            bail!("download {} in the Library first", found.title());
        }
        return Ok(model);
    }
    if !provider::is_ready(&cfg, &model.provider) {
        match provider::catalog(&cfg, &model.provider) {
            Some(free) if free.keyless() => {
                bail!("turn on {} in Settings, under Free", free.about)
            }
            Some(free) => bail!("add a key for {} in Settings, under Free", free.about),
            None => bail!("add an API key for {} in Settings", model.provider),
        }
    }
    Ok(model)
}

fn providers(cfg: &Config) -> Vec<Value> {
    let mut names = provider::provider_names(cfg);
    names.retain(|n| !matches!(provider::endpoint(cfg, n), Some((Kind::Local, _))));
    for free in provider::free::CATALOG.iter() {
        if !names.contains(&free.name) {
            names.push(free.name.clone());
        }
    }
    names.sort_by_key(|name| {
        let extra = provider::catalog(cfg, name).is_some();
        extra.then(|| provider::free::CATALOG.iter().position(|f| f.name == *name))
    });
    names
        .into_iter()
        .map(|name| {
            let free = provider::free::find(&name);
            let extra = provider::catalog(cfg, &name);
            let known = provider::BUILTIN.iter().find(|b| b.name == name);
            let custom = cfg.providers.get(&name);
            json!({"name": name, "about": known.map(|b| b.about).or(extra.map(|f| f.about.as_str())).unwrap_or("Custom server"),
                "signup": known.map(|b| b.signup).or(free.map(|f| f.signup.as_str())),
                "url": custom.map(|c| &c.url), "custom": known.is_none() && extra.is_none(), "extra": extra.is_some(),
                "free": free.map(|f| json!({"group": f.group, "limit": f.limit, "need": f.need, "title": f.about,
                    "keyless": f.keyless(), "chat": f.chat, "account": f.needs_account()})),
                "ready": provider::is_ready(cfg, &name), "saved": cfg.keys.contains(&name)})
        })
        .collect()
}

async fn models() -> Result<Value> {
    let cfg = Config::load()?;
    let names = provider::provider_names(&cfg)
        .into_iter()
        .filter(|name| provider::is_ready(&cfg, name));
    let jobs = names.map(|name| {
        let cfg = &cfg;
        async move {
            match provider::list_models(cfg, &name).await {
                Ok(models) => json!({"provider": name, "models": models}),
                Err(error) => {
                    json!({"provider": name, "models": [], "error": clip(&format!("{error:#}"), 200)})
                }
            }
        }
    });
    Ok(json!(futures::future::join_all(jobs).await))
}

fn provider_add(params: &Value) -> Result<Value> {
    let name = text(params, "name")?.trim();
    let url = text(params, "url")?.trim();
    crate::check_name(name)?;
    if provider::BUILTIN.iter().any(|b| b.name == name) {
        bail!("{name} is built in, pick another name");
    }
    let parsed = reqwest::Url::parse(url).context("invalid address")?;
    if !matches!(parsed.scheme(), "http" | "https") {
        bail!("the address must start with http:// or https://");
    }
    let mut cfg = Config::load()?;
    let key_env = params["key_env"].as_str().filter(|k| !k.trim().is_empty());
    let server = CustomProvider {
        url: url.to_string(),
        key_env: key_env.map(|k| k.trim().to_string()),
    };
    cfg.providers.insert(name.to_string(), server);
    cfg.save()?;
    Ok(json!(providers(&cfg)))
}

fn configure(params: &Value) -> Result<Value> {
    let mut cfg = Config::load()?;
    if let Some(model) = params["model"].as_str() {
        cfg.model = Some(ModelRef::parse(model, &cfg)?.to_string());
    }
    if let Some(effort) = params["effort"].as_str() {
        if !crate::config::EFFORTS.contains(&effort) {
            bail!("unknown effort {effort}");
        }
        cfg.effort = effort.to_string();
    }
    if let Some(helper) = params["helper"].as_str() {
        cfg.helper = match helper {
            "auto" | "same" => helper.to_string(),
            name => ModelRef::parse(name, &cfg)?.to_string(),
        };
    }
    if let Some(mode) = params["mode"].as_str() {
        cfg.mode = Mode::parse(mode).context("unknown mode")?;
    }
    if let Some(limit) = params["compact_at"].as_u64() {
        cfg.compact_at = limit;
    }
    if let Some(budget) = params["budget"].as_f64() {
        if !(0.0..=100_000.0).contains(&budget) {
            bail!("the monthly limit must be between $0 and $100,000");
        }
        cfg.budget = budget;
    }
    if let Some(on) = params["budget_stop"].as_bool() {
        cfg.budget_stop = on;
    }
    if let Some(on) = params["suggest"].as_bool() {
        cfg.suggest = on;
    }
    if let Some(ask) = params["computer"].as_str() {
        if !crate::computer::ASKS.contains(&ask) {
            bail!("unknown choice {ask}");
        }
        cfg.computer = ask.to_string();
    }
    if let Some(id) = params["computer_forget"].as_str() {
        cfg.computer_apps.remove(id);
    }
    cfg.save()?;
    hello()
}

fn brain_info(cfg: &Config) -> Result<Value> {
    let brain = Brain::open(cfg)?;
    let mut notes: Vec<(i64, Value)> = brain
        .notes()
        .into_iter()
        .map(|note| {
            let relative = note.path.strip_prefix(&brain.root).unwrap_or(&note.path);
            let time = std::fs::metadata(&note.path)
                .and_then(|m| m.modified())
                .ok()
                .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
                .map_or(0, |d| d.as_secs() as i64);
            let folder = relative.parent().unwrap_or(Path::new(""));
            (
                time,
                json!({"path": relative, "title": note.title, "folder": folder, "updated": time}),
            )
        })
        .collect();
    notes.sort_by_key(|(time, _)| -time);
    let notes: Vec<Value> = notes.into_iter().map(|(_, note)| note).collect();
    Ok(
        json!({"root": brain.root, "shown": show_path(&brain.root), "own": brain.own,
        "excluded": brain.excluded(), "notes": notes}),
    )
}

fn place(cwd: &Path) -> Value {
    let git = |args: &[&str]| {
        let text = git(cwd, args)?;
        Some(String::from_utf8_lossy(&text).trim_end().to_string())
    };
    let branch = git(&["branch", "--show-current"]).map(|name| {
        if name.is_empty() {
            "detached".to_string()
        } else {
            name
        }
    });
    let dirty = branch
        .as_ref()
        .and_then(|_| git(&["status", "--porcelain"]))
        .map_or(0, |t| t.lines().count());
    json!({"cwd": cwd, "folder": show_path(cwd), "exists": cwd.is_dir(), "branch": branch,
        "dirty": dirty, "instructions": prompt::instruction_files(cwd)})
}

fn renew_prices() {
    tokio::spawn(async {
        if let Ok(cfg) = Config::load() {
            crate::prices::refresh(&cfg).await;
        }
    });
}

fn words(query: &str) -> Vec<String> {
    let query = crate::brain::fold(query);
    query.split_whitespace().map(str::to_string).collect()
}

fn holds(line: &str, wanted: &[String]) -> bool {
    let line = crate::brain::fold(line);
    wanted.iter().all(|w| line.contains(w))
}

fn peek(session: &Session, query: &str) -> Value {
    let wanted = words(query);
    let said: Vec<(bool, &str)> = session
        .messages
        .iter()
        .filter_map(|msg| match msg {
            Msg::User { text, .. } => Some((true, text.trim())),
            Msg::Assistant { text, .. } => Some((false, text.trim())),
            Msg::Tools { .. } => None,
        })
        .filter(|(_, text)| !text.is_empty())
        .collect();
    let hit = (!wanted.is_empty())
        .then(|| {
            said.iter()
                .position(|(_, text)| text.lines().any(|l| holds(l, &wanted)))
        })
        .flatten();
    let from = match hit {
        Some(at) => at.saturating_sub(1),
        None => said.iter().rposition(|(own, _)| *own).unwrap_or(0),
    };
    let turns: Vec<Value> = said
        .iter()
        .enumerate()
        .skip(from)
        .take(2)
        .map(|(at, (own, text))| {
            let lines: Vec<&str> = text.lines().collect();
            let line = lines.iter().position(|l| holds(l, &wanted));
            let first = line.filter(|_| hit == Some(at)).map_or(0, |line| {
                let from = line.saturating_sub(12);
                let gap = lines[from..line].iter().rposition(|l| l.trim().is_empty());
                gap.map_or(from, |gap| from + gap + 1)
            });
            json!({"own": own, "text": clip(&lines[first..].join("\n"), 700), "cut": first > 0})
        })
        .collect();
    json!({"count": said.len(), "hit": hit.is_some(), "turns": turns})
}

fn search(query: &str) -> Value {
    let wanted = words(query);
    let mut found = Vec::new();
    for summary in session::list() {
        let title = crate::brain::fold(&summary.title);
        let mut snippet = String::new();
        if !wanted.iter().all(|w| title.contains(w)) {
            let Ok(session) = Session::load(&summary.id) else {
                continue;
            };
            let hit = session.messages.iter().find_map(|msg| {
                let (Msg::User { text, .. } | Msg::Assistant { text, .. }) = msg else {
                    return None;
                };
                text.lines()
                    .find(|l| holds(l, &wanted))
                    .map(|l| clip(l.trim(), 140))
            });
            match hit {
                Some(line) => snippet = line,
                None => continue,
            }
        }
        found.push(json!({"id": summary.id, "snippet": snippet}));
        if found.len() == 30 {
            break;
        }
    }
    let notes: Vec<Value> = Config::load()
        .and_then(|cfg| Brain::open(&cfg))
        .map(|brain| {
            let mut paths: Vec<String> = Vec::new();
            brain
                .search(query, 24)
                .into_iter()
                .filter(|hit| {
                    let fresh = !paths.contains(&hit.path);
                    paths.push(hit.path.clone());
                    fresh
                })
                .take(10)
                .map(|hit| json!({"path": hit.path, "heading": hit.heading, "snippet": clip(&hit.snippet, 140)}))
                .collect()
        })
        .unwrap_or_default();
    json!({"sessions": found, "notes": notes})
}

fn skill(method: &str, params: &Value) -> Result<Value> {
    let mut cfg = Config::load()?;
    let cwd = params["cwd"].as_str().filter(|c| !c.is_empty());
    match method {
        "skill_save" => skills::save(params)?,
        "skill_toggle" => {
            let name = text(params, "name")?.to_string();
            cfg.skills_off.retain(|n| *n != name);
            if params["on"] != true {
                cfg.skills_off.push(name);
            }
            cfg.save()?;
        }
        "skill_import" => {
            let from = crate::config::expand_home(text(params, "path")?);
            if skills::import(&from, &skills::global())?.is_empty() {
                bail!("there is no new skill in {}", show_path(&from));
            }
        }
        _ => {}
    }
    let list = skills::load(cwd.map(Path::new), &cfg.skills_off);
    Ok(json!(
        list.iter()
            .map(
                |s| json!({"name": s.name, "about": s.about, "body": s.body, "path": s.folder,
                "on": s.on, "global": s.folder.starts_with(home())})
            )
            .collect::<Vec<_>>()
    ))
}

fn command_save(params: &Value) -> Result<Value> {
    let name = text(params, "name")?.trim().trim_start_matches('/');
    crate::check_name(name)?;
    let body = text(params, "body")?.trim();
    if body.is_empty() {
        bail!("write what the command should do");
    }
    let about = params["about"].as_str().unwrap_or_default();
    let about = about.split_whitespace().collect::<Vec<_>>().join(" ");
    let path = match params["path"].as_str() {
        Some(path) => PathBuf::from(path),
        None => {
            let path = home().join("commands").join(format!("{name}.md"));
            if path.exists() {
                bail!("there is already a command called /{name}");
            }
            path
        }
    };
    if !commands::is_command_file(&path) {
        bail!("that is not a command file");
    }
    let content = if about.is_empty() {
        format!("{body}\n")
    } else {
        format!("---\ndescription: {about}\n---\n\n{body}\n")
    };
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)?;
    }
    std::fs::write(&path, content)?;
    Ok(Value::Null)
}

fn servers(cfg: &Config) -> Vec<Value> {
    studio::servers(cfg)
        .iter()
        .map(|(name, server)| {
            let target = match (&server.url, &server.command) {
                (Some(url), _) => url.clone(),
                (None, Some(command)) => {
                    let parts = std::iter::once(command).chain(&server.args);
                    shell_words::join(parts.map(String::as_str))
                }
                _ => String::new(),
            };
            json!({"name": name, "target": target, "enabled": !server.disabled, "auth": server.auth,
                "auto": studio::is_auto(name, server)})
        })
        .collect()
}

fn mcp_change(method: &str, params: &Value) -> Result<Value> {
    let mut cfg = Config::load()?;
    let name = text(params, "name")?.trim().to_string();
    match method {
        "mcp_add" => {
            crate::check_name(&name)?;
            if cfg.mcp.contains_key(&name) {
                bail!("there is already a server called {name}");
            }
            let target = text(params, "target")?.trim();
            let mut server = McpConfig::default();
            if target.starts_with("http://") || target.starts_with("https://") {
                server.url = Some(target.to_string());
            } else {
                let mut words = shell_words::split(target)?.into_iter();
                server.command = Some(words.next().context("give a command or an address")?);
                server.args = words.collect();
            }
            cfg.mcp.insert(name, server);
        }
        "mcp_remove" if studio::switch(&mut cfg, &name, false) => {}
        "mcp_remove" => {
            if let Some(server) = cfg.mcp.remove(&name) {
                connectors::forget(&name, &server)?;
            }
        }
        _ => {
            let on = params["enabled"].as_bool().unwrap_or(true);
            if !studio::switch(&mut cfg, &name, on) {
                let server = cfg.mcp.get_mut(&name).context("no such server")?;
                server.disabled = !on;
            }
        }
    }
    cfg.save()?;
    Ok(json!(servers(&cfg)))
}

fn artifacts(method: &str, params: &Value) -> Result<Value> {
    let id = || text(params, "id");
    let version = params["version"].as_u64().map(|v| v as u32);
    let meta = match method {
        "artifact" => {
            let mut body = artifact::load(id()?)?.json();
            body["html"] = json!(artifact::html(id()?, version)?);
            body["folder"] = json!(artifact::place(id()?)?);
            return Ok(body);
        }
        "artifact_page" => return Ok(json!({"html": artifact::page(id()?, version)?})),
        "artifact_file" => {
            let name = artifact::keep_file(id()?, Path::new(text(params, "path")?))?;
            return Ok(json!({"name": name}));
        }
        "artifact_pptx" => {
            let path = Path::new(text(params, "path")?);
            crate::pptx::save(text(params, "title")?, &params["slides"], path)?;
            return Ok(Value::Null);
        }
        "artifact_new" => {
            let kind = artifact::Kind::parse(text(params, "kind")?)?;
            let title = text(params, "title")?;
            artifact::create(title, kind, artifact::blank(kind), None, "you")?
        }
        "artifact_save" => {
            let base = params["base"].as_u64().context("missing base")? as u32;
            artifact::save_by_hand(id()?, text(params, "html")?, base)?
        }
        "artifact_restore" => artifact::restore(id()?, version.context("missing version")?)?,
        "artifact_copy" => artifact::copy(id()?)?,
        _ => artifact::rename(id()?, text(params, "title")?)?,
    };
    Ok(meta.json())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_old_edit_shows_what_was_written_until_the_file_is_edited_again() {
        let path = PathBuf::from("/nowhere/bax/shop.ts");
        let mut list = vec![Edited {
            path: path.clone(),
            name: "shop.ts".into(),
            old: Some("a\nb\n".into()),
            end: End::Was(Some("a\nc\n".into())),
        }];
        let shown = changes(&list, false);
        assert_eq!(shown[0]["added"], 1);
        assert_eq!(shown[0]["removed"], 1);
        remember(&mut list, &path, "shop.ts", Some("a\nc\n".into()));
        assert!(matches!(list[0].end, End::Now));
        assert_eq!(list[0].old.as_deref(), Some("a\nb\n"));
    }

    #[test]
    fn a_session_guesses_its_size_only_when_it_was_never_counted() {
        let mut session = Session::new("/tmp".into(), "s/m".into());
        session.messages = vec![Msg::user("x".repeat(400))];
        assert_eq!(session.context(), (100, true));
        session.used = 7;
        assert_eq!(session.context(), (7, false));
    }

    #[test]
    fn a_peek_shows_the_end_or_the_place_that_was_found() {
        let mut session = Session::new("/tmp".into(), "s/m".into());
        let reply = |text: &str| Msg::Assistant {
            text: text.into(),
            calls: Vec::new(),
            native: None,
        };
        session.messages = vec![
            Msg::user("Where is the cart?"),
            reply("one\n\ntwo\nThe Cart lives in shop.ts\nfour"),
            Msg::user("Thanks"),
            reply("Sure"),
        ];
        let end = peek(&session, "");
        assert_eq!(end["count"], 4);
        assert_eq!(end["turns"][0]["text"], "Thanks");
        assert_eq!(end["turns"][1]["own"], false);
        let found = peek(&session, "shop cart");
        assert_eq!(found["turns"][0]["text"], "Where is the cart?");
        assert_eq!(
            found["turns"][1]["text"],
            "two\nThe Cart lives in shop.ts\nfour"
        );
        assert_eq!(found["turns"][1]["cut"], true);
        assert_eq!(peek(&session, "nothing")["hit"], false);
        session.messages.push(reply("Przelew w złotówkach"));
        assert_eq!(peek(&session, "ZLOTOWKACH")["hit"], true);
    }

    #[test]
    fn diff_rows_keep_numbers_and_text() {
        let (lines, ..) = tools::diff("a\n  12 - x\nc\n", "a\nb\nc\n");
        let rows = rows(&lines);
        assert_eq!(rows[0], json!({"k": "same", "n": 1, "t": "a"}));
        assert_eq!(rows[1], json!({"k": "del", "n": 2, "t": "  12 - x"}));
        assert_eq!(rows[2], json!({"k": "add", "n": 2, "t": "b"}));
    }

    #[test]
    fn history_pairs_calls_with_results() {
        let mut session = Session::new("/tmp".into(), "anthropic/claude-haiku-5-5".into());
        let call = |id: &str| crate::types::ToolCall {
            id: id.into(),
            name: "edit".into(),
            args: json!({"path": "a.rs", "old": "x", "new": "y"}),
        };
        let result = |id: &str, error| crate::types::ToolResult {
            id: id.into(),
            name: "edit".into(),
            output: "out".into(),
            error,
            image: None,
        };
        session.messages = vec![
            Msg::user("hi"),
            Msg::Assistant {
                text: String::new(),
                calls: vec![call("1"), call("2")],
                native: None,
            },
            Msg::Tools {
                results: vec![result("2", true), result("1", false)],
            },
        ];
        let items = history(&session)["items"].clone();
        assert_eq!(items[1]["ok"], true);
        assert_eq!(items[1]["note"], "+1 -1");
        assert_eq!(items[2]["ok"], false);
        assert_eq!(items[2]["output"], "out");
    }
}
