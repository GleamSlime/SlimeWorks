//! 书库标签规则管理与全库正文扫描。
//!
//! 标签规则持久化在 `novel_tag_rules` 表；扫描按规则名对全库书籍做集合校准：
//! 命中规则的书补上标签，已有该标签但不再命中的书移除该标签（其它标签不动）。
//! 正文提取复用搜索缓存（内存 LRU + `search_text.json`），每本书在整次扫描里只
//! 解析/去标签一次；扫描任务在阻塞线程池执行，状态通过全局单任务注册表查询。

use super::api_search::{is_caseless_keyword, lowercase_cow};
use super::api_search_cache::{get_search_chapters, SearchChapterText};
use super::{bind_novel_tables, get_library, note_library_structure_mutation};
use crate::types::NovelMetadata;
use db_module::DbRecord;
use rayon::prelude::*;
use regex::{Regex, RegexBuilder};
use serde::{Deserialize, Serialize};
use slime_logger::{sw_info, sw_warn};
use std::collections::{HashMap, HashSet};
use std::sync::{Mutex, OnceLock};
use std::time::{SystemTime, UNIX_EPOCH};

const TAG_RULE_TABLE: &str = "novel_tag_rules";
/// 每批处理的书籍数量：兼顾并行解析吞吐、锁占用与进度回调频率。
const SCAN_CHUNK_SIZE: usize = 64;

/// 标签管理规则：名称 + 正则 + 匹配词（任一命中即算符合）。
#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct TagRule {
    #[serde(default)]
    pub id: String,
    #[serde(default)]
    pub name: String,
    #[serde(default)]
    pub regex: String,
    #[serde(default)]
    pub keywords: Vec<String>,
}

/// 标签扫描任务状态。
#[derive(Debug, Clone, Copy, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum TagScanState {
    Running,
    Completed,
    Failed,
}

/// 客户端轮询的标签扫描进度快照。
#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct TagScanStatus {
    pub job_id: String,
    pub rule_id: String,
    pub tag_name: String,
    pub state: TagScanState,
    pub total: usize,
    pub completed: usize,
    pub matched: usize,
    pub added: usize,
    pub removed: usize,
    pub failed: usize,
    pub current_title: String,
    pub error: Option<String>,
    pub started_at: i64,
    pub finished_at: Option<i64>,
}

struct ScanRegistry {
    current: Option<TagScanStatus>,
}

static TAG_SCAN_REGISTRY: OnceLock<Mutex<ScanRegistry>> = OnceLock::new();

fn scan_registry() -> &'static Mutex<ScanRegistry> {
    TAG_SCAN_REGISTRY.get_or_init(|| {
        Mutex::new(ScanRegistry {
            current: None,
        })
    })
}

fn now_secs() -> i64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0)
}

/// 测试复位扫描注册表（仅 cfg(test)）。
#[cfg(test)]
pub(crate) fn reset_tag_scan_state_for_tests() {
    if let Ok(mut registry) = scan_registry().lock() {
        registry.current = None;
    }
}

/// 编译后的规则：正则忽略大小写，匹配词统一小写。
struct CompiledTagRule {
    regex: Option<Regex>,
    keywords_lower: Vec<String>,
    /// 匹配词是否含大小写映射字符；纯 CJK 关键词可直接借用原文匹配。
    needs_lowercase: bool,
}

impl CompiledTagRule {
    fn from_rule(rule: &TagRule) -> Result<Self, String> {
        let regex_text = rule.regex.trim();
        let regex = if regex_text.is_empty() {
            None
        } else {
            Some(
                RegexBuilder::new(regex_text)
                    .case_insensitive(true)
                    .build()
                    .map_err(|e| format!("标签正则无效: {e}"))?,
            )
        };
        let mut keywords_lower = Vec::new();
        let mut seen = HashSet::new();
        for keyword in &rule.keywords {
            let lower = keyword.trim().to_lowercase();
            if !lower.is_empty() && seen.insert(lower.clone()) {
                keywords_lower.push(lower);
            }
        }
        if regex.is_none() && keywords_lower.is_empty() {
            return Err("标签规则没有可用的正则或匹配词".to_string());
        }
        let needs_lowercase = keywords_lower
            .iter()
            .any(|keyword| !is_caseless_keyword(keyword));
        Ok(Self {
            regex,
            keywords_lower,
            needs_lowercase,
        })
    }

