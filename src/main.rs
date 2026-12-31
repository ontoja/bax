mod agent;
mod artifact;
mod aside;
mod brain;
mod browser;
mod commands;
mod computer;
mod config;
mod connectors;
mod crew;
mod group;
mod local;
mod mcp;
mod migrate;
mod peers;
mod picture;
mod pptx;
mod prices;
mod project;
mod prompt;
mod provider;
mod rewind;
mod secret;
mod serve;
mod session;
mod ship;
mod skills;
mod stats;
mod studio;
mod tasks;
mod tools;
mod types;
mod ui;
mod voice;
mod web;
mod worktree;

use agent::{Agent, Decision, Env, UiEvent};
use anyhow::{Context, Result, anyhow, bail};
use clap::{Parser, Subcommand};
use config::{Config, CustomProvider, McpConfig, Mode, show_path};
use provider::ModelRef;
use session::Session;
use std::io::{IsTerminal, Read, Write};
use std::path::PathBuf;
use std::sync::Arc;
use std::sync::atomic::AtomicU8;
use tokio::sync::{OnceCell, mpsc};
use tokio_util::sync::CancellationToken;
use types::Delta;

#[derive(Parser)]
#[command(
    name = "bax",
    version,
    about = "A terminal agent for every model, with its own second brain"
)]
#[command(args_conflicts_with_subcommands = true)]
struct Args {
    #[arg(help = "Start with this message")]
    prompt: Option<String>,
    #[arg(help = "Answer once and exit, reads standard input too")]
    #[arg(short, long)]
    print: bool,
    #[arg(help = "Model as provider/model")]
    #[arg(short, long)]
    model: Option<String>,
    #[arg(help = "ask, edits, plan or auto")]
    #[arg(long)]
    mode: Option<String>,
    #[arg(help = "Continue the latest conversation from this folder")]
    #[arg(short, long, conflicts_with = "resume")]
    r#continue: bool,
    #[arg(help = "Continue a conversation by its id")]
    #[arg(short, long)]
    resume: Option<String>,
    #[arg(help = "Show the introduction again")]
    #[arg(long, conflicts_with_all = ["print", "prompt"])]
    onboarding: bool,
    #[command(subcommand)]
    command: Option<Command>,
}

#[derive(Subcommand)]
enum Command {
    #[command(about = "Save an API key in the keychain")]
    Login { provider: String },
    #[command(about = "List providers with free models")]
    Free,
    #[command(about = "Download a model that runs on this Mac, or list them all")]
    Pull { model: Option<String> },
    #[command(about = "Remove a downloaded model")]
    Remove { model: String },
    #[command(about = "Remove a saved API key")]
    Logout { provider: String },
    #[command(about = "List models")]
    Models { provider: Option<String> },
    #[command(about = "Manage the second brain")]
    Brain {
        #[command(subcommand)]
        action: Option<BrainAction>,
    },
    #[command(about = "Manage MCP servers")]
    Mcp {
        #[command(subcommand)]
        action: McpAction,
    },
    #[command(about = "Manage servers that speak the OpenAI API")]
    Provider {
        #[command(subcommand)]
        action: ProviderAction,
    },
    #[command(about = "Import CLAUDE.md, AGENTS.md, GEMINI.md and custom commands")]
    Migrate,
    #[command(about = "List saved conversations")]
    Sessions,
    #[command(about = "Run the engine for the desktop app", hide = true)]
    Serve,
}

#[derive(Subcommand)]
enum BrainAction {
    #[command(about = "Show which brain is in use")]
    Status,
    #[command(about = "Use an existing folder of Markdown notes")]
    Connect { folder: PathBuf },
    #[command(about = "Use the brain built into bax")]
    Local,
    #[command(about = "Search the notes")]
    Search { words: Vec<String> },
}

#[derive(Subcommand)]
enum McpAction {
    #[command(about = "Connect to the servers and show their tools")]
    List,
    #[command(about = "Add a server")]
    Add {
        name: String,
        #[arg(help = "Address of an HTTP server")]
        #[arg(long)]
        url: Option<String>,
        #[arg(help = "Header as Name=value, ${VAR} is read from the environment")]
        #[arg(long)]
        header: Vec<String>,
        #[arg(help = "Variable as NAME=value, ${VAR} is read from the environment")]
        #[arg(short, long)]
        env: Vec<String>,
        #[arg(help = "Command that starts a local server")]
        #[arg(last = true)]
        command: Vec<String>,
    },
    #[command(about = "Connect a service, or list the ones that are ready to connect")]
    Connect {
        name: Option<String>,
        #[arg(help = "Google client file, needed once for Google services")]
        #[arg(long)]
        client_file: Option<PathBuf>,
    },
    #[command(about = "Remove a server")]
    Remove { name: String },
}

