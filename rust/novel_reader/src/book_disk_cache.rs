//! 单本书阅读磁盘缓存（10 分钟滑动 TTL）。
//!
//! 阅读/打开一本书时后台把 EPUB 安全解压到应用数据目录下的缓存目录，并保留
//! 章节路径与 CSS；全文搜索文本、远程章节 HTML 与图片也都落在这里。目录按
//! 「路径 + mtime + 大小」区分版本，最后一次访问超过 10 分钟后自动回收。

use std::collections::{HashMap, HashSet};
use std::fs::{self, File};
use std::io::Read;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime};

/// 单本书缓存保留时长：最后一次访问后 10 分钟回收。
pub(crate) const BOOK_CACHE_TTL_SECS: u64 = 600;
const MAX_ENTRY_BYTES: u64 = 64 * 1024 * 1024;
const MAX_TOTAL_EXTRACT_BYTES: u64 = 1024 * 1024 * 1024;
const KEY_LOCK_SHARDS: usize = 32;

static EXTRACT_IN_FLIGHT: OnceLock<Mutex<HashSet<String>>> = OnceLock::new();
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

/// 仅在完整解压重写就绪（`.ok` 存在）时返回缓存目录并刷新访问时间。
pub(crate) fn ready_cache_dir(path: &Path) -> Option<PathBuf> {
    let dir = cache_dir_for_path(path)?;
    if dir.join(".ok").is_file() {
        touch_dir(&dir);
        Some(dir)
    } else {
        None
    }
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

/// 把字节写入已解压条目（图片按需缓存等场景）。
pub(crate) fn write_cached_entry(dir: &Path, entry: &str, bytes: &[u8]) -> Option<PathBuf> {
    let path = entry_path(dir, entry)?;
    if let Some(parent) = path.parent() {
        fs::create_dir_all(parent).ok()?;
    }
    fs::write(&path, bytes).ok()?;
    touch_dir(dir);
    Some(path)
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
    if dir.join(".ok").is_file() {
        touch_dir(&dir);
        return;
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
            let _ = build_epub_cache(&owned_path);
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
    if dir.join(".ok").is_file() {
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
            fs::write(&dest, &buffer).map_err(|e| e.to_string())?;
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
    fs::write(tmp.join(".ok"), b"").map_err(|e| e.to_string())?;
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
            read_spine_paths(&cache_dir).unwrap().get(&0).map(String::as_str),
            Some("OEBPS/ch1.xhtml")
        );
        assert_eq!(read_cached_entry(&cache_dir, "OEBPS/img/a.png").unwrap(), b"PNGDATA");
        assert!(read_cached_styles(&cache_dir).contains("color:red"));
        assert!(!cache_dir.join("entries").join("escape.txt").exists());
        assert!(sanitize_zip_entry("../escape.txt").is_none());
        assert!(sanitize_zip_entry("/abs/path.png").is_none());

        // 把访问时间改成 11 分钟前，清理应回收该缓存目录
        let old = SystemTime::now() - Duration::from_secs(BOOK_CACHE_TTL_SECS + 60);
        let access = File::options().write(true).open(cache_dir.join(".access")).unwrap();
        access.set_modified(old).unwrap();
        cleanup_expired();
        assert!(!cache_dir.exists(), "超过 10 分钟未访问的缓存应被回收");

        let _ = fs::remove_dir_all(&dir);
    }
}
