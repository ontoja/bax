use super::{DeltaTx, HttpError, Provider, http, post_stream, sse::Sse};
use crate::local;
use crate::types::{
    Delta, Msg, Reply, Request, Stop, ToolCall, Usage, new_call_id, parse_args, pictures, user_text,
};
use anyhow::{Result, anyhow, bail};
use async_trait::async_trait;
use serde_json::{Value, json};
use std::hash::{Hash, Hasher};

const NO_TOOLS: &str = "\n\nThis model has no tools here. You cannot read files, run commands, search or open pages, even if the text above says so. When a request needs one of these, say that you cannot do it with this model and never invent the result.";

pub struct Compat {
    client: reqwest::Client,
    key: String,
    url: String,
    name: String,
    pub tools: bool,
    usage: bool,
}

#[derive(Default)]
struct PartialCall {
    id: String,
    name: String,
    args: String,
}

impl Compat {
    pub fn new(key: String, url: String, name: String) -> Result<Self> {
        Ok(Compat {
            client: http()?,
            key,
            url,
            usage: name != "mistral",
            name,
            tools: true,
        })
    }

    fn call_id(&self, id: &str) -> String {
        if self.name != "mistral" {
            return id.to_string();
        }
        if id.len() == 9 && id.chars().all(|c| c.is_ascii_alphanumeric()) {
            return id.to_string();
        }
        let mut hasher = std::collections::hash_map::DefaultHasher::new();
        id.hash(&mut hasher);
        format!("{:016x}", hasher.finish())[..9].to_string()
    }

    pub(super) fn messages(&self, request: &Request<'_>) -> Vec<Value> {
        let mut system = request.system.to_string();
        if !self.tools && !request.tools.is_empty() {
            system.push_str(NO_TOOLS);
        }
        let mut out = vec![json!({"role": "system", "content": system})];
        for msg in request.messages {
            match msg {
                Msg::User {
                    text, note, images, ..
                } => {
                    let text = user_text(text, note);
                    let mut content: Vec<Value> = pictures(images)
                        .map(|data| {
                            json!({"type": "image_url",
                                "image_url": {"url": format!("data:image/jpeg;base64,{data}")}})
                        })
                        .collect();
                    out.push(if content.is_empty() {
                        json!({"role": "user", "content": text})
                    } else {
                        if !text.is_empty() {
                            content.push(json!({"type": "text", "text": text}));
                        }
                        json!({"role": "user", "content": content})
                    });
                }
                Msg::Assistant {
                    text,
                    calls,
                    native,
                } => {
                    let mut item = json!({"role": "assistant", "content": text});
                    if !calls.is_empty() {
                        item["tool_calls"] = calls
                            .iter()
                            .map(|c| {
                                json!({"id": self.call_id(&c.id), "type": "function",
                                       "function": {"name": c.name, "arguments": c.args.to_string()}})
                            })
                            .collect();
                    }
                    if let Some(native) = native
                        && native.provider == self.name
                        && native.model == request.model
                        && let Some(extra) = native.data.as_object()
                    {
                        for (key, value) in extra {
                            item[key] = value.clone();
                        }
                    }
                    out.push(item);
                }
                Msg::Tools { results } => {
                    for r in results {
                        let content = if r.error {
                            format!("ERROR: {}", r.output)
                        } else {
                            r.output.clone()
                        };
                        out.push(json!({"role": "tool", "tool_call_id": self.call_id(&r.id), "content": content}));
                    }
                    let pictures: Vec<Value> = results
                        .iter()
                        .filter_map(|r| r.picture())
                        .map(|data| {
                            json!({"type": "image_url",
                                "image_url": {"url": format!("data:image/jpeg;base64,{data}")}})
                        })
                        .collect();
                    if !pictures.is_empty() {
                        let mut content = vec![
                            json!({"type": "text", "text": "[bax: the screenshot you asked for]"}),
                        ];
                        content.extend(pictures);
                        out.push(json!({"role": "user", "content": content}));
                    }
                }
            }
        }
        out
    }

    fn simplify(&mut self, error: &HttpError, asked: bool) -> bool {
        if !matches!(error.status, 400 | 404 | 422) {
            return false;
        }
        let text = error.text.to_lowercase();
        if self.usage && text.contains("stream_options") {
            self.usage = false;
            return true;
        }
        let refused = ["not support", "unsupported"]
            .iter()
            .any(|w| text.contains(w));
        if self.tools && asked && text.contains("tool") && refused {
            self.tools = false;
            return true;
        }
        false
    }

    fn body(&self, request: &Request<'_>) -> Value {
        let mut body =
            json!({"model": request.model, "messages": self.messages(request), "stream": true});
        if self.tools && !request.tools.is_empty() {
            body["tools"] = request
                .tools
                .iter()
                .map(|t| {
                    json!({"type": "function", "function": {
                        "name": t.name, "description": t.description, "parameters": t.schema}})
                })
                .collect();
        }
        if self.usage {
            body["stream_options"] = json!({"include_usage": true});
        }
        if self.name == "openrouter"
            && let Some(effort) = request.effort
        {
            body["reasoning"] = json!({"effort": effort});
        }
        body
    }
}

