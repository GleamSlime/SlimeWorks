use flutter_rust_bridge::frb;
use slime_logger::sw_warn;

// Dart 友好的类型定义（使用 i64 timestamp 代替 DateTime）
#[derive(Debug, Clone)]
pub struct NovelMetadata {
    pub id: String,
    pub title: String,
    pub author: Option<String>,
    pub file_path: String,
    pub format: NovelFormat,
    pub file_size: u64,
    pub modified_at: i64, // Unix timestamp (seconds)
    pub added_at: i64,    // Unix timestamp (seconds)
    pub progress: f32,
    pub last_read_at: Option<i64>, // Unix timestamp (seconds)
    pub cover_path: Option<String>,
    pub folder_id: Option<String>,
    pub custom_order: Option<i32>,
    pub is_favorite: bool,
    pub tags: Vec<String>,
    /// 书籍备注
    pub notes: Option<String>,
}

/// 书籍格式（与 novel_reader::types::NovelFormat 一一对应）
///
/// 新格式只能追加在末尾：FRB 枚举按下标编解码，插中间会让旧数据错位。
#[derive(Debug, Clone)]
pub enum NovelFormat {
    Txt,
    Epub,
    Docx,
    Pdf,
}

#[derive(Debug, Clone)]
pub struct NovelChapter {
    pub id: String,
    pub title: String,
    pub index: usize,
    pub content: Option<String>,
}

#[derive(Debug, Clone)]
pub struct NovelContent {
    pub novel_id: String,
    pub chapters: Vec<NovelChapter>,
}

#[derive(Debug, Clone)]
pub struct SearchMatch {
    pub chapter_index: usize,
    pub chapter_title: String,
    pub position: usize,
    pub snippet: String,
}

#[derive(Debug, Clone)]
pub struct NovelDetectionSample {
    pub chapter_index: usize,
    pub chapter_title: String,
    pub position: String,
    pub content: String,
}

#[derive(Debug, Clone)]
pub struct NovelDetectionDocument {
    pub title: String,
    pub author: Option<String>,
    pub total_chapters: usize,
    pub sampled_chapters: usize,
    pub samples: Vec<NovelDetectionSample>,
}

/// 获取书籍详情 JSON（字数、章节、阅读时长、EPUB 扩展元数据）。
pub async fn get_novel_details(novel_id: String) -> Result<String, String> {
    novel_reader::api::get_novel_details(novel_id)
}

/// 累加书籍阅读时长（秒），返回累计秒数。
pub async fn add_novel_reading_seconds(
    novel_id: String,
    seconds: u64,
) -> Result<u64, String> {
    novel_reader::api::add_novel_reading_seconds(novel_id, seconds)
}

/// 获取全部书籍阅读时长 JSON（novelId → seconds）。
pub async fn get_novel_reading_stats() -> Result<String, String> {
    novel_reader::api::get_novel_reading_stats()
}

/// 获取书籍推荐分页 JSON（异步执行，避免 10 万级书库排序阻塞 UI）。
pub async fn get_novel_recommendations(offset: usize, limit: usize) -> Result<String, String> {
    novel_reader::api::get_novel_recommendations_json(offset, limit)
}

// 转换辅助函数
pub(crate) fn convert_metadata(meta: novel_reader::types::NovelMetadata) -> NovelMetadata {
    NovelMetadata {
        id: meta.id,
        title: meta.title,
        author: meta.author,
        file_path: meta.file_path,
        format: match meta.format {
            novel_reader::types::NovelFormat::Txt => NovelFormat::Txt,
            novel_reader::types::NovelFormat::Epub => NovelFormat::Epub,
            novel_reader::types::NovelFormat::Docx => NovelFormat::Docx,
            novel_reader::types::NovelFormat::Pdf => NovelFormat::Pdf,
        },
        file_size: meta.file_size,
        modified_at: meta.modified_at.timestamp(),
        added_at: meta.added_at.timestamp(),
        progress: meta.progress,
        last_read_at: meta.last_read_at.map(|dt| dt.timestamp()),
        cover_path: meta.cover_path,
        folder_id: meta.folder_id,
        custom_order: meta.custom_order,
        is_favorite: meta.is_favorite,
        tags: meta.tags,
        notes: meta.notes,
    }
}

