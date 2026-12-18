//! 书籍封面缩略图磁盘缓存。
//!
//! 本地书库封面原图可能很大（用户自定义封面最大 400x600，但扫描导入的封面
//! 可能直接指向大图），列表/首页/历史/搜索反复解码原图既占内存又慢。这里在
//! 应用数据目录下维护一份按「书籍 ID + 源封面版本 + 宽度」命名的 JPEG 缩略图：
//!
//! `<app_data>/novel_covers/.SlimeWorks/<分片>/<novel_id>_<sourceVersion>_w<width>.jpg`
//!
//! 关键约束：
//! - `novel_id` / 版本号 / 宽度都会拼进路径，必须严格校验，禁止路径穿越；
//! - 缓存根目录和分片目录都拒绝符号链接，源封面本身是符号链接也直接拒绝；
//! - 先写同目录唯一临时文件再原子 rename，写一半被杀不会留下坏图；
//! - 按容量 + LRU（最近访问优先保留）+ TTL 定期清理，删书/清空书库立即清理；
//! - 生成失败写负缓存，同一源版本不反复解码。

use image::codecs::jpeg::JpegEncoder;
use slime_logger::sw_warn;
use std::collections::HashMap;
use std::fs::{self, OpenOptions};
use std::io::Write;
use std::path::{Path, PathBuf};
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Mutex, OnceLock};
use std::time::{Duration, SystemTime, UNIX_EPOCH};

/// 封面缓存根目录名（位于应用数据目录下）。
pub const COVER_CACHE_DIR_NAME: &str = "novel_covers";
/// 隐藏缓存子目录名，保持与仓库 `.SlimeWorks` 约定一致。
pub const COVER_CACHE_HIDDEN_DIR: &str = ".SlimeWorks";
/// 缩略图宽度上限：客户端列表 240 / 详情 480，留出高 DPR 余量后封顶 1024。
pub const MAX_COVER_WIDTH: u32 = 1024;
/// 本地封面缩略图磁盘缓存容量上限（约 768MB，处于 512MB~1GB 建议区间）。
pub const COVER_CACHE_MAX_BYTES: u64 = 768 * 1024 * 1024;
/// 缓存条目最长保留 30 天未访问。
pub const COVER_CACHE_TTL: Duration = Duration::from_secs(30 * 24 * 60 * 60);
/// JPEG 质量：列表缩略图兼顾体积与清晰度。
const JPEG_QUALITY: u8 = 82;
/// 每写入若干张顺带做一次配额/TTL 清理，避免每次写都全盘扫描。
const PRUNE_EVERY_WRITES: u64 = 32;
/// 源封面大小上限，防止异常文件把解码内存打爆（与节点接口 20MB 上限同量级）。
const MAX_SOURCE_COVER_BYTES: u64 = 64 * 1024 * 1024;

/// 缓存访问时钟：命中时记录递增序号，作为内存侧 LRU 依据。
static ACCESS_CLOCK: AtomicU64 = AtomicU64::new(1);
static ACCESS_MAP: OnceLock<Mutex<HashMap<PathBuf, u64>>> = OnceLock::new();
/// 写次数计数：按固定间隔触发清理。
static WRITE_COUNTER: AtomicU64 = AtomicU64::new(0);
/// 生成失败负缓存：`novel_id|width` → 源封面版本。
static NEGATIVE_CACHE: OnceLock<Mutex<HashMap<String, String>>> = OnceLock::new();

fn access_map() -> &'static Mutex<HashMap<PathBuf, u64>> {
    ACCESS_MAP.get_or_init(|| Mutex::new(HashMap::new()))
}

fn negative_cache() -> &'static Mutex<HashMap<String, String>> {
    NEGATIVE_CACHE.get_or_init(|| Mutex::new(HashMap::new()))
}