    /// 判断一段纯文本是否命中正则或任一匹配词。
    fn matches_text(&self, text: &str) -> bool {
        if let Some(regex) = &self.regex {
            if regex.is_match(text) {
                return true;
            }
        }
        if self.keywords_lower.is_empty() {
            return false;
        }
        let haystack = lowercase_cow(text, !self.needs_lowercase);
        self.keywords_lower
            .iter()
            .any(|keyword| haystack.contains(keyword.as_str()))
    }

    /// 按章节依次判断；章节文本已由搜索缓存去掉 HTML 标签。
    fn matches_chapters(&self, chapters: &[SearchChapterText]) -> bool {
        chapters
            .iter()
            .any(|chapter| self.matches_text(&chapter.text))
    }
}

/// 读取全部规则；损坏记录跳过并告警，不让一条坏规则拖垮整个管理页。
fn load_all_rules() -> Result<Vec<TagRule>, String> {
    bind_novel_tables();
    let rows = db_module::db_list_all(TAG_RULE_TABLE.to_string())
        .map_err(|e| format!("读取标签规则失败: {e}"))?;
    let mut rules = Vec::with_capacity(rows.len());
    for row in rows {
        match serde_json::from_str::<TagRule>(&row.value) {
            Ok(rule) if !rule.id.trim().is_empty() && !rule.name.trim().is_empty() => {
                rules.push(rule);
            }
            Ok(_) => sw_warn!("[novel_tags] 忽略缺少 id/name 的标签规则 {}", row.key),
            Err(e) => sw_warn!("[novel_tags] 忽略损坏的标签规则 {}: {}", row.key, e),
        }
    }
    rules.sort_by(|a, b| a.name.cmp(&b.name).then_with(|| a.id.cmp(&b.id)));
    Ok(rules)
}

/// 是否有扫描任务正在执行；执行期间禁止修改规则，避免扫描结果和规则不一致。
fn ensure_no_running_scan() -> Result<(), String> {
    let registry = scan_registry()
        .lock()
        .map_err(|e| format!("标签扫描状态锁异常: {e}"))?;
    if let Some(current) = &registry.current {
        if current.state == TagScanState::Running {
            return Err(format!("标签扫描进行中，请等待完成: {}", current.tag_name));
        }
    }
    Ok(())
}

/// 列出全部标签规则（按名称排序）。
pub fn list_tag_rules() -> Result<Vec<TagRule>, String> {
    load_all_rules()
}

/// 列出全部标签规则 JSON。
pub fn list_tag_rules_json() -> Result<String, String> {
    let rules = load_all_rules()?;
    serde_json::to_string(&rules).map_err(|e| format!("序列化标签规则失败: {e}"))
}

