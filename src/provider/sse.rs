use anyhow::Result;
use futures::{Stream, StreamExt};
use std::pin::Pin;

pub struct Sse {
    stream: Pin<Box<dyn Stream<Item = reqwest::Result<Vec<u8>>> + Send>>,
    buffer: Vec<u8>,
    data: String,
    ended: bool,
}

impl Sse {
    pub fn new(response: reqwest::Response) -> Self {
        Self::from_stream(
            response
                .bytes_stream()
                .map(|chunk| chunk.map(|b| b.to_vec())),
        )
    }

    pub fn from_stream(
        stream: impl Stream<Item = reqwest::Result<Vec<u8>>> + Send + 'static,
    ) -> Self {
        Sse {
            stream: Box::pin(stream),
            buffer: Vec::new(),
            data: String::new(),
            ended: false,
        }
    }

    pub async fn next(&mut self) -> Result<Option<String>> {
        loop {
            while let Some(end) = self.buffer.iter().position(|b| *b == b'\n') {
                let raw: Vec<u8> = self.buffer.drain(..=end).collect();
                let line = String::from_utf8_lossy(&raw);
                let line = line.trim_end_matches(['\n', '\r']);
                if line.is_empty() {
                    if !self.data.is_empty() {
                        return Ok(Some(std::mem::take(&mut self.data)));
                    }
                } else if let Some(rest) = line.strip_prefix("data:") {
                    if !self.data.is_empty() {
                        self.data.push('\n');
                    }
                    self.data.push_str(rest.strip_prefix(' ').unwrap_or(rest));
                }
            }
            if self.ended {
                return Ok((!self.data.is_empty()).then(|| std::mem::take(&mut self.data)));
            }
            match self.stream.next().await {
                Some(chunk) => self.buffer.extend_from_slice(&chunk?),
                None => {
                    self.ended = true;
                    self.buffer.extend_from_slice(b"\n");
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn joins_split_chunks() {
        let chunks = [
            "data: {\"a\":",
            "\"ż",
            "\"}\r\n\r\n: ping\n\ndata: x\ndata: y\n\nda",
            "ta: tail",
        ];
        let mut bytes: Vec<reqwest::Result<Vec<u8>>> = Vec::new();
        for chunk in chunks {
            for part in chunk.as_bytes().chunks(3) {
                bytes.push(Ok(part.to_vec()));
            }
        }
        let mut sse = Sse::from_stream(futures::stream::iter(bytes));
        assert_eq!(sse.next().await.unwrap().unwrap(), "{\"a\":\"ż\"}");
        assert_eq!(sse.next().await.unwrap().unwrap(), "x\ny");
        assert_eq!(sse.next().await.unwrap().unwrap(), "tail");
        assert!(sse.next().await.unwrap().is_none());
    }
}
