//! 单本书阅读磁盘缓存（30 分钟滑动 TTL）。
//!
//! 阅读/打开一本书时后台把 EPUB 安全解压到应用数据目录下的缓存目录，并保留
//! 章节路径与 CSS；全文搜索文本、章节元数据、远程章节 HTML 与图片也都落在这里。
//! 目录按「路径 + mtime + 大小」区分版本，最后一次访问超过 30 分钟后自动回收：
//! 10 分钟过短，用户隔十几分钟再搜一次整库时搜索文本缓存会被清理，重新回到逐本解压。

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime};

/// 单本书缓存保留时长：最后一次访问后 30 分钟回收。
pub(crate) const BOOK_CACHE_TTL_SECS: u64 = 1800;
/// 搜索文本缓存文件名（api_search_cache 与解压重建共用同一常量，避免重建时丢缓存）。
pub(crate) const SEARCH_TEXT_FILE: &str = "search_text.json";
/// EPUB 章节元数据缓存文件名（避免重开/翻页时整本重新解析）。
pub(crate) const CONTENT_META_FILE: &str = "content_meta.json";
const MAX_ENTRY_BYTES: u64 = 64 * 1024 * 1024;
const MAX_TOTAL_EXTRACT_BYTES: u64 = 1024 * 1024 * 1024;
const KEY_LOCK_SHARDS: usize = 32;

/// 缓存目录格式版本：升级后旧的未压缩缓存会重新解压生成。
const CACHE_FORMAT_VERSION: &str = "2";
/// 超过 1MB 的缓存图片会重新压缩，减少远程按需取图流量与内存解码开销。
const IMAGE_COMPRESS_THRESHOLD_BYTES: usize = 1024 * 1024;
const IMAGE_COMPRESS_MAX_EDGE: u32 = 2048;
const IMAGE_COMPRESS_JPEG_QUALITY: u8 = 82;

static EXTRACT_IN_FLIGHT: OnceLock<Mutex<HashSet<String>>> = OnceLock::new();
/// 解压失败过的缓存 key 与失败时间：避免坏 EPUB 在每次切章时重复全量解压。
static EXTRACT_FAILED: OnceLock<Mutex<HashMap<String, std::time::Instant>>> =
    OnceLock::new();
static KEY_LOCKS: OnceLock<Vec<Mutex<()>>> = OnceLock::new();
static LAST_CLEANUP: OnceLock<Mutex<Option<std::time::Instant>>> = OnceLock::new();
static TMP_SEQ: AtomicU64 = AtomicU64::new(0);

fn cache_root() -> PathBuf {
    crate::api::get_app_data_dir().join("novel_book_cache")
}

/// 按路径 + mtime + 大小生成稳定的缓存目录名。
pub(crate) fn key_for_path(path: &Path) -> Option<String> {
    let metadata = fs::metadata(path).ok()?;
    let mtime = metadata
        .modified()
        .ok()?
        .duration_since(SystemTime::UNIX_EPOCH)
        .ok()?
        .as_millis();
    let raw = format!("{}#{}#{}", path.to_string_lossy(), mtime, metadata.len());
    Some(format!("{:x}", md5::compute(raw.as_bytes())))
}

fn touch_dir(dir: &Path) {
    // 写入空文件刷新 mtime，表示最近一次使用
    let _ = fs::write(dir.join(".access"), b"");
}

fn last_access_time(dir: &Path) -> Option<SystemTime> {
    fs::metadata(dir.join(".access"))
        .and_then(|m| m.modified())
        .or_else(|_| fs::metadata(dir).and_then(|m| m.modified()))
        .ok()
}

/// 高频访问时最多每分钟扫描一次，避免每次查缓存都遍历整个根目录。
fn cleanup_expired_throttled() {
    let last = LAST_CLEANUP.get_or_init(|| Mutex::new(None));
    let mut guard = last.lock().unwrap_or_else(|e| e.into_inner());
    let should_clean = guard
        .map(|t| t.elapsed() > Duration::from_secs(60))
        .unwrap_or(true);
    if should_clean {
        *guard = Some(std::time::Instant::now());
        drop(guard);
        cleanup_expired();
    }
}

