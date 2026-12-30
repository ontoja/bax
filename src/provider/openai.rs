use super::{DeltaTx, Provider, http, post_stream, sse::Sse};
use crate::types::{
    Delta, Msg, Reply, Request, Stop, ToolCall, Usage, parse_args, pictures, user_text,
};
use anyhow::{Result, anyhow, bail};
use async_trait::async_trait;
use serde_json::{Value, json};

pub struct OpenAi {
    client: reqwest::Client,
    key: String,
    url: String,
    name: String,
    encrypted: bool,
}

impl OpenAi {
    pub fn new(key: String, url: String, name: String) -> Result<Self> {
        Ok(OpenAi {
            client: http()?,
            key,
            url,
            name,
            encrypted: true,
        })
    }

    fn body(&self, request: &Request<'_>) -> Value {
        let tools: Vec<Value> = request
            .tools
            .iter()
            .map(|t| {
                json!({"type": "function", "name": t.name, "description": t.description,
                       "parameters": t.schema, "strict": false})
            })
            .collect();
        let mut body = json!({
            "model": request.model,
            "instructions": request.system,
            "input": input(request.messages, &self.name, request.model),
            "tools": tools,
            "stream": true,
            "store": false,
        });
        if self.encrypted {
            body["include"] = json!(["reasoning.encrypted_content"]);
        }
        if let Some(effort) = request.effort {
            body["reasoning"] = json!({"effort": effort});
        }
        body
    }
}

pub fn input(history: &[Msg], provider: &str, model: &str) -> Vec<Value> {
    let mut items = Vec::new();
    for msg in history {
        match msg {
            Msg::User {
                text, note, images, ..
            } => {
                let text = user_text(text, note);
                let mut content: Vec<Value> = pictures(images)
                    .map(|data| {
                        json!({"type": "input_image",
                            "image_url": format!("data:image/jpeg;base64,{data}")})
                    })
                    .collect();
                items.push(if content.is_empty() {
                    json!({"role": "user", "content": text})
                } else {
                    if !text.is_empty() {
                        content.push(json!({"type": "input_text", "text": text}));
                    }
                    json!({"role": "user", "content": content})
                });
            }
            Msg::Assistant {
                native: Some(native),
                ..
            } if native.provider == provider && native.model == model => {
                items.extend(native.data.as_array().cloned().unwrap_or_default());
            }
            Msg::Assistant { text, calls, .. } => {
                if !text.is_empty() {
                    items.push(json!({"role": "assistant", "content": text}));
                }
                for call in calls {
                    items.push(
                        json!({"type": "function_call", "call_id": call.id, "name": call.name,
                                      "arguments": call.args.to_string()}),
                    );
                }
            }
            Msg::Tools { results } => {
                for r in results {
                    let output = if r.error {
                        format!("ERROR: {}", r.output)
                    } else {
                        r.output.clone()
                    };
                    let output = match r.picture() {
                        Some(data) => json!([{"type": "input_text", "text": output},
                            {"type": "input_image", "image_url": format!("data:image/jpeg;base64,{data}")}]),
                        None => json!(output),
                    };
                    items.push(
                        json!({"type": "function_call_output", "call_id": r.id, "output": output}),
                    );
                }
            }
        }
    }
    items
}

#[async_trait]
impl Provider for OpenAi {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply> {
        let response = loop {
            let body = self.body(request);
            let url = format!("{}/responses", self.url);
            match post_stream(|| self.client.post(&url).bearer_auth(&self.key).json(&body)).await? {
                Ok(response) => break response,
                Err(error)
                    if error.status == 400
                        && self.encrypted
                        && error.text.contains("ncrypted content") =>
                {
                    self.encrypted = false;
                }
                Err(error) => bail!("{}", error.text),
            }
        };
        let mut sse = Sse::new(response);
        let mut reply = Reply::default();
        let mut native = Vec::new();
        let mut finished = false;
        while let Some(data) = sse.next().await? {
            let Ok(event) = serde_json::from_str::<Value>(&data) else {
                continue;
            };
            match event["type"].as_str().unwrap_or_default() {
                "response.output_text.delta" | "response.refusal.delta" => {
                    let text = event["delta"].as_str().unwrap_or_default();
                    reply.text.push_str(text);
                    tx.send(Delta::Text(text.into())).ok();
                }
                "response.reasoning_summary_text.delta" => {
                    tx.send(Delta::Thinking(
                        event["delta"].as_str().unwrap_or_default().into(),
                    ))
                    .ok();
                }
                "response.output_item.added" if event["item"]["type"] == "function_call" => {
                    let name = event["item"]["name"].as_str().unwrap_or_default().into();
                    tx.send(Delta::Call {
                        name,
                        text: String::new(),
                    })
                    .ok();
                }
                "response.function_call_arguments.delta" => {
                    let text = event["delta"].as_str().unwrap_or_default().into();
                    tx.send(Delta::Call {
                        name: String::new(),
                        text,
                    })
                    .ok();
                }
                "response.output_item.done" => {
                    let mut item = event["item"].clone();
                    if item["type"] == "function_call" {
                        reply.calls.push(ToolCall {
                            id: item["call_id"].as_str().unwrap_or_default().into(),
                            name: item["name"].as_str().unwrap_or_default().into(),
                            args: parse_args(item["arguments"].as_str().unwrap_or_default()),
                        });
                    }
                    if let Some(object) = item.as_object_mut() {
                        object.remove("id");
                        object.remove("status");
                    }
                    let readable =
                        item["type"] != "reasoning" || item["encrypted_content"].is_string();
                    if readable {
                        native.push(item);
                    }
                }
                kind @ ("response.completed" | "response.incomplete") => {
                    let usage = &event["response"]["usage"];
                    reply.usage = Usage {
                        input: usage["input_tokens"].as_u64().unwrap_or(0),
                        output: usage["output_tokens"].as_u64().unwrap_or(0),
                        cached: usage["input_tokens_details"]["cached_tokens"]
                            .as_u64()
                            .unwrap_or(0),
                        written: 0,
                    };
                    if kind == "response.incomplete" {
                        reply.stop =
                            match event["response"]["incomplete_details"]["reason"].as_str() {
                                Some("content_filter") => {
                                    Stop::Refused("the content filter stopped the reply".into())
                                }
                                _ => Stop::Length,
                            };
                    }
                    finished = true;
                    break;
                }
                "response.failed" => {
                    let message = event["response"]["error"]["message"]
                        .as_str()
                        .unwrap_or("the request failed");
                    bail!("{message}");
                }
                "error" => {
                    let message = event["message"]
                        .as_str()
                        .or_else(|| event["error"]["message"].as_str());
                    bail!("{}", message.unwrap_or("the stream returned an error"));
                }
                _ => {}
            }
        }
        if !finished {
            return Err(anyhow!(
                "the connection closed before the reply was complete"
            ));
        }
        reply.native = (!native.is_empty()).then_some(Value::Array(native));
        Ok(reply)
    }
}
