//! `ime_*` 动作的 JSON 分发入口：节点（relay 到 slime_node）与客户端共用同一实现。

use crate::manifest;
use crate::ranking::RankingConfig;
use crate::storage;
use crate::types::{CandidateInput, RankingConfig as Cfg, SelectionEvent};
use serde_json::{json, Value};
use std::path::PathBuf;
use std::sync::Mutex;

static IME_DIR: Mutex<Option<PathBuf>> = Mutex::new(None);

/// 初始化输入法模块：`data_dir` 为节点/客户端的数据根目录（授予 `ime/` 子目录）。
pub fn init(data_dir: &str) -> Result<(), String> {
    let dir = PathBuf::from(data_dir).join("ime");
    std::fs::create_dir_all(dir.join("dict"))
        .map_err(|e| format!("创建输入法数据目录失败: {e}"))?;
    storage::init_db(&dir.join("ime_user.db").to_string_lossy())?;
    *IME_DIR.lock().unwrap_or_else(|e| e.into_inner()) = Some(dir);
    Ok(())
}

/// 直接以 `ime/` 目录初始化（单元测试/节点惰性初始化用）。
pub fn init_with_ime_dir(ime_dir: &str) -> Result<(), String> {
    let dir = PathBuf::from(ime_dir);
    std::fs::create_dir_all(dir.join("dict"))
        .map_err(|e| format!("创建输入法数据目录失败: {e}"))?;
    storage::init_db(&dir.join("ime_user.db").to_string_lossy())?;
    *IME_DIR.lock().unwrap_or_else(|e| e.into_inner()) = Some(dir);
    Ok(())
}

pub fn is_ready() -> bool {
    storage::is_ready() && IME_DIR.lock().map(|g| g.is_some()).unwrap_or(false)
}

pub fn close() {
    storage::close_db();
    *IME_DIR.lock().unwrap_or_else(|e| e.into_inner()) = None;
}

fn ime_dir() -> Result<PathBuf, String> {
    IME_DIR
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .clone()
        .ok_or_else(|| "输入法模块未初始化".to_string())
}

fn str_field(params: &Value, key: &str) -> String {
    params
        .get(key)
        .and_then(|v| v.as_str())
        .unwrap_or("")
        .to_string()
}

/// 兼容 `{}` 与 `{candidates: [...]}` 两种 predict 返回形态。
fn parse_predict_params(params: &Value) -> (String, Option<String>, usize) {
    let preedit = str_field(params, "preedit");
    let context_prev = params
        .get("context_prev_text")
        .and_then(|v| v.as_str())
        .map(str::to_string)
        .filter(|s| !s.trim().is_empty());
    let limit = params
        .get("limit")
        .and_then(|v| v.as_u64())
        .unwrap_or(10)
        .min(50) as usize;
    (preedit, context_prev, limit)
}

fn parse_events(params: &Value) -> Result<Vec<SelectionEvent>, String> {
    let raw = params
        .get("events")
        .and_then(|v| v.as_array())
        .ok_or_else(|| "缺少 events 数组".to_string())?;
    raw.iter()
        .map(|item| {
            serde_json::from_value::<SelectionEvent>(item.clone())
                .map_err(|e| format!("选词事件字段无效: {e}"))
        })
        .collect()
}