/// 保存标签规则：id 为空时新建，否则更新；改名会同步迁移书上的旧标签。
pub fn save_tag_rule(rule: TagRule) -> Result<TagRule, String> {
    ensure_no_running_scan()?;
    let mut rules = load_all_rules()?;

    let name = rule.name.trim().to_string();
    if name.is_empty() {
        return Err("标签名称不能为空".to_string());
    }
    let regex = rule.regex.trim().to_string();
    if !regex.is_empty() {
        RegexBuilder::new(&regex)
            .case_insensitive(true)
            .build()
            .map_err(|e| format!("标签正则无效: {e}"))?;
    }
    let mut keywords = Vec::new();
    let mut seen = HashSet::new();
    for keyword in rule.keywords {
        let trimmed = keyword.trim();
        if trimmed.is_empty() {
            continue;
        }
        let key = trimmed.to_string();
        if seen.insert(key.clone()) {
            keywords.push(key);
        }
    }
    if regex.is_empty() && keywords.is_empty() {
        return Err("标签正则和匹配词至少填写一项".to_string());
    }

    let id = rule.id.trim().to_string();
    let existing_pos = if id.is_empty() {
        None
    } else {
        Some(
            rules
                .iter()
                .position(|r| r.id == id)
                .ok_or_else(|| format!("标签规则不存在: {id}"))?,
        )
    };
    if rules.iter().any(|r| r.name == name && r.id != id) {
        return Err(format!("标签名称已存在: {name}"));
    }

    let saved = TagRule {
        id: if id.is_empty() {
            format!("tag-{}", uuid::Uuid::new_v4())
        } else {
            id
        },
        name,
        regex,
        keywords,
    };
    let old_name = existing_pos.map(|pos| rules[pos].name.clone());
    let json = serde_json::to_string(&saved).map_err(|e| format!("序列化标签规则失败: {e}"))?;
    db_module::db_set(TAG_RULE_TABLE.to_string(), saved.id.clone(), json)
        .map_err(|e| format!("保存标签规则失败: {e}"))?;
    if let Some(pos) = existing_pos {
        rules[pos] = saved.clone();
    } else {
        rules.push(saved.clone());
    }
    if let Some(old_name) = old_name {
        if old_name != saved.name {
            mutate_library_tags(TagLibraryMutation::Rename {
                old: &old_name,
                new: &saved.name,
            })?;
        }
    }
    Ok(saved)
}

/// 从 JSON 解析并保存标签规则，返回规则 JSON。
pub fn save_tag_rule_json(rule_json: &str) -> Result<String, String> {
    let rule: TagRule =
        serde_json::from_str(rule_json).map_err(|e| format!("解析标签规则失败: {e}"))?;
    let saved = save_tag_rule(rule)?;
    serde_json::to_string(&saved).map_err(|e| format!("序列化标签规则失败: {e}"))
}

/// 删除标签规则，并从书库所有书籍移除同名标签；返回受影响的书籍数。
pub fn delete_tag_rule(rule_id: &str) -> Result<u32, String> {
    ensure_no_running_scan()?;
    let rule_id = rule_id.trim();
    if rule_id.is_empty() {
        return Err("标签规则 id 不能为空".to_string());
    }
    let rules = load_all_rules()?;
    let rule = rules
        .into_iter()
        .find(|r| r.id == rule_id)
        .ok_or_else(|| format!("标签规则不存在: {rule_id}"))?;
    let deleted = db_module::db_delete(TAG_RULE_TABLE.to_string(), rule.id.clone())
        .map_err(|e| format!("删除标签规则失败: {e}"))?;
    if !deleted {
        return Err(format!("标签规则不存在: {rule_id}"));
    }
    mutate_library_tags(TagLibraryMutation::Remove { tag: &rule.name })
}

enum TagLibraryMutation<'a> {
    /// 标签改名：旧名替换为新名并去重。
    Rename { old: &'a str, new: &'a str },
    /// 删除标签：移除同名标签。
    Remove { tag: &'a str },
}

/// 批量修改书库中书籍的标签列表；只序列化发生变化的书籍，一次事务落盘。
fn mutate_library_tags(mutation: TagLibraryMutation<'_>) -> Result<u32, String> {
    let mut library = get_library()
        .lock()
        .map_err(|e| format!("书库锁异常: {e}"))?;
    let mut records: Vec<DbRecord> = Vec::new();
    let mut rollback: Vec<(usize, Vec<String>)> = Vec::new();
    let mut changed_count: u32 = 0;

    for (index, novel) in library.iter_mut().enumerate() {
        let original_tags = novel.tags.clone();
        let mut new_tags = Vec::with_capacity(original_tags.len() + 1);
        let mut changed = false;
        for tag in &original_tags {
            let mapped: Option<&str> = match &mutation {
                TagLibraryMutation::Rename { old, new } => {
                    if tag == old {
                        Some(new)
                    } else {
                        Some(tag.as_str())
                    }
                }
                TagLibraryMutation::Remove { tag: target } => {
                    if tag == target {
                        None
                    } else {
                        Some(tag.as_str())
                    }
                }
            };
            match mapped {
                Some(next) => {
                    if new_tags.iter().any(|existing| existing == next) {
                        changed = true;
                    } else {
                        new_tags.push(next.to_string());
                        if next != tag.as_str() {
                            changed = true;
                        }
                    }
                }
                None => changed = true,
            }
        }
        if !changed {
            continue;
        }
        let mut updated = novel.clone();
        updated.tags = new_tags;
        let json = serde_json::to_string(&updated)
            .map_err(|e| format!("序列化书籍 {} 失败: {e}", updated.id))?;
        records.push(DbRecord {
            key: updated.id.clone(),
            value: json,
        });
        rollback.push((index, original_tags));
        *novel = updated;
        changed_count += 1;
    }

    if !records.is_empty() {
        if let Err(e) = db_module::db_batch_write("novels".to_string(), records, Vec::new()) {
            for (index, tags) in rollback {
                library[index].tags = tags;
            }
            return Err(format!("保存标签变更失败: {e}"));
        }
        note_library_structure_mutation();
    }
    Ok(changed_count)
}