#[async_trait]
impl Provider for Compat {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply> {
        let url = format!("{}/chat/completions", self.url);
        let response = loop {
            let body = self.body(request);
            let send = || {
                let builder = self.client.post(&url).json(&body);
                if self.key.is_empty() {
                    builder
                } else {
                    builder.bearer_auth(&self.key)
                }
            };
            match post_stream(send).await? {
                Ok(response) => break response,
                Err(error) if !self.simplify(&error, !request.tools.is_empty()) => {
                    bail!("{}", error.text)
                }
                Err(_) => {}
            }
        };
        let mut sse = Sse::new(response);
        let mut reply = Reply::default();
        let mut calls: Vec<PartialCall> = Vec::new();
        let mut reasoning = String::new();
        let mut details: Vec<Value> = Vec::new();
        let mut finish: Option<String> = None;
        while let Some(data) = sse.next().await? {
            if data.trim() == "[DONE]" {
                break;
            }
            let Ok(chunk) = serde_json::from_str::<Value>(&data) else {
                continue;
            };
            if chunk["error"].is_object() || chunk["error"].is_string() {
                let message = chunk["error"]["message"]
                    .as_str()
                    .or_else(|| chunk["error"].as_str());
                bail!("{}", message.unwrap_or("the stream returned an error"));
            }
            if let Some(input) = chunk["usage"]["prompt_tokens"].as_u64() {
                reply.usage = Usage {
                    input,
                    output: chunk["usage"]["completion_tokens"].as_u64().unwrap_or(0),
                    cached: chunk["usage"]["prompt_tokens_details"]["cached_tokens"]
                        .as_u64()
                        .unwrap_or(0),
                    written: 0,
                };
            }
            if self.name == local::NAME {
                local::fit::record(request.model, &chunk["timings"]);
            }
            let choice = &chunk["choices"][0];
            if let Some(reason) = choice["finish_reason"].as_str() {
                finish = Some(reason.to_string());
            }
            let delta = &choice["delta"];
            if let Some(text) = delta["reasoning_content"]
                .as_str()
                .or_else(|| delta["reasoning"].as_str())
                && !text.is_empty()
            {
                reasoning.push_str(text);
                tx.send(Delta::Thinking(text.into())).ok();
            }
            if let Some(items) = delta["reasoning_details"].as_array() {
                details.extend(items.iter().cloned());
            }
            if let Some(text) = content_text(&delta["content"])
                && !text.is_empty()
            {
                reply.text.push_str(&text);
                tx.send(Delta::Text(text)).ok();
            }
            for part in delta["tool_calls"].as_array().into_iter().flatten() {
                let id = part["id"].as_str().unwrap_or_default();
                let index = match part["index"].as_u64() {
                    Some(index) => index as usize,
                    None if !id.is_empty() && calls.last().is_none_or(|c| c.id != id) => {
                        calls.len()
                    }
                    None => calls.len().saturating_sub(1),
                };
                if index > 256 {
                    bail!("the server sent an invalid tool call index");
                }
                while calls.len() <= index {
                    calls.push(PartialCall::default());
                }
                let call = &mut calls[index];
                if call.id.is_empty() {
                    call.id = id.to_string();
                }
                let mut name = String::new();
                if call.name.is_empty() {
                    name = part["function"]["name"]
                        .as_str()
                        .unwrap_or_default()
                        .to_string();
                    call.name = name.clone();
                }
                let text = match &part["function"]["arguments"] {
                    Value::String(text) => text.clone(),
                    value @ Value::Object(_) => value.to_string(),
                    _ => String::new(),
                };
                call.args.push_str(&text);
                tx.send(Delta::Call { name, text }).ok();
            }
        }
        reply.stop = match finish.as_deref() {
            Some("length") => Stop::Length,
            Some("content_filter") => Stop::Refused("the content filter stopped the reply".into()),
            Some("error") => bail!("the provider stopped with an error"),
            Some(_) => Stop::End,
            None => {
                return Err(anyhow!(
                    "the connection closed before the reply was complete"
                ));
            }
        };
        reply.calls = calls
            .into_iter()
            .filter(|c| !c.name.is_empty())
            .map(|c| ToolCall {
                id: if c.id.is_empty() { new_call_id() } else { c.id },
                name: c.name,
                args: parse_args(&c.args),
            })
            .collect();
        if self.name == local::NAME && reply.text.trim().is_empty() && reply.calls.is_empty() {
            let last = reasoning.trim().rsplit("\n\n").next().unwrap_or_default();
            if !last.is_empty() {
                reply.text = last.to_string();
                tx.send(Delta::Text(reply.text.clone())).ok();
            }
        }
        let mut extra = serde_json::Map::new();
        if self.name == "deepseek" && !reasoning.is_empty() {
            extra.insert("reasoning_content".into(), json!(reasoning));
        }
        if !details.is_empty() {
            extra.insert("reasoning_details".into(), Value::Array(details));
        }
        reply.native = (!extra.is_empty()).then_some(Value::Object(extra));
        Ok(reply)
    }
}

fn content_text(content: &Value) -> Option<String> {
    match content {
        Value::String(text) => Some(text.clone()),
        Value::Array(parts) => Some(
            parts
                .iter()
                .filter(|p| p["type"] == "text")
                .filter_map(|p| p["text"].as_str())
                .collect(),
        ),
        _ => None,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_server_without_tools_or_usage_still_answers() {
        let mut compat = Compat::new(String::new(), "http://x".into(), "x".into()).unwrap();
        let error = |status, text: &str| HttpError {
            status,
            text: text.into(),
        };
        assert!(!compat.simplify(&error(400, "bad model"), true));
        assert!(!compat.simplify(&error(500, "tools are not supported"), true));
        assert!(compat.simplify(&error(400, "Unknown field stream_options"), true));
        assert!(!compat.simplify(&error(400, "Unknown field stream_options"), true));
        assert!(!compat.simplify(&error(400, "Tools are not supported here."), false));
        assert!(compat.simplify(&error(400, "Tools are not supported here."), true));
        assert!(!compat.usage && !compat.tools);
    }
}
