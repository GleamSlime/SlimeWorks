//! 剪切板条目与限制常量。

use serde::{Deserialize, Serialize};

pub const MAX_TEXT_BYTES: usize = 256 * 1024;
pub const MAX_IMAGE_BYTES: usize = 10 * 1024 * 1024;
pub const NONCE_LEN: usize = 12;
pub const TAG_LEN: usize = 16;

/// 默认保留策略：100 条 / 7 天。
pub const DEFAULT_MAX_ITEMS: i64 = 100;
pub const DEFAULT_RETENTION_DAYS: i64 = 7;
pub const MAX_RETENTION_DAYS: i64 = 365;
pub const MAX_KEEP_ITEMS: i64 = 5000;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CopyKind {
    Text,
    Image,
}

impl CopyKind {
    pub fn parse(raw: &str) -> Result<Self, String> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "text" => Ok(Self::Text),
            "image" => Ok(Self::Image),
            other => Err(format!("不支持的剪切板条目类型: {other}")),
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Text => "text",
            Self::Image => "image",
        }
    }

    /// 单条明文上限（密文允许额外 16 字节 GCM tag）。
    pub fn max_bytes(&self) -> usize {
        match self {
            Self::Text => MAX_TEXT_BYTES,
            Self::Image => MAX_IMAGE_BYTES,
        }
    }
}

/// `clipboard_push` 提交的条目元数据。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ItemInput {
    pub item_id: String,
    pub kind: String,
    #[serde(default)]
    pub mime: String,
    pub size: u64,
    pub sha256: String,
    #[serde(default)]
    pub nonce: String,
    #[serde(default)]
    pub created_at: i64,
    #[serde(default)]
    pub device_id: String,
    #[serde(default)]
    pub ciphertext_base64: Option<String>,
}

/// 列表/下载返回的条目元数据（不含明文）。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct ItemMeta {
    pub item_id: String,
    pub kind: String,
    pub mime: String,
    pub size: i64,
    pub sha256: String,
    pub nonce: String,
    pub created_at: i64,
    pub device_id: String,
    pub deleted: bool,
}

/// 保留策略。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct ClipboardConfig {
    pub max_items: i64,
    pub retention_days: i64,
}

impl Default for ClipboardConfig {
    fn default() -> Self {
        Self {
            max_items: DEFAULT_MAX_ITEMS,
            retention_days: DEFAULT_RETENTION_DAYS,
        }
    }
}
