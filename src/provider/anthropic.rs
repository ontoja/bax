use super::{DeltaTx, Provider};
use crate::types::{
    Delta, INVALID_JSON, Msg, Reply, Request, Stop, ToolCall, Usage, pictures, user_text,
};
use ::anthropic::Client;
use ::anthropic::types::beta::AnthropicBeta;
use ::anthropic::types::beta::messages::{
    BetaCacheControl, BetaContentBlockDelta, BetaContentBlockStartEventContentBlock,
    BetaEffortLevel, BetaFallbacksParam, BetaMessageParam, BetaMessageStreamEvent,
    BetaOutputConfig, BetaStopReason, BetaThinkingBlockBinding, BetaThinkingConfigAdaptive,
    BetaThinkingDisplayMode, BetaThinkingPrefixMismatchBehavior, BetaTool, BetaToolInputSchema,
    MessageCreateParams,
};
use anyhow::{Context, Result, anyhow};
use async_trait::async_trait;
use serde_json::{Value, json};

const WITH_FALLBACKS: [&str; 7] = [
    "claude-fable-5-2",
    "claude-fable-5-1",
    "claude-opus-5-6",
    "claude-opus-5-5",
    "claude-opus-5",
    "claude-sonnet-5-6",
    "claude-sonnet-5-5",
];

pub struct Anthropic {
    client: Client,
    official: bool,
}

impl Anthropic {
    pub fn new(key: &str, url: &str) -> Result<Self> {
        let client = Client::builder().api_key(key).base_url(url).build()?;
        Ok(Anthropic {
            client,
            official: url == "https://api.anthropic.com",
        })
    }
}

pub fn is_legacy(model: &str) -> bool {
    model.starts_with("claude-3") || ["-4-5", "-4-1", "-4-0"].iter().any(|v| model.contains(v))
}

