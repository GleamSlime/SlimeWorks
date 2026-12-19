//! 书库缓存书籍离线详情 FFI 接口（独立文件避免生成绑定超过文件规模上限）。

/// 解析本地缓存书籍文件的详情 JSON（离线缓存书籍使用，不依赖本地书库记录）。
pub async fn get_cached_novel_details(
    novel_id: String,
    file_path: String,
    format: String,
) -> Result<String, String> {
    novel_reader::api::get_cached_novel_details(novel_id, file_path, format)
}
