use chrono::{DateTime, Utc};
use serde::{Deserialize, Serialize};
use std::sync::{Mutex, MutexGuard, OnceLock};

use super::get_library;
#[cfg(test)]
use super::test_env;
use crate::types::NovelMetadata;

const ANNOTATION_TABLE: &str = "novel_annotations";

/// 小说正文批注。字段与 Dart 主任务的 snake_case JSON 协议一致。
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct NovelAnnotation {
    pub id: String,
    pub novel_id: String,
    pub chapter_id: String,
    pub chapter_index: usize,
    pub start: usize,
    pub end: usize,
    pub quote: String,
    pub kind: String,
    /// ARGB 颜色值，例如 0xFFRRGGBB。
    pub color: u32,
    pub note: Option<String>,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

impl NovelAnnotation {
    /// 纯业务校验；不访问数据库，便于单测覆盖全部非法组合。
    pub fn validate(&self) -> Result<(), String> {
        if self.novel_id.trim().is_empty() {
            return Err("novel_id 不能为空".to_string());
        }
        if self.chapter_id.trim().is_empty() {
            return Err("chapter_id 不能为空".to_string());
        }
        if self.start > self.end {
            return Err("批注 start 不能大于 end".to_string());
        }
        match self.kind.as_str() {
            "bookmark" => {}
            "highlight" => {
                if self.quote.is_empty() {
                    return Err("highlight 批注的 quote 不能为空".to_string());
                }
            }
            "thought" => {
                if self.quote.is_empty() {
                    return Err("thought 批注的 quote 不能为空".to_string());
                }
                if self.note.as_deref().unwrap_or("").trim().is_empty() {
                    return Err("thought 批注的 note 不能为空".to_string());
                }
            }
            _ => return Err("kind 仅允许 bookmark|highlight|thought".to_string()),
        }
        Ok(())
    }
}

/// 同一进程内串行化批注的读改写，避免两个并发 upsert 互相覆盖。
static ANNOTATION_LOCK: OnceLock<Mutex<()>> = OnceLock::new();

fn annotation_lock() -> MutexGuard<'static, ()> {
    ANNOTATION_LOCK
        .get_or_init(|| Mutex::new(()))
        .lock()
        .unwrap_or_else(|error| error.into_inner())
}

/// 持有书籍库锁并确认书籍真实存在；返回 guard 是为了把存在性校验和后续写入
/// 放在同一临界区，防止删书与创建批注并发时产生孤儿。
fn lock_existing_novel(novel_id: &str) -> Result<MutexGuard<'static, Vec<NovelMetadata>>, String> {
    if novel_id.trim().is_empty() {
        return Err("小说 ID 不能为空".to_string());
    }
    let library = get_library().lock().map_err(|error| error.to_string())?;
    if !library.iter().any(|novel| novel.id == novel_id) {
        return Err(format!("小说不存在 {}", novel_id));
    }
    Ok(library)
}

/// 列出某本书的全部批注，按章节、起始位置、创建时间排序。
pub fn list_novel_annotations(novel_id: String) -> Result<String, String> {
    let _library = lock_existing_novel(&novel_id)?;
    let _annotations = annotation_lock();
    let records = db_module::db_list_all(ANNOTATION_TABLE.to_string())
        .map_err(|error| format!("读取小说批注失败: {}", error))?;
    let mut annotations = records
        .into_iter()
        .map(|record| {
            serde_json::from_str::<NovelAnnotation>(&record.value)
                .map_err(|error| format!("小说批注记录损坏 {}: {}", record.key, error))
        })
        .collect::<Result<Vec<_>, _>>()?
        .into_iter()
        .filter(|annotation| annotation.novel_id == novel_id)
        .collect::<Vec<_>>();
    annotations.sort_by_key(|annotation| {
        (
            annotation.chapter_index,
            annotation.start,
            annotation.created_at,
        )
    });
    serde_json::to_string(&annotations).map_err(|error| error.to_string())
}

