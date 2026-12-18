use std::fs::File;
use std::io::Read;
use std::path::Path;
use zip::ZipArchive;

use crate::book_disk_cache;

// ─── epub 图片资源查找与跨章缓存 ────────────────────────────────────────
//
// 三个目标：① 只读本章引用到的图片（不再整本扫描）；② 同名变体只存一份
// （旧实现每张图往 image_map 塞 4 个路径别名，等于把内存放大 4 倍）；
// ③ 跨章复用已编码的 base64，避免翻页时反复读 zip + 反复编码。

/// 跨章 base64 缓存的**全局**字节预算：所有书共享同一上界（不是每书各 32MiB），
/// 超出后按全局 LRU 跨书逐出最久未用条目，读 N 本书内存也不会超过该值。
pub(super) const IMAGE_CACHE_BUDGET_BYTES: usize = 32 * 1024 * 1024;

/// 同时保留的缓存键（书）数量上限：键含 mtime，书被替换/重导出即产生新键，
/// 超限时整队回收最久未用的书（含同一书的旧 mtime 版本），避免旧键永久滞留。
pub(super) const IMAGE_CACHE_MAX_KEYS: usize = 8;

/// 全局图片缓存。缓存键：epub 路径#mtime；books 每书一个队列（资源名, data URL），
/// order 记录跨书的全局 LRU 次序，total_bytes 增量维护总字节，逐出依据全局次序。
#[derive(Default)]
pub(super) struct ImageCache {
    pub(super) books: std::collections::HashMap<String, std::collections::VecDeque<(String, String)>>,
    pub(super) order: std::collections::VecDeque<(String, String)>,
    pub(super) total_bytes: usize,
}

impl ImageCache {
    /// 把 (书, 资源) 提到全局队首：命中与写入都刷新全局 LRU，跨书逐出才不误杀刚用过的图
    fn touch(&mut self, epub_key: &str, resource: &str) {
        if let Some(pos) = self
            .order
            .iter()
            .position(|(k, r)| k == epub_key && r == resource)
        {
            self.order.remove(pos);
        }
        self.order
            .push_front((epub_key.to_string(), resource.to_string()));
    }

    /// 整队回收一本书：旧 mtime 版本必须连键带图一起清掉，否则键集合只增不减
    fn drop_book(&mut self, epub_key: &str) {
        if let Some(queue) = self.books.remove(epub_key) {
            for (_, url) in &queue {
                self.total_bytes = self.total_bytes.saturating_sub(url.len());
            }
        }
        self.order.retain(|(k, _)| k != epub_key);
    }

    /// 全局总字节超预算时跨书逐出全局最久未用条目；队列空了的书连键一起移除
    fn evict_over_budget(&mut self) {
        while self.total_bytes > IMAGE_CACHE_BUDGET_BYTES {
            let Some((key, resource)) = self.order.pop_back() else {
                break;
            };
            if let Some(queue) = self.books.get_mut(&key) {
                if let Some(pos) = queue.iter().position(|(k, _)| k == &resource) {
                    if let Some((_, url)) = queue.remove(pos) {
                        self.total_bytes = self.total_bytes.saturating_sub(url.len());
                    }
                }
                if queue.is_empty() {
                    self.books.remove(&key);
                }
            }
        }
    }

    /// 键数超限时整队逐出最久未用的书（全局队尾条目所属的书）
    fn evict_overflow_keys(&mut self) {
        while self.books.len() > IMAGE_CACHE_MAX_KEYS {
            let Some((key, _)) = self.order.back().cloned() else {
                break;
            };
            self.drop_book(&key);
        }
    }
}

pub(super) fn image_cache() -> &'static std::sync::Mutex<ImageCache> {
    static CACHE: std::sync::OnceLock<std::sync::Mutex<ImageCache>> = std::sync::OnceLock::new();
    CACHE.get_or_init(|| std::sync::Mutex::new(ImageCache::default()))
}

/// 缓存键 = 路径 + mtime：同一路径的 epub 被替换/重导出后，
/// 旧 base64 就不能再用了，否则会把上一版书的图当成本版的图显示。
pub(super) fn epub_cache_key(path: &Path) -> String {
    let mtime = std::fs::metadata(path)
        .and_then(|m| m.modified())
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_millis())
        .unwrap_or(0);
    format!("{}#{}", path.to_string_lossy(), mtime)
}