/// 清理超过 TTL 未访问的缓存目录（含残留临时目录）。
pub(crate) fn cleanup_expired() {
    let root = cache_root();
    let Ok(entries) = fs::read_dir(&root) else {
        return;
    };
    let now = SystemTime::now();
    for entry in entries.flatten() {
        let path = entry.path();
        if !path.is_dir() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        // 用户主动下载的书籍缓存放在 downloads/ 下，不受解压缓存 TTL 回收影响
        if name == "downloads" {
            continue;
        }
        if name.starts_with(".tmp-") {
            let expired = last_access_time(&path)
                .map(|t| {
                    now.duration_since(t).unwrap_or_default()
                        > Duration::from_secs(BOOK_CACHE_TTL_SECS)
                })
                .unwrap_or(false);
            if expired {
                let _ = fs::remove_dir_all(&path);
            }
            continue;
        }
        let expired = last_access_time(&path)
            .map(|t| now.duration_since(t).unwrap_or_default() > Duration::from_secs(BOOK_CACHE_TTL_SECS))
            .unwrap_or(false);
        if expired {
            let _ = fs::remove_dir_all(&path);
        }
    }
}

/// 创建或触达该书缓存目录（不要求已完成 EPUB 解压），供搜索文本等衍生缓存复用。
pub(crate) fn cache_dir_for_path(path: &Path) -> Option<PathBuf> {
    let key = key_for_path(path)?;
    let root = cache_root();
    if fs::create_dir_all(&root).is_err() {
        return None;
    }
    let dir = root.join(key);
    if fs::create_dir_all(&dir).is_err() {
        return None;
    }
    touch_dir(&dir);
    cleanup_expired_throttled();
    Some(dir)
}

fn is_cache_complete(dir: &Path) -> bool {
    dir.join(".ok").is_file()
        && fs::read_to_string(dir.join(".format"))
            .map(|value| value.trim() == CACHE_FORMAT_VERSION)
            .unwrap_or(false)
}

/// 仅在完整解压重写就绪（`.ok` 与当前格式版本存在）时返回缓存目录并刷新访问时间。
pub(crate) fn ready_cache_dir(path: &Path) -> Option<PathBuf> {
    let dir = cache_dir_for_path(path)?;
    if is_cache_complete(&dir) {
        touch_dir(&dir);
        Some(dir)
    } else {
        None
    }
}

