//! 远程节点字幕任务的 HTTP 请求与响应解析（ASR 上传、NMT 翻译批次）。

use std::fs::File;
use std::io::{Cursor, Read};
use std::sync::atomic::Ordering;

use reqwest::blocking::Body;
use serde_json::Value;

use super::*;

pub(super) fn transcribe_remote(
    rec: &TaskHandle,
    client: &Client,
    server: &AsrServerCfg,
    media: &str,
    language: Option<&str>,
) -> Result<Vec<AsrSegment>, String> {
    let file = File::open(media).map_err(|e| format!("打开媒体文件失败: {}", e))?;
    let file_size = file
        .metadata()
        .map_err(|e| format!("读取媒体文件信息失败: {}", e))?
        .len();
    let file_name = Path::new(media)
        .file_name()
        .and_then(|name| name.to_str())
        .unwrap_or("media")
        .replace(['"', '\r', '\n'], "_");
    let boundary = format!(
        "----slimeworks{}",
        TASK_COUNTER.fetch_add(1, Ordering::Relaxed)
    );
    let mut prefix = Vec::new();
    prefix.extend_from_slice(
        format!(
            "--{}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"{}\"\r\nContent-Type: application/octet-stream\r\n\r\n",
            boundary, file_name
        )
        .as_bytes(),
    );
    let mut suffix = Vec::new();
    let mut add_field = |name: &str, value: &str| {
        suffix.extend_from_slice(
            format!(
                "\r\n--{}\r\nContent-Disposition: form-data; name=\"{}\"\r\n\r\n{}\r\n",
                boundary, name, value
            )
            .as_bytes(),
        );
    };
    add_field("model", &server.model);
    add_field("response_format", "verbose_json");
    if let Some(language) = language {
        if !language.is_empty() && language != "auto" {
            add_field("language", language);
        }
    }
    suffix.extend_from_slice(format!("--{}--\r\n", boundary).as_bytes());

    let total = prefix.len() as u64 + file_size + suffix.len() as u64;
    {
        if let Ok(record) = rec.lock() {
            record.uploaded.store(0, Ordering::Relaxed);
            record.upload_total.store(total, Ordering::Relaxed);
        }
    }
    let uploaded = rec
        .lock()
        .map(|r| r.uploaded.clone())
        .unwrap_or_else(|_| Arc::new(AtomicU64::new(0)));
    let reader = MultipartReader {
        prefix: Cursor::new(prefix),
        file: Some(file),
        suffix: Cursor::new(suffix),
        uploaded,
        track: true,
    };
    let url = format!("{}/v1/audio/transcriptions", server.url);
    let mut request = client
        .post(&url)
        .header(
            reqwest::header::CONTENT_TYPE,
            format!("multipart/form-data; boundary={}", boundary),
        )
        .body(Body::sized(reader, total));
    if let Some(key) = server.api_key.as_deref() {
        request = request.header("Authorization", format!("Bearer {}", key));
    }
    let response = request
        .send()
        .map_err(|e| format!("请求识别服务失败: {}", e))?;
    let status = response.status();
    if !status.is_success() {
        let text = response.text().unwrap_or_default();
        let brief: String = text.chars().take(300).collect();
        return Err(format!("识别服务返回 {}: {}", status.as_u16(), brief));
    }
    set_phase(rec, None, "waiting", 0.92, true);
    let body = response
        .text()
        .map_err(|e| format!("读取识别响应失败: {}", e))?;
    let data: Value = serde_json::from_str(&body)
        .map_err(|e| format!("识别响应不是合法 JSON: {}", e))?;
    let segments = parse_remote_segments(&data)?;
    if segments.is_empty() {
        return Err("内网服务未返回任何字幕内容".to_string());
    }
    Ok(segments)
}

pub(super) fn parse_remote_segments(data: &Value) -> Result<Vec<AsrSegment>, String> {
    let mut segments = Vec::new();
    if let Some(list) = data["segments"].as_array() {
        for item in list {
            let Some(start) = value_as_f64(&item["start"]) else {
                continue;
            };
            let Some(end) = value_as_f64(&item["end"]) else {
                continue;
            };
            let text = item["text"].as_str().unwrap_or("").trim().to_string();
            if text.is_empty() || end <= start {
                continue;
            }
            segments.push(AsrSegment {
                start_ms: (start * 1000.0).round().max(0.0) as u64,
                end_ms: (end * 1000.0).round().max(0.0) as u64,
                text,
            });
        }
    }
    if segments.is_empty() {
        let full_text = data["text"].as_str().unwrap_or("").trim().to_string();
        if !full_text.is_empty() {
            segments.push(AsrSegment {
                start_ms: 0,
                end_ms: 0,
                text: full_text,
            });
        }
    }
    Ok(segments)
}