/// 取缓存里的 data URL（命中即提到全局队首，淘汰发生在插入时）。
pub(super) fn cache_get(epub_key: &str, resource: &str) -> Option<String> {
    let mut cache = image_cache().lock().ok()?;
    let queue = cache.books.get_mut(epub_key)?;
    let pos = queue.iter().position(|(k, _)| k == resource)?;
    let entry = queue.remove(pos)?;
    let url = entry.1.clone();
    queue.push_front(entry);
    // 书内队首之外还要刷新全局次序，否则跨书逐出会把刚命中的图当最久未用杀掉
    cache.touch(epub_key, resource);
    Some(url)
}

/// 写入缓存并按**全局**预算跨书淘汰队尾；单张超出预算的图不缓存（仍会正常返回）。
pub(super) fn cache_put(epub_key: &str, resource: &str, url: String) {
    let size = url.len();
    if size > IMAGE_CACHE_BUDGET_BYTES {
        return;
    }
    let Ok(mut cache) = image_cache().lock() else {
        return;
    };
    // 同键同资源重复写入先摘旧值，避免总字节被重复计数
    if let Some(queue) = cache.books.get_mut(epub_key) {
        if let Some(pos) = queue.iter().position(|(k, _)| k == resource) {
            if let Some((_, old)) = queue.remove(pos) {
                cache.total_bytes = cache.total_bytes.saturating_sub(old.len());
            }
        }
    }
    cache
        .books
        .entry(epub_key.to_string())
        .or_default()
        .push_front((resource.to_string(), url));
    cache.total_bytes = cache.total_bytes.saturating_add(size);
    cache.touch(epub_key, resource);
    cache.evict_over_budget();
    cache.evict_overflow_keys();
}

/// 按 zip 条目名猜测图片 MIME。
pub(crate) fn guess_image_mime(name_lower: &str) -> &'static str {
    if name_lower.ends_with(".png") {
        "image/png"
    } else if name_lower.ends_with(".gif") {
        "image/gif"
    } else if name_lower.ends_with(".svg") {
        "image/svg+xml"
    } else if name_lower.ends_with(".webp") {
        "image/webp"
    } else {
        "image/jpeg"
    }
}

/// 缓存大图压缩后可能改变实际编码（PNG 条目被压成 JPEG），优先按文件魔数判定 MIME。
pub(crate) fn sniff_image_mime(name_lower: &str, bytes: &[u8]) -> &'static str {
    if bytes.starts_with(&[0xFF, 0xD8, 0xFF]) {
        return "image/jpeg";
    }
    if bytes.starts_with(&[0x89, b'P', b'N', b'G', 0x0D, 0x0A, 0x1A, 0x0A]) {
        return "image/png";
    }
    if bytes.starts_with(b"GIF8") {
        return "image/gif";
    }
    if bytes.len() >= 12 && &bytes[0..4] == b"RIFF" && &bytes[8..12] == b"WEBP" {
        return "image/webp";
    }
    guess_image_mime(name_lower)
}

pub(super) fn is_image_entry(name_lower: &str) -> bool {
    name_lower.ends_with(".jpg")
        || name_lower.ends_with(".jpeg")
        || name_lower.ends_with(".png")
        || name_lower.ends_with(".gif")
        || name_lower.ends_with(".svg")
        || name_lower.ends_with(".webp")
}

