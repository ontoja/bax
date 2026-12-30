use super::{DeltaTx, Provider, http, post_stream, sse::Sse};
use crate::types::{
    Delta, Msg, Reply, Request, Stop, ToolCall, Usage, new_call_id, pictures, user_text,
};
use anyhow::{Result, anyhow, bail};
use async_trait::async_trait;
use serde_json::{Value, json};

pub struct Gemini {
    client: reqwest::Client,
    key: String,
    url: String,
}

impl Gemini {
    pub fn new(key: String, url: String) -> Result<Self> {
        Ok(Gemini {
            client: http()?,
            key,
            url,
        })
    }
}

pub fn contents(history: &[Msg], model: &str) -> Vec<Value> {
    history
        .iter()
        .map(|msg| match msg {
            Msg::User { text, note, images, .. } => {
                let mut parts: Vec<Value> = pictures(images)
                    .map(|data| json!({"inlineData": {"mimeType": "image/jpeg", "data": data}}))
                    .collect();
                let text = user_text(text, note);
                if parts.is_empty() || !text.is_empty() {
                    parts.push(json!({"text": text}));
                }
                json!({"role": "user", "parts": parts})
            }
            Msg::Assistant { native: Some(native), .. } if native.provider == "gemini" && native.model == model => {
                json!({"role": "model", "parts": native.data})
            }
            Msg::Assistant { text, calls, .. } => {
                let mut parts = Vec::new();
                if !text.is_empty() || calls.is_empty() {
                    parts.push(json!({"text": if text.is_empty() { "(no reply)" } else { text }}));
                }
                for (index, call) in calls.iter().enumerate() {
                    let mut part = json!({"functionCall": {"id": call.id, "name": call.name, "args": call.args}});
                    if index == 0 {
                        part["thoughtSignature"] = json!("skip_thought_signature_validator");
                    }
                    parts.push(part);
                }
                json!({"role": "model", "parts": parts})
            }
            Msg::Tools { results } => {
                let mut parts: Vec<Value> = results
                    .iter()
                    .map(|r| {
                        let key = if r.error { "error" } else { "output" };
                        json!({"functionResponse": {"id": r.id, "name": r.name, "response": {key: r.output}}})
                    })
                    .collect();
                parts.extend(results.iter().filter_map(|r| r.picture()).map(
                    |data| json!({"inlineData": {"mimeType": "image/jpeg", "data": data}}),
                ));
                json!({"role": "user", "parts": parts})
            }
        })
        .collect()
}

fn body(request: &Request<'_>) -> Value {
    let mut thinking = json!({"includeThoughts": true});
    if let Some(effort) = request.effort
        && !request.model.starts_with("gemini-2")
    {
        thinking["thinkingLevel"] = json!(match effort {
            "xhigh" | "max" => "high",
            other => other,
        });
    }
    let mut body = json!({
        "systemInstruction": {"parts": [{"text": request.system}]},
        "contents": contents(request.messages, request.model),
        "generationConfig": {"thinkingConfig": thinking},
    });
    if !request.tools.is_empty() {
        let tools: Vec<Value> = request
            .tools
            .iter()
            .map(|t| json!({"name": t.name, "description": t.description, "parametersJsonSchema": t.schema}))
            .collect();
        body["tools"] = json!([{"functionDeclarations": tools}]);
    }
    body
}

#[async_trait]
impl Provider for Gemini {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply> {
        if !request
            .model
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || "-._".contains(c))
        {
            bail!("invalid Gemini model name: {}", request.model);
        }
        let body = body(request);
        let url = format!(
            "{}/models/{}:streamGenerateContent?alt=sse",
            self.url, request.model
        );
        let send = || {
            self.client
                .post(&url)
                .header("x-goog-api-key", &self.key)
                .json(&body)
        };
        let response = match post_stream(send).await? {
            Ok(response) => response,
            Err(error) => bail!("{}", error.text),
        };
        let mut sse = Sse::new(response);
        let mut reply = Reply::default();
        let mut parts: Vec<Value> = Vec::new();
        let mut finish: Option<String> = None;
        while let Some(data) = sse.next().await? {
            let Ok(chunk) = serde_json::from_str::<Value>(&data) else {
                continue;
            };
            if let Some(message) = chunk["error"]["message"].as_str() {
                bail!("{message}");
            }
            if let Some(reason) = chunk["promptFeedback"]["blockReason"].as_str() {
                reply.stop = Stop::Refused(format!("Gemini blocked the prompt ({reason})"));
                return Ok(reply);
            }
            let usage = &chunk["usageMetadata"];
            if let Some(input) = usage["promptTokenCount"].as_u64() {
                reply.usage = Usage {
                    input,
                    output: usage["candidatesTokenCount"].as_u64().unwrap_or(0)
                        + usage["thoughtsTokenCount"].as_u64().unwrap_or(0),
                    cached: usage["cachedContentTokenCount"].as_u64().unwrap_or(0),
                    written: 0,
                };
            }
            let candidate = &chunk["candidates"][0];
            if let Some(reason) = candidate["finishReason"].as_str() {
                finish = Some(reason.to_string());
            }
            for part in candidate["content"]["parts"]
                .as_array()
                .into_iter()
                .flatten()
            {
                let mut part = part.clone();
                let text = part["text"].as_str().map(str::to_string);
                if part["thought"] == true {
                    if let Some(text) = text {
                        tx.send(Delta::Thinking(text)).ok();
                    }
                    continue;
                }
                if let Some(text) = text.filter(|t| !t.is_empty()) {
                    reply.text.push_str(&text);
                    tx.send(Delta::Text(text)).ok();
                }
                if part["functionCall"].is_object() {
                    let id = match part["functionCall"]["id"].as_str() {
                        Some(id) if !id.is_empty() => id.to_string(),
                        _ => new_call_id(),
                    };
                    part["functionCall"]["id"] = json!(id);
                    let args = part["functionCall"]["args"].clone();
                    reply.calls.push(ToolCall {
                        id,
                        name: part["functionCall"]["name"]
                            .as_str()
                            .unwrap_or_default()
                            .into(),
                        args: if args.is_object() { args } else { json!({}) },
                    });
                }
                parts.push(part);
            }
        }
        reply.stop = match finish.as_deref() {
            Some("STOP") => Stop::End,
            Some("MAX_TOKENS") => Stop::Length,
            Some(
                reason @ ("SAFETY" | "RECITATION" | "BLOCKLIST" | "PROHIBITED_CONTENT" | "SPII"),
            ) => Stop::Refused(format!("Gemini stopped the reply ({reason})")),
            Some(reason) => bail!("Gemini stopped with {reason}"),
            None => {
                return Err(anyhow!(
                    "the connection closed before the reply was complete"
                ));
            }
        };
        reply.native = (!parts.is_empty()).then_some(Value::Array(parts));
        Ok(reply)
    }
}