/// 与 `update_novel_cover` 共用的 ID 校验：只允许安全字符，防止路径穿越。
pub fn is_safe_novel_id(novel_id: &str) -> bool {
    !novel_id.is_empty()
        && novel_id.len() <= 128
        && novel_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

/// 版本号/令牌只允许安全字符（本地版本形如 `mtime_ns-size`）。
fn is_safe_cache_token(token: &str) -> bool {
    !token.is_empty()
        && token.len() <= 128
        && token
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
}

/// 宽度归一：0 表示不生成缩略图；正数夹紧到上限，防止请求超大图拖死节点/客户端。
pub fn clamp_cover_width(width: u32) -> u32 {
    if width == 0 {
        0
    } else {
        width.min(MAX_COVER_WIDTH)
    }
}

/// 封面文件版本号：`mtime_ns-size`。
///
/// 无封面、文件不存在、非普通文件或符号链接一律返回 None；符号链接不跟随，
/// 避免缓存把外部目标文件纳入版本/读取链路。
pub fn cover_version(cover_path: Option<&str>) -> Option<String> {
    let raw = cover_path?.trim();
    if raw.is_empty() {
        return None;
    }
    let meta = fs::symlink_metadata(raw).ok()?;
    // symlink_metadata：符号链接的 file_type 不是 file，直接拒绝
    if !meta.file_type().is_file() || meta.len() == 0 {
        return None;
    }
    let modified = meta.modified().ok()?;
    let duration = modified.duration_since(UNIX_EPOCH).ok()?;
    Some(format!("{}-{}", duration.as_nanos() as i64, meta.len()))
}

/// 分片名：FNV-1a 哈希取低 8 位，稳定且不泄露书名/路径。
pub fn shard_name(novel_id: &str) -> String {
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in novel_id.as_bytes() {
        hash ^= *byte as u64;
        hash = hash.wrapping_mul(0x1000_0000_01b3);
    }
    format!("{:02x}", hash & 0xff)
}

/// 本地封面缓存根目录：`<app_data>/novel_covers/.SlimeWorks`。
pub fn cache_root() -> PathBuf {
    crate::api::get_app_data_dir()
        .join(COVER_CACHE_DIR_NAME)
        .join(COVER_CACHE_HIDDEN_DIR)
}

/// 在指定缓存根目录下派生缩略图路径（测试用可注入 root）。
pub fn thumbnail_path_in_root(
    root: &Path,
    novel_id: &str,
    source_version: &str,
    width: u32,
) -> Option<PathBuf> {
    let width = clamp_cover_width(width);
    if width == 0 || !is_safe_novel_id(novel_id) || !is_safe_cache_token(source_version) {
        return None;
    }
    Some(root.join(shard_name(novel_id)).join(format!(
        "{}_{}_w{}.jpg",
        novel_id, source_version, width
    )))
}

/// 本地封面缩略图路径（Rust 受控派生，不接受客户端任意路径）。
pub fn thumbnail_path(novel_id: &str, source_version: &str, width: u32) -> Option<PathBuf> {
    thumbnail_path_in_root(&cache_root(), novel_id, source_version, width)
}

/// 确保目录存在且路径上不是符号链接。
fn ensure_real_dir(dir: &Path) -> std::io::Result<()> {
    if let Ok(meta) = fs::symlink_metadata(dir) {
        if meta.file_type().is_symlink() || !meta.is_dir() {
            return Err(std::io::Error::new(
                std::io::ErrorKind::InvalidInput,
                "缓存目录不是普通目录（拒绝符号链接）",
            ));
        }
        return Ok(());
    }
    fs::create_dir_all(dir)?;
    // 创建后再检查一次，防止并发/预置软链
    let meta = fs::symlink_metadata(dir)?;
    if meta.file_type().is_symlink() || !meta.is_dir() {
        return Err(std::io::Error::new(
            std::io::ErrorKind::InvalidInput,
            "缓存目录不是普通目录（拒绝符号链接）",
        ));
    }
    Ok(())
}

/// 校验缓存文件：必须是普通文件（拒绝符号链接）、非空且看起来是完整 JPEG。
fn is_valid_cache_file(path: &Path) -> bool {
    let Ok(meta) = fs::symlink_metadata(path) else {
        return false;
    };
    if meta.file_type().is_symlink() || !meta.is_file() || meta.len() == 0 {
        // 符号链接不跟随、零字节残留删除后让本次重新生成
        if meta.file_type().is_symlink() {
            let _ = fs::remove_file(path);
        }
        return false;
    }
    let Ok(bytes) = fs::read(path) else {
        return false;
    };
    looks_like_jpeg(&bytes)
}

/// 判定字节是否为完整 JPEG（SOI 开头、尾部含 EOI）；与媒体节点缩略图同口径。
fn looks_like_jpeg(bytes: &[u8]) -> bool {
    if bytes.len() < 4 {
        return false;
    }
    let starts = bytes[0] == 0xFF && bytes[1] == 0xD8;
    let tail = &bytes[bytes.len().saturating_sub(16)..];
    let ends = tail.windows(2).any(|window| window == [0xFF, 0xD9]);
    starts && ends
}

fn touch_cache_file(path: &Path) {
    let tick = ACCESS_CLOCK.fetch_add(1, Ordering::Relaxed);
    let mut map = access_map().lock().unwrap_or_else(|e| e.into_inner());
    // 只记录访问过的路径，上限做一次粗清理，避免长进程无限增长
    if map.len() > 200_000 {
        map.clear();
    }
    map.insert(path.to_path_buf(), tick);
}

fn remove_from_access_map(path: &Path) {
    let mut map = access_map().lock().unwrap_or_else(|e| e.into_inner());
    map.remove(path);
}

/// 原子写缓存文件：同目录唯一临时文件 + rename，且拒绝目标/父目录符号链接。
fn write_cache_atomic(path: &Path, bytes: &[u8]) -> Result<(), String> {
    let Some(parent) = path.parent() else {
        return Err("缓存路径缺少父目录".to_string());
    };
    let root = cache_root();
    // 父目录必须是缓存根下的普通目录：先校验根，再逐层确保分片目录不是软链
    if parent != root {
        ensure_real_dir(&root).map_err(|e| format!("创建封面缓存目录失败: {}", e))?;
    }
    ensure_real_dir(parent).map_err(|e| format!("创建封面缓存分片目录失败: {}", e))?;

    // 目标本身若被预置为符号链接，直接拒绝（不跟随、不写入链接目标）
    if let Ok(meta) = fs::symlink_metadata(path) {
        if meta.file_type().is_symlink() || !meta.is_file() {
            return Err("封面缓存目标不是普通文件".to_string());
        }
    }

    let file_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| "缓存路径缺少文件名".to_string())?;
    static TEMP_SEQ: AtomicU64 = AtomicU64::new(0);
    let seq = TEMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let tmp_path = parent.join(format!(
        ".{}.{}.{}.tmp",
        file_name,
        std::process::id(),
        seq
    ));
    // create_new 避免临时文件名被预置软链/覆盖
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&tmp_path)
        .map_err(|e| format!("创建封面缓存临时文件失败: {}", e))?;
    if let Err(e) = file.write_all(bytes).and_then(|_| file.flush()) {
        drop(file);
        let _ = fs::remove_file(&tmp_path);
        return Err(format!("写入封面缓存临时文件失败: {}", e));
    }
    drop(file);
    if let Err(first_error) = fs::rename(&tmp_path, path) {
        #[cfg(target_os = "windows")]
        {
            if path.exists() {
                let _ = fs::remove_file(path);
                if fs::rename(&tmp_path, path).is_ok() {
                    return Ok(());
                }
            }
        }
        let _ = fs::remove_file(&tmp_path);
        return Err(format!("替换封面缓存文件失败: {}", first_error));
    }
    Ok(())
}