/// 把 HTML 里的 src 解析成 epub 内部的条目名候选（按优先级排列）。
///
/// src 相对**章节文件所在目录**；旧实现只按裸文件名匹配，遇到 A/ch1.xhtml 引用
/// ../images/a.png 这种布局会全靠「全书图片同名别名」蒙对，也可能张冠李戴。
pub(super) fn resource_candidates(chapter_path: Option<&Path>, src: &str) -> Vec<String> {
    let mut out: Vec<String> = Vec::new();
    let src = src.split('#').next().unwrap_or(src);
    let src = src.split('?').next().unwrap_or(src);

    if let Some(base) = chapter_path.and_then(|p| p.parent()) {
        // 逐段手工消解 "." 与 ".."，不依赖文件系统（条目名是 zip 内部虚拟路径）
        let mut parts: Vec<String> = base
            .components()
            .map(|c| c.as_os_str().to_string_lossy().into_owned())
            .filter(|s| !s.is_empty() && s != ".")
            .collect();
        let mut ok = true;
        for seg in src.split('/') {
            match seg {
                "" | "." => continue,
                ".." => {
                    // 越过 epub 根目录说明引用了包外资源，直接放弃这条候选
                    if parts.pop().is_none() {
                        ok = false;
                        break;
                    }
                }
                other => parts.push(other.to_string()),
            }
        }
        if ok && !parts.is_empty() {
            out.push(parts.join("/"));
        }
    }

    // 裸 src（去掉前导 ./ ../）
    out.push(src.trim_start_matches("./").trim_start_matches("../").to_string());
    // 仅文件名兜底
    if let Some(name) = src.rsplit(['/', '\\']).next() {
        out.push(name.to_string());
    }
    // 保序去重：候选是按优先级排的，排序会打乱「先精确路径、后裸文件名」的次序
    let mut seen = std::collections::HashSet::new();
    out.retain(|c| !c.is_empty() && seen.insert(c.clone()));
    out
}

/// basename（小写）→ zip 条目名 的兜底索引：只存名字不存数据，
/// 避免旧实现「全书图片 base64 + 4 个路径别名」的内存放大。
pub(super) type BasenameIndex = std::collections::HashMap<String, String>;

/// 一次性扫中央目录建 basename 索引（仅图片条目）；file_names 来自 HashMap 无序，
/// 同名条目按「路径更浅、再字典序更小」确定性择优，避免兜底命中随迭代顺序漂移而张冠李戴。
pub(super) fn build_basename_index(archive: &ZipArchive<File>) -> BasenameIndex {
    let mut index = BasenameIndex::new();
    for name in archive.file_names().filter_map(|n| n.ok()) {
        if !is_image_entry(&name.to_lowercase()) {
            continue;
        }
        // 条目名也可能含反斜杠（不规范打包），与 src 一样按两种分隔符取 basename
        if let Some(base) = name.rsplit(['/', '\\']).next() {
            let key = base.to_lowercase();
            let better = match index.get(&key) {
                Some(prev) => (name.matches('/').count(), &*name) < (prev.matches('/').count(), prev.as_str()),
                None => true,
            };
            if better {
                index.insert(key, name.into_owned());
            }
        }
    }
    index
}

/// 按单个候选名取图：先查缓存，再精确查中央目录，命中即编码并写缓存
pub(super) fn load_candidate_data_url(
    archive: &mut ZipArchive<File>,
    epub_key: &str,
    candidate: &str,
) -> Option<String> {
    if let Some(url) = cache_get(epub_key, candidate) {
        return Some(url);
    }
    // 中央目录里按名字精确查一次即可，不再遍历全部条目
    let Ok(mut entry) = archive.by_name(candidate) else {
        return None;
    };
    if entry.is_dir() {
        return None;
    }
    let name_lower = entry.name().ok()?.to_lowercase();
    if !is_image_entry(&name_lower) {
        return None;
    }
    let mut buffer = Vec::new();
    if entry.read_to_end(&mut buffer).is_err() || buffer.is_empty() {
        return None;
    }
    let base64_data = base64::Engine::encode(&base64::engine::general_purpose::STANDARD, &buffer);
    let url = format!("data:{};base64,{}", guess_image_mime(&name_lower), base64_data);
    cache_put(epub_key, candidate, url.clone());
    Some(url)
}

/// 解析 src 对应的 epub 内部图片条目名，不读图片字节。
pub(super) fn resolve_image_entry_name(
    archive: &mut ZipArchive<File>,
    chapter_path: Option<&Path>,
    src: &str,
    basename_index: &mut Option<BasenameIndex>,
) -> Option<String> {
    for candidate in resource_candidates(chapter_path, src) {
        let candidate_lower = candidate.to_lowercase();
        if !is_image_entry(&candidate_lower) {
            continue;
        }
        if let Ok(entry) = archive.by_name(&candidate) {
            if !entry.is_dir() {
                return Some(candidate);
            }
        }
    }
    let plain = src.split('#').next().unwrap_or(src);
    let plain = plain.split('?').next().unwrap_or(plain);
    let basename = plain.rsplit(['/', '\\']).next()?.to_lowercase();
    if basename.is_empty() {
        return None;
    }
    if basename_index.is_none() {
        *basename_index = Some(build_basename_index(archive));
    }
    basename_index.as_ref()?.get(&basename).cloned()
}

