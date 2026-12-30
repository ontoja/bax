use crate::config::{McpConfig, expand_vars};
use crate::connectors;
use crate::picture;
use crate::studio;
use crate::types::{ToolSpec, clip};
use anyhow::{Context, Result, anyhow, bail};
use base64::Engine;
use rmcp::model::{CallToolRequestParams, ClientConfig, Implementation, ProtocolVersion};
use rmcp::service::{RoleClient, RunningService};
use rmcp::transport::auth::AuthClient;
use rmcp::transport::streamable_http_client::StreamableHttpClientTransportConfig;
use rmcp::transport::{StreamableHttpClientTransport, TokioChildProcess};
use rmcp::{ServiceExt, model::Tool};
use serde_json::{Value, json};
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::process::Stdio;
use std::time::Duration;

const DIRECT: usize = 32_000;
const FIND: &str = "mcp__find";
pub const USE: &str = "mcp__use";

struct Server {
    name: String,
    service: RunningService<RoleClient, ClientConfig>,
    tools: Vec<Tool>,
}

pub struct Answer {
    pub text: String,
    pub pictures: Vec<Vec<u8>>,
}

#[derive(Default)]
pub struct Mcp {
    servers: Vec<Server>,
    pub errors: Vec<(String, String)>,
}

impl Mcp {
    pub async fn connect(config: BTreeMap<String, McpConfig>, cwd: PathBuf) -> Mcp {
        let jobs = config
            .into_iter()
            .filter(|(_, c)| !c.disabled)
            .map(|(name, config)| {
                let cwd = cwd.clone();
                async move {
                    let result =
                        tokio::time::timeout(Duration::from_secs(20), start(&name, &config, &cwd))
                            .await;
                    (
                        name,
                        result.unwrap_or_else(|_| Err(anyhow!("no answer within 20 s"))),
                    )
                }
            });
        let mut mcp = Mcp::default();
        for (name, result) in futures::future::join_all(jobs).await {
            match result {
                Ok(server) => mcp.servers.push(server),
                Err(error) => {
                    let text = format!("{error:#}");
                    let text = if needs_sign_in(&text) {
                        connectors::SIGN_IN.to_string()
                    } else if text.contains("error sending request") {
                        "cannot reach this server".to_string()
                    } else {
                        clip(&text, 300)
                    };
                    mcp.errors.push((name, text));
                }
            }
        }
        mcp
    }

    pub fn status(&self) -> Vec<(String, usize)> {
        self.servers
            .iter()
            .map(|s| (s.name.clone(), s.tools.len()))
            .collect()
    }

    pub async fn studios(&self) -> Option<Vec<String>> {
        self.servers.iter().find(|s| s.name == studio::ID)?;
        let list = tool_name(studio::ID, studio::LIST);
        let nothing = json!({});
        let ask = self.call(&list, &nothing);
        let answer = tokio::time::timeout(Duration::from_secs(3), ask).await;
        Some(studio::open_places(&answer.ok()?.ok()?.text))
    }

    pub fn specs(&self) -> Vec<ToolSpec> {
        let all = self
            .servers
            .iter()
            .map(|s| (s.name.clone(), s.tools.iter().map(|t| spec(s, t)).collect()))
            .collect();
        offer(all)
    }

    pub fn find(&self, query: &str) -> String {
        let all: Vec<ToolSpec> = self
            .servers
            .iter()
            .flat_map(|s| s.tools.iter().map(|t| spec(s, t)))
            .collect();
        search(&all, query)
    }

    pub async fn call(&self, name: &str, args: &Value) -> Result<Answer> {
        let (server, tool) = self
            .servers
            .iter()
            .find_map(|s| {
                s.tools
                    .iter()
                    .find(|t| tool_name(&s.name, &t.name) == name)
                    .map(|t| (s, t))
            })
            .ok_or_else(|| anyhow!("unknown tool {name}"))?;
        let mut params = CallToolRequestParams::new(tool.name.clone());
        if let Some(object) = args.as_object() {
            params = params.with_arguments(object.clone());
        }
        let result = server.service.peer().call_tool(params).await?;
        let failed = result.is_error == Some(true);
        let answer = read(&serde_json::to_value(&result)?);
        if failed {
            bail!("{}", answer.text);
        }
        Ok(answer)
    }
}

