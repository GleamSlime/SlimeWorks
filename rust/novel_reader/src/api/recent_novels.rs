use crate::types::NovelMetadata;

use super::get_library;

/// 仅挑选最近阅读的书籍（按最后阅读时间降序），供书库首页独立加载。
///
/// 只克隆命中的少量条目，避免为了「最近阅读」把十万本全库序列化回客户端。
pub fn get_recent_novels(limit: usize) -> Result<Vec<NovelMetadata>, String> {
    if limit == 0 {
        return Ok(Vec::new());
    }
    let library = get_library().lock().map_err(|e| e.to_string())?;
    Ok(select_recent_novels(
        library.iter().filter(|n| n.last_read_at.is_some()).cloned(),
        limit,
    ))
}

fn select_recent_novels(
    novels: impl IntoIterator<Item = NovelMetadata>,
    limit: usize,
) -> Vec<NovelMetadata> {
    let mut recent: Vec<NovelMetadata> = novels
        .into_iter()
        .filter(|n| n.last_read_at.is_some())
        .collect();
    recent.sort_by(|a, b| {
        b.last_read_at
            .cmp(&a.last_read_at)
            .then_with(|| a.id.cmp(&b.id))
    });
    recent.truncate(limit);
    recent
}

#[cfg(test)]
mod recent_novel_tests {
    use super::*;
    use crate::types::NovelFormat;
    use chrono::{TimeZone, Utc};

    fn novel(id: &str, last_read_seconds: Option<i64>) -> NovelMetadata {
        NovelMetadata {
            id: id.to_string(),
            title: id.to_string(),
            author: None,
            file_path: format!("/books/{id}.txt"),
            format: NovelFormat::Txt,
            file_size: 1,
            modified_at: Utc.timestamp_opt(0, 0).unwrap(),
            added_at: Utc.timestamp_opt(0, 0).unwrap(),
            progress: 0.0,
            current_chapter_id: None,
            last_read_at: last_read_seconds
                .map(|seconds| Utc.timestamp_opt(seconds, 0).unwrap()),
            cover_path: None,
            folder_id: None,
            custom_order: None,
            is_favorite: false,
            tags: Vec::new(),
            notes: None,
        }
    }

    #[test]
    fn keeps_only_read_books_sorted_desc_and_limited() {
        let selected = select_recent_novels(
            vec![
                novel("unread", None),
                novel("old", Some(100)),
                novel("new", Some(300)),
                novel("mid", Some(200)),
            ],
            2,
        );
        let ids: Vec<&str> = selected.iter().map(|n| n.id.as_str()).collect();
        assert_eq!(ids, vec!["new", "mid"]);
    }

    #[test]
    fn zero_limit_returns_empty() {
        let selected = select_recent_novels(vec![novel("a", Some(1))], 0);
        assert!(selected.is_empty());
    }
}
