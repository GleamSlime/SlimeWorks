//! 输入法领域公共类型。

use serde::{Deserialize, Serialize};

/// 单个选词事件（仅中文选词上报，见 PRD Q3=A）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct SelectionEvent {
    pub event_id: String,
    #[serde(default)]
    pub schema: String,
    pub preedit: String,
    pub selected_text: String,
    #[serde(default)]
    pub context_prev_text: Option<String>,
    #[serde(default)]
    pub ts: i64,
    #[serde(default)]
    pub device_id: String,
}

/// 个人模型中一条词频记录（同步与设置页展示共用）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct UserTerm {
    pub key_pinyin: String,
    pub text: String,
    pub freq: i64,
    pub last_used_at: i64,
    pub deleted: bool,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context_prev: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub context_freq: Option<i64>,
}

/// 统一候选模型（PRD §4 第 3 条）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct Candidate {
    pub text: String,
    #[serde(default)]
    pub comment: String,
    pub source: String,
    pub base_score: f64,
    pub user_freq: i64,
    pub last_used_at: i64,
    pub final_score: f64,
    pub badge_count: i64,
}

/// 候选输入（本地解码结果或节点返回的补充候选），用于统一合并排序。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct CandidateInput {
    pub text: String,
    #[serde(default)]
    pub comment: String,
    #[serde(default)]
    pub source: String,
    #[serde(default)]
    pub base_score: f64,
    #[serde(default)]
    pub user_freq: i64,
    #[serde(default)]
    pub last_used_at: i64,
    #[serde(default)]
    pub badge_count: i64,
    /// 是否命中上下文（如上一已上屏中文词），由调用方或节点模型判断。
    #[serde(default)]
    pub context_match: bool,
}

/// 排序权重配置（节点可下发，默认值见 `ranking::RankingConfig::default`）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct RankingConfig {
    pub alpha: f64,
    pub beta: f64,
    pub gamma: f64,
    pub half_life_days: f64,
}

/// 词库分档。
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "lowercase")]
pub enum DictTier {
    Full,
    Lite,
}

impl DictTier {
    pub fn parse(raw: &str) -> Result<Self, String> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "full" => Ok(Self::Full),
            "lite" => Ok(Self::Lite),
            other => Err(format!("不支持的词库档位: {other}")),
        }
    }

    pub fn as_str(&self) -> &'static str {
        match self {
            Self::Full => "full",
            Self::Lite => "lite",
        }
    }

    /// 未显式指定档位时按平台默认：iOS 键盘扩展用 lite，其余用 full。
    pub fn default_for_platform(platform: &str) -> Self {
        if platform.eq_ignore_ascii_case("ios") {
            Self::Lite
        } else {
            Self::Full
        }
    }
}