/// 读取 src 对应图片并编码成 data URL；找不到返回 None。
/// basename_index 由调用方按章持有：精确候选全 miss 时才建一次，供同章多张图复用。
pub(super) fn load_image_data_url(
    archive: &mut ZipArchive<File>,
    epub_key: &str,
    chapter_path: Option<&Path>,
    src: &str,
    basename_index: &mut Option<BasenameIndex>,
) -> Option<String> {
    // 候选优先级不变：先按章节路径精确解析，再裸 src / 文件名
    for candidate in resource_candidates(chapter_path, src) {
        if let Some(url) = load_candidate_data_url(archive, epub_key, &candidate) {
            return Some(url);
        }
    }
    // 精确候选全 miss（chapter_path 缺失、../ 越界、反斜杠 src）且图在子目录时，
    // 按 basename 查索引兜底命中任意目录下的同名条目，否则这些插图本会静默丢图
    let plain = src.split('#').next().unwrap_or(src);
    let plain = plain.split('?').next().unwrap_or(plain);
    let basename = plain.rsplit(['/', '\\']).next()?.to_lowercase();
    if basename.is_empty() {
        return None;
    }
    if basename_index.is_none() {
        *basename_index = Some(build_basename_index(archive));
    }
    let entry_name = basename_index.as_ref()?.get(&basename)?;
    load_candidate_data_url(archive, epub_key, entry_name)
}

// ─── 单本书磁盘缓存读取（10 分钟 TTL） ─────────────────────────────────────

fn cache_basename_index(names: &[String]) -> BasenameIndex {
    let mut index = BasenameIndex::new();
    for name in names {
        if !is_image_entry(&name.to_lowercase()) {
            continue;
        }
        if let Some(base) = name.rsplit(['/', '\\']).next() {
            let key = base.to_lowercase();
            let better = match index.get(&key) {
                Some(prev) => {
                    (name.matches('/').count(), name.as_str())
                        < (prev.matches('/').count(), prev.as_str())
                }
                None => true,
            };
            if better {
                index.insert(key, name.clone());
            }
        }
    }
    index
}

fn resolve_entry_from_cache(
    cache_dir: &Path,
    names: &std::collections::HashSet<String>,
    chapter_path: Option<&Path>,
    src: &str,
    basename_index: &mut Option<BasenameIndex>,
) -> Option<String> {
    for candidate in resource_candidates(chapter_path, src) {
        if is_image_entry(&candidate.to_lowercase()) && names.contains(&candidate) {
            return Some(candidate);
        }
    }
    let plain = src.split('#').next().unwrap_or(src);
    let plain = plain.split('?').next().unwrap_or(plain);
    let basename = plain.rsplit(['/', '\\']).next()?.to_lowercase();
    if basename.is_empty() {
        return None;
    }
    if basename_index.is_none() {
        let name_list: Vec<String> = names.iter().cloned().collect();
        *basename_index = Some(cache_basename_index(&name_list));
    }
    let entry = basename_index.as_ref()?.get(&basename)?.clone();
    if book_disk_cache::read_cached_entry(cache_dir, &entry).is_some() {
        Some(entry)
    } else {
        None
    }
}

