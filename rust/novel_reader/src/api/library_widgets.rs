use serde_json::{json, Value};
use std::collections::HashMap;

use super::{get_library, get_novel_reading_stats_value};
use crate::types::NovelMetadata;

/// 书库小组件每个类别最多返回的书籍数量。
pub const LIBRARY_WIDGET_LIMIT: usize = 8;

/// 按最近阅读时间降序排列（未读排后，id 升序兜底）。
fn select_recent_reading(books: &[NovelMetadata], limit: usize) -> Vec<&NovelMetadata> {
    let mut list: Vec<&NovelMetadata> = books
        .iter()
        .filter(|book| book.last_read_at.is_some())
        .collect();
    list.sort_by(|a, b| {
        b.last_read_at
            .cmp(&a.last_read_at)
            .then_with(|| a.id.cmp(&b.id))
    });
    list.truncate(limit);
    list
}

/// 按收藏筛选并按最近阅读、导入时间排序。
fn select_favorites(books: &[NovelMetadata], limit: usize) -> Vec<&NovelMetadata> {
    let mut list: Vec<&NovelMetadata> = books.iter().filter(|book| book.is_favorite).collect();
    list.sort_by(|a, b| {
        b.last_read_at
            .cmp(&a.last_read_at)
            .then_with(|| b.added_at.cmp(&a.added_at))
            .then_with(|| a.id.cmp(&b.id))
    });
    list.truncate(limit);
    list
}

/// 按累计阅读时长降序排列，仅保留有阅读时长的书籍。
fn select_longest_reading<'a>(
    books: &'a [NovelMetadata],
    stats: &HashMap<String, u64>,
    limit: usize,
) -> Vec<&'a NovelMetadata> {
    let mut list: Vec<&NovelMetadata> = books
        .iter()
        .filter(|book| stats.get(&book.id).copied().unwrap_or(0) > 0)
        .collect();
    list.sort_by(|a, b| {
        let a_seconds = stats.get(&a.id).copied().unwrap_or(0);
        let b_seconds = stats.get(&b.id).copied().unwrap_or(0);
        b_seconds
            .cmp(&a_seconds)
            .then_with(|| b.last_read_at.cmp(&a.last_read_at))
            .then_with(|| a.id.cmp(&b.id))
    });
    list.truncate(limit);
    list
}

/// 选取读到一半（0 < 进度 < 98%）的书籍作为继续阅读候选。
fn select_continue_reading(books: &[NovelMetadata], limit: usize) -> Vec<&NovelMetadata> {
    let mut list: Vec<&NovelMetadata> = books
        .iter()
        .filter(|book| book.progress > 0.0 && book.progress < 0.98)
        .collect();
    list.sort_by(|a, b| {
        b.last_read_at
            .cmp(&a.last_read_at)
            .then_with(|| b.added_at.cmp(&a.added_at))
            .then_with(|| a.id.cmp(&b.id))
    });
    list.truncate(limit);
    list
}

/// 按导入时间降序排列的最近导入书籍。
fn select_recent_imports(books: &[NovelMetadata], limit: usize) -> Vec<&NovelMetadata> {
    let mut list: Vec<&NovelMetadata> = books.iter().collect();
    list.sort_by(|a, b| b.added_at.cmp(&a.added_at).then_with(|| a.id.cmp(&b.id)));
    list.truncate(limit);
    list
}

/// 生成单本书的轻量 JSON，不暴露本地文件路径或封面路径。
fn book_json(novel: &NovelMetadata, seconds: u64) -> Value {
    json!({
        "id": novel.id,
        "title": novel.title,
        "author": novel.author,
        "format": novel.format.as_str(),
        "progress": novel.progress,
        "last_read_at": novel.last_read_at.as_ref().map(|time| time.timestamp()),
        "added_at": novel.added_at.timestamp(),
        "reading_seconds": seconds,
        "is_favorite": novel.is_favorite,
    })
}