fn read(value: &Value) -> Answer {
    let (mut text, mut pictures) = (Vec::new(), Vec::new());
    for block in value["content"].as_array().into_iter().flatten() {
        let inside = &block["resource"];
        let (kind, data) = match block["type"].as_str() {
            Some("text") => {
                text.push(block["text"].as_str().unwrap_or_default().to_string());
                continue;
            }
            Some("image") => (&block["mimeType"], &block["data"]),
            Some("resource") if inside["text"].is_string() => {
                text.push(inside["text"].as_str().unwrap_or_default().to_string());
                continue;
            }
            Some("resource") => (&inside["mimeType"], &inside["blob"]),
            Some(kind) => {
                text.push(format!("[{kind}, not shown]"));
                continue;
            }
            None => continue,
        };
        let kind = kind.as_str().unwrap_or("binary data");
        let bytes = data
            .as_str()
            .filter(|_| kind.starts_with("image/"))
            .and_then(|data| base64::engine::general_purpose::STANDARD.decode(data).ok());
        match bytes {
            Some(bytes) if pictures.len() < picture::MOST => {
                pictures.push(bytes);
                text.push(format!("[picture {}]", pictures.len()));
            }
            Some(_) => text.push("[one more picture, not shown]".into()),
            None => text.push(format!("[{kind}, not shown]")),
        }
    }
    if text.is_empty() && !value["structuredContent"].is_null() {
        text.push(value["structuredContent"].to_string());
    }
    if pictures.len() > 1 {
        text.push(format!(
            "The {} pictures are on one sheet, {} in a row, from the top left.",
            pictures.len(),
            picture::columns(pictures.len())
        ));
    }
    Answer {
        text: text.join("\n"),
        pictures,
    }
}

fn needs_sign_in(text: &str) -> bool {
    let text = text.to_lowercase();
    text == connectors::SIGN_IN.to_lowercase()
        || [
            "authorization required",
            "auth required",
            "401 unauthorized",
        ]
        .iter()
        .any(|part| text.contains(part))
}

fn spec(server: &Server, tool: &Tool) -> ToolSpec {
    ToolSpec {
        name: tool_name(&server.name, &tool.name),
        description: tool
            .description
            .as_deref()
            .unwrap_or("No description")
            .to_string(),
        schema: Value::Object((*tool.input_schema).clone()),
    }
}

fn weight(tool: &ToolSpec) -> usize {
    tool.name.len() + tool.description.len() + tool.schema.to_string().len()
}

fn offer(mut servers: Vec<(String, Vec<ToolSpec>)>) -> Vec<ToolSpec> {
    let size = |tools: &[ToolSpec]| tools.iter().map(weight).sum::<usize>();
    servers.sort_by_key(|(name, tools)| (size(tools), name.clone()));
    let (mut used, mut specs, mut rest) = (0, Vec::new(), Vec::new());
    for (name, tools) in servers {
        used += size(&tools);
        if used <= DIRECT {
            specs.extend(tools);
        } else {
            rest.push(format!("{name} ({} tools)", tools.len()));
        }
    }
    if rest.is_empty() {
        return specs;
    }
    specs.push(ToolSpec {
        name: FIND.into(),
        description: format!(
            "Find tools of connected services. These have too many tools to list here: {}. \
             Search with a few English words for the action, for example \"generate image\", \
             then run a result with {USE}.",
            rest.join(", ")
        ),
        schema: json!({
            "type": "object",
            "properties": {"query": {"type": "string", "description": "Service name and action"}},
            "required": ["query"]
        }),
    });
    specs.push(ToolSpec {
        name: USE.into(),
        description: format!("Run a tool found with {FIND}."),
        schema: json!({
            "type": "object",
            "properties": {
                "name": {"type": "string", "description": "Full tool name from the search"},
                "arguments": {"type": "object", "description": "Arguments that match the tool's schema"}
            },
            "required": ["name", "arguments"]
        }),
    });
    specs
}

fn search(all: &[ToolSpec], query: &str) -> String {
    let query = query.to_lowercase();
    let words: Vec<&str> = query
        .split(|c: char| !c.is_alphanumeric())
        .filter(|w| w.len() > 1)
        .collect();
    let mut hits: Vec<(usize, &ToolSpec)> = all
        .iter()
        .map(|tool| {
            let (name, about) = (tool.name.to_lowercase(), tool.description.to_lowercase());
            let score = words
                .iter()
                .map(|w| 3 * usize::from(name.contains(w)) + usize::from(about.contains(w)))
                .sum();
            (score, tool)
        })
        .filter(|(score, _)| *score > 0)
        .collect();
    if hits.is_empty() {
        let names: Vec<&str> = all.iter().map(|t| t.name.as_str()).collect();
        return format!("Nothing matches. All tools: {}", names.join(", "));
    }
    hits.sort_by(|a, b| b.0.cmp(&a.0).then_with(|| a.1.name.cmp(&b.1.name)));
    let mut out = String::new();
    for (_, tool) in hits.iter().take(6) {
        out.push_str(&format!(
            "{}\n{}\nSchema: {}\n\n",
            tool.name,
            clip(&tool.description, 900),
            clip(&tool.schema.to_string(), 5000)
        ));
    }
    let more: Vec<&str> = hits
        .iter()
        .skip(6)
        .take(30)
        .map(|h| h.1.name.as_str())
        .collect();
    if !more.is_empty() {
        out.push_str(&format!("Also matching: {}", more.join(", ")));
    }
    out
}

pub fn tool_name(server: &str, tool: &str) -> String {
    let clean = |text: &str| -> String {
        text.chars()
            .map(|c| {
                if c.is_ascii_alphanumeric() || c == '_' || c == '-' {
                    c
                } else {
                    '_'
                }
            })
            .collect()
    };
    let mut name = format!("mcp__{}__{}", clean(server), clean(tool));
    name.truncate(64);
    name
}