#[derive(Subcommand)]
enum ProviderAction {
    #[command(about = "Add a server, such as http://localhost:11434/v1")]
    Add {
        name: String,
        url: String,
        #[arg(help = "The server needs a key, read from this variable or saved with bax login")]
        #[arg(long)]
        key_env: Option<String>,
    },
    #[command(about = "Remove a server")]
    Remove { name: String },
}

#[tokio::main]
async fn main() {
    if let Err(error) = run().await {
        eprintln!("bax: {error:#}");
        std::process::exit(1);
    }
}

async fn run() -> Result<()> {
    let args = Args::parse_from(std::env::args_os().map(|arg| match arg.to_str() {
        Some("-onboarding") => "--onboarding".into(),
        _ => arg,
    }));
    config::ensure_home()?;
    if matches!(args.command, Some(Command::Serve)) {
        return serve::run().await;
    }
    let mut cfg = Config::load()?;
    let cwd = std::env::current_dir()?.canonicalize()?;
    if let Some(command) = args.command {
        return subcommand(command, cfg, cwd).await;
    }
    let mode = match &args.mode {
        Some(text) => {
            Mode::parse(text).ok_or_else(|| anyhow!("mode is one of: ask, edits, plan, auto"))?
        }
        None => cfg.mode,
    };
    let session = match (&args.resume, args.r#continue) {
        (Some(id), _) => Some(Session::load(id)?),
        (None, true) => {
            let id = session::latest(&cwd)
                .ok_or_else(|| anyhow!("no saved conversation in this folder"))?;
            Some(Session::load(&id)?)
        }
        _ => None,
    };
    if session.as_ref().is_some_and(|s| !s.members.is_empty()) {
        bail!("group chats open only in the bax app");
    }
    let wanted = args
        .model
        .clone()
        .or_else(|| session.as_ref().map(|s| s.model.clone()))
        .or(cfg.model.clone());
    let model = match wanted {
        Some(text) => match ModelRef::parse(&text, &cfg) {
            Ok(model) => Some(model),
            Err(error) if args.model.is_some() => return Err(error),
            Err(_) => provider::pick_default(&cfg),
        },
        None => provider::pick_default(&cfg),
    };
    if args.print {
        let model = model.ok_or_else(|| anyhow!("no model is ready. Run bax login <provider>"))?;
        return print(args.prompt, cfg, cwd, mode, model, session).await;
    }
    if !std::io::stdout().is_terminal() || !std::io::stdin().is_terminal() {
        bail!("the interactive mode needs a terminal. Use bax -p \"question\" in scripts");
    }
    if cfg.model.is_none() {
        cfg.model = model.as_ref().map(ToString::to_string);
    }
    ui::app::run(ui::app::Start {
        cfg,
        cwd,
        mode,
        model,
        session,
        prompt: args.prompt,
        onboarding: args.onboarding,
    })
    .await
}

async fn print(
    prompt: Option<String>,
    cfg: Config,
    cwd: PathBuf,
    mode: Mode,
    model: ModelRef,
    session: Option<Session>,
) -> Result<()> {
    let mut input = prompt.unwrap_or_default();
    if !std::io::stdin().is_terminal() && (input.trim().is_empty() || input_waiting()) {
        let mut piped = String::new();
        std::io::stdin().read_to_string(&mut piped)?;
        if !piped.trim().is_empty() {
            input = if input.is_empty() {
                piped
            } else {
                format!("{input}\n\n{piped}")
            };
        }
    }
    if input.trim().is_empty() {
        bail!("write a question, for example bax -p \"what does this project do?\"");
    }
    let (ui, mut events) = mpsc::unbounded_channel();
    let cell = Arc::new(AtomicU8::new(0));
    agent::set_mode(&cell, mode);
    let env = Arc::new(Env::new(
        cwd.clone(),
        cfg,
        cell,
        Arc::new(OnceCell::new()),
        ui,
    ));
    let session = session.unwrap_or_else(|| Session::new(cwd, model.to_string()));
    let mut agent = Agent::new(env.clone(), model, session);
    drop(env);
    let cancel = CancellationToken::new();
    let stop = cancel.clone();
    tokio::spawn(async move {
        tokio::signal::ctrl_c().await.ok();
        stop.cancel();
    });
    let work = tokio::spawn(async move { agent.run(input, &cancel).await });
    let mut out = std::io::stdout();
    let mut open_line = false;
    while let Some(event) = events.recv().await {
        match event {
            UiEvent::Delta(Delta::Text(text)) => {
                open_line = !text.ends_with('\n');
                out.write_all(text.as_bytes())?;
                out.flush()?;
            }
            UiEvent::StepEnd if open_line => {
                writeln!(out)?;
                open_line = false;
            }
            UiEvent::ToolEnd {
                name,
                summary,
                result,
                ..
            } => {
                let state = if result.is_ok() { "" } else { " (failed)" };
                eprintln!("● {name} {summary}{state}");
            }
            UiEvent::Crew {
                news: crew::News::Start { phase, members },
                ..
            } => {
                let names: Vec<_> = members.into_iter().map(|m| m.name).collect();
                eprintln!("● {phase}: {}", names.join(", "));
            }
            UiEvent::Browser { .. } | UiEvent::Peers { .. } => {}
            UiEvent::Approval(request) => {
                let reason = "nobody can confirm this in print mode, start bax with --mode edits or --mode auto";
                request.reply.send(Decision::Deny(Some(reason.into()))).ok();
            }
            UiEvent::Secret(ask) => {
                ask.skip(Some("nobody can paste a key in print mode".into()));
            }
            UiEvent::Info(text) => eprintln!("{text}"),
            _ => {}
        }
    }
    match work.await? {
        Ok(true) => Ok(()),
        Ok(false) => bail!("stopped"),
        Err(error) => Err(error),
    }
}

