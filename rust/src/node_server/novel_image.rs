use novel_reader::api as novel_api;
use std::path::Path;

/// 封面读取失败类别（语义与 media_handler::MediaPathError 同一套路，映射各自处理）。
#[derive(Debug, PartialEq, Eq)]
pub enum NovelCoverError {
    /// 缺 novel_id 参数 → 400
    MissingId,
    /// 请求参数非法（如 EPUB 图片资源为空）→ 400
    BadRequest,
    /// 库中无此书 → 404
    NotFound,
    /// 书存在但没有封面（字段为空/文件缺失）→ 404
    NoCover,
}

impl NovelCoverError {
    pub fn message(&self) -> String {
        match self {
            NovelCoverError::MissingId => "missing novel_id".to_string(),
            NovelCoverError::BadRequest => "invalid request".to_string(),
            NovelCoverError::NotFound => "novel not found".to_string(),
            NovelCoverError::NoCover => "no cover available".to_string(),
        }
    }
}

/// 读取 EPUB 章节图片字节（GET /node/novel_epub_image 的实现体）。
///
/// 只按 novel_id 反查已入库 EPUB，`resource` 作为 zip 条目名精确查找，不透传到
/// 文件系统，避免路径穿越；返回原始图片字节供客户端按需渲染/缓存。
pub fn read_novel_epub_image_bytes(
    novel_id: &str,
    resource: &str,
) -> Result<(Vec<u8>, String), NovelCoverError> {
    if novel_id.is_empty() {
        return Err(NovelCoverError::MissingId);
    }
    if resource.is_empty() {
        return Err(NovelCoverError::BadRequest);
    }
    let novel = novel_api::get_novel_by_id(novel_id)
        .map_err(|_| NovelCoverError::NotFound)?
        .ok_or(NovelCoverError::NotFound)?;
    let is_epub = Path::new(&novel.file_path)
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("epub"))
        .unwrap_or(false);
    if !is_epub {
        return Err(NovelCoverError::NotFound);
    }
    novel_reader::parser::EpubParser::read_image_resource_bytes(&novel.file_path, resource)
        .map_err(|_| NovelCoverError::NotFound)
}
