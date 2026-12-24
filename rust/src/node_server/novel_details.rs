//! 小说详情与阅读时长统计的节点 action。
//!
//! 单独成模块避免把 handlers.rs 继续撑大；与 get_novel_content 一样走
//! spawn_blocking，解析大书或统计字数不得阻塞 Tokio worker。

#[path = "novel_tags.rs"]
pub mod novel_tags;

use novel_reader::api as novel_api;
use serde_json::{json, Value};

fn require_novel_id(params: &Value) -> Result<String, String> {
    let novel_id = params["novel_id"].as_str().unwrap_or("").trim();
    if novel_id.is_empty() {
        return Err("获取书籍详情失败: novel_id 不能为空".to_string());
    }
    Ok(novel_id.to_string())
}

/// 分发小说详情、阅读时长、推荐与标签管理相关的节点 action，未命中返回 None。
pub async fn try_handle(action: &str, params: &Value) -> Option<Result<Value, String>> {
    if let Some(result) = novel_tags::try_handle(action, params).await {
        return Some(result);
    }
    if let Some(result) = super::library_search_history::try_handle(action, params).await {
        return Some(result);
    }
    match action {
        "get_novel_details" => Some(handle_get_novel_details(params).await),
        "add_novel_reading_seconds" => Some(handle_add_reading_seconds(params).await),
        "get_novel_reading_stats" => Some(handle_get_reading_stats().await),
        "recommend_novels" => Some(handle_recommend_novels(params).await),
        _ => None,
    }
}

async fn handle_get_novel_details(params: &Value) -> Result<Value, String> {
    let novel_id = require_novel_id(params)?;
    tokio::task::spawn_blocking(move || novel_api::get_novel_details_value(novel_id))
        .await
        .map_err(|e| format!("获取书籍详情后台任务失败: {}", e))?
}

async fn handle_add_reading_seconds(params: &Value) -> Result<Value, String> {
    let novel_id = require_novel_id(params)?;
    let seconds = params["seconds"]
        .as_u64()
        .or_else(|| params["seconds"].as_i64().map(|v| v.max(0) as u64))
        .unwrap_or(0);
    let total = tokio::task::spawn_blocking(move || {
        novel_api::add_novel_reading_seconds(novel_id, seconds)
    })
    .await
    .map_err(|e| format!("保存阅读时长后台任务失败: {}", e))??;
    Ok(json!({"ok": true, "reading_seconds": total}))
}

async fn handle_get_reading_stats() -> Result<Value, String> {
    tokio::task::spawn_blocking(novel_api::get_novel_reading_stats_value)
        .await
        .map_err(|e| format!("读取阅读时长后台任务失败: {}", e))?
}

/// 在后台线程计算推荐分页并序列化为 JSON。
async fn handle_recommend_novels(params: &Value) -> Result<Value, String> {
    let raw_offset = params["offset"].as_u64().unwrap_or(0);
    let raw_limit = params["limit"].as_u64().unwrap_or(12);
    let offset = usize::try_from(raw_offset)
        .map_err(|_| "获取书籍推荐失败: offset 超出范围".to_string())?;
    let limit = usize::try_from(raw_limit)
        .map_err(|_| "获取书籍推荐失败: limit 超出范围".to_string())?;
    let page = tokio::task::spawn_blocking(move || {
        novel_api::get_novel_recommendations_page(offset, limit)
    })
    .await
    .map_err(|e| format!("获取书籍推荐后台任务失败: {}", e))??;
    serde_json::to_value(page).map_err(|e| format!("序列化书籍推荐失败: {}", e))
}