/// 写回 EPUB 章节元数据（原子替换），使磁盘缓存就绪后重开/翻页无需整本重解析。
pub(crate) fn write_content_meta(path: &Path, content: &crate::types::NovelContent) {
    let Some(dir) = cache_dir_for_path(path) else {
        return;
    };
    let Ok(json) = serde_json::to_string(content) else {
        return;
    };
    let tmp = dir.join(format!(
        ".content_meta.{}.{}.tmp",
        std::process::id(),
        TMP_SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    if fs::write(&tmp, json).is_ok() {
        if fs::rename(&tmp, dir.join(CONTENT_META_FILE)).is_err() {
            let _ = fs::remove_file(&tmp);
        }
    } else {
        let _ = fs::remove_file(&tmp);
    }
}

/// 仅当 EPUB 解压缓存完整时读取章节元数据；损坏/旧格式返回 None 走正常解析。
pub(crate) fn read_content_meta(path: &Path) -> Option<crate::types::NovelContent> {
    let dir = ready_cache_dir(path)?;
    let text = fs::read_to_string(dir.join(CONTENT_META_FILE)).ok()?;
    serde_json::from_str(&text).ok()
}

/// 解析阶段先落盘 spine 路径映射：完整解压未就绪/失败时，按章读取仍可直接按路径取条目。
pub(crate) fn write_spine_paths(path: &Path, spine_paths: &[(usize, String)]) {
    let Some(dir) = cache_dir_for_path(path) else {
        return;
    };
    let mut spine_tsv = String::new();
    for (index, resource_path) in spine_paths {
        spine_tsv.push_str(&format!("{}\t{}\n", index, resource_path));
    }
    let tmp = dir.join(format!(
        ".spine_paths.{}.{}.tmp",
        std::process::id(),
        TMP_SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    if fs::write(&tmp, spine_tsv).is_ok() {
        if fs::rename(&tmp, dir.join("spine_paths.tsv")).is_err() {
            let _ = fs::remove_file(&tmp);
        }
    } else {
        let _ = fs::remove_file(&tmp);
    }
}

/// 即使完整解压缓存尚未完成，也允许按已落盘的 spine 映射快速取单章。
pub(crate) fn read_spine_paths_for_path(path: &Path) -> Option<HashMap<usize, String>> {
    let dir = cache_dir_for_path(path)?;
    read_spine_paths(&dir)
}

/// 读取 spine 下标 → epub 内部资源路径映射。
pub(crate) fn read_spine_paths(dir: &Path) -> Option<HashMap<usize, String>> {
    let text = fs::read_to_string(dir.join("spine_paths.tsv")).ok()?;
    let mut map = HashMap::new();
    for line in text.lines() {
        let (idx, path) = line.split_once('\t')?;
        let idx = idx.parse::<usize>().ok()?;
        map.insert(idx, path.to_string());
    }
    Some(map)
}

/// 读取已解压条目列表（原始 epub 内部路径）。
pub(crate) fn read_entry_names(dir: &Path) -> Vec<String> {
    fs::read_to_string(dir.join("entries.tsv"))
        .map(|text| {
            text.lines()
                .filter(|line| !line.is_empty())
                .map(str::to_string)
                .collect()
        })
        .unwrap_or_default()
}

/// 已解压条目对应的磁盘路径。
pub(crate) fn entry_path(dir: &Path, entry: &str) -> Option<PathBuf> {
    Some(dir.join("entries").join(sanitize_zip_entry(entry)?))
}

/// 读取已解压条目字节。
pub(crate) fn read_cached_entry(dir: &Path, entry: &str) -> Option<Vec<u8>> {
    fs::read(entry_path(dir, entry)?).ok()
}

/// 把字节写入已解压条目（图片按需缓存等场景）；大于阈值的图片顺手压缩。
pub(crate) fn write_cached_entry(dir: &Path, entry: &str, bytes: &[u8]) -> Option<PathBuf> {
    let path = entry_path(dir, entry)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).ok()?;
    }
    let compressed = compress_image_entry_bytes(entry, bytes);
    fs::write(&path, compressed.as_deref().unwrap_or(bytes)).ok()?;
    touch_dir(dir);
    Some(path)
}

/// 压缩单张大于 1MB 的缓存图片；保持原条目名，由读取端按文件魔数嗅探 MIME。
///
/// JPEG 与不透明 PNG 统一转为限制长边后的 JPEG；带透明通道的 PNG 走无损重编码；
/// 解码失败、动图/WebP/SVG 或压缩后没有变小时保留原图，避免损坏章节插图。
/// 除解压写入缓存外，未就绪时的按需取图也复用它，避免首次阅读返回未压缩原图。
pub(crate) fn compress_image_entry_bytes(entry: &str, bytes: &[u8]) -> Option<Vec<u8>> {
    if bytes.len() <= IMAGE_COMPRESS_THRESHOLD_BYTES {
        return None;
    }
    let lower = entry.to_lowercase();
    let is_jpeg = lower.ends_with(".jpg") || lower.ends_with(".jpeg");
    let is_png = lower.ends_with(".png");
    if !is_jpeg && !is_png {
        return None;
    }
    let image = image::load_from_memory(bytes).ok()?;
    let width = image.width();
    let height = image.height();
    if width == 0 || height == 0 {
        return None;
    }
    let resized = if width > IMAGE_COMPRESS_MAX_EDGE || height > IMAGE_COMPRESS_MAX_EDGE {
        image.resize(
            IMAGE_COMPRESS_MAX_EDGE,
            IMAGE_COMPRESS_MAX_EDGE,
            image::imageops::FilterType::Lanczos3,
        )
    } else {
        image
    };
    let encoded = if is_jpeg || !resized.color().has_alpha() {
        let rgb = resized.to_rgb8();
        let mut out = Vec::new();
        let mut encoder = image::codecs::jpeg::JpegEncoder::new_with_quality(
            &mut out,
            IMAGE_COMPRESS_JPEG_QUALITY,
        );
        encoder
            .encode_image(&image::DynamicImage::ImageRgb8(rgb))
            .ok()?;
        out
    } else {
        use image::ImageEncoder;
        let mut out = Vec::new();
        {
            let mut cursor = std::io::Cursor::new(&mut out);
            let encoder = image::codecs::png::PngEncoder::new_with_quality(
                &mut cursor,
                image::codecs::png::CompressionType::Best,
                image::codecs::png::FilterType::Adaptive,
            );
            encoder
                .write_image(
                    resized.as_bytes(),
                    resized.width(),
                    resized.height(),
                    resized.color().into(),
                )
                .ok()?;
        }
        out
    };
    if encoded.is_empty() || encoded.len() >= bytes.len() {
        None
    } else {
        Some(encoded)
    }
}

/// 合并后的 CSS 文本。
pub(crate) fn read_cached_styles(dir: &Path) -> String {
    fs::read_to_string(dir.join("styles.css")).unwrap_or_default()
}

/// 把 zip 条目名限制在缓存 entries 目录内：拒绝绝对路径、盘符、`..` 与控制字符。
pub(crate) fn sanitize_zip_entry(name: &str) -> Option<PathBuf> {
    let normalized = name.replace('\\', "/");
    if normalized.starts_with('/') {
        return None;
    }
    let mut out = PathBuf::new();
    for part in normalized.split('/') {
        if part.is_empty() || part == "." {
            continue;
        }
        if part == ".." || part.contains(':') || part.contains('\0') {
            return None;
        }
        out.push(part);
    }
    if out.as_os_str().is_empty() {
        None
    } else {
        Some(out)
    }
}

fn key_lock(key: &str) -> &'static Mutex<()> {
    // 固定分片锁：只限制同一本书的并发解压，不随书籍数量累积内存。
    let locks = KEY_LOCKS
        .get_or_init(|| (0..KEY_LOCK_SHARDS).map(|_| Mutex::new(())).collect());
    let hash = key.bytes().fold(0usize, |acc, b| {
        acc.wrapping_mul(31).wrapping_add(b as usize)
    });
    &locks[hash % KEY_LOCK_SHARDS]
}

fn in_flight() -> &'static Mutex<HashSet<String>> {
    EXTRACT_IN_FLIGHT.get_or_init(|| Mutex::new(HashSet::new()))
}

