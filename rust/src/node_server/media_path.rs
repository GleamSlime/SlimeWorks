//! 媒体读取路径/类型校验与条目 ID 解析（从 media_handler.rs 拆出）。

use crate::node_server::path_guard;
use media_collection::api as media_api;
use std::path::{Path, PathBuf};

/// 媒体路径校验的失败类别。
///
/// 只给语义、不绑状态码：两个调用方对状态码的映射不同——
/// hyper 分支能直接回 400/404，原生 TCP 分支只能返回错误字符串再由
/// `mod.rs` 拼响应，所以判定逻辑放在这里共用，映射各自处理。
#[derive(Debug, PartialEq, Eq)]
pub enum MediaPathError {
    /// 缺 `path` 参数
    Missing,
    /// 含 NUL 或不是绝对路径
    Invalid,
    /// 路径不存在，或存在但不是普通文件
    NotFound,
    /// 存在，但不在节点登记的库目录之内
    Denied,
    /// 扩展名不属于允许的媒体/字幕类型
    UnsupportedType,
}

impl MediaPathError {
    pub fn message(&self) -> String {
        match self {
            MediaPathError::Missing => "missing path".to_string(),
            MediaPathError::Invalid => "path must be absolute without NUL".to_string(),
            MediaPathError::NotFound => "file not found".to_string(),
            MediaPathError::Denied => OUTSIDE_ROOTS_MESSAGE.to_string(),
            MediaPathError::UnsupportedType => UNSUPPORTED_MEDIA_TYPE_MESSAGE.to_string(),
        }
    }
}

/// 非媒体类型错误文案，便于返回 415。
const UNSUPPORTED_MEDIA_TYPE_MESSAGE: &str = "unsupported media file type";

pub fn is_unsupported_media_type_error(message: &str) -> bool {
    message == UNSUPPORTED_MEDIA_TYPE_MESSAGE
}

/// 媒体接口允许读取的扩展名：图片/音频/视频 + 常见字幕。
/// 只是白名单第一道门，真正的根目录约束仍由 `validate_media_path` 决定。
fn is_allowed_media_extension(path: &Path) -> bool {
    let Some(ext) = path.extension().and_then(|value| value.to_str()) else {
        return false;
    };
    // MediaKind::Book 只用于书库收录与打开，不能因此获得媒体 HTTP 读取权限：
    // 小说正文/文档仍走小说专用 action，媒体接口只接受音视图与字幕。
    if matches!(
        media_collection::MediaKind::from_extension(ext),
        Some(
            media_collection::MediaKind::Image
                | media_collection::MediaKind::Video
                | media_collection::MediaKind::Audio
        )
    ) {
        return true;
    }
    matches!(
        ext.to_ascii_lowercase().as_str(),
        "srt" | "vtt" | "ass" | "ssa" | "sub" | "lrc" | "sup" | "idx"
    )
}

/// 把请求参数里的条目 ID 解析为媒体文件路径；优先 `path`，其次 `item_id`。
/// 条目 ID 只能解析出库内登记的 file_path，调用方仍需再过路径白名单。
pub fn resolve_media_param_path(
    params: &std::collections::HashMap<String, String>,
) -> Result<String, MediaPathError> {
    if let Some(path) = params.get("path").filter(|value| !value.trim().is_empty()) {
        return Ok(path.clone());
    }
    let item_id = params
        .get("item_id")
        .filter(|value| !value.trim().is_empty())
        .ok_or(MediaPathError::Missing)?;
    let collections = media_api::get_all_media_collections().map_err(|_| MediaPathError::NotFound)?;
    if let Some(collection_id) = params
        .get("collection_id")
        .filter(|value| !value.trim().is_empty())
    {
        let items = media_api::get_media_collection_items(collection_id.clone())
            .map_err(|_| MediaPathError::NotFound)?;
        return items
            .into_iter()
            .find(|item| item.id == *item_id)
            .map(|item| item.file_path)
            .ok_or(MediaPathError::NotFound);
    }
    for collection in collections {
        if let Ok(items) = media_api::get_media_collection_items(collection.id) {
            if let Some(item) = items.into_iter().find(|item| item.id == *item_id) {
                return Ok(item.file_path);
            }
        }
    }
    Err(MediaPathError::NotFound)
}

/// 「路径落在库外」的错误文案。
///
/// 原生 TCP 分支只拿得到错误字符串，`mod.rs` 靠这个常量把它映射成 403：
/// 越界是**节点主动拒绝**，和「文件不存在」的 404 混成一个码，客户端就会
/// 对着一堆本可成功的请求做无意义的重试与降级。
const OUTSIDE_ROOTS_MESSAGE: &str = "path is outside the registered library roots";

/// 错误文案是否属于「路径越界」。
pub fn is_outside_roots_error(message: &str) -> bool {
    message == OUTSIDE_ROOTS_MESSAGE
}

/// 媒体路径的唯一校验口。
///
/// **为什么必须共用**：这段逻辑原先只写在 hyper 分支
/// （`handle_media_request`）里，而生产跑的是原生 TCP 分支
/// （`handle_media_query_blocking`）——两套实现各写一份的结果就是
/// 「修在了没人走的路上，真在跑的路径照样不校验」。
///
/// 四道检查缺一不可：
/// 1. NUL——`Path::new` 收 NUL 后到系统调用才报错，报错位置更靠近 IO 层，
///    不利于回一个干净 400；
/// 2. 绝对路径——相对路径会按节点进程的 CWD 解析，等于让调用方借节点的工作目录
///    猜文件位置；
/// 3. 落在库目录内——授权码只回答「你是谁」，不回答「你能碰哪些路径」。
///    缺这一条时拿到授权码等于能读走节点机器上的任意文件（`~/.ssh/id_rsa`）；
/// 4. 存在且是普通文件——目录也能通过 `exists()`，但后续 `fs::read` 会失败，
///    提前判掉能让错误语义准确（404 而不是 500）。
///
/// 返回 canonical 路径：后续 IO 走它，调用方不必再担心 `..`/软链被改写。
/// `roots` 由调用方从 `path_guard::read_roots()` 取一次快照传入，让同一请求内
/// 的多次判定口径一致，也让单测能注入目录而不必造全局状态。
pub fn validate_media_path(raw: &str, roots: &[PathBuf]) -> Result<PathBuf, MediaPathError> {
    if raw.is_empty() {
        return Err(MediaPathError::Missing);
    }
    if raw.contains('\0') {
        return Err(MediaPathError::Invalid);
    }
    if !Path::new(raw).is_absolute() {
        return Err(MediaPathError::Invalid);
    }
    let real = path_guard::resolve_within(raw, roots).map_err(|deny| match deny {
        path_guard::PathDeny::Missing => MediaPathError::Missing,
        path_guard::PathDeny::Invalid => MediaPathError::Invalid,
        path_guard::PathDeny::NotFound => MediaPathError::NotFound,
        path_guard::PathDeny::Outside | path_guard::PathDeny::Forbidden => {
            MediaPathError::Denied
        }
    })?;
    if !real.is_file() {
        return Err(MediaPathError::NotFound);
    }
    if !is_allowed_media_extension(&real) {
        return Err(MediaPathError::UnsupportedType);
    }
    Ok(real)
}