pub fn messages(history: &[Msg]) -> Vec<Value> {
    history
        .iter()
        .map(|msg| match msg {
            Msg::User { text, note, images, .. } => {
                let text = user_text(text, note);
                let mut content: Vec<Value> = pictures(images)
                    .map(|data| json!({"type": "image",
                        "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}))
                    .collect();
                if content.is_empty() {
                    let text = if text.is_empty() { "(a picture that is gone)" } else { &text };
                    return json!({"role": "user", "content": text});
                }
                if !text.is_empty() {
                    content.push(json!({"type": "text", "text": text}));
                }
                json!({"role": "user", "content": content})
            }
            Msg::Assistant { native: Some(native), .. } if native.provider == "anthropic" => {
                json!({"role": "assistant", "content": native.data})
            }
            Msg::Assistant { text, calls, .. } => {
                let mut content = Vec::new();
                if !text.trim().is_empty() {
                    content.push(json!({"type": "text", "text": text}));
                }
                for call in calls {
                    content.push(json!({"type": "tool_use", "id": call.id, "name": call.name, "input": call.args}));
                }
                if content.is_empty() {
                    content.push(json!({"type": "text", "text": "(no reply)"}));
                }
                json!({"role": "assistant", "content": content})
            }
            Msg::Tools { results } => {
                let content: Vec<Value> = results
                    .iter()
                    .map(|r| {
                        let text = if r.output.is_empty() { "(no output)" } else { &r.output };
                        let content = match r.picture() {
                            Some(data) => json!([{"type": "text", "text": text}, {"type": "image",
                                "source": {"type": "base64", "media_type": "image/jpeg", "data": data}}]),
                            None => json!(text),
                        };
                        json!({
                            "type": "tool_result", "tool_use_id": r.id,
                            "content": content,
                            "is_error": r.error
                        })
                    })
                    .collect();
                json!({"role": "user", "content": content})
            }
        })
        .collect()
}

pub fn clean_content(content: Value) -> Vec<Value> {
    let mut blocks: Vec<Value> = match content {
        Value::Array(blocks) => blocks,
        _ => Vec::new(),
    };
    if let Some(index) = blocks.iter().rposition(|b| b["type"] == "fallback") {
        let mut position = 0;
        blocks.retain(|b| {
            let keep = position >= index
                || !matches!(
                    b["type"].as_str(),
                    Some("thinking" | "redacted_thinking" | "tool_use")
                );
            position += 1;
            keep
        });
    }
    blocks.retain(|b| !(b["type"] == "text" && b["text"].as_str().is_none_or(str::is_empty)));
    blocks
}

fn effort_level(effort: &str) -> Option<BetaEffortLevel> {
    Some(match effort {
        "low" => BetaEffortLevel::Low,
        "medium" => BetaEffortLevel::Medium,
        "high" => BetaEffortLevel::High,
        "xhigh" => BetaEffortLevel::XHigh,
        "max" => BetaEffortLevel::Max,
        _ => return None,
    })
}

#[async_trait]
impl Provider for Anthropic {
    async fn turn(&mut self, request: &Request<'_>, tx: &DeltaTx) -> Result<Reply> {
        let history: Vec<BetaMessageParam> = messages(request.messages)
            .into_iter()
            .map(BetaMessageParam::try_from)
            .collect::<std::result::Result<_, _>>()
            .context("cannot convert the conversation for the Anthropic API")?;
        let mut params = MessageCreateParams::new(request.model, history, 64_000)
            .system(request.system)
            .cache_control(BetaCacheControl::ephemeral());
        if !is_legacy(request.model) {
            let mut thinking =
                BetaThinkingConfigAdaptive::new().display(BetaThinkingDisplayMode::Summarized);
            if self.official || request.drop_thinking {
                let action = if request.drop_thinking {
                    BetaThinkingPrefixMismatchBehavior::DropBlock
                } else {
                    BetaThinkingPrefixMismatchBehavior::Error
                };
                thinking = thinking.block_binding(
                    BetaThinkingBlockBinding::new().prefix_mismatch_behavior(action),
                );
                params = params.add_beta(AnthropicBeta::ThinkingBindingControls2026_08_01);
            }
            params = params.thinking(thinking);
            if let Some(level) = request.effort.and_then(effort_level) {
                params = params.output_config(BetaOutputConfig::new().effort(level));
            }
        }
        if self.official && WITH_FALLBACKS.contains(&request.model) {
            params = params
                .add_beta("server-side-fallback-2026-07-01")
                .fallbacks(BetaFallbacksParam::Default);
        }
        for tool in request.tools {
            let schema = BetaToolInputSchema::try_from(tool.schema.clone())
                .with_context(|| format!("tool {} has an unsupported schema", tool.name))?;
            let mut item =
                BetaTool::new(tool.name.as_str(), schema).description(tool.description.as_str());
            if self.official {
                item = item.eager_input_streaming(true);
            }
            params = params.add_tool(item);
        }

        let mut stream = self
            .client
            .beta()
            .messages()
            .create_stream(params)
            .accumulate()
            .await?;
        while let Some(event) = stream.try_next().await? {
            if let BetaMessageStreamEvent::ContentBlockStart(event) = &event
                && let BetaContentBlockStartEventContentBlock::ToolUse(block) = &event.content_block
            {
                tx.send(Delta::Call {
                    name: block.name.clone(),
                    text: String::new(),
                })
                .ok();
            }
            if let BetaMessageStreamEvent::ContentBlockDelta(event) = event {
                match &event.delta {
                    BetaContentBlockDelta::Text(delta) => {
                        tx.send(Delta::Text(delta.text.clone())).ok();
                    }
                    BetaContentBlockDelta::Thinking(delta) => {
                        tx.send(Delta::Thinking(delta.thinking.clone())).ok();
                    }
                    BetaContentBlockDelta::InputJson(delta) => {
                        tx.send(Delta::Call {
                            name: String::new(),
                            text: delta.partial_json.clone(),
                        })
                        .ok();
                    }
                    _ => {}
                }
            }
        }
        let message = stream.final_message().await?;
        let usage = Usage {
            input: message.usage.input_tokens as u64
                + message.usage.cache_read_input_tokens.unwrap_or(0) as u64
                + message.usage.cache_creation_input_tokens.unwrap_or(0) as u64,
            output: message.usage.output_tokens as u64,
            cached: message.usage.cache_read_input_tokens.unwrap_or(0) as u64,
            written: message.usage.cache_creation_input_tokens.unwrap_or(0) as u64,
        };
        let stop = match &message.stop_reason {
            Some(
                BetaStopReason::ToolUse | BetaStopReason::EndTurn | BetaStopReason::StopSequence,
            ) => Stop::End,
            Some(BetaStopReason::PauseTurn) => Stop::Pause,
            Some(BetaStopReason::MaxTokens | BetaStopReason::ModelContextWindowExceeded) => {
                Stop::Length
            }
            Some(BetaStopReason::Refusal) => Stop::Refused("Claude declined this request".into()),
            other => return Err(anyhow!("Claude stopped unexpectedly: {other:?}")),
        };
        let raw = serde_json::to_value(&message)?;
        let blocks = clean_content(raw["content"].clone());
        let mut reply = Reply {
            usage,
            stop,
            ..Default::default()
        };
        for block in &blocks {
            match block["type"].as_str() {
                Some("text") => reply
                    .text
                    .push_str(block["text"].as_str().unwrap_or_default()),
                Some("tool_use") => reply.calls.push(ToolCall {
                    id: block["id"].as_str().unwrap_or_default().into(),
                    name: block["name"].as_str().unwrap_or_default().into(),
                    args: match &block["input"] {
                        value @ Value::Object(_) => value.clone(),
                        other => json!({ INVALID_JSON: other.to_string() }),
                    },
                }),
                _ => {}
            }
        }
        reply.native = (!blocks.is_empty()).then_some(Value::Array(blocks));
        Ok(reply)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn drops_blocks_of_the_refusing_model() {
        let content = json!([
            {"type": "thinking", "thinking": "a", "signature": "s"},
            {"type": "text", "text": "partial"},
            {"type": "tool_use", "id": "1", "name": "read", "input": {}},
            {"type": "fallback"},
            {"type": "text", "text": ""},
            {"type": "tool_use", "id": "2", "name": "read", "input": {}}
        ]);
        let kinds: Vec<_> = clean_content(content)
            .iter()
            .map(|b| b["type"].as_str().unwrap().to_string())
            .collect();
        assert_eq!(kinds, ["text", "fallback", "tool_use"]);
    }

    #[test]
    fn history_converts_to_sdk_types() {
        let history = vec![
            Msg::user("hi"),
            Msg::Assistant {
                text: String::new(),
                calls: vec![ToolCall {
                    id: "call_1".into(),
                    name: "read".into(),
                    args: json!({"path": "a"}),
                }],
                native: None,
            },
            Msg::Tools {
                results: vec![crate::types::ToolResult {
                    id: "call_1".into(),
                    name: "read".into(),
                    output: String::new(),
                    error: false,
                    image: None,
                }],
            },
        ];
        for value in messages(&history) {
            BetaMessageParam::try_from(value).unwrap();
        }
    }
}