/// 新建或更新批注，返回完整保存结果的 JSON 文本。
pub fn upsert_novel_annotation(annotation_json: String) -> Result<String, String> {
    let mut annotation = serde_json::from_str::<NovelAnnotation>(&annotation_json)
        .map_err(|error| format!("解析小说批注失败: {}", error))?;
    annotation.validate()?;

    let _library = lock_existing_novel(&annotation.novel_id)?;
    let _annotations = annotation_lock();
    if annotation.id.trim().is_empty() {
        // 仅空 id 表示新建；调用方传入的占位 id 不参与持久化。
        annotation.id = uuid::Uuid::new_v4().to_string();
    } else {
        // 非空 id 只能更新已有记录，缺失（包括已删除）时不得退化成新建。
        let raw = db_module::db_get(ANNOTATION_TABLE.to_string(), annotation.id.clone())
            .map_err(|error| format!("读取小说批注失败: {}", error))?
            .ok_or_else(|| format!("批注不存在或已删除 {}", annotation.id))?;
        let stored = serde_json::from_str::<NovelAnnotation>(&raw)
            .map_err(|error| format!("小说批注记录损坏 {}: {}", annotation.id, error))?;
        if stored.novel_id != annotation.novel_id {
            return Err(format!("批注 {} 属于另一本书，不能跨书修改", annotation.id));
        }
        // 创建时间是不可变的服务端记录；updated_at 每次保存都刷新。
        annotation.created_at = stored.created_at;
    }
    annotation.updated_at = Utc::now();
    let saved = serde_json::to_string(&annotation).map_err(|error| error.to_string())?;
    db_module::db_set(
        ANNOTATION_TABLE.to_string(),
        annotation.id.clone(),
        saved.clone(),
    )
    .map_err(|error| format!("保存小说批注失败: {}", error))?;
    Ok(saved)
}

/// 删除单条批注；不存在时返回 false，不伪造成功。
pub fn delete_novel_annotation(annotation_id: String) -> Result<bool, String> {
    if annotation_id.trim().is_empty() {
        return Err("批注 ID 不能为空".to_string());
    }
    let _annotations = annotation_lock();
    let raw = db_module::db_get(ANNOTATION_TABLE.to_string(), annotation_id.clone())
        .map_err(|error| format!("读取小说批注失败: {}", error))?;
    let Some(raw) = raw else {
        return Ok(false);
    };
    // 损坏记录不应被当作「真实批注」静默删掉，保留现场供修复。
    serde_json::from_str::<NovelAnnotation>(&raw)
        .map_err(|error| format!("小说批注记录损坏 {}: {}", annotation_id, error))?;
    db_module::db_delete(ANNOTATION_TABLE.to_string(), annotation_id)
        .map_err(|error| format!("删除小说批注失败: {}", error))
}

/// 删除某本书的全部批注。调用方已持有书籍库锁，本函数只再取批注锁，
/// 全模块统一遵循「书籍库锁 → 批注锁」的顺序，避免死锁。
pub(crate) fn delete_annotations_for_novel(novel_id: &str) -> Result<(), String> {
    let _annotations = annotation_lock();
    let records = db_module::db_list_all(ANNOTATION_TABLE.to_string())
        .map_err(|error| format!("读取小说批注失败: {}", error))?;
    let mut ids = Vec::new();
    for record in records {
        let annotation = serde_json::from_str::<NovelAnnotation>(&record.value)
            .map_err(|error| format!("小说批注记录损坏 {}: {}", record.key, error))?;
        if annotation.novel_id == novel_id {
            ids.push(record.key);
        }
    }
    if !ids.is_empty() {
        db_module::db_batch_write(ANNOTATION_TABLE.to_string(), Vec::new(), ids)
            .map_err(|error| format!("清理小说批注失败: {}", error))?;
    }
    Ok(())
}