fn convert_chapter(chapter: novel_reader::types::NovelChapter) -> NovelChapter {
    NovelChapter {
        id: chapter.id,
        title: chapter.title,
        index: chapter.index,
        content: chapter.content,
    }
}

fn convert_content(content: novel_reader::types::NovelContent) -> NovelContent {
    NovelContent {
        novel_id: content.novel_id,
        chapters: content.chapters.into_iter().map(convert_chapter).collect(),
    }
}

fn convert_search_match(m: novel_reader::api::SearchMatch) -> SearchMatch {
    SearchMatch {
        chapter_index: m.chapter_index,
        chapter_title: m.chapter_title,
        position: m.position,
        snippet: m.snippet,
    }
}

/// 扫描文件夹获取书籍列表
#[frb(sync)]
pub fn scan_novels_folder(folder_path: String) -> anyhow::Result<Vec<NovelMetadata>> {
    let novels = novel_reader::scan_novels_folder(folder_path).map_err(|e| anyhow::anyhow!(e))?;
    Ok(novels.into_iter().map(convert_metadata).collect())
}

/// 获取所有书籍列表
#[frb(sync)]
pub fn get_all_novels() -> anyhow::Result<Vec<NovelMetadata>> {
    let novels = novel_reader::get_all_novels().map_err(|e| anyhow::anyhow!(e))?;
    Ok(novels.into_iter().map(convert_metadata).collect())
}

/// 添加书籍（支持单个路径或多路径）
#[frb(sync)]
pub fn add_novel(file_paths: Vec<String>) -> anyhow::Result<Vec<NovelMetadata>> {
    let novels = novel_reader::add_novel(file_paths).map_err(|e| anyhow::anyhow!(e))?;
    Ok(novels.into_iter().map(convert_metadata).collect())
}