/// 负缓存查询：同一 `novel_id+width` 且源版本一致才判定为已失败。
fn negative_hit(novel_id: &str, width: u32, source_version: &str) -> bool {
    let key = format!("{}|{}", novel_id, width);
    let map = negative_cache().lock().unwrap_or_else(|e| e.into_inner());
    map.get(&key).map(String::as_str) == Some(source_version)
}

fn record_negative(novel_id: &str, width: u32, source_version: &str) {
    let key = format!("{}|{}", novel_id, width);
    let mut map = negative_cache().lock().unwrap_or_else(|e| e.into_inner());
    if map.len() > 8192 {
        map.clear();
    }
    map.insert(key, source_version.to_string());
}

fn clear_negative(novel_id: &str) {
    let prefix = format!("{}|", novel_id);
    let mut map = negative_cache().lock().unwrap_or_else(|e| e.into_inner());
    map.retain(|key, _| !key.starts_with(&prefix));
}

fn clear_access_for_novel(root: &Path, novel_id: &str) {
    let Some(shard) = thumbnail_path_in_root(root, novel_id, "1", 1)
        .and_then(|p| p.parent().map(Path::to_path_buf))
    else {
        return;
    };
    let mut map = access_map().lock().unwrap_or_else(|e| e.into_inner());
    let prefix = format!("{}_", novel_id);
    map.retain(|path, _| {
        path.parent() != Some(shard.as_path())
            || !path
                .file_name()
                .and_then(|n| n.to_str())
                .map(|n| n.starts_with(&prefix))
                .unwrap_or(false)
    });
}

/// 某本书是否存在当前版本可直接展示的缩略图（命中会刷新 LRU 访问记录）。
pub fn ready_thumbnail_path(novel_id: &str, width: u32) -> Result<Option<String>, String> {
    if !is_safe_novel_id(novel_id) {
        return Err(format!("非法的 novel_id: {}", novel_id));
    }
    let width = clamp_cover_width(width);
    if width == 0 {
        return Ok(None);
    }
    let Some(novel) = crate::api::get_novel_by_id(novel_id)? else {
        return Ok(None);
    };
    let Some(version) = cover_version(novel.cover_path.as_deref()) else {
        return Ok(None);
    };
    let Some(path) = thumbnail_path(novel_id, &version, width) else {
        return Ok(None);
    };
    if is_valid_cache_file(&path) {
        touch_cache_file(&path);
        Ok(Some(path.to_string_lossy().into_owned()))
    } else {
        Ok(None)
    }
}