/// 打开/阅读一本书时后台解压到缓存目录；同一本书版本只触发一次。
pub(crate) fn prewarm_epub_cache_async(file_path: &str) {
    let path = Path::new(file_path);
    let is_epub = path
        .extension()
        .and_then(|ext| ext.to_str())
        .map(|ext| ext.eq_ignore_ascii_case("epub"))
        .unwrap_or(false);
    if !is_epub {
        return;
    }
    let Some(key) = key_for_path(path) else {
        return;
    };
    let dir = cache_root().join(&key);
    if is_cache_complete(&dir) {
        touch_dir(&dir);
        return;
    }
    {
        let failed = EXTRACT_FAILED.get_or_init(|| Mutex::new(HashMap::new()));
        if failed
            .lock()
            .ok()
            .and_then(|map| map.get(&key).copied())
            .is_some_and(|at| at.elapsed() < Duration::from_secs(300))
        {
            return;
        }
    }
    {
        let mut guard = in_flight().lock().unwrap_or_else(|e| e.into_inner());
        if !guard.insert(key.clone()) {
            return;
        }
    }
    let owned_path = path.to_path_buf();
    let thread_key = key.clone();
    let spawned = std::thread::Builder::new()
        .name("novel-cache-extract".to_string())
        .spawn(move || {
            let result = build_epub_cache(&owned_path);
            if result.is_ok() {
                if let Ok(mut failed) =
                    EXTRACT_FAILED.get_or_init(|| Mutex::new(HashMap::new())).lock()
                {
                    failed.remove(&thread_key);
                }
            } else if let Ok(mut failed) =
                EXTRACT_FAILED.get_or_init(|| Mutex::new(HashMap::new())).lock()
            {
                failed.insert(thread_key.clone(), std::time::Instant::now());
            }
            let mut guard = in_flight().lock().unwrap_or_else(|e| e.into_inner());
            guard.remove(&thread_key);
        });
    if spawned.is_err() {
        let mut guard = in_flight().lock().unwrap_or_else(|e| e.into_inner());
        guard.remove(&key);
    }
}