/// 扫描用的最小书籍快照，避免整份元数据全量克隆。
struct ScanBookItem {
    id: String,
    file_path: String,
    title: String,
    library_index: usize,
}

fn snapshot_scan_books() -> Result<Vec<ScanBookItem>, String> {
    let library = get_library()
        .lock()
        .map_err(|e| format!("书库锁异常: {e}"))?;
    Ok(library
        .iter()
        .enumerate()
        .map(|(index, novel)| ScanBookItem {
            id: novel.id.clone(),
            file_path: novel.file_path.clone(),
            title: novel.title.clone(),
            library_index: index,
        })
        .collect())
}

#[derive(Debug, Clone, Default)]
struct ScanProgress {
    total: usize,
    completed: usize,
    matched: usize,
    added: usize,
    removed: usize,
    failed: usize,
    current_title: String,
}

#[derive(Debug, Clone)]
struct ScanSummary {
    total: usize,
    completed: usize,
    matched: usize,
    added: usize,
    removed: usize,
    failed: usize,
}

/// 在锁外定位书籍（优先校验快照下标；书库结构变化时按 id 回退）。
fn locate_novel(
    library: &[NovelMetadata],
    item: &ScanBookItem,
    fallback: &mut Option<HashMap<String, usize>>,
) -> Option<usize> {
    if let Some(novel) = library.get(item.library_index) {
        if novel.id == item.id {
            return Some(item.library_index);
        }
    }
    let map = fallback.get_or_insert_with(|| {
        library
            .iter()
            .enumerate()
            .map(|(index, novel)| (novel.id.clone(), index))
            .collect()
    });
    map.get(&item.id).copied()
}

/// 一个批次的解析结果应用回书库，一次事务写回变化的书籍。
fn apply_scan_outcomes(
    chunk: &[ScanBookItem],
    outcomes: &[(bool, bool)],
    tag_name: &str,
) -> Result<(usize, usize, usize, usize), String> {
    let mut library = get_library()
        .lock()
        .map_err(|e| format!("书库锁异常: {e}"))?;
    let mut fallback_index: Option<HashMap<String, usize>> = None;
    let mut records: Vec<DbRecord> = Vec::new();
    let mut rollback: Vec<(usize, Vec<String>)> = Vec::new();
    let mut matched = 0usize;
    let mut added = 0usize;
    let mut removed = 0usize;
    let mut failed = 0usize;

    for (item, (is_match, is_failed)) in chunk.iter().zip(outcomes.iter()) {
        if *is_failed {
            failed += 1;
            continue;
        }
        let Some(position) = locate_novel(&library, item, &mut fallback_index) else {
            // 扫描期间书籍被删除：跳过，不计入匹配。
            continue;
        };
        let novel = &mut library[position];
        let has_tag = novel.tags.iter().any(|tag| tag == tag_name);
        if *is_match {
            matched += 1;
            if has_tag {
                continue;
            }
        } else if !has_tag {
            continue;
        }

        let original_tags = novel.tags.clone();
        if *is_match {
            novel.tags.push(tag_name.to_string());
            added += 1;
        } else {
            novel.tags.retain(|tag| tag != tag_name);
            removed += 1;
        }
        let json = match serde_json::to_string(novel) {
            Ok(json) => json,
            Err(e) => {
                novel.tags = original_tags;
                return Err(format!("序列化书籍失败: {e}"));
            }
        };
        records.push(DbRecord {
            key: novel.id.clone(),
            value: json,
        });
        rollback.push((position, original_tags));
    }

    if !records.is_empty() {
        if let Err(e) = db_module::db_batch_write("novels".to_string(), records, Vec::new()) {
            for (position, tags) in rollback {
                library[position].tags = tags;
            }
            return Err(format!("批量保存标签结果失败: {e}"));
        }
    }
    Ok((matched, added, removed, failed))
}