fn input_waiting() -> bool {
    let mut stdin = libc::pollfd {
        fd: 0,
        events: libc::POLLIN,
        revents: 0,
    };
    unsafe { libc::poll(&mut stdin, 1, 3000) != 0 }
}

fn pairs(items: &[String]) -> Result<std::collections::BTreeMap<String, String>> {
    items
        .iter()
        .map(|item| {
            item.split_once('=')
                .map(|(k, v)| (k.trim().to_string(), v.to_string()))
                .ok_or_else(|| anyhow!("write it as NAME=value: {item}"))
        })
        .collect()
}

pub(crate) fn check_name(name: &str) -> Result<()> {
    if name.is_empty()
        || !name
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        bail!("use only letters, digits, - and _ in the name");
    }
    Ok(())
}

fn verdict(fit: &local::fit::Fit) -> String {
    use local::fit::Verdict;
    let speed = format!("{:.0} tokens/s", fit.speed);
    match fit.verdict {
        Verdict::Fast => format!("fast, {speed}"),
        Verdict::Good => format!("runs well, {speed}"),
        Verdict::Slow => format!("slow, {speed}"),
        Verdict::Tight => format!("tight, {speed}"),
        Verdict::No => "will not run on this Mac".into(),
    }
}

fn shelf() {
    for model in local::all() {
        let state = if model.ready() { "downloaded" } else { "" };
        println!(
            "{:<28}{:>8.1} GB  {:<28}{state}",
            model.id(),
            model.size.bytes() as f64 / 1e9,
            verdict(&local::fit::check(&model))
        );
    }
    println!("\nDownload one with bax pull <name>.");
}

async fn pull(name: &str) -> Result<()> {
    let model = local::find(name).context("there is no such model, see bax pull")?;
    let fit = local::fit::check(&model);
    if fit.verdict == local::fit::Verdict::No {
        bail!(
            "{} needs {:.0} GB of memory for models, and this Mac has {:.0} GB",
            model.title(),
            fit.need as f64 / 1e9,
            fit.room as f64 / 1e9
        );
    }
    println!("{}: {}", model.title(), verdict(&fit));
    let cancel = CancellationToken::new();
    let stop = cancel.clone();
    tokio::spawn(async move {
        tokio::signal::ctrl_c().await.ok();
        stop.cancel();
    });
    let shown = std::io::stdout().is_terminal();
    let tell = move |p: local::pull::Progress| {
        if shown {
            print!(
                "\r{:>5.1}%  {:.1} of {:.1} GB  {:.0} MB/s   ",
                p.received as f64 / p.total as f64 * 100.0,
                p.received as f64 / 1e9,
                p.total as f64 / 1e9,
                p.rate / 1e6
            );
            std::io::stdout().flush().ok();
        }
    };
    let result = local::pull::pull(&model, &cancel, &tell).await;
    if shown {
        println!();
    }
    if cancel.is_cancelled() {
        println!("Paused. Run the same command to go on.");
        return Ok(());
    }
    result?;
    println!("Ready. Use it with bax -m local/{}", model.id());
    Ok(())
}