fn replace_img_srcs_with_resolver<F>(html: &str, mut resolve: F) -> String
where
    F: FnMut(&str) -> Option<String>,
{
    static IMG_TAG: std::sync::OnceLock<regex::Regex> = std::sync::OnceLock::new();
    let img_regex = IMG_TAG.get_or_init(|| {
        regex::Regex::new(r#"<img[^>]*src\s*=\s*["']([^"']+)["'][^>]*>"#).unwrap()
    });
    let mut wanted: Vec<String> = Vec::new();
    for caps in img_regex.captures_iter(html) {
        let src = caps[1].to_string();
        if !wanted.contains(&src) {
            wanted.push(src);
        }
    }
    if wanted.is_empty() {
        return html.to_string();
    }
    let mut resolved: std::collections::HashMap<String, String> = std::collections::HashMap::new();
    for src in &wanted {
        if let Some(value) = resolve(src) {
            resolved.insert(src.clone(), value);
        }
    }
    if resolved.is_empty() {
        return html.to_string();
    }
    img_regex
        .replace_all(html, |caps: &regex::Captures| {
            let full_tag = &caps[0];
            let original_src = &caps[1];
            let Some(value) = resolved.get(original_src) else {
                return full_tag.to_string();
            };
            if full_tag.contains(&format!("src=\"{}\"", original_src)) {
                full_tag.replace(
                    &format!("src=\"{}\"", original_src),
                    &format!("src=\"{}\"", value),
                )
            } else if full_tag.contains(&format!("src='{}'", original_src)) {
                full_tag.replace(
                    &format!("src='{}'", original_src),
                    &format!("src='{}'", value),
                )
            } else {
                full_tag.to_string()
            }
        })
        .to_string()
}

fn load_data_url_from_cache(
    cache_dir: &Path,
    epub_key: &str,
    entry_name: &str,
) -> Option<String> {
    if let Some(url) = cache_get(epub_key, entry_name) {
        return Some(url);
    }
    let bytes = book_disk_cache::read_cached_entry(cache_dir, entry_name)?;
    if bytes.is_empty() {
        return None;
    }
    let name_lower = entry_name.to_lowercase();
    if !is_image_entry(&name_lower) {
        return None;
    }
    let base64_data = base64::Engine::encode(&base64::engine::general_purpose::STANDARD, &bytes);
    let url = format!(
        "data:{};base64,{}",
        sniff_image_mime(&name_lower, &bytes),
        base64_data
    );
    cache_put(epub_key, entry_name, url.clone());
    Some(url)
}

/// 从单本书磁盘缓存组装章节：读已解压章节 HTML/CSS，并按模式处理图片。
pub(super) fn get_chapter_content_from_cache(
    cache_dir: &Path,
    epub_key: &str,
    spine_index: usize,
    embed_images: bool,
) -> Option<String> {
    let spine_paths = book_disk_cache::read_spine_paths(cache_dir)?;
    let chapter_path = spine_paths.get(&spine_index)?.clone();
    let raw_bytes = book_disk_cache::read_cached_entry(cache_dir, &chapter_path)?;
    let mut content = super::parser_epub::EpubParser::decode_chapter_bytes_owned(raw_bytes);
    let css = book_disk_cache::read_cached_styles(cache_dir);
    if !css.is_empty() {
        content = super::parser_epub::EpubParser::inline_css_styles(&content, &css);
    }
    let names: std::collections::HashSet<String> =
        book_disk_cache::read_entry_names(cache_dir).into_iter().collect();
    let chapter_path_buf = std::path::PathBuf::from(&chapter_path);
    let chapter_path = Some(chapter_path_buf.as_path());
    let mut basename_index: Option<BasenameIndex> = None;
    if embed_images {
        content = replace_img_srcs_with_resolver(&content, |src| {
            let entry =
                resolve_entry_from_cache(cache_dir, &names, chapter_path, src, &mut basename_index)?;
            load_data_url_from_cache(cache_dir, epub_key, &entry)
        });
    } else {
        content = replace_img_srcs_with_resolver(&content, |src| {
            resolve_entry_from_cache(cache_dir, &names, chapter_path, src, &mut basename_index)
        });
    }
    Some(content)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn sniff_image_mime_prefers_magic_bytes_over_extension() {
        // 缓存压缩后 .png 条目里可能是 JPEG 数据
        assert_eq!(sniff_image_mime("cover.png", &[0xFF, 0xD8, 0xFF, 0xE0]), "image/jpeg");
        assert_eq!(sniff_image_mime("cover.jpg", b"\x89PNG\r\n\x1a\nrest"), "image/png");
        // 测试占位/无法识别时回退扩展名
        assert_eq!(sniff_image_mime("cover.png", b"PNG-PAYLOAD"), "image/png");
        assert_eq!(sniff_image_mime("cover.gif", b"GIF89a..."), "image/gif");
    }
}