/// 分发 `ime_*` action；未知动作返回可识别的 `ime_unknown_action` 以便旧节点探测。
pub fn dispatch(action: &str, params: Value) -> Result<Value, String> {
    match action {
        "ime_dictionary_manifest" => {
            let platform = str_field(&params, "platform");
            let arch = str_field(&params, "arch");
            let schema = str_field(&params, "schema");
            let client_version = str_field(&params, "client_version");
            let tier = params
                .get("tier")
                .and_then(|v| v.as_str())
                .map(str::to_string);
            manifest::dictionary_manifest(
                &ime_dir()?,
                &platform,
                &arch,
                &schema,
                &client_version,
                tier.as_deref(),
            )
        }
        "ime_predict" => {
            let (preedit, context_prev, limit) = parse_predict_params(&params);
            let config = storage::ranking_config()?;
            let now = storage::now_unix();
            let candidates =
                storage::query_predict(&preedit, context_prev.as_deref(), limit, &config, now)?;
            let items: Vec<Value> = candidates
                .into_iter()
                .map(|c| {
                    json!({
                        "text": c.text,
                        "score": c.final_score,
                        "source": c.source,
                        "user_freq": c.user_freq,
                        "badge_count": c.badge_count,
                        "comment": c.comment,
                        "last_used_at": c.last_used_at,
                    })
                })
                .collect();
            Ok(json!({ "candidates": items, "server_ts": now }))
        }
        "ime_report_selection" => {
            let batch_id = str_field(&params, "batch_id");
            let events = parse_events(&params)?;
            let (accepted, duplicates) = storage::report_batch(&batch_id, &events)?;
            Ok(json!({ "accepted": accepted, "duplicates": duplicates }))
        }
        "ime_sync_user_model" => {
            let since_cursor = params
                .get("since_cursor")
                .and_then(|v| v.as_i64())
                .unwrap_or(0);
            let limit = params.get("limit").and_then(|v| v.as_i64());
            let (cursor, entries, has_more) = storage::sync_since(since_cursor, limit)?;
            Ok(json!({
                "cursor": cursor,
                "entries": entries,
                "has_more": has_more,
            }))
        }
        "ime_user_dict_manage" => manage(params),
        other => Err(format!("ime_unknown_action: 未知输入法动作 {other}")),
    }
}

fn manage(params: Value) -> Result<Value, String> {
    let op = str_field(&params, "op");
    match op.as_str() {
        "list" => {
            let limit = params.get("limit").and_then(|v| v.as_i64());
            let offset = params.get("offset").and_then(|v| v.as_i64());
            let terms = storage::list_terms(limit, offset)?;
            let (term_count, event_count) = storage::stats()?;
            Ok(json!({
                "terms": terms,
                "term_count": term_count,
                "event_count": event_count,
            }))
        }
        "delete" => {
            let deleted = storage::delete_term(
                &str_field(&params, "key_pinyin"),
                &str_field(&params, "text"),
            )?;
            Ok(json!({ "deleted": deleted }))
        }
        "clear" => {
            let cleared = storage::clear_terms()?;
            Ok(json!({ "cleared": cleared }))
        }
        "pin" => {
            let freq = params.get("freq").and_then(|v| v.as_i64());
            let freq = storage::pin_term(
                &str_field(&params, "key_pinyin"),
                &str_field(&params, "text"),
                freq,
            )?;
            Ok(json!({ "freq": freq }))
        }
        "stats" => {
            let (term_count, event_count) = storage::stats()?;
            Ok(json!({ "term_count": term_count, "event_count": event_count }))
        }
        "ranking_get" => {
            let config = storage::ranking_config()?;
            Ok(json!({ "config": config }))
        }
        "ranking_set" => {
            let raw = params
                .get("config")
                .ok_or_else(|| "缺少 config 对象".to_string())?;
            let config: Cfg =
                serde_json::from_value(raw.clone()).map_err(|e| format!("排序配置无效: {e}"))?;
            storage::set_ranking_config(&config)?;
            Ok(json!({ "config": storage::ranking_config()? }))
        }
        other => Err(format!("不支持的词频管理操作: {other}")),
    }
}

/// 客户端统一合并排序的辅助入口（供 FRB 或原生壳复用，与节点权重语义一致）。
pub fn merge_ranking(
    local: Vec<CandidateInput>,
    remote: Vec<CandidateInput>,
    config: Option<RankingConfig>,
    now: i64,
    limit: usize,
) -> Result<Vec<crate::types::Candidate>, String> {
    let cfg = config.unwrap_or_default();
    Ok(crate::ranking::merge_candidates(&local, &remote, &cfg, now, limit))
}