/// 从书库与阅读统计聚合五类小组件数据；App 内组件与系统组件共用该唯一来源。
pub fn build_library_widget_data() -> Result<(String, Value), String> {
    // 先触发书库懒初始化绑定小说相关表，避免冷启动或离线打开时阅读统计表尚未绑定。
    let _ = get_library();
    let stats_value = get_novel_reading_stats_value()?;
    let stats: HashMap<String, u64> = serde_json::from_value(stats_value).unwrap_or_default();
    let library = get_library().lock().map_err(|e| e.to_string())?;
    let state = if library.is_empty() { "no_data" } else { "ok" };
    let limit = LIBRARY_WIDGET_LIMIT;
    let encode = |items: Vec<&NovelMetadata>| -> Vec<Value> {
        items
            .into_iter()
            .map(|book| {
                let seconds = stats.get(&book.id).copied().unwrap_or(0);
                book_json(book, seconds)
            })
            .collect()
    };
    let favorites = encode(select_favorites(&library, limit));
    let longest_reading = encode(select_longest_reading(&library, &stats, limit));
    let recent_reading = encode(select_recent_reading(&library, limit));
    let continue_reading = encode(select_continue_reading(&library, limit));
    let recent_imports = encode(select_recent_imports(&library, limit));
    let count = library.len();
    Ok((
        state.to_string(),
        json!({
            "library": {
                "count": count,
                "favorites": favorites,
                "longest_reading": longest_reading,
                "recent_reading": recent_reading,
                "continue_reading": continue_reading,
                "recent_imports": recent_imports,
            }
        }),
    ))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::types::NovelFormat;
    use chrono::{TimeZone, Utc};

    fn book(
        id: &str,
        favorite: bool,
        progress: f32,
        last_read: Option<i64>,
        added: i64,
    ) -> NovelMetadata {
        NovelMetadata {
            id: id.to_string(),
            title: format!("书名-{id}"),
            author: Some("作者".to_string()),
            file_path: format!("/secret/{id}.txt"),
            format: NovelFormat::Txt,
            file_size: 1,
            modified_at: Utc.timestamp_opt(0, 0).unwrap(),
            added_at: Utc.timestamp_opt(added, 0).unwrap(),
            progress,
            current_chapter_id: None,
            last_read_at: last_read.map(|seconds| Utc.timestamp_opt(seconds, 0).unwrap()),
            cover_path: None,
            folder_id: None,
            custom_order: None,
            is_favorite: favorite,
            tags: Vec::new(),
            notes: None,
        }
    }

    #[test]
    fn selections_sort_and_filter_per_category() {
        let books = vec![
            book("a", true, 0.4, Some(100), 10),
            book("b", false, 0.99, Some(300), 30),
            book("c", true, 0.2, None, 20),
            book("d", false, 0.0, None, 40),
        ];
        let favorites: Vec<&str> = select_favorites(&books, 8)
            .iter()
            .map(|item| item.id.as_str())
            .collect();
        assert_eq!(favorites, vec!["a", "c"]);

        let recent: Vec<&str> = select_recent_reading(&books, 8)
            .iter()
            .map(|item| item.id.as_str())
            .collect();
        assert_eq!(recent, vec!["b", "a"]);

        let continue_reading: Vec<&str> = select_continue_reading(&books, 8)
            .iter()
            .map(|item| item.id.as_str())
            .collect();
        assert_eq!(continue_reading, vec!["a", "c"]);

        let imports: Vec<&str> = select_recent_imports(&books, 2)
            .iter()
            .map(|item| item.id.as_str())
            .collect();
        assert_eq!(imports, vec!["d", "b"]);

        let mut stats = HashMap::new();
        stats.insert("b".to_string(), 3600);
        stats.insert("a".to_string(), 7200);
        stats.insert("c".to_string(), 0);
        let longest: Vec<&str> = select_longest_reading(&books, &stats, 8)
            .iter()
            .map(|item| item.id.as_str())
            .collect();
        assert_eq!(longest, vec!["a", "b"]);
    }

    #[test]
    fn book_json_omits_file_path_and_keeps_display_fields() {
        let item = book("a", true, 0.5, Some(123), 45);
        let value = book_json(&item, 3600);
        assert_eq!(value["id"], "a");
        assert_eq!(value["title"], "书名-a");
        assert_eq!(value["format"], "txt");
        assert_eq!(value["last_read_at"], 123);
        assert_eq!(value["added_at"], 45);
        assert_eq!(value["reading_seconds"], 3600);
        assert_eq!(value["is_favorite"], true);
        assert!(value.get("file_path").is_none());
        assert!(value.get("cover_path").is_none());
    }

    #[test]
    fn snapshot_uses_no_data_when_library_empty() {
        let _serial = super::super::test_env::lock_db_test_serial();
        super::super::test_env::assert_db_isolated();
        super::super::test_env::reset_library_state();
        let (state, data) = build_library_widget_data().expect("聚合快照");
        assert_eq!(state, "no_data");
        assert_eq!(data["library"]["count"], 0);
        for key in [
            "favorites",
            "longest_reading",
            "recent_reading",
            "continue_reading",
            "recent_imports",
        ] {
            assert!(data["library"][key].as_array().unwrap().is_empty());
        }
    }

    #[test]
    fn snapshot_collects_books_and_reading_seconds() {
        let _serial = super::super::test_env::lock_db_test_serial();
        super::super::test_env::assert_db_isolated();
        super::super::test_env::reset_library_state();
        let dir = super::super::test_env::case_dir("library_widgets");
        let novel =
            super::super::test_env::add_single_novel(&super::super::test_env::write_plain_txt(
                &dir,
                "小组件书",
                "第一章\n测试正文\n第二章\n测试正文",
            ));
        let _ = super::super::add_novel_reading_seconds(novel.id.clone(), 120).unwrap();
        {
            let mut library = super::super::get_library().lock().unwrap();
            let target = library
                .iter_mut()
                .find(|book| book.id == novel.id)
                .expect("新导入书籍应存在于书库");
            target.progress = 0.4;
            target.is_favorite = true;
            target.last_read_at = Some(chrono::Utc::now());
        }
        let (state, data) = build_library_widget_data().expect("聚合快照");
        assert_eq!(state, "ok");
        assert_eq!(data["library"]["count"], 1);
        assert_eq!(data["library"]["recent_imports"][0]["id"], novel.id);
        assert_eq!(
            data["library"]["longest_reading"][0]["reading_seconds"],
            120
        );
        assert_eq!(data["library"]["favorites"][0]["id"], novel.id);
        assert_eq!(data["library"]["continue_reading"][0]["id"], novel.id);
    }
}