async fn subcommand(command: Command, mut cfg: Config, cwd: PathBuf) -> Result<()> {
    match command {
        Command::Login { provider } => {
            if provider::endpoint(&cfg, &provider).is_none() {
                bail!(
                    "unknown provider. Use one of: {}",
                    provider::provider_names(&cfg).join(", ")
                );
            }
            let extra = provider::catalog(&cfg, &provider);
            if let Some(free) = extra.filter(|f| f.keyless()) {
                free.turn_on(&mut cfg).await?;
                println!("{} is on. It needs no key.", free.about);
                if free.group != provider::free::Group::Local {
                    println!(
                        "Free providers can keep and train on what you send, so leave out secrets."
                    );
                }
                return Ok(());
            }
            if extra.is_some_and(|f| f.needs_account()) {
                print!("Account ID: ");
                std::io::Write::flush(&mut std::io::stdout())?;
                let mut account = String::new();
                std::io::stdin().read_line(&mut account)?;
                provider::free::set_account(&mut cfg, &provider, &account)?;
            }
            let key = read_secret(&format!("API key for {provider}: "))?;
            cfg.set_key(&provider, &key)?;
            println!("Saved in the keychain.");
        }
        Command::Free => {
            for free in provider::free::CATALOG.iter() {
                let ready = provider::is_ready(&cfg, &free.name);
                let state = match ready {
                    true => "on",
                    false if free.keyless() => "no key",
                    false => free.need.as_deref().unwrap_or("free key"),
                };
                println!("{:<14}{:<10}{}", free.name, state, free.limit);
            }
            println!("\nTurn one on with bax login <name>.");
        }
        Command::Pull { model: None } => shelf(),
        Command::Pull { model: Some(name) } => pull(&name).await?,
        Command::Remove { model } => {
            let found = local::find(&model).context("there is no such model, see bax pull")?;
            found.remove()?;
            println!("Removed {}.", found.title());
        }
        Command::Logout { provider } => {
            if cfg.free.contains_key(&provider) && !cfg.keys.contains(&provider) {
                cfg.free.remove(&provider);
                cfg.save()?;
                println!("Turned off.");
                return Ok(());
            }
            cfg.remove_key(&provider)?;
            println!("Removed.");
        }
        Command::Models { provider } => {
            let names = match provider {
                Some(name) => vec![name],
                None => provider::provider_names(&cfg)
                    .into_iter()
                    .filter(|n| provider::is_ready(&cfg, n))
                    .collect(),
            };
            for name in names {
                match provider::list_models(&cfg, &name).await {
                    Ok(models) => models.iter().for_each(|m| println!("{name}/{m}")),
                    Err(error) => eprintln!("{name}: {error:#}"),
                }
            }
        }
        Command::Brain { action } => match action.unwrap_or(BrainAction::Status) {
            BrainAction::Status => {
                let brain = brain::Brain::open(&cfg)?;
                let kind = if brain.own { "own" } else { "connected" };
                println!("{} ({kind}), {}", show_path(&brain.root), brain.count());
                if !brain.excluded().is_empty() {
                    println!("Off limits: {}", brain.excluded().join(", "));
                }
            }
            BrainAction::Connect { folder } => {
                let private = brain::connect(&mut cfg, &folder)?;
                println!("Connected {}", show_path(&cfg.brain_path()));
                if !private.is_empty() {
                    println!("Off limits: {}", private.join(", "));
                }
            }
            BrainAction::Local => {
                cfg.brain = Default::default();
                cfg.save()?;
                println!("Using {}", show_path(&cfg.brain_path()));
            }
            BrainAction::Search { words } => {
                for hit in brain::Brain::open(&cfg)?.search(&words.join(" "), 8) {
                    println!(
                        "{} › {}  ({:.1})\n{}\n",
                        hit.path, hit.heading, hit.score, hit.snippet
                    );
                }
            }
        },
        Command::Mcp { action } => match action {
            McpAction::List => {
                let servers = studio::servers(&cfg);
                if servers.is_empty() {
                    println!("No MCP servers.");
                }
                let mcp = mcp::Mcp::connect(servers, cwd).await;
                for (name, tools) in mcp.status() {
                    println!("{name}: {tools} tools");
                }
                for (name, error) in &mcp.errors {
                    println!("{name}: {error}");
                }
            }
            McpAction::Add {
                name,
                url,
                header,
                env,
                command,
            } => {
                check_name(&name)?;
                if url.is_some() == !command.is_empty() {
                    bail!("give either --url or a command after --");
                }
                let mut command = command.into_iter();
                let server = McpConfig {
                    command: command.next(),
                    args: command.collect(),
                    env: pairs(&env)?,
                    url,
                    headers: pairs(&header)?,
                    auth: None,
                    disabled: false,
                };
                cfg.mcp.insert(name.clone(), server);
                cfg.save()?;
                println!("Added {name}. Check it with bax mcp list");
            }
            McpAction::Connect { name, client_file } => {
                let Some(name) = name else {
                    for (at, (title, list)) in connectors::grouped().enumerate() {
                        if at > 0 {
                            println!();
                        }
                        println!("{title} {}", "─".repeat(60 - title.len()));
                        for connector in list {
                            let state = match cfg.mcp.get(connector.id) {
                                Some(_) => "added",
                                None => "",
                            };
                            println!("{:<16} {:<38} {state}", connector.id, connector.about);
                        }
                    }
                    return Ok(());
                };
                let google = match client_file {
                    Some(path) => {
                        let text = std::fs::read_to_string(&path)?;
                        Some(connectors::Client::parse(&text, "")?)
                    }
                    None => None,
                };
                let answers = connectors::Answers {
                    google,
                    watch: true,
                    token: None,
                };
                let step = |step: &str| {
                    if step == connectors::SETUP {
                        println!(
                            "Google asks for this once. On the page that opens, agree to the policy, press Continue and then Download JSON. bax picks the file up from Downloads."
                        );
                    }
                };
                let open = |url: &str| {
                    println!("Opening this page:\n{url}");
                    connectors::open_page(url);
                };
                let cancel = tokio_util::sync::CancellationToken::new();
                match connectors::connect(&name, answers, open, step, &cancel).await? {
                    None => println!("Connected {name}."),
                    Some(_) => bail!("run gh auth login first"),
                }
            }
            McpAction::Remove { name } => {
                if studio::switch(&mut cfg, &name, false) {
                    cfg.save()?;
                    println!("Turned off {name}. Switch it back on in the app, under MCP.");
                    return Ok(());
                }
                let server = cfg
                    .mcp
                    .remove(&name)
                    .ok_or_else(|| anyhow!("no server called {name}"))?;
                connectors::forget(&name, &server)?;
                cfg.save()?;
                println!("Removed {name}.");
            }
        },
        Command::Provider { action } => match action {
            ProviderAction::Add { name, url, key_env } => {
                check_name(&name)?;
                if provider::BUILTIN.iter().any(|b| b.name == name) {
                    bail!("{name} is built in, pick another name");
                }
                let parsed = reqwest::Url::parse(&url).context("invalid address")?;
                if !matches!(parsed.scheme(), "http" | "https") {
                    bail!("the address must start with http:// or https://");
                }
                cfg.providers
                    .insert(name.clone(), CustomProvider { url, key_env });
                cfg.save()?;
                println!("Added {name}. Use it as {name}/<model>");
            }
            ProviderAction::Remove { name } => {
                cfg.providers
                    .remove(&name)
                    .ok_or_else(|| anyhow!("no provider called {name}"))?;
                cfg.save()?;
                println!("Removed {name}.");
            }
        },
        Command::Migrate => migrate::run(&cwd)?
            .iter()
            .for_each(|line| println!("{line}")),
        Command::Serve => unreachable!("handled before the config is read"),
        Command::Sessions => {
            for s in session::list() {
                println!(
                    "{}  {:>10}  {}  {}",
                    s.id,
                    session::age(s.updated),
                    show_path(&s.cwd),
                    s.title
                );
            }
        }
    }
    Ok(())
}

fn read_secret(label: &str) -> Result<String> {
    use crossterm::event::{Event, KeyCode, KeyModifiers, read};
    if !std::io::stdin().is_terminal() {
        let mut line = String::new();
        std::io::stdin().read_line(&mut line)?;
        return Ok(line.trim().to_string());
    }
    print!("{label}");
    std::io::stdout().flush()?;
    crossterm::terminal::enable_raw_mode()?;
    let mut value = String::new();
    let result = loop {
        match read() {
            Ok(Event::Key(key)) => match key.code {
                KeyCode::Enter => break Ok(value),
                KeyCode::Esc => break Err(anyhow!("cancelled")),
                KeyCode::Char('c') if key.modifiers.contains(KeyModifiers::CONTROL) => {
                    break Err(anyhow!("cancelled"));
                }
                KeyCode::Backspace => {
                    value.pop();
                }
                KeyCode::Char(c) => value.push(c),
                _ => {}
            },
            Ok(_) => {}
            Err(error) => break Err(error.into()),
        }
    };
    crossterm::terminal::disable_raw_mode()?;
    println!();
    result
}