/// 同步构建 EPUB 缓存（测试与异步预热共用）。
pub(crate) fn build_epub_cache(path: &Path) -> Result<PathBuf, String> {
    let key = key_for_path(path).ok_or_else(|| "无法读取书籍元数据".to_string())?;
    let _guard = key_lock(&key).lock().map_err(|e| e.to_string())?;
    let root = cache_root();
    fs::create_dir_all(&root).map_err(|e| e.to_string())?;
    cleanup_expired();
    let dir = root.join(&key);
    if is_cache_complete(&dir) {
        touch_dir(&dir);
        return Ok(dir);
    }

    let doc = epub::doc::EpubDoc::new(path).map_err(|e| format!("打开 EPUB 失败: {:?}", e))?;
    let mut spine_paths: Vec<(usize, String)> = Vec::new();
    for (index, spine_item) in doc.spine.iter().enumerate() {
        let Some(resource) = doc.resources.get(spine_item.idref.as_str()) else {
            continue;
        };
        let mime = resource.mime.to_lowercase();
        if !mime.contains("html") && !mime.contains("xml") {
            continue;
        }
        let normalized = resource
            .path
            .to_string_lossy()
            .replace('\\', "/")
            .trim_start_matches("./")
            .trim_start_matches('/')
            .to_string();
        spine_paths.push((index, normalized));
    }
    drop(doc);

    let tmp = root.join(format!(
        ".tmp-{}-{}-{}",
        key,
        std::process::id(),
        TMP_SEQ.fetch_add(1, Ordering::Relaxed)
    ));
    fs::create_dir_all(tmp.join("entries")).map_err(|e| e.to_string())?;

    let extract_result: Result<(), String> = (|| {
        let mut archive =
            zip::ZipArchive::new(File::open(path).map_err(|e| e.to_string())?)
                .map_err(|e| e.to_string())?;
        let mut total_bytes = 0u64;
        let mut names: Vec<String> = Vec::new();
        for index in 0..archive.len() {
            let mut entry = archive.by_index(index).map_err(|e| e.to_string())?;
            if entry.is_dir() {
                continue;
            }
            let Ok(name) = entry.name() else {
                continue;
            };
            let name = name.to_string();
            let Some(rel) = sanitize_zip_entry(&name) else {
                continue;
            };
            let mut buffer = Vec::new();
            let mut limited = (&mut entry).take(MAX_ENTRY_BYTES + 1);
            limited.read_to_end(&mut buffer).map_err(|e| e.to_string())?;
            if buffer.len() as u64 > MAX_ENTRY_BYTES {
                continue;
            }
            total_bytes = total_bytes.saturating_add(buffer.len() as u64);
            if total_bytes > MAX_TOTAL_EXTRACT_BYTES {
                break;
            }
            let dest = tmp.join("entries").join(&rel);
            if let Some(parent) = dest.parent() {
                fs::create_dir_all(parent).map_err(|e| e.to_string())?;
            }
            // 大于 1MB 的插图在缓存目录内压缩，后续章节/按需图片都直接读压缩结果
            let to_write = compress_image_entry_bytes(&name, &buffer);
            fs::write(&dest, to_write.as_deref().unwrap_or(&buffer))
                .map_err(|e| e.to_string())?;
            names.push(name);
        }

        let mut spine_tsv = String::new();
        for (index, resource_path) in &spine_paths {
            spine_tsv.push_str(&format!("{}\t{}\n", index, resource_path));
        }
        fs::write(tmp.join("spine_paths.tsv"), spine_tsv).map_err(|e| e.to_string())?;
        fs::write(tmp.join("entries.tsv"), names.join("\n")).map_err(|e| e.to_string())?;

        let mut css = String::new();
        for name in &names {
            if !name.to_lowercase().ends_with(".css") {
                continue;
            }
            let Some(rel) = sanitize_zip_entry(name) else {
                continue;
            };
            if let Ok(text) = fs::read_to_string(tmp.join("entries").join(rel)) {
                if !text.trim().is_empty() {
                    css.push_str(&text);
                    css.push('\n');
                }
            }
        }
        fs::write(tmp.join("styles.css"), css).map_err(|e| e.to_string())?;
        Ok(())
    })();

    if let Err(err) = extract_result {
        let _ = fs::remove_dir_all(&tmp);
        return Err(err);
    }
    fs::write(tmp.join(".format"), CACHE_FORMAT_VERSION).map_err(|e| e.to_string())?;
    fs::write(tmp.join(".ok"), b"").map_err(|e| e.to_string())?;
    // 重建解压缓存时保留同版本书籍的搜索文本/章节元数据，避免打开一本书后
    // 之前刚落盘的 search_text.json 被整目录替换误删。
    for preserved in [CONTENT_META_FILE, SEARCH_TEXT_FILE] {
        let src = dir.join(preserved);
        if src.is_file() {
            let _ = fs::copy(&src, tmp.join(preserved));
        }
    }
    touch_dir(&tmp);
    if dir.exists() {
        let _ = fs::remove_dir_all(&dir);
    }
    fs::rename(&tmp, &dir).map_err(|e| e.to_string())?;
    touch_dir(&dir);
    Ok(dir)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::Write;

    fn make_epub(dir: &Path, name: &str) -> PathBuf {
        let file = File::create(dir.join(name)).unwrap();
        let mut zip = zip::ZipWriter::new(file);
        let options = zip::write::SimpleFileOptions::default();
        zip.start_file("mimetype", options).unwrap();
        zip.write_all(b"application/epub+zip").unwrap();
        zip.start_file("META-INF/container.xml", options).unwrap();
        zip.write_all(
            br#"<?xml version="1.0" encoding="UTF-8"?>
<container xmlns="urn:oasis:names:tc:opendocument:xmlns:container" version="1.0">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>"#,
        )
        .unwrap();
        zip.start_file("OEBPS/content.opf", options).unwrap();
        zip.write_all(
            r#"<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="2.0" unique-identifier="bookid">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:title>缓存测试</dc:title><dc:identifier id="bookid">urn:uuid:test</dc:identifier><dc:language>zh-CN</dc:language>
  </metadata>
  <manifest>
    <item id="c1" href="ch1.xhtml" media-type="application/xhtml+xml"/>
    <item id="css" href="style.css" media-type="text/css"/>
  </manifest>
  <spine><itemref idref="c1"/></spine>
</package>"#
                .as_bytes(),
        )
        .unwrap();
        zip.start_file("OEBPS/ch1.xhtml", options).unwrap();
        zip.write_all(b"<html><body><p>cache text</p><img src=\"img/a.png\"/></body></html>")
            .unwrap();
        zip.start_file("OEBPS/img/a.png", options).unwrap();
        zip.write_all(b"PNGDATA").unwrap();
        zip.start_file("OEBPS/style.css", options).unwrap();
        zip.write_all(b"p{color:red}").unwrap();
        zip.start_file("../escape.txt", options).unwrap();
        zip.write_all(b"bad").unwrap();
        zip.finish().unwrap();
        dir.join(name)
    }

    fn noisy_image_bytes(width: u32, height: u32, format: image::ImageFormat) -> Vec<u8> {
        let mut state = 0x1234_5678u32;
        let image = image::RgbImage::from_fn(width, height, |_, _| {
            state ^= state << 13;
            state ^= state >> 17;
            state ^= state << 5;
            image::Rgb([
                (state & 0xFF) as u8,
                ((state >> 8) & 0xFF) as u8,
                ((state >> 16) & 0xFF) as u8,
            ])
        });
        let mut out = Vec::new();
        if format == image::ImageFormat::Jpeg {
            use image::ImageEncoder;
            image::codecs::jpeg::JpegEncoder::new_with_quality(&mut out, 100)
                .write_image(
                    image.as_raw(),
                    width,
                    height,
                    image::ExtendedColorType::Rgb8,
                )
                .unwrap();
        } else {
            image
                .write_to(&mut std::io::Cursor::new(&mut out), format)
                .unwrap();
        }
        out
    }

    #[test]
    fn compresses_only_large_cache_images_and_keeps_format_valid() {
        // 小图与绘图格式不处理
        assert!(compress_image_entry_bytes("img/small.jpg", &[0u8; 1024]).is_none());
        assert!(compress_image_entry_bytes("img/a.svg", &vec![b'x'; 2 * 1024 * 1024]).is_none());

        // 大 JPEG：重编码后更小，仍是合法 JPEG
        let jpeg = noisy_image_bytes(1200, 1200, image::ImageFormat::Jpeg);
        assert!(jpeg.len() > IMAGE_COMPRESS_THRESHOLD_BYTES);
        let compressed = compress_image_entry_bytes("OEBPS/img/big.jpg", &jpeg)
            .expect("大 JPEG 应被压缩");
        assert!(compressed.len() < jpeg.len());
        assert!(compressed.starts_with(&[0xFF, 0xD8, 0xFF]));

        // 大不透明 PNG：转为 JPEG 写入缓存，由读取端魔数嗅探 MIME
        let png = noisy_image_bytes(800, 800, image::ImageFormat::Png);
        assert!(png.len() > IMAGE_COMPRESS_THRESHOLD_BYTES);
        let compressed_png = compress_image_entry_bytes("OEBPS/img/big.png", &png)
            .expect("大 PNG 应被压缩");
        assert!(compressed_png.len() < png.len());
        assert!(compressed_png.starts_with(&[0xFF, 0xD8, 0xFF]));
    }

    #[test]
    fn content_meta_round_trips_and_survives_cache_rebuild() {
        let dir = std::env::temp_dir().join(format!(
            "slime_book_cache_meta_test_{}_{}",
            std::process::id(),
            TMP_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&dir).unwrap();
        let path = make_epub(&dir, "meta.epub");

        // 先写入遇到过的搜索文本与章节元数据（此时 .ok 尚未生成）
        let cache_dir = cache_dir_for_path(&path).expect("应创建缓存目录");
        fs::write(cache_dir.join(SEARCH_TEXT_FILE), "[]").unwrap();
        let content = crate::types::NovelContent {
            novel_id: "meta-test".to_string(),
            chapters: vec![crate::types::NovelChapter {
                id: "meta-test_0::res::c1".to_string(),
                title: "第一章".to_string(),
                index: 0,
                content: None,
            }],
        };
        write_content_meta(&path, &content);

        let built = build_epub_cache(&path).expect("应成功构建缓存");
        assert!(
            built.join(SEARCH_TEXT_FILE).is_file(),
            "重建解压缓存时不得丢失已有 search_text.json"
        );
        let meta = read_content_meta(&path).expect("缓存完整后应读回章节元数据");
        assert_eq!(meta.novel_id, "meta-test");
        assert_eq!(meta.chapters.len(), 1);
        assert_eq!(meta.chapters[0].title, "第一章");

        let _ = fs::remove_dir_all(&built);
        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn build_epub_cache_extracts_entries_safely_and_cleans_expired() {
        let dir = std::env::temp_dir().join(format!(
            "slime_book_cache_test_{}_{}",
            std::process::id(),
            TMP_SEQ.fetch_add(1, Ordering::Relaxed)
        ));
        fs::create_dir_all(&dir).unwrap();
        let path = make_epub(&dir, "book.epub");

        let cache_dir = build_epub_cache(&path).expect("应成功构建缓存");
        assert!(cache_dir.join(".ok").is_file());
        assert_eq!(
            fs::read_to_string(cache_dir.join(".format")).unwrap().trim(),
            CACHE_FORMAT_VERSION
        );
        assert_eq!(
            read_spine_paths(&cache_dir).unwrap().get(&0).map(String::as_str),
            Some("OEBPS/ch1.xhtml")
        );
        assert_eq!(read_cached_entry(&cache_dir, "OEBPS/img/a.png").unwrap(), b"PNGDATA");
        assert!(read_cached_styles(&cache_dir).contains("color:red"));
        assert!(!cache_dir.join("entries").join("escape.txt").exists());
        assert!(sanitize_zip_entry("../escape.txt").is_none());
        assert!(sanitize_zip_entry("/abs/path.png").is_none());

        // 把访问时间改成超过 TTL 前，清理应回收该缓存目录
        let old = SystemTime::now() - Duration::from_secs(BOOK_CACHE_TTL_SECS + 60);
        let access = File::options().write(true).open(cache_dir.join(".access")).unwrap();
        access.set_modified(old).unwrap();
        cleanup_expired();
        assert!(!cache_dir.exists(), "超过滑动 TTL 未访问的缓存应被回收");

        let _ = fs::remove_dir_all(&dir);
    }
}