/// 核心扫描：分块并行解析正文（每本只提取一次），逐块回写标签并上报 N/N 进度。
fn scan_books_with_rule(
    books: &[ScanBookItem],
    tag_name: &str,
    compiled: &CompiledTagRule,
    chunk_size: usize,
    mut on_progress: impl FnMut(&ScanProgress),
) -> Result<ScanSummary, String> {
    let chunk_size = chunk_size.max(1);
    let mut progress = ScanProgress {
        total: books.len(),
        ..Default::default()
    };

    for chunk in books.chunks(chunk_size) {
        let outcomes: Vec<(bool, bool)> = chunk
            .par_iter()
            .map(|book| match get_search_chapters(&book.file_path, None, true) {
                Ok(chapters) => (compiled.matches_chapters(&chapters), false),
                Err(_) => (false, true),
            })
            .collect();
        let (matched, added, removed, failed) = apply_scan_outcomes(chunk, &outcomes, tag_name)?;
        progress.matched += matched;
        progress.added += added;
        progress.removed += removed;
        progress.failed += failed;
        progress.completed += chunk.len();
        if let Some(last) = chunk.last() {
            progress.current_title = last.title.clone();
        }
        on_progress(&progress);
    }

    if progress.added + progress.removed > 0 {
        note_library_structure_mutation();
    }
    Ok(ScanSummary {
        total: progress.total,
        completed: progress.completed,
        matched: progress.matched,
        added: progress.added,
        removed: progress.removed,
        failed: progress.failed,
    })
}

struct PreparedScan {
    initial_status: TagScanStatus,
    rule: TagRule,
    compiled: CompiledTagRule,
    books: Vec<ScanBookItem>,
}

fn prepare_tag_scan(rule_id: &str) -> Result<PreparedScan, String> {
    let rules = load_all_rules()?;
    let rule = rules
        .into_iter()
        .find(|r| r.id == rule_id)
        .ok_or_else(|| format!("标签规则不存在: {rule_id}"))?;
    let compiled = CompiledTagRule::from_rule(&rule)?;
    let books = snapshot_scan_books()?;
    let job_id = format!("tag-scan-{}", uuid::Uuid::new_v4());
    let mut status = TagScanStatus {
        job_id,
        rule_id: rule.id.clone(),
        tag_name: rule.name.clone(),
        state: TagScanState::Running,
        total: books.len(),
        completed: 0,
        matched: 0,
        added: 0,
        removed: 0,
        failed: 0,
        current_title: String::new(),
        error: None,
        started_at: now_secs(),
        finished_at: None,
    };

    {
        let mut registry = scan_registry()
            .lock()
            .map_err(|e| format!("标签扫描状态锁异常: {e}"))?;
        if let Some(current) = &registry.current {
            if current.state == TagScanState::Running {
                return Err(format!("已有标签扫描任务进行中: {}", current.tag_name));
            }
        }
        if books.is_empty() {
            status.state = TagScanState::Completed;
            status.finished_at = Some(now_secs());
        }
        registry.current = Some(status.clone());
    }

    Ok(PreparedScan {
        initial_status: status,
        rule,
        compiled,
        books,
    })
}