fn value_as_f64(value: &Value) -> Option<f64> {
    value
        .as_f64()
        .or_else(|| value.as_str().and_then(|s| s.trim().parse::<f64>().ok()))
}

/// 流式 multipart 中的文件读取器：上传大媒体时边读边计数，不整文件进内存。
struct MultipartReader {
    prefix: Cursor<Vec<u8>>,
    file: Option<File>,
    suffix: Cursor<Vec<u8>>,
    uploaded: Arc<AtomicU64>,
    track: bool,
}

impl Read for MultipartReader {
    fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
        loop {
            let read = self.prefix.read(buf)?;
            if read > 0 {
                return Ok(read);
            }
            if let Some(file) = self.file.as_mut() {
                let read = file.read(buf)?;
                if read > 0 {
                    if self.track {
                        self.uploaded
                            .fetch_add(read as u64, Ordering::Relaxed);
                    }
                    return Ok(read);
                }
                self.file = None;
                self.track = false;
            }
            let read = self.suffix.read(buf)?;
            if read > 0 {
                return Ok(read);
            }
            return Ok(0);
        }
    }
}


pub(super) fn pick_translate_server<'a>(
    client: &Client,
    servers: &'a [TranslateCfg],
) -> Result<&'a TranslateCfg, String> {
    for server in servers {
        let url = format!("{}/translate", server.url);
        let body = json!({
            "q": ["hello"],
            "source": "auto",
            "target": "zh",
            "format": "text",
            "api_key": server.api_key,
        });
        let mut request = client.post(&url).json(&body);
        if let Some(key) = server.api_key.as_deref() {
            request = request.header("Authorization", format!("Bearer {}", key));
        }
        let ok = request
            .send()
            .ok()
            .map(|resp| resp.status().is_success() && resp.json::<Value>().is_ok())
            .unwrap_or(false);
        if ok {
            return Ok(server);
        }
    }
    Err("未找到可用的内网字幕翻译服务，请确认节点可访问服务地址".to_string())
}

pub(super) fn translate_batch(
    client: &Client,
    server: &TranslateCfg,
    texts: &[String],
    source: &str,
) -> Result<Vec<String>, String> {
    let url = format!("{}/translate", server.url);
    let body = json!({
        "q": texts,
        "source": source,
        "target": "zh",
        "format": "text",
        "api_key": server.api_key,
    });
    let mut request = client.post(&url).json(&body);
    if let Some(key) = server.api_key.as_deref() {
        request = request.header("Authorization", format!("Bearer {}", key));
    }
    let response = request
        .send()
        .map_err(|e| format!("请求翻译服务失败: {}", e))?;
    let status = response.status();
    if !status.is_success() {
        let text = response.text().unwrap_or_default();
        let brief: String = text.chars().take(300).collect();
        return Err(format!("翻译服务返回 {}: {}", status.as_u16(), brief));
    }
    let data: Value = response
        .json()
        .map_err(|e| format!("解析翻译响应失败: {}", e))?;
    normalize_translated(&data["translatedText"], texts.len())
}

pub(super) fn normalize_translated(raw: &Value, expected: usize) -> Result<Vec<String>, String> {
    if let Some(items) = raw.as_array() {
        if items.len() != expected {
            return Err(format!(
                "译文条数({})与请求条数({})不一致",
                items.len(),
                expected
            ));
        }
        return Ok(items
            .iter()
            .map(|item| item.as_str().unwrap_or("").trim().to_string())
            .collect());
    }
    if let Some(text) = raw.as_str() {
        let lines: Vec<String> = text
            .split('\n')
            .map(|line| line.trim().to_string())
            .collect();
        if lines.len() != expected {
            return Err("服务端未按条目返回译文".to_string());
        }
        return Ok(lines);
    }
    Err("翻译响应缺少 translatedText 字段".to_string())
}

