use serde::{Deserialize, Serialize};

/// 节点服务器配置。
#[derive(Debug, Clone)]
pub struct NodeServerConfig {
    pub host: String,
    pub port: u16,
    pub name: String,
    /// 授权码的 SHA-256 摘要；`None` 表示未启用授权校验。
    pub auth_code_hash: Option<String>,
    /// 仅在管理员确认节点位于受控 TLS 反向代理之后时开启。
    /// 不能由 `X-Forwarded-Proto` 等请求头自动推导。
    pub trusted_tls_termination: bool,
}

impl Default for NodeServerConfig {
    fn default() -> Self {
        Self {
            host: "127.0.0.1".to_string(),
            port: 17888,
            name: "本机节点".to_string(),
            auth_code_hash: None,
            trusted_tls_termination: false,
        }
    }
}

/// 启动选项；独立于运行时配置，避免旧调用方被迫构造完整配置。
#[derive(Debug, Clone, Default)]
pub struct NodeServerOptions {
    pub trusted_tls_termination: bool,
}

/// 节点请求数据
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NodeRequest {
    /// 动作名称（例如：list_novels, get_media_collection_items）
    pub action: String,
    /// 参数（JSON 格式）
    #[serde(default)]
    pub params: serde_json::Value,
    /// 写操作幂等键；相同 key 的重复请求只执行一次（旧客户端可省略）。
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub operation_id: Option<String>,
}

/// 节点响应数据
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct NodeResponse {
    /// 是否成功
    pub success: bool,
    /// 返回数据（JSON 格式）
    #[serde(skip_serializing_if = "Option::is_none")]
    pub data: Option<serde_json::Value>,
    /// 错误消息
    #[serde(skip_serializing_if = "Option::is_none")]
    pub error: Option<String>,
}

impl NodeResponse {
    pub fn success(data: serde_json::Value) -> Self {
        Self {
            success: true,
            data: Some(data),
            error: None,
        }
    }

    pub fn error(message: String) -> Self {
        Self {
            success: false,
            data: None,
            error: Some(message),
        }
    }

    pub fn to_json(&self) -> String {
        serde_json::to_string(self)
            .unwrap_or_else(|_| r#"{"success":false,"error":"serialize error"}"#.to_string())
    }
}