fn update_scan_status(job_id: &str, mutate: impl FnOnce(&mut TagScanStatus)) {
    if let Ok(mut registry) = scan_registry().lock() {
        if let Some(status) = registry.current.as_mut() {
            if status.job_id == job_id {
                mutate(status);
            }
        }
    }
}

fn run_scan_job(prepared: PreparedScan) {
    let job_id = prepared.initial_status.job_id.clone();
    let tag_name = prepared.rule.name.clone();
    let result = scan_books_with_rule(
        &prepared.books,
        &tag_name,
        &prepared.compiled,
        SCAN_CHUNK_SIZE,
        |progress| {
            let current_title = progress.current_title.clone();
            update_scan_status(&job_id, |status| {
                status.total = progress.total;
                status.completed = progress.completed;
                status.matched = progress.matched;
                status.added = progress.added;
                status.removed = progress.removed;
                status.failed = progress.failed;
                status.current_title = current_title;
            });
        },
    );
    let finished_at = now_secs();
    match &result {
        Ok(summary) => {
            let total_final = summary.total;
            let completed = summary.completed;
            let matched = summary.matched;
            let added = summary.added;
            let removed = summary.removed;
            let failed = summary.failed;
            update_scan_status(&job_id, |status| {
                status.state = TagScanState::Completed;
                status.total = total_final;
                status.completed = completed;
                status.matched = matched;
                status.added = added;
                status.removed = removed;
                status.failed = failed;
                status.finished_at = Some(finished_at);
            });
            sw_info!(
                "[novel_tags] 标签扫描完成: tag={} total={} matched={} added={} removed={} failed={}",
                tag_name,
                total_final,
                matched,
                added,
                removed,
                failed
            );
            if failed > 0 {
                sw_warn!(
                    "[novel_tags] 标签扫描存在解析失败书籍: tag={} failed={}（保留原标签）",
                    tag_name,
                    failed
                );
            }
        }
        Err(error) => {
            let message = error.clone();
            update_scan_status(&job_id, |status| {
                status.state = TagScanState::Failed;
                status.error = Some(message);
                status.finished_at = Some(finished_at);
            });
            sw_warn!(
                "[novel_tags] 标签扫描失败: tag={} job={} err={}",
                tag_name,
                job_id,
                error
            );
        }
    }
}

/// 启动全库标签扫描（异步）：准备阶段和工作线程都放进阻塞线程池，不占 Tokio worker。
pub async fn start_tag_scan(rule_id: String) -> Result<TagScanStatus, String> {
    let prepared = tokio::task::spawn_blocking(move || prepare_tag_scan(&rule_id))
        .await
        .map_err(|e| format!("启动标签扫描后台任务失败: {e}"))??;
    let initial = prepared.initial_status.clone();
    if initial.state == TagScanState::Running {
        // 丢开 JoinHandle 让阻塞线程池独立跑完；进度写入全局注册表供轮询。
        let _worker = tokio::task::spawn_blocking(move || run_scan_job(prepared));
    }
    Ok(initial)
}

/// 查询扫描状态；`job_id` 为空时返回当前/最近一次任务，没有任务返回 None。
pub fn get_tag_scan_status(job_id: Option<String>) -> Result<Option<TagScanStatus>, String> {
    let registry = scan_registry()
        .lock()
        .map_err(|e| format!("标签扫描状态锁异常: {e}"))?;
    let Some(status) = &registry.current else {
        return Ok(None);
    };
    let requested = job_id
        .as_deref()
        .map(str::trim)
        .filter(|value| !value.is_empty());
    if let Some(requested) = requested {
        if status.job_id != requested {
            return Ok(None);
        }
    }
    Ok(Some(status.clone()))
}

/// 查询扫描状态 JSON（任务不存在时返回 `null`）。
pub fn get_tag_scan_status_json(job_id: Option<String>) -> Result<String, String> {
    let status = get_tag_scan_status(job_id)?;
    serde_json::to_string(&status).map_err(|e| format!("序列化扫描状态失败: {e}"))
}

#[cfg(test)]
#[path = "api_tags_tests.rs"]
mod tests;