fn hello() -> ClientConfig {
    let mut hello = ClientConfig::default();
    hello.client_info = Implementation::new("bax", env!("CARGO_PKG_VERSION"));
    hello.protocol_version = ProtocolVersion::LATEST_WITH_INITIALIZE;
    hello
}

async fn start(name: &str, config: &McpConfig, cwd: &Path) -> Result<Server> {
    let service = if let Some(url) = &config.url {
        let mut headers = HashMap::new();
        let token = match config.auth.as_deref() {
            Some("gh") => Some(
                connectors::github_token()
                    .await
                    .ok_or_else(|| anyhow!(connectors::SIGN_IN))?,
            ),
            Some("token") => Some(connectors::token(name).await?),
            _ => None,
        };
        if let Some(token) = token {
            let mut value: reqwest::header::HeaderValue = format!("Bearer {token}").parse()?;
            value.set_sensitive(true);
            headers.insert(reqwest::header::AUTHORIZATION, value);
        }
        let signed_in = config.auth.as_deref() == Some("browser");
        let address = expand_vars(url)?;
        for (key, value) in &config.headers {
            headers.insert(
                key.parse()?,
                expand_vars(value)?
                    .parse()
                    .context("invalid header value")?,
            );
        }
        let config =
            StreamableHttpClientTransportConfig::with_uri(address.as_str()).custom_headers(headers);
        if signed_in {
            let manager = connectors::manager(name, &address).await?;
            let client = AuthClient::new(reqwest::Client::new(), manager);
            hello()
                .serve(StreamableHttpClientTransport::with_client(client, config))
                .await?
        } else {
            hello()
                .serve(StreamableHttpClientTransport::from_config(config))
                .await?
        }
    } else {
        let program = config
            .command
            .as_deref()
            .ok_or_else(|| anyhow!("set a command or a url"))?;
        let mut command = tokio::process::Command::new(program);
        command.args(&config.args).current_dir(cwd);
        for (key, value) in &config.env {
            command.env(key, expand_vars(value)?);
        }
        let (transport, _) = TokioChildProcess::builder(command)
            .stderr(Stdio::null())
            .spawn()
            .with_context(|| format!("cannot start {program}"))?;
        hello().serve(transport).await?
    };
    let tools = service.peer().list_all_tools().await?;
    Ok(Server {
        name: name.to_string(),
        service,
        tools,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tool(name: &str, size: usize) -> ToolSpec {
        ToolSpec {
            name: name.into(),
            description: format!("Generate {}", "x".repeat(size)),
            schema: json!({"type": "object"}),
        }
    }

    #[test]
    fn big_servers_are_searched_instead_of_listed() {
        let small = ("small".to_string(), vec![tool("mcp__small__a", 10)]);
        let big = (
            "big".to_string(),
            (0..60)
                .map(|n| tool(&format!("mcp__big__t{n}"), 900))
                .collect(),
        );
        let names = |list: Vec<ToolSpec>| list.into_iter().map(|t| t.name).collect::<Vec<_>>();
        assert_eq!(names(offer(vec![small.clone()])), ["mcp__small__a"]);
        assert_eq!(names(offer(vec![big, small])), ["mcp__small__a", FIND, USE]);
    }

    #[test]
    fn search_ranks_names_first_and_lists_all_on_a_miss() {
        let mut image = tool("mcp__h__generate_image", 5);
        image.description = "Make a picture".into();
        let all = [tool("mcp__h__balance", 5), image];
        assert!(search(&all, "generate image").starts_with("mcp__h__generate_image"));
        assert!(search(&all, "zzz").contains("mcp__h__balance"));
    }

    #[test]
    fn the_greeting_uses_a_protocol_that_has_one() {
        assert!(hello().protocol_version.has_initialize());
    }

    #[test]
    fn pictures_leave_the_text_and_keep_their_place() {
        let picture = json!({"type": "image", "mimeType": "image/png", "data": "AQID"});
        let text = json!({"type": "text", "text": "Viewport"});
        let blob =
            json!({"type": "resource", "resource": {"mimeType": "image/webp", "blob": "BA=="}});
        let sound = json!({"type": "audio", "mimeType": "audio/wav", "data": "AQID"});
        let one = read(&json!({"content": [text, picture]}));
        assert_eq!(one.text, "Viewport\n[picture 1]");
        assert_eq!(one.pictures, [vec![1, 2, 3]]);
        let two = read(&json!({"content": [picture, blob, sound]}));
        assert_eq!(two.pictures.len(), 2);
        assert!(two.text.contains("[audio, not shown]") && two.text.contains("2 in a row"));
        let many = read(&json!({"content": vec![picture; 8]}));
        assert_eq!(many.pictures.len(), picture::MOST);
    }

    #[test]
    fn sign_in_errors_are_recognised() {
        assert!(needs_sign_in(connectors::SIGN_IN));
        assert!(needs_sign_in("x: authorization required: Bearer realm"));
        assert!(!needs_sign_in("no answer within 20 s"));
    }
}