/// 清空全部批注；仅由清空书籍库的路径调用。
pub(crate) fn clear_all_annotations() -> Result<(), String> {
    let _annotations = annotation_lock();
    db_module::db_clear_table(ANNOTATION_TABLE.to_string())
        .map_err(|error| format!("清空小说批注失败: {}", error))
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    fn sample(kind: &str, novel_id: &str) -> NovelAnnotation {
        NovelAnnotation {
            id: String::new(),
            novel_id: novel_id.to_string(),
            chapter_id: "chapter-0".to_string(),
            chapter_index: 0,
            start: 2,
            end: 8,
            quote: "正文片段".to_string(),
            kind: kind.to_string(),
            color: 0xFF336699,
            note: (kind == "thought").then(|| "一点想法".to_string()),
            created_at: "2025-01-02T03:04:05Z".parse::<DateTime<Utc>>().unwrap(),
            updated_at: "2025-01-02T03:04:05Z".parse::<DateTime<Utc>>().unwrap(),
        }
    }

    fn parse_saved(raw: &str) -> NovelAnnotation {
        serde_json::from_str(raw).expect("保存结果应为合法批注 JSON")
    }

    #[test]
    fn validation_accepts_three_kinds_and_rejects_invalid_fields() {
        for kind in ["bookmark", "highlight", "thought"] {
            assert!(sample(kind, "novel-1").validate().is_ok(), "{kind} 应合法");
        }

        let mut cases = Vec::new();
        let mut value = sample("bookmark", "");
        value.novel_id = " ".to_string();
        cases.push(value);
        let mut value = sample("bookmark", "novel-1");
        value.chapter_id.clear();
        cases.push(value);
        let mut value = sample("bookmark", "novel-1");
        value.start = 9;
        cases.push(value);
        let mut value = sample("unknown", "novel-1");
        value.kind = "comment".to_string();
        cases.push(value);
        let mut value = sample("highlight", "novel-1");
        value.quote.clear();
        cases.push(value);
        let mut value = sample("thought", "novel-1");
        value.quote.clear();
        cases.push(value);
        let mut value = sample("thought", "novel-1");
        value.note = None;
        cases.push(value);
        let mut value = sample("thought", "novel-1");
        value.note = Some(" \n\t".to_string());
        cases.push(value);
        for value in cases {
            assert!(value.validate().is_err(), "非法批注不应通过: {value:?}");
        }

        // bookmark 的 quote 与 note 均可为空；highlight 的 note 也可为空。
        let mut bookmark = sample("bookmark", "novel-1");
        bookmark.quote.clear();
        assert!(bookmark.validate().is_ok());
        assert!(sample("highlight", "novel-1").validate().is_ok());
    }

    #[test]
    fn serde_round_trip_preserves_snake_case_and_argb() {
        let annotation = sample("thought", "novel-1");
        let raw = serde_json::to_string(&annotation).unwrap();
        let value: Value = serde_json::from_str(&raw).unwrap();
        for field in [
            "novel_id",
            "chapter_id",
            "chapter_index",
            "created_at",
            "updated_at",
        ] {
            assert!(value.get(field).is_some(), "缺少 snake_case 字段 {field}");
        }
        assert_eq!(value["color"].as_u64(), Some(0xFF336699u32 as u64));
        assert_eq!(parse_saved(&raw), annotation);
    }

    #[test]
    fn annotations_persist_sort_update_and_delete() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();

        let dir = test_env::case_dir("annotations_crud");
        let novel = test_env::add_single_novel(&test_env::write_plain_txt(
            &dir,
            "批注书",
            "用于批注持久化测试的正文。",
        ));

        let mut bookmark = sample("bookmark", &novel.id);
        bookmark.chapter_index = 1;
        bookmark.start = 5;
        bookmark.end = 5;
        bookmark.quote.clear();
        let bookmark = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&bookmark).unwrap()).unwrap(),
        );
        assert!(
            uuid::Uuid::parse_str(&bookmark.id).is_ok(),
            "新记录必须生成 UUID"
        );
        assert_eq!(
            bookmark.created_at,
            sample("bookmark", &novel.id).created_at
        );

        let mut highlight = sample("highlight", &novel.id);
        highlight.start = 10;
        highlight.end = 12;
        let highlight = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&highlight).unwrap()).unwrap(),
        );
        let thought = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&sample("thought", &novel.id)).unwrap())
                .unwrap(),
        );

        let listed: Vec<NovelAnnotation> =
            serde_json::from_str(&list_novel_annotations(novel.id.clone()).unwrap()).unwrap();
        assert_eq!(
            listed
                .iter()
                .map(|item| item.id.as_str())
                .collect::<Vec<_>>(),
            vec![
                thought.id.as_str(),
                highlight.id.as_str(),
                bookmark.id.as_str()
            ],
            "应按 chapter_index、start、created_at 排序"
        );
        assert_eq!(
            test_env::db_row(ANNOTATION_TABLE, &thought.id).as_deref(),
            Some(serde_json::to_string(&thought).unwrap().as_str()),
            "key=id，value=完整 JSON"
        );

        let original_created_at = thought.created_at;
        let original_updated_at = thought.updated_at;
        let mut changed = thought.clone();
        changed.note = Some("更新后的想法".to_string());
        changed.color = 0xFFFF0000;
        changed.created_at = "2030-01-01T00:00:00Z".parse().unwrap();
        changed.updated_at = original_updated_at;
        let changed = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&changed).unwrap()).unwrap(),
        );
        assert_eq!(changed.id, thought.id);
        assert_eq!(
            changed.created_at, original_created_at,
            "更新不能篡改创建时间"
        );
        assert!(changed.updated_at >= original_updated_at);
        assert_eq!(changed.note.as_deref(), Some("更新后的想法"));
        assert_eq!(changed.color, 0xFFFF0000);

        assert!(delete_novel_annotation(thought.id.clone()).unwrap());
        assert!(!delete_novel_annotation(thought.id.clone()).unwrap());
        let listed: Vec<NovelAnnotation> =
            serde_json::from_str(&list_novel_annotations(novel.id).unwrap()).unwrap();
        assert_eq!(listed.len(), 2);
        assert!(listed.iter().all(|item| item.id != thought.id));
    }

    #[test]
    fn deleted_annotation_id_cannot_be_recreated_by_upsert() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();

        let dir = test_env::case_dir("annotations_deleted_id");
        let novel = test_env::add_single_novel(&test_env::write_plain_txt(
            &dir,
            "删除批注书",
            "用于验证已删除批注不能复活的正文。",
        ));
        let saved = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&sample("thought", &novel.id)).unwrap())
                .unwrap(),
        );
        assert!(delete_novel_annotation(saved.id.clone()).unwrap());

        let mut changed = saved.clone();
        changed.note = Some("删除后尝试复活".to_string());
        let error = upsert_novel_annotation(serde_json::to_string(&changed).unwrap()).unwrap_err();
        assert!(error.contains("不存在"), "已删除 ID 必须报不存在: {error}");
        assert!(
            test_env::db_row(ANNOTATION_TABLE, &saved.id).is_none(),
            "已删除批注不得重新落库"
        );
        let listed: Vec<NovelAnnotation> =
            serde_json::from_str(&list_novel_annotations(novel.id).unwrap()).unwrap();
        assert!(listed.is_empty(), "已删除批注不得出现在列表中");
    }

    #[test]
    fn ghost_ids_and_cross_novel_tampering_are_rejected() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();

        let dir = test_env::case_dir("annotations_guards");
        let first =
            test_env::add_single_novel(&test_env::write_plain_txt(&dir, "甲书", "甲正文。"));
        let second =
            test_env::add_single_novel(&test_env::write_plain_txt(&dir, "乙书", "乙正文。"));
        let saved = parse_saved(
            &upsert_novel_annotation(serde_json::to_string(&sample("thought", &first.id)).unwrap())
                .unwrap(),
        );

        let mut tampered = saved.clone();
        tampered.novel_id = second.id.clone();
        let error = upsert_novel_annotation(serde_json::to_string(&tampered).unwrap()).unwrap_err();
        assert!(error.contains("另一本书"), "跨书修改必须拒绝: {error}");
        let stored = parse_saved(&test_env::db_row(ANNOTATION_TABLE, &saved.id).unwrap());
        assert_eq!(stored, saved, "拒绝后原记录不能变化");

        assert!(list_novel_annotations("novel_ghost".to_string()).is_err());
        assert!(upsert_novel_annotation(
            serde_json::to_string(&sample("bookmark", "novel_ghost")).unwrap()
        )
        .is_err());
        assert!(!delete_novel_annotation("annotation_ghost".to_string()).unwrap());
        assert!(delete_novel_annotation(String::new()).is_err());
        assert!(
            test_env::db_rows(ANNOTATION_TABLE).len() == 1,
            "幽灵操作不能写入记录"
        );
    }

    #[test]
    fn novel_deletion_paths_do_not_leave_orphan_annotations() {
        let _serial = test_env::lock_db_test_serial();
        test_env::assert_db_isolated();
        test_env::reset_library_state();

        let dir = test_env::case_dir("annotations_cleanup");
        let first =
            test_env::add_single_novel(&test_env::write_plain_txt(&dir, "删除书", "甲正文。"));
        let second =
            test_env::add_single_novel(&test_env::write_plain_txt(&dir, "夹中书", "乙正文。"));
        let folder = super::super::create_folder("批注清理夹".to_string()).unwrap();
        assert!(
            super::super::move_novel_to_folder(second.id.clone(), Some(folder.id.clone())).unwrap()
        );
        for novel in [&first, &second] {
            upsert_novel_annotation(serde_json::to_string(&sample("bookmark", &novel.id)).unwrap())
                .unwrap();
        }
        assert_eq!(test_env::db_rows(ANNOTATION_TABLE).len(), 2);

        assert!(super::super::remove_novel(first.id.clone()).unwrap());
        assert_eq!(
            test_env::db_rows(ANNOTATION_TABLE).len(),
            1,
            "删书应同步删除批注"
        );
        super::super::delete_folder_with_novels(folder.id).unwrap();
        assert!(
            test_env::db_rows(ANNOTATION_TABLE).is_empty(),
            "删夹内书籍应清理批注"
        );

        // 重新导入同一路径，再验证清空书库的路径。
        let first = test_env::add_single_novel(&dir.join("删除书.txt"));
        upsert_novel_annotation(serde_json::to_string(&sample("highlight", &first.id)).unwrap())
            .unwrap();
        super::super::clear_all_novels(false).unwrap();
        assert!(
            test_env::db_rows(ANNOTATION_TABLE).is_empty(),
            "清空书库应清空批注"
        );
    }
}