/// 按需生成/返回本地封面缩略图（同步实现，调用方负责放进 spawn_blocking）。
///
/// 返回 Ok(None) 表示无封面、来源不合法（含符号链接）或生成失败（已记负缓存）。
pub fn ensure_thumbnail(novel_id: &str, width: u32) -> Result<Option<PathBuf>, String> {
    if !is_safe_novel_id(novel_id) {
        return Err(format!("非法的 novel_id: {}", novel_id));
    }
    let width = clamp_cover_width(width);
    if width == 0 {
        return Ok(None);
    }
    let Some(novel) = crate::api::get_novel_by_id(novel_id)? else {
        return Ok(None);
    };
    let Some(cover_path) = novel
        .cover_path
        .as_deref()
        .map(str::trim)
        .filter(|p| !p.is_empty())
    else {
        return Ok(None);
    };
    let Some(version) = cover_version(Some(cover_path)) else {
        return Ok(None);
    };
    if negative_hit(novel_id, width, &version) {
        return Ok(None);
    }
    let Some(path) = thumbnail_path(novel_id, &version, width) else {
        return Ok(None);
    };
    if is_valid_cache_file(&path) {
        touch_cache_file(&path);
        return Ok(Some(path));
    }

    // 源封面本身拒绝符号链接与非普通文件：不把外部链接目标读进缓存
    let Ok(meta) = fs::symlink_metadata(cover_path) else {
        record_negative(novel_id, width, &version);
        return Ok(None);
    };
    if meta.file_type().is_symlink() || !meta.is_file() || meta.len() > MAX_SOURCE_COVER_BYTES {
        record_negative(novel_id, width, &version);
        return Ok(None);
    }
    let Ok(source_bytes) = fs::read(cover_path) else {
        record_negative(novel_id, width, &version);
        return Ok(None);
    };
    let Ok(image) = image::load_from_memory(&source_bytes) else {
        record_negative(novel_id, width, &version);
        return Ok(None);
    };
    if image.width() == 0 || image.height() == 0 {
        record_negative(novel_id, width, &version);
        return Ok(None);
    }
    // 不放大：原图比目标档位窄时保持原宽，避免糊图
    let target_width = width.min(image.width()).max(1);
    let target_height = ((image.height() as f64) * (target_width as f64)
        / (image.width() as f64))
        .round()
        .max(1.0) as u32;
    let resized = image.thumbnail(target_width, target_height);
    let mut encoded = Vec::new();
    let mut encoder = JpegEncoder::new_with_quality(&mut encoded, JPEG_QUALITY);
    if encoder.encode_image(&resized).is_err() {
        record_negative(novel_id, width, &version);
        return Ok(None);
    }
    if let Err(error) = write_cache_atomic(&path, &encoded) {
        sw_warn!(
            "[cover-cache] 写入封面缩略图失败 | novel={} | path={} | err={}",
            novel_id,
            path.display(),
            error
        );
        return Ok(None);
    }
    touch_cache_file(&path);
    // 每写入若干张顺带清理一次（容量/TTL），不阻塞每张封面的热路径
    if WRITE_COUNTER
        .fetch_add(1, Ordering::Relaxed)
        .wrapping_add(1)
        % PRUNE_EVERY_WRITES
        == 0
    {
        let _ = prune_cover_cache();
    }
    Ok(Some(path))
}

/// 删除某本书的全部封面缩略图缓存（删书/换封面时调用）。
pub fn remove_novel_cover_cache(novel_id: &str) {
    if !is_safe_novel_id(novel_id) {
        return;
    }
    clear_negative(novel_id);
    let root = cache_root();
    remove_novel_cover_cache_in_root(&root, novel_id);
    clear_access_for_novel(&root, novel_id);
}

fn remove_novel_cover_cache_in_root(root: &Path, novel_id: &str) {
    let Some(shard) = thumbnail_path_in_root(root, novel_id, "1", 1).and_then(|p| p.parent().map(Path::to_path_buf)) else {
        return;
    };
    let Ok(entries) = fs::read_dir(&shard) else {
        return;
    };
    let prefix = format!("{}_", novel_id);
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if !name.starts_with(&prefix) || !name.ends_with(".jpg") {
            continue;
        }
        let path = entry.path();
        let is_file = fs::symlink_metadata(&path)
            .map(|m| !m.file_type().is_symlink() && m.is_file())
            .unwrap_or(false);
        if is_file {
            let _ = fs::remove_file(&path);
        }
    }
}

