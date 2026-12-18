//! 小说 AI 任务快照的公开投影。
//!
//! 摘要响应剥离全量 `items`（整库任务可达数万条、十几 MB），只保留任务级统计与
//! 当前 running 的 1 条；`include_items=true` 时才返回全量明细。

use super::{
    redact_snapshot_error, NovelAiItemStatus, NovelAiTaskStatus, PersistedTask, TaskItem,
};
use reqwest::Url;
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct NovelAiItemSnapshot {
    pub novel_id: String,
    pub title: String,
    pub status: NovelAiItemStatus,
    pub total_samples: usize,
    pub completed_samples: usize,
    pub error: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
pub struct NovelAiTaskSnapshot {
    pub id: String,
    pub status: NovelAiTaskStatus,
    pub created_at: i64,
    pub updated_at: i64,
    pub total_books: usize,
    pub completed_books: usize,
    pub failed_books: usize,
    pub total_samples: usize,
    pub completed_samples: usize,
    pub current_title: Option<String>,
    pub model_label: String,
    /// 当前运行中的书籍摘要；没有运行中书籍时为 None。
    /// 摘要响应里 `items` 最多只保留这一条，供旧客户端计算当前书内进度。
    #[serde(skip_serializing_if = "Option::is_none")]
    pub current_item: Option<NovelAiItemSnapshot>,
    pub items: Vec<NovelAiItemSnapshot>,
}

impl PersistedTask {
    fn item_snapshot(&self, item: &TaskItem) -> NovelAiItemSnapshot {
        let mut snapshot = item.snapshot();
        snapshot.error = snapshot.error.map(|error| {
            redact_snapshot_error(
                &error,
                &item.file_path,
                &self.model.server_url,
                self.model.api_key.as_deref(),
            )
        });
        snapshot
    }

    /// 构造公开快照。
    ///
    /// 默认摘要响应只保留当前 running 的 1 条（`current_item` 及同元素的 `items`），
    /// 让旧客户端仍能按 `items` 里的 running 条目计算书内进度；`include_items=true`
    /// 才返回全量明细。
    pub(super) fn snapshot_with_options(&self, include_items: bool) -> NovelAiTaskSnapshot {
        let completed_books = self
            .items
            .iter()
            .filter(|item| item.status == NovelAiItemStatus::Succeeded)
            .count();
        let failed_books = self
            .items
            .iter()
            .filter(|item| item.status == NovelAiItemStatus::Failed)
            .count();
        let running_index = self
            .items
            .iter()
            .position(|item| item.status == NovelAiItemStatus::Running);
        let current_title = running_index
            .map(|index| self.items[index].title.clone())
            .or_else(|| {
                if matches!(
                    self.status,
                    NovelAiTaskStatus::Queued | NovelAiTaskStatus::Running
                ) {
                    self.items
                        .iter()
                        .find(|item| item.status == NovelAiItemStatus::Pending)
                        .map(|item| item.title.clone())
                } else {
                    None
                }
            });
        let host = Url::parse(&self.model.server_url)
            .ok()
            .and_then(|url| url.host_str().map(str::to_owned))
            .unwrap_or_else(|| "未知服务器".to_string());
        let current_item = running_index.map(|index| self.item_snapshot(&self.items[index]));
        let items = if include_items {
            self.items
                .iter()
                .map(|item| self.item_snapshot(item))
                .collect()
        } else {
            current_item.iter().cloned().collect()
        };

        NovelAiTaskSnapshot {
            id: self.id.clone(),
            status: self.status,
            created_at: self.created_at,
            updated_at: self.updated_at,
            total_books: self.items.len(),
            completed_books,
            failed_books,
            total_samples: self.items.iter().map(|item| item.total_samples).sum(),
            completed_samples: self.items.iter().map(TaskItem::completed_samples).sum(),
            current_title,
            model_label: format!("{} ({})", self.model.model_name, host),
            current_item,
            items,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::super::{
        get_novel_ai_task, get_novel_ai_task_with_options, list_novel_ai_tasks,
        list_novel_ai_tasks_with_options, lock_or_recover, persist_task, NovelAiItemStatus,
        NovelAiModel, NovelAiTaskStatus, NovelClassification, PersistedTask, TaskItem, TASK_LOCK,
    };
    use crate::api::test_env::{assert_db_isolated, lock_db_test_serial, reset_library_state};

    fn model(url: String) -> NovelAiModel {
        NovelAiModel {
            server_url: url,
            model_name: "fake-model".to_string(),
            api_key: Some("unit-test-secret".to_string()),
        }
    }

    fn classification(genres: &[&str], explicit: bool, confidence: f64) -> NovelClassification {
        NovelClassification {
            genres: genres.iter().map(|genre| genre.to_string()).collect(),
            explicit_content: explicit,
            confidence,
        }
    }

    #[test]
    fn snapshot_defaults_to_summary_and_include_items_restores_detail() {
        let _serial = lock_db_test_serial();
        assert_db_isolated();
        reset_library_state();

        let make_item = |index: usize, status: NovelAiItemStatus| TaskItem {
            novel_id: format!("novel-{index:03}"),
            title: format!("测试书籍{index:03}"),
            file_path: format!("/private/books/{index:03}.txt"),
            author: None,
            status,
            total_chapters: 1,
            total_samples: if status == NovelAiItemStatus::Pending {
                0
            } else {
                3
            },
            samples: Vec::new(),
            classification_results: Vec::new(),
            summary: None,
            error: None,
        };
        let mut items = (0..200)
            .map(|index| make_item(index, NovelAiItemStatus::Succeeded))
            .collect::<Vec<_>>();
        let mut running = make_item(120, NovelAiItemStatus::Running);
        running.classification_results = vec![classification(&["玄幻"], false, 0.9)];
        items[120] = running;
        let mut failed = make_item(121, NovelAiItemStatus::Failed);
        failed.error = Some(
            "读取 /private/books/121.txt 时请求 http://example.com/api/chat 使用 unit-test-secret 失败"
                .to_string(),
        );
        items[121] = failed;

        let task = PersistedTask {
            id: "summary-task".to_string(),
            status: NovelAiTaskStatus::Running,
            created_at: 10,
            updated_at: 20,
            model: model("http://example.com".to_string()),
            ignore_cache: false,
            items,
        };
        {
            let _guard = lock_or_recover(&TASK_LOCK);
            persist_task(&task).unwrap();
        }

        let summaries = list_novel_ai_tasks(20).unwrap();
        let summary = summaries
            .iter()
            .find(|item| item.id == "summary-task")
            .expect("摘要列表应包含任务");
        assert_eq!(summary.total_books, 200);
        assert_eq!(summary.completed_books, 198);
        assert_eq!(summary.failed_books, 1);
        assert_eq!(summary.current_title.as_deref(), Some("测试书籍120"));
        let current = summary.current_item.as_ref().expect("应带当前运行条目");
        assert_eq!(current.novel_id, "novel-120");
        assert_eq!(current.completed_samples, 1);
        assert_eq!(summary.items.len(), 1);
        assert_eq!(summary.items[0].novel_id, "novel-120");
        assert_eq!(summary.items[0].status, NovelAiItemStatus::Running);

        let default_get = get_novel_ai_task("summary-task".to_string()).unwrap();
        assert_eq!(default_get.items.len(), 1);
        assert_eq!(
            default_get
                .current_item
                .as_ref()
                .map(|item| item.novel_id.as_str()),
            Some("novel-120")
        );

        let detail = get_novel_ai_task_with_options("summary-task".to_string(), true).unwrap();
        assert_eq!(detail.items.len(), 200);
        let detail_json = serde_json::to_string(&detail).unwrap();
        let summary_json = serde_json::to_string(summary).unwrap();
        assert!(
            summary_json.len() * 10 < detail_json.len(),
            "摘要响应应显著小于全量明细: summary={} detail={}",
            summary_json.len(),
            detail_json.len()
        );
        for raw in [&summary_json, &detail_json] {
            assert!(!raw.contains("unit-test-secret"));
            assert!(!raw.contains("/private/books/"));
        }
        let failed_detail = detail
            .items
            .iter()
            .find(|item| item.novel_id == "novel-121")
            .expect("明细应包含失败书");
        let failed_error = failed_detail.error.as_deref().unwrap_or("");
        assert!(failed_error.contains("[书籍路径]"));
        assert!(failed_error.contains("[模型服务器]"));
        assert!(failed_error.contains("[API Key]"));

        let detail_list = list_novel_ai_tasks_with_options(20, true).unwrap();
        assert_eq!(
            detail_list
                .iter()
                .find(|item| item.id == "summary-task")
                .expect("全量列表应包含任务")
                .items
                .len(),
            200
        );

        // 没有运行中条目（例如终态或暂停）时，摘要不再携带 items/current_item。
        let mut terminal_task = task.clone();
        terminal_task.id = "terminal-task".to_string();
        terminal_task.status = NovelAiTaskStatus::Succeeded;
        for item in &mut terminal_task.items {
            if item.status == NovelAiItemStatus::Running {
                item.status = NovelAiItemStatus::Succeeded;
            }
        }
        let terminal_summary = terminal_task.snapshot_with_options(false);
        assert!(terminal_summary.current_item.is_none());
        assert!(terminal_summary.items.is_empty());
        assert_eq!(terminal_summary.total_books, 200);
    }
}