/// 从库中移除书籍
#[frb(sync)]
pub fn remove_novel(novel_id: String) -> anyhow::Result<()> {
    novel_reader::remove_novel(novel_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 从库中移除书籍及其文件
#[frb(sync)]
pub fn remove_novel_with_file(novel_id: String) -> anyhow::Result<()> {
    novel_reader::remove_novel_with_file(novel_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 清空所有书籍
#[frb(sync)]
pub fn clear_all_novels(clear_ai_cache: bool) -> anyhow::Result<()> {
    novel_reader::clear_all_novels(clear_ai_cache).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 列出小说正文批注，返回 JSON 数组字符串。
#[frb(sync)]
pub fn list_novel_annotations(novel_id: String) -> anyhow::Result<String> {
    novel_reader::list_novel_annotations(novel_id).map_err(|error| anyhow::anyhow!(error))
}

/// 新建或更新小说正文批注，参数与返回值均为完整 JSON 文本。
#[frb(sync)]
pub fn upsert_novel_annotation(annotation_json: String) -> anyhow::Result<String> {
    novel_reader::upsert_novel_annotation(annotation_json).map_err(|error| anyhow::anyhow!(error))
}

/// 删除小说正文批注，返回是否确实删除。
#[frb(sync)]
pub fn delete_novel_annotation(annotation_id: String) -> anyhow::Result<bool> {
    novel_reader::delete_novel_annotation(annotation_id).map_err(|error| anyhow::anyhow!(error))
}

/// 获取书籍的完整内容（包含所有章节）
pub fn get_novel_content(file_path: String) -> anyhow::Result<NovelContent> {
    let content = novel_reader::get_novel_content(file_path).map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_content(content))
}

/// 只统计书籍章节数（不返回章节正文，避免首屏加载整本内容）。
pub fn count_novel_chapters(file_path: String) -> anyhow::Result<i32> {
    novel_reader::count_novel_chapters(file_path).map_err(|e| anyhow::anyhow!(e))
}

/// 获取特定章节的内容
pub fn get_chapter_content(file_path: String, chapter_index: usize) -> anyhow::Result<String> {
    novel_reader::get_chapter_content(file_path, chapter_index).map_err(|e| anyhow::anyhow!(e))
}

/// 提取有界正文样本，供本地模型执行分类检测。
pub async fn sample_novel_for_detection(
    file_path: String,
    title: String,
    author: Option<String>,
    max_sample_chars: usize,
    max_samples: usize,
) -> anyhow::Result<NovelDetectionDocument> {
    let document = novel_reader::sample_novel_for_detection(
        file_path,
        title,
        author,
        max_sample_chars,
        max_samples,
    )
    .await
    .map_err(|error| anyhow::anyhow!(error))?;
    Ok(NovelDetectionDocument {
        title: document.title,
        author: document.author,
        total_chapters: document.total_chapters,
        sampled_chapters: document.sampled_chapters,
        samples: document
            .samples
            .into_iter()
            .map(|sample| NovelDetectionSample {
                chapter_index: sample.chapter_index,
                chapter_title: sample.chapter_title,
                position: sample.position,
                content: sample.content,
            })
            .collect(),
    })
}

/// 创建持久化小说 AI 检测任务，返回不含密钥和正文的安全摘要快照 JSON。
/// `input_json` 显式带 `include_items=true` 时才返回全量 `items` 明细。
#[frb(sync)]
pub fn create_novel_ai_task(input_json: String) -> anyhow::Result<String> {
    novel_reader::resume_novel_ai_tasks().map_err(|error| anyhow::anyhow!(error))?;
    let input: serde_json::Value = serde_json::from_str(&input_json)
        .map_err(|error| anyhow::anyhow!("小说 AI 检测任务参数 JSON 损坏: {}", error))?;
    let novel_ids = input
        .get("novel_ids")
        .and_then(serde_json::Value::as_array)
        .ok_or_else(|| anyhow::anyhow!("novel_ids 必须是数组"))?
        .iter()
        .map(|value| {
            value
                .as_str()
                .map(str::to_string)
                .ok_or_else(|| anyhow::anyhow!("novel_ids 只能包含字符串"))
        })
        .collect::<Result<Vec<_>, _>>()?;
    let model = serde_json::from_value(
        input
            .get("model")
            .cloned()
            .ok_or_else(|| anyhow::anyhow!("缺少 model 参数"))?,
    )
    .map_err(|error| anyhow::anyhow!("model 参数格式错误: {}", error))?;
    let snapshot = novel_reader::create_novel_ai_task_with_options(
        novel_ids,
        model,
        input
            .get("ignore_cache")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false),
        input
            .get("include_items")
            .and_then(serde_json::Value::as_bool)
            .unwrap_or(false),
    )
    .map_err(|error| anyhow::anyhow!(error))?;
    Ok(serde_json::to_string(&snapshot)?)
}

/// 列出最近的小说 AI 检测任务摘要快照 JSON（节点 action 可用 include_items 取明细）。
#[frb(sync)]
pub fn list_novel_ai_tasks() -> anyhow::Result<String> {
    novel_reader::resume_novel_ai_tasks().map_err(|error| anyhow::anyhow!(error))?;
    let snapshots = novel_reader::list_novel_ai_tasks(novel_reader::DEFAULT_LIST_LIMIT)
        .map_err(|error| anyhow::anyhow!(error))?;
    Ok(serde_json::to_string(&snapshots)?)
}

/// 获取单个小说 AI 检测任务摘要快照 JSON。
#[frb(sync)]
pub fn get_novel_ai_task(task_id: String) -> anyhow::Result<String> {
    novel_reader::resume_novel_ai_tasks().map_err(|error| anyhow::anyhow!(error))?;
    let snapshot =
        novel_reader::get_novel_ai_task(task_id).map_err(|error| anyhow::anyhow!(error))?;
    Ok(serde_json::to_string(&snapshot)?)
}

/// 暂停小说 AI 检测任务，返回最新摘要快照 JSON。
#[frb(sync)]
pub fn pause_novel_ai_task(task_id: String) -> anyhow::Result<String> {
    let snapshot =
        novel_reader::pause_novel_ai_task(task_id).map_err(|error| anyhow::anyhow!(error))?;
    Ok(serde_json::to_string(&snapshot)?)
}

/// 继续已暂停的小说 AI 检测任务，返回最新摘要快照 JSON。
#[frb(sync)]
pub fn resume_novel_ai_task(task_id: String) -> anyhow::Result<String> {
    let snapshot =
        novel_reader::resume_novel_ai_task(task_id).map_err(|error| anyhow::anyhow!(error))?;
    Ok(serde_json::to_string(&snapshot)?)
}

/// 在书籍中搜索关键词
pub fn search_in_novel(file_path: String, keyword: String) -> anyhow::Result<Vec<SearchMatch>> {
    let matches =
        novel_reader::search_in_novel(file_path, keyword).map_err(|e| anyhow::anyhow!(e))?;
    Ok(matches.into_iter().map(convert_search_match).collect())
}

/// 更新阅读进度
#[frb(sync)]
pub fn update_reading_progress(novel_id: String, progress: f32) -> anyhow::Result<()> {
    novel_reader::update_reading_progress(novel_id, progress).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

// Folder management

#[derive(Debug, Clone)]
pub struct NovelFolder {
    pub id: String,
    pub name: String,
    pub created_at: i64,
    pub order: i32,
    /// 父文件夹ID（None 表示顶级）
    pub parent_id: Option<String>,
}

fn convert_folder(folder: novel_reader::types::NovelFolder) -> NovelFolder {
    NovelFolder {
        id: folder.id,
        name: folder.name,
        created_at: folder.created_at.timestamp(),
        order: folder.order,
        parent_id: folder.parent_id,
    }
}

/// 创建文件夹
#[frb(sync)]
pub fn create_folder(name: String) -> anyhow::Result<NovelFolder> {
    let folder = novel_reader::create_folder(name).map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_folder(folder))
}

/// 获取所有文件夹
#[frb(sync)]
pub fn get_all_folders() -> anyhow::Result<Vec<NovelFolder>> {
    let folders = novel_reader::get_all_folders().map_err(|e| anyhow::anyhow!(e))?;
    Ok(folders.into_iter().map(convert_folder).collect())
}

/// 删除文件夹
#[frb(sync)]
pub fn delete_folder(folder_id: String) -> anyhow::Result<()> {
    novel_reader::delete_folder(folder_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 移动书籍到文件夹
#[frb(sync)]
pub fn move_novel_to_folder(novel_id: String, folder_id: Option<String>) -> anyhow::Result<()> {
    novel_reader::move_novel_to_folder(novel_id, folder_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 更新书籍排序
#[frb(sync)]
pub fn update_novel_order(novel_id: String, order: i32) -> anyhow::Result<()> {
    novel_reader::update_novel_order(novel_id, order).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 批量更新书籍排序
#[frb(sync)]
pub fn batch_update_novel_orders(novel_ids: Vec<String>) -> anyhow::Result<()> {
    novel_reader::batch_update_novel_orders(novel_ids).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 重命名书籍标题
#[frb(sync)]
pub fn rename_novel(novel_id: String, title: String) -> anyhow::Result<()> {
    novel_reader::rename_novel(novel_id, title).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 设置收藏状态
#[frb(sync)]
pub fn set_novel_favorite(novel_id: String, is_favorite: bool) -> anyhow::Result<()> {
    novel_reader::set_novel_favorite(novel_id, is_favorite).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 更新书籍标签
#[frb(sync)]
pub fn update_novel_tags(novel_id: String, tags: Vec<String>) -> anyhow::Result<()> {
    novel_reader::update_novel_tags(novel_id, tags).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 清除书籍内容缓存（强制下次重新解析 epub 图片）
#[frb(sync)]
pub fn clear_novel_cache(file_path: String) -> anyhow::Result<()> {
    novel_reader::clear_novel_cache(file_path).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 重命名文件夹
#[frb(sync)]
pub fn rename_folder(folder_id: String, name: String) -> anyhow::Result<()> {
    novel_reader::rename_folder(folder_id, name).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 批量更新文件夹排序
#[frb(sync)]
pub fn batch_update_folder_orders(folder_ids: Vec<String>) -> anyhow::Result<()> {
    novel_reader::batch_update_folder_orders(folder_ids).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 删除文件夹及其内所有书籍
#[frb(sync)]
pub fn delete_folder_with_novels(folder_id: String) -> anyhow::Result<()> {
    novel_reader::delete_folder_with_novels(folder_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 书籍搜索结果
#[derive(Debug, Clone)]
pub struct NovelSearchResult {
    pub novel: NovelMetadata,
    pub match_count: usize,
}

fn convert_search_result(result: novel_reader::api::NovelSearchResult) -> NovelSearchResult {
    NovelSearchResult {
        novel: convert_metadata(result.novel),
        match_count: result.match_count,
    }
}

/// 搜索批次结果
#[derive(Debug, Clone)]
pub struct SearchBatchResult {
    pub results: Vec<NovelSearchResult>,
    pub completed: usize,
    pub total: usize,
    pub is_finished: bool,
}

fn convert_search_batch_result(result: novel_reader::api::SearchBatchResult) -> SearchBatchResult {
    SearchBatchResult {
        results: result
            .results
            .into_iter()
            .map(convert_search_result)
            .collect(),
        completed: result.completed,
        total: result.total,
        is_finished: result.is_finished,
    }
}

/// 取消搜索
#[frb(sync)]
pub fn cancel_search() -> anyhow::Result<()> {
    novel_reader::cancel_search().map_err(|e| anyhow::anyhow!(e))?;
    Ok(())
}

/// 在所有书籍中搜索关键词（批量搜索，支持进度反馈和取消）
/// `folder_id` 为空表示全书库搜索；指定文件夹时仅搜索该文件夹及子文件夹。
pub fn search_in_all_novels_batched(
    keyword: String,
    batch_size: usize,
    folder_id: Option<String>,
) -> anyhow::Result<Vec<SearchBatchResult>> {
    let results = novel_reader::search_in_all_novels_batched(keyword, batch_size, folder_id)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(results
        .into_iter()
        .map(convert_search_batch_result)
        .collect())
}

/// 在所有书籍中搜索关键词（批量搜索，性能优化）
pub fn search_in_all_novels(
    keyword: String,
    folder_id: Option<String>,
) -> anyhow::Result<Vec<NovelSearchResult>> {
    let results = novel_reader::search_in_all_novels(keyword, folder_id)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(results.into_iter().map(convert_search_result).collect())
}


/// 扫描批次结果
#[derive(Debug, Clone)]
pub struct ScanBatchResult {
    pub novels: Vec<NovelMetadata>,
    pub completed: usize,
    pub total: usize,
    pub is_finished: bool,
}

#[derive(Debug, Clone)]
pub struct KeywordRuleInput {
    pub keyword: String,
    pub tag: String,
}

#[derive(Debug, Clone)]
pub struct KeywordApplyBatchResult {
    pub completed: usize,
    pub total: usize,
    pub updated: usize,
    pub is_finished: bool,
}

fn convert_keyword_rule_input(rule: KeywordRuleInput) -> novel_reader::api::KeywordRuleInput {
    novel_reader::api::KeywordRuleInput {
        keyword: rule.keyword,
        tag: rule.tag,
    }
}

fn convert_keyword_apply_batch_result(
    result: novel_reader::api::KeywordApplyBatchResult,
) -> KeywordApplyBatchResult {
    KeywordApplyBatchResult {
        completed: result.completed,
        total: result.total,
        updated: result.updated,
        is_finished: result.is_finished,
    }
}

fn convert_scan_batch_result(result: novel_reader::api::ScanBatchResult) -> ScanBatchResult {
    ScanBatchResult {
        novels: result.novels.into_iter().map(convert_metadata).collect(),
        completed: result.completed,
        total: result.total,
        is_finished: result.is_finished,
    }
}

/// 批量扫描文件夹（分批返回结果，避免阻塞）
pub fn scan_novels_folder_batched(
    folder_path: String,
    batch_size: usize,
) -> anyhow::Result<Vec<ScanBatchResult>> {
    let results = novel_reader::scan_novels_folder_batched(folder_path, batch_size)
        .map_err(|e| anyhow::anyhow!(e))?;
    Ok(results.into_iter().map(convert_scan_batch_result).collect())
}

pub async fn organize_novels_by_source_path(
    file_paths: Vec<String>,
    scan_root: String,
    target_folder_id: Option<String>,
) -> anyhow::Result<Vec<String>> {
    tokio::task::spawn_blocking(move || {
        novel_reader::organize_novels_by_source_path(file_paths, scan_root, target_folder_id)
            .map_err(|error| anyhow::anyhow!(error))
    })
    .await
    .map_err(|error| anyhow::anyhow!(error))?
}

/// 对所有书籍分批应用关键词规则（Rust 并发执行，返回进度）
pub fn apply_keyword_rules_to_all_novels_batch(
    rules: Vec<KeywordRuleInput>,
    start: usize,
    batch_size: usize,
) -> anyhow::Result<KeywordApplyBatchResult> {
    let result = novel_reader::apply_keyword_rules_to_all_novels_batch(
        rules.into_iter().map(convert_keyword_rule_input).collect(),
        start,
        batch_size,
    )
    .map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_keyword_apply_batch_result(result))
}
// ─────────────────────────────────────────────────────────────────────────────
// 扩展书籍元数据操作
// ─────────────────────────────────────────────────────────────────────────────

/// 更新书籍封面（压缩后保存，异步执行避免阻塞 UI）
pub fn update_novel_cover(novel_id: String, image_path: String) -> anyhow::Result<()> {
    novel_reader::update_novel_cover(novel_id, image_path).map_err(|e| anyhow::anyhow!(e))
}

/// 更新书籍作者
#[frb(sync)]
pub fn update_novel_author(novel_id: String, author: String) -> anyhow::Result<()> {
    novel_reader::update_novel_author(novel_id, author).map_err(|e| anyhow::anyhow!(e))
}

/// 更新书籍备注
#[frb(sync)]
pub fn update_novel_notes(novel_id: String, notes: String) -> anyhow::Result<()> {
    novel_reader::update_novel_notes(novel_id, notes).map_err(|e| anyhow::anyhow!(e))
}

/// 批量更新书籍基本信息
#[frb(sync)]
pub fn update_novel_info(
    novel_id: String,
    title: Option<String>,
    author: Option<String>,
    notes: Option<String>,
    tags: Option<Vec<String>>,
) -> anyhow::Result<()> {
    novel_reader::update_novel_info(novel_id, title, author, notes, tags)
        .map_err(|e| anyhow::anyhow!(e))
}

/// 创建子文件夹
#[frb(sync)]
pub fn create_child_folder(name: String, parent_id: String) -> anyhow::Result<NovelFolder> {
    let folder =
        novel_reader::create_child_folder(name, parent_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(convert_folder(folder))
}

/// 获取子文件夹列表
#[frb(sync)]
pub fn get_child_folders(parent_id: String) -> anyhow::Result<Vec<NovelFolder>> {
    let folders = novel_reader::get_child_folders(parent_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(folders.into_iter().map(convert_folder).collect())
}

/// 添加书籍并关联到指定文件夹
#[frb(sync)]
pub fn add_novel_to_folder(
    file_paths: Vec<String>,
    folder_id: String,
) -> anyhow::Result<Vec<NovelMetadata>> {
    let novels =
        novel_reader::add_novel_to_folder(file_paths, folder_id).map_err(|e| anyhow::anyhow!(e))?;
    Ok(novels.into_iter().map(convert_metadata).collect())
}

/// 按需补生成书库文件夹的合成封面（缓存缺失时由客户端触发，异步执行不阻塞 UI）
pub fn ensure_novel_folder_covers(folder_ids: Vec<String>) -> anyhow::Result<()> {
    novel_reader::folder_cover::ensure_folder_covers(&folder_ids);
    Ok(())
}

/// 同步探测书籍本地封面缩略图是否就绪（只读 stat，不触发解码/生成）。
///
/// 返回当前源封面版本对应的缓存文件路径；缺失/版本过期/无封面返回 None。
/// 路径完全由 Rust 根据书库元数据派生，不接受客户端传路径。
#[frb(sync)]
pub fn ready_novel_cover_thumbnail_path(
    novel_id: String,
    width: u32,
) -> anyhow::Result<Option<String>> {
    novel_reader::cover_cache::ready_thumbnail_path(&novel_id, width)
        .map_err(|error| anyhow::anyhow!(error))
}

/// 封面缩略图生成并发上限：大书库滚动时一屏几十张同时解码会把 CPU 打满。
fn cover_thumbnail_semaphore() -> &'static std::sync::Arc<tokio::sync::Semaphore> {
    static SEMAPHORE: std::sync::OnceLock<std::sync::Arc<tokio::sync::Semaphore>> =
        std::sync::OnceLock::new();
    SEMAPHORE.get_or_init(|| std::sync::Arc::new(tokio::sync::Semaphore::new(4)))
}

/// 按需生成单本书的本地封面缩略图（解码/缩放放 spawn_blocking，限制并发）。
///
/// 返回生成后的缓存路径；无封面/源文件非法/生成失败返回 None（失败会负缓存）。
pub async fn ensure_novel_cover_thumbnail(
    novel_id: String,
    width: u32,
) -> anyhow::Result<Option<String>> {
    let semaphore = cover_thumbnail_semaphore().clone();
    let permit = semaphore
        .acquire_owned()
        .await
        .map_err(|error| anyhow::anyhow!("封面缩略图并发控制异常: {}", error))?;
    let generated = tokio::task::spawn_blocking(move || {
        let _permit = permit;
        novel_reader::cover_cache::ensure_thumbnail(&novel_id, width)
    })
    .await
    .map_err(|error| anyhow::anyhow!("封面缩略图生成任务失败: {}", error))?
    .map_err(|error| anyhow::anyhow!(error))?;
    Ok(generated.map(|p| p.to_string_lossy().into_owned()))
}

/// 批量按需生成封面缩略图（与单本同口径，整批在 spawn_blocking 中执行）。
pub async fn ensure_novel_cover_thumbnails(
    novel_ids: Vec<String>,
    width: u32,
) -> anyhow::Result<Vec<Option<String>>> {
    let semaphore = cover_thumbnail_semaphore().clone();
    let permit = semaphore
        .acquire_owned()
        .await
        .map_err(|error| anyhow::anyhow!("封面缩略图并发控制异常: {}", error))?;
    tokio::task::spawn_blocking(move || {
        let _permit = permit;
        let mut results = Vec::with_capacity(novel_ids.len());
        for novel_id in novel_ids {
            // 单本失败/非法 ID 不拖垮整批（调用方拿 None 回退源封面）
            match novel_reader::cover_cache::ensure_thumbnail(&novel_id, width) {
                Ok(path) => results.push(path.map(|p| p.to_string_lossy().into_owned())),
                Err(error) => {
                    sw_warn!("[cover-cache] 批量生成跳过非法请求: {}", error);
                    results.push(None);
                }
            }
        }
        Ok::<Vec<Option<String>>, anyhow::Error>(results)
    })
    .await
    .map_err(|error| anyhow::anyhow!("封面缩略图批量生成任务失败: {}", error))?
}

// ─────────────────────────────────────────────────────────────────────────────
// 书库标签管理与全库扫描
// ─────────────────────────────────────────────────────────────────────────────

/// 列出书库标签规则（返回规则 JSON 数组）
#[frb(sync)]
pub fn list_novel_tag_rules() -> anyhow::Result<String> {
    novel_reader::list_tag_rules_json().map_err(|e| anyhow::anyhow!(e))
}

/// 保存书库标签规则（新建或编辑，返回规则 JSON）
pub fn save_novel_tag_rule(rule_json: String) -> anyhow::Result<String> {
    novel_reader::save_tag_rule_json(&rule_json).map_err(|e| anyhow::anyhow!(e))
}

/// 删除书库标签规则并移除书籍上的同名标签（返回受影响书籍数）
pub fn delete_novel_tag_rule(rule_id: String) -> anyhow::Result<u32> {
    novel_reader::delete_tag_rule(&rule_id).map_err(|e| anyhow::anyhow!(e))
}

/// 启动全库标签扫描任务，立即返回任务状态 JSON
pub async fn start_novel_tag_scan(rule_id: String) -> anyhow::Result<String> {
    let status = novel_reader::start_tag_scan(rule_id)
        .await
        .map_err(|e| anyhow::anyhow!(e))?;
    serde_json::to_string(&status).map_err(|e| anyhow::anyhow!("序列化扫描状态失败: {e}"))
}

/// 查询标签扫描进度（job_id 为空时返回当前/最近任务；无任务返回 `null` JSON）
#[frb(sync)]
pub fn get_novel_tag_scan_status(job_id: Option<String>) -> anyhow::Result<String> {
    novel_reader::get_tag_scan_status_json(job_id).map_err(|e| anyhow::anyhow!(e))
}