/// 清空全部封面缓存（清空书库时调用）。包含本地分片与客户端远程缓存目录。
pub fn clear_all_cover_caches() {
    if let Ok(mut map) = negative_cache().lock() {
        map.clear();
    }
    if let Ok(mut map) = access_map().lock() {
        map.clear();
    }
    let root = cache_root();
    if let Ok(meta) = fs::symlink_metadata(&root) {
        if meta.file_type().is_symlink() {
            // 只删软链本身，绝不递归跟随
            let _ = fs::remove_file(&root);
            return;
        }
    }
    let _ = fs::remove_dir_all(&root);
}

/// 清理缓存目录（纯函数便于测试）：按 TTL + 容量/LRU 删除过期与超配额条目。
///
/// 只扫描两位十六进制分片目录，不触碰客户端远程缓存子目录 `remote/`。
/// 返回（删除个数，清理后剩余字节数）。
pub fn prune_cache_with_limits(
    root: &Path,
    max_bytes: u64,
    max_age: Duration,
    now: SystemTime,
) -> (usize, u64) {
    struct Item {
        path: PathBuf,
        size: u64,
        priority: u128,
    }
    let Ok(entries) = fs::read_dir(root) else {
        return (0, 0);
    };
    let touched = access_map().lock().unwrap_or_else(|e| e.into_inner());
    let mut items: Vec<Item> = Vec::new();
    let mut removed = 0usize;
    for entry in entries.flatten() {
        let name = entry.file_name();
        let Some(name) = name.to_str() else { continue };
        if name.len() != 2 || !name.chars().all(|c| c.is_ascii_hexdigit()) {
            continue;
        }
        let shard = entry.path();
        let Ok(shard_meta) = fs::symlink_metadata(&shard) else {
            continue;
        };
        if shard_meta.file_type().is_symlink() || !shard_meta.is_dir() {
            continue;
        }
        let Ok(files) = fs::read_dir(&shard) else {
            continue;
        };
        for file in files.flatten() {
            let path = file.path();
            let Ok(meta) = fs::symlink_metadata(&path) else {
                continue;
            };
            if meta.file_type().is_symlink() || !meta.is_file() {
                continue;
            }
            let file_name = file.file_name();
            if !file_name
                .to_str()
                .map(|n| n.ends_with(".jpg"))
                .unwrap_or(false)
            {
                continue;
            }
            let mtime = meta.modified().ok();
            let age = mtime
                .and_then(|m| now.duration_since(m).ok())
                .unwrap_or_default();
            if age >= max_age {
                if fs::remove_file(&path).is_ok() {
                    removed += 1;
                }
                continue;
            }
            // LRU 优先用进程内访问序号，未访问过退化为 mtime 纳秒
            let mtime_ns = mtime
                .and_then(|m| m.duration_since(UNIX_EPOCH).ok())
                .map(|d| d.as_nanos())
                .unwrap_or(0);
            let priority = touched
                .get(&path)
                .map(|tick| (*tick as u128) << 96 | mtime_ns)
                .unwrap_or(mtime_ns);
            items.push(Item {
                path,
                size: meta.len(),
                priority,
            });
        }
    }
    drop(touched);
    let mut total: u64 = items.iter().map(|item| item.size).sum();
    if total > max_bytes {
        items.sort_by_key(|item| item.priority);
        for item in items {
            if total <= max_bytes {
                break;
            }
            if fs::remove_file(&item.path).is_ok() {
                removed += 1;
                total = total.saturating_sub(item.size);
                remove_from_access_map(&item.path);
            }
        }
    }
    (removed, total)
}

/// 使用生产配额/TTL 清理本地封面缓存。
pub fn prune_cover_cache() -> (usize, u64) {
    prune_cache_with_limits(
        &cache_root(),
        COVER_CACHE_MAX_BYTES,
        COVER_CACHE_TTL,
        SystemTime::now(),
    )
}

/// 清理完成后让测试可重置负缓存/访问表（仅测试使用）。
#[cfg(test)]
pub(crate) fn reset_runtime_state_for_tests() {
    if let Ok(mut map) = negative_cache().lock() {
        map.clear();
    }
    if let Ok(mut map) = access_map().lock() {
        map.clear();
    }
    WRITE_COUNTER.store(0, Ordering::Relaxed);
}

#[cfg(test)]
#[path = "cover_cache_tests.rs"]
mod tests;
