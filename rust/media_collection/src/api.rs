use chrono::Utc;
use serde::{Deserialize, Serialize};
use slime_logger::{sw_debug, sw_info, sw_warn};
use std::collections::HashMap;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::{Arc, Condvar, Mutex, OnceLock, RwLock};

use crate::scanner::MediaFolderScanner;
use crate::types::{
    CoverReadiness, MediaCollection, MediaFolder, MediaItem, MediaKind, SmartFolder,
    SmartFolderFileType, SmartFolderRegexTarget,
};

// ── FFmpeg/FFprobe 可执行文件路径（由外部初始化时注入）───────────────────────
//
// 注册表本体在 db_module::ffmpeg（基础层共享）：music_player 抽内嵌封面同样要起
// ffmpeg，而与 media_collection 之间不能互相依赖（media_collection 依赖
// db_module，反向加边会成环）。各持一份注册表的后果是「Dart 侧只注册到其中
// 一份」，另一条链路仍按裸名去 PATH 里找，用户装了内置 ffmpeg 时静默失效。
// 这里只做转发，保持既有函数签名不变。

/// 注册 ffmpeg 可执行文件的绝对路径。
/// 必须在调用任何缩略图生成函数之前调用（通常在应用启动时由 api/ffmpeg.rs 注入）。
/// 可多次调用以更新路径（如 ffmpeg 下载完成后重新注册）。
pub fn register_ffmpeg_path(path: String) {
    db_module::ffmpeg::register_ffmpeg_path(path);
}

/// 注册 ffprobe 可执行文件的绝对路径。
pub fn register_ffprobe_path(path: String) {
    db_module::ffmpeg::register_ffprobe_path(path);
}

/// 获取已注册的 ffmpeg 路径，若未注册则回退到系统 PATH 中的 "ffmpeg"。
pub fn ffmpeg_cmd() -> String {
    db_module::ffmpeg::ffmpeg_cmd()
}

/// 获取已注册的 ffprobe 路径，若未注册则回退到系统 PATH 中的 "ffprobe"。
pub fn ffprobe_cmd() -> String {
    db_module::ffmpeg::ffprobe_cmd()
}

/// 全局 ffmpeg 子进程并发上限（由 Flutter 端通过 register_ffmpeg_concurrency 设置）。
/// 默认 8，所有启动 ffmpeg/ffprobe 的函数（ensure_cover_thumbnail / extract_video_scrub_frames 等）
/// 共享此信号量，确保同一时刻 ffmpeg 进程数不超过此值。
static FFMPEG_CONCURRENCY: std::sync::RwLock<usize> = std::sync::RwLock::new(8);

/// 并发信号量：计数器 + 条件变量。OnceLock 保证只初始化一次，
/// 内部 Mutex/Condvar 本身线程安全，无需外层 RwLock。
static THUMB_PERMITS: OnceLock<(Mutex<usize>, Condvar)> = OnceLock::new();

/// 注册 ffmpeg 子进程并发上限。由 Flutter 端 mediaPrefs.concurrency 调用。
pub fn register_ffmpeg_concurrency(limit: usize) {
    let effective = limit.max(1);
    let previous = max_concurrent_ffmpeg();
    if previous == effective {
        // 每次进媒体页 Dart 都会重推一遍同一个值，照原样打点等于把同一条判定
        // 反复刷屏；值确实变了才值得记一笔。
        return;
    }
    sw_info!("[thumb-permit] 并发上限更新: {} → {}", previous, effective);
    if let Ok(mut guard) = FFMPEG_CONCURRENCY.write() {
        *guard = effective;
    }
    // 唤醒可能正在等待的线程，让它们用新的上限重新检查
    if let Some((_, cvar)) = THUMB_PERMITS.get() {
        cvar.notify_all();
    }
}

fn max_concurrent_ffmpeg() -> usize {
    FFMPEG_CONCURRENCY.read().map(|g| *g).unwrap_or(8)
}

fn acquire_thumb_permit() {
    let (lock, cvar) = THUMB_PERMITS.get_or_init(|| (Mutex::new(0), Condvar::new()));
    let guard = lock.lock().unwrap_or_else(|e| e.into_inner());
    let mut count = cvar
        .wait_while(guard, |c| *c >= max_concurrent_ffmpeg())
        .unwrap_or_else(|e| e.into_inner());
    *count += 1; // TODO(#53): 高频 acquire/release 日志降 DEBUG 或聚合。
    sw_info!(
        "[thumb-permit] acquired | current={}/{}",
        *count,
        max_concurrent_ffmpeg()
    );
}

fn release_thumb_permit() {
    if let Some((lock, cvar)) = THUMB_PERMITS.get() {
        let mut count = lock.lock().unwrap_or_else(|e| e.into_inner());
        *count = count.saturating_sub(1);
        sw_info!(
            "[thumb-permit] released | current={}/{}",
            *count,
            max_concurrent_ffmpeg()
        );
        cvar.notify_all();
    }
}

/// 节点出图的 ffmpeg 并发池，与本地生成（[FFMPEG_CONCURRENCY]）分开计数。
///
/// 本地那档是用户可调的「本地缩略图并发」（默认 5），用来保护本机交互体验；
/// 节点是服务端，吞吐优先，按 CPU 逻辑核数封顶。两条路径各占一个池：
/// 远程列表批量出图不会被客户端的本地设置限死在 5 路，
/// 本机浏览也不会被远程批量请求拖慢。
static NODE_THUMB_PERMITS: OnceLock<(Mutex<usize>, Condvar)> = OnceLock::new();
static NODE_THUMB_CONCURRENCY: OnceLock<usize> = OnceLock::new();

fn node_thumb_concurrency() -> usize {
    *NODE_THUMB_CONCURRENCY.get_or_init(|| {
        std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4)
            .clamp(4, 16)
    })
}

fn acquire_node_thumb_permit() {
    let (lock, cvar) = NODE_THUMB_PERMITS.get_or_init(|| (Mutex::new(0), Condvar::new()));
    let guard = lock.lock().unwrap_or_else(|e| e.into_inner());
    let mut count = cvar
        .wait_while(guard, |c| *c >= node_thumb_concurrency())
        .unwrap_or_else(|e| e.into_inner());
    *count += 1;
}

fn release_node_thumb_permit() {
    if let Some((lock, cvar)) = NODE_THUMB_PERMITS.get() {
        let mut count = lock.lock().unwrap_or_else(|e| e.into_inner());
        *count = count.saturating_sub(1);
        cvar.notify_all();
    }
}

/// 节点出图的信号量守卫：与本地 [ThumbPermit] 分开，各回各的池。
struct NodeThumbPermit;
impl Drop for NodeThumbPermit {
    fn drop(&mut self) {
        release_node_thumb_permit();
    }
}

/// 全局 ffmpeg/ffprobe 子进程 PID 集合，用于应用退出时清理残留进程。
static FFMPEG_PIDS: RwLock<Vec<u32>> = RwLock::new(Vec::new());

/// 记录一个子进程 PID（在 ffmpeg/ffprobe 启动后调用）。
fn track_ffmpeg_pid(pid: u32) {
    if let Ok(mut guard) = FFMPEG_PIDS.write() {
        guard.push(pid);
    }
}

/// 从跟踪列表中移除一个 PID（在子进程结束后调用）。
fn untrack_ffmpeg_pid(pid: u32) {
    if let Ok(mut guard) = FFMPEG_PIDS.write() {
        guard.retain(|&p| p != pid);
    }
}

/// 清理所有残留的 ffmpeg/ffprobe 子进程。应用退出时调用。
pub fn kill_all_ffmpeg_processes() {
    let pids: Vec<u32> = FFMPEG_PIDS.read().map(|g| g.clone()).unwrap_or_default();
    if pids.is_empty() {
        return;
    }
    sw_info!(
        "[ffmpeg-cleanup] 清理 {} 个残留 ffmpeg/ffprobe 进程",
        pids.len()
    );
    for pid in pids {
        #[cfg(windows)]
        {
            // Windows: 使用 taskkill 强制终止进程树
            let mut kill = std::process::Command::new("taskkill");
            kill.args(["/F", "/T", "/PID", &pid.to_string()])
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null());
            suppress_console(&mut kill);
            let _ = kill.status();
        }
        #[cfg(not(windows))]
        {
            // Unix: 发送 SIGKILL
            unsafe {
                libc::kill(pid as i32, libc::SIGKILL);
            }
        }
        sw_info!("[ffmpeg-cleanup] 已终止 PID={}", pid);
    }
    if let Ok(mut guard) = FFMPEG_PIDS.write() {
        guard.clear();
    }
}

/// 启动 ffmpeg/ffprobe 子进程并跟踪 PID，等待其完成后返回退出状态。
/// 使用 spawn + wait 代替 .status()，以便在启动后立即获取 PID 用于清理跟踪。
/// Windows 下 GUI 程序启动控制台子进程会弹出黑窗，ffmpeg 批量出图时会连闪
#[cfg(windows)]
fn suppress_console(cmd: &mut std::process::Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    cmd.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn suppress_console(_cmd: &mut std::process::Command) {}

pub fn run_tracked_command(
    cmd: &mut std::process::Command,
) -> std::io::Result<std::process::ExitStatus> {
    suppress_console(cmd);
    let mut child = cmd.spawn()?;
    let pid = child.id();
    if pid > 0 {
        track_ffmpeg_pid(pid);
    }
    let result = child.wait();
    // 进程结束后从跟踪列表移除（无论成功/失败）
    if pid > 0 {
        untrack_ffmpeg_pid(pid);
    }
    result
}

/// 启动 ffmpeg/ffprobe 子进程并跟踪 PID，等待其完成后返回输出。
/// 与 run_tracked_command 类似，但使用 wait_with_output() 捕获 stdout。
pub fn run_tracked_command_output(
    cmd: &mut std::process::Command,
) -> std::io::Result<std::process::Output> {
    suppress_console(cmd);
    let child = cmd.spawn()?;
    let pid = child.id();
    if pid > 0 {
        track_ffmpeg_pid(pid);
    }
    let result = child.wait_with_output();
    if pid > 0 {
        untrack_ffmpeg_pid(pid);
    }
    result
}

/// RAII 守卫，确保信号量在任意返回路径上均自动释放
struct ThumbPermit;
impl Drop for ThumbPermit {
    fn drop(&mut self) {
        release_thumb_permit();
    }
}

/// 资源旁的相邻缓存路径：`<资源父目录>/.SlimeWorks/tmp/<文件名>_w<宽度>.jpg`。
///
/// key 只用「文件名 + 宽度」（不含全路径 hash），保证缓存随资源目录一起移动时
/// 跨设备/跨盘符仍可命中（如 Mac 生成、Windows 读取）。同一目录内文件名唯一，不会冲突。
fn adjacent_cache_path(file_path: &std::path::Path, width: u32) -> Option<std::path::PathBuf> {
    let parent = file_path.parent()?;
    let file_name = file_path.file_name()?.to_string_lossy();
    if file_name.is_empty() {
        return None;
    }
    Some(
        parent
            .join(".SlimeWorks")
            .join("tmp")
            .join(format!("{}_w{}.jpg", file_name, width)),
    )
}

/// Windows 下给 `.SlimeWorks` 目录设置隐藏属性（macOS 靠 `.` 前缀天然隐藏，无需处理）。
#[cfg(target_os = "windows")]
fn ensure_hidden_attr(dir: &std::path::Path) {
    use std::os::windows::ffi::OsStrExt;
    let wide: Vec<u16> = dir
        .as_os_str()
        .encode_wide()
        .chain(std::iter::once(0))
        .collect();
    unsafe {
        let attrs = winapi::um::fileapi::GetFileAttributesW(wide.as_ptr());
        if attrs != winapi::um::fileapi::INVALID_FILE_ATTRIBUTES
            && attrs & winapi::um::winnt::FILE_ATTRIBUTE_HIDDEN == 0
        {
            winapi::um::fileapi::SetFileAttributesW(
                wide.as_ptr(),
                attrs | winapi::um::winnt::FILE_ATTRIBUTE_HIDDEN,
            );
        }
    }
}

/// 判断缓存文件是否有效命中（存在且非空）。零字节残留会被删除以便重新生成。
fn is_valid_cache_hit(cache_path: &std::path::Path) -> bool {
    // exists() + metadata() 是两次 stat；缓存命中是本函数的主场景，
    // 直接用一次 metadata() 的 Err 分支表达「不存在」。
    match std::fs::metadata(cache_path) {
        Ok(meta) if meta.is_file() && meta.len() > 0 => true,
        Ok(_) => {
            // zero-byte artefact from a previous failed write — remove and regenerate
            let _ = std::fs::remove_file(cache_path);
            false
        }
        Err(_) => false,
    }
}

/// 音频「内嵌封面确实不存在」的负缓存。
///
/// 没有专辑封面的音频，每次显示都会重跑一趟 ffmpeg 抽取（实测 110ms/次，还占着
/// 缩略图并发信号量）。文件内容没变就不可能从无封面变成有封面，所以按文件身份
/// （大小 + mtime）记住这个结论：进程内记一份，资源旁再落一个 `.noart` 小标记，
/// 让结论跨重启有效。身份变了（改过标签、换过文件）自然失配、重新抽取。
static AUDIO_COVER_ABSENT: OnceLock<Mutex<HashMap<String, String>>> = OnceLock::new();

fn audio_cover_absent_map() -> &'static Mutex<HashMap<String, String>> {
    AUDIO_COVER_ABSENT.get_or_init(|| Mutex::new(HashMap::new()))
}

/// 文件身份：`大小|mtime 秒`。任一项变化即视为换过内容。
fn file_identity(meta: &std::fs::Metadata) -> String {
    let mtime = meta
        .modified()
        .ok()
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_secs() as i64)
        .unwrap_or(0);
    format!("{}|{}", meta.len(), mtime)
}

/// 负缓存标记路径：与缩略图同目录，`<资源旁 .SlimeWorks/tmp>/<文件名>.noart`。
/// 不带宽度后缀——「没有封面」是文件本身的属性，与各缩放宽度无关。
fn audio_cover_absence_marker_path(src: &std::path::Path) -> Option<std::path::PathBuf> {
    let parent = src.parent()?;
    let file_name = src.file_name()?.to_string_lossy();
    if file_name.is_empty() {
        return None;
    }
    Some(
        parent
            .join(".SlimeWorks")
            .join("tmp")
            .join(format!("{}.noart", file_name)),
    )
}

/// 只查进程内那份。节点取缩略图走这一层：节点的产物一律不落盘。
fn audio_cover_absent_in_memory(src: &str, identity: &str) -> bool {
    let map = audio_cover_absent_map()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    map.get(src).map(String::as_str) == Some(identity)
}

fn remember_audio_cover_absent(src: &str, identity: &str) {
    let mut map = audio_cover_absent_map()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    map.insert(src.to_string(), identity.to_string());
}

/// 进程内没命中时读资源旁标记；命中则灌回内存，后续连 stat 都省掉。
fn audio_cover_absent_on_disk(src: &std::path::Path, identity: &str) -> bool {
    let Some(marker) = audio_cover_absence_marker_path(src) else {
        return false;
    };
    let recorded = std::fs::read_to_string(marker).ok();
    let hit = recorded.as_deref().map(str::trim) == Some(identity);
    if hit {
        remember_audio_cover_absent(&src.to_string_lossy(), identity);
    }
    hit
}

/// 记下「无封面」并落盘标记。写失败不影响正确性，最多下次再抽一遍。
/// 目录与缩略图共用（`.SlimeWorks/tmp`），生成路径上通常已建好，这里补齐以防
/// 单独调用（例如节点路径之外的预生成）时落空。
fn record_audio_cover_absent(src: &str, identity: &str) {
    remember_audio_cover_absent(src, identity);
    let Some(marker) = audio_cover_absence_marker_path(std::path::Path::new(src)) else {
        return;
    };
    let Some(dir) = marker.parent() else {
        return;
    };
    if std::fs::create_dir_all(dir).is_err() {
        return;
    }
    #[cfg(target_os = "windows")]
    if let Some(sw_dir) = dir.parent() {
        ensure_hidden_attr(sw_dir);
    }
    let _ = std::fs::write(&marker, identity);
}

/// 在集合目录树内搜索 `.SlimeWorks` 缓存目录（广度优先，限深限条目）。
///
/// 缓存目录按 `<资源父目录>/.SlimeWorks/tmp/` 规则建立在媒体文件实际所在目录旁，
/// 不一定位于集合根目录；且为懒创建（生成过缩略图才存在）。
/// 返回首个命中的路径；未命中返回 None（尚未生成过缩略图或目录被清理）。
pub fn find_collection_config_dir(root_dir: String) -> Option<String> {
    let root = std::path::Path::new(&root_dir);
    if !root.is_dir() {
        return None;
    }
    // 快速路径：集合根目录下直接存在 .SlimeWorks
    let direct = root.join(".SlimeWorks");
    if direct.is_dir() {
        return Some(direct.to_string_lossy().into_owned());
    }
    // 限深限条目搜索，避免超大集合目录树造成磁盘扫描开销过大
    const MAX_DEPTH: usize = 8;
    const MAX_ENTRIES: usize = 20000;
    let mut queue = std::collections::VecDeque::new();
    queue.push_back((root.to_path_buf(), 0usize));
    let mut visited_entries = 0usize;
    while let Some((dir, depth)) = queue.pop_front() {
        if depth >= MAX_DEPTH {
            continue;
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(e) => e,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            visited_entries += 1;
            if visited_entries > MAX_ENTRIES {
                return None;
            }
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let name = entry.file_name();
            if name == ".SlimeWorks" {
                return Some(path.to_string_lossy().into_owned());
            }
            // 跳过隐藏目录（含缓存目录自身）避免无谓递归；
            // 但媒体资源可能存放在隐藏子目录内的场景极少，可接受。
            if name.to_string_lossy().starts_with('.') {
                continue;
            }
            queue.push_back((path, depth + 1));
        }
    }
    None
}

/// 获取集合配置目录（`.SlimeWorks`），不存在时在集合根目录创建。
///
/// 优先复用 [find_collection_config_dir] 的搜索：若缓存目录已在某个子目录旁存在，
/// 直接返回而不重复创建；均未命中时在集合根目录创建（Windows 下设隐藏属性）。
/// 集合根目录不存在或创建失败时返回 None。
pub fn ensure_collection_config_dir(root_dir: String) -> Option<String> {
    if let Some(found) = find_collection_config_dir(root_dir.clone()) {
        return Some(found);
    }
    let root = std::path::Path::new(&root_dir);
    if !root.is_dir() {
        return None;
    }
    let dir = root.join(".SlimeWorks");
    match std::fs::create_dir_all(&dir) {
        Ok(_) => {
            #[cfg(target_os = "windows")]
            ensure_hidden_attr(&dir);
            sw_info!("[media_scan] 已创建配置目录: {}", dir.display());
            Some(dir.to_string_lossy().into_owned())
        }
        Err(e) => {
            sw_warn!("[media_scan] 创建配置目录失败: {}", e);
            None
        }
    }
}

/// 只查不生成：该文件在指定宽度下的相邻缩略图缓存是否已经就绪。
///
/// 与 [ensure_cover_thumbnail] 的缓存判定同源（同一路径规则 + 同一有效性标准），
/// 但**绝不解码、不落盘、不占用生成信号量**。用途是让上层在入队前先问一句，
/// 避免"文件没变、封面已存在"时仍然排一堆空转任务。
///
/// 注意：音频"确实没有内嵌封面"的负缓存也算就绪（重试也拿不到），
/// 否则每次扫描都会把这类文件重新排一遍。
/// 就绪时返回缓存路径（可直接用于显示），未就绪返回 `None`——
/// 由 Rust 给出路径而不是让 Dart 侧复刻命名规则，避免两边规则漂移。
pub fn ready_cover_thumbnail_path(file_path: String, width: u32) -> Option<String> {
    let src_path = std::path::Path::new(&file_path);
    // 文件本身没了就没有"就绪"可言，交给生成路径去判失败
    if !src_path.is_file() {
        return None;
    }
    let lower = file_path.to_lowercase();
    let is_audio = lower.ends_with(".mp3")
        || lower.ends_with(".flac")
        || lower.ends_with(".aac")
        || lower.ends_with(".m4a")
        || lower.ends_with(".ogg")
        || lower.ends_with(".opus")
        || lower.ends_with(".wav")
        || lower.ends_with(".wma")
        || lower.ends_with(".ape")
        || lower.ends_with(".aiff")
        || lower.ends_with(".alac");
    // 音频：负缓存命中同样视为"结论已定"，但此时没有可显示的封面路径
    if is_audio {
        if let Ok(meta) = std::fs::metadata(src_path) {
            let identity = file_identity(&meta);
            if audio_cover_absent_in_memory(&file_path, &identity)
                || audio_cover_absent_on_disk(src_path, &identity)
            {
                return None;
            }
        }
    }
    let cache = adjacent_cache_path(src_path, width)?;
    if is_valid_cache_hit(&cache) {
        Some(cache.to_string_lossy().into_owned())
    } else {
        None
    }
}

/// 覆盖重建用：清掉某文件已有的封面结论，让后续生成真正重跑一遍。
///
/// 清三处：
/// 1. 资源旁的相邻缩略图缓存（**所有宽度**，用户换过清晰度也不会漏清）；
/// 2. 音频「无内嵌封面」负缓存（进程内结论 + 资源旁 `.noart` 标记）；
/// 3. 视频 scrub 预览帧目录（视频封面取帧来源，旧帧留着就重建不出新图）。
///
/// 纯删缓存、不解码，可高频调用；返回是否真的清掉了东西。
pub fn invalidate_cover_thumbnail(file_path: String) -> bool {
    let src_path = std::path::Path::new(&file_path);
    if !src_path.is_file() {
        return false;
    }
    let mut removed = false;
    if let (Some(dir), Some(name)) = (
        src_path.parent().map(|p| p.join(".SlimeWorks").join("tmp")),
        src_path.file_name().map(|n| n.to_string_lossy().into_owned()),
    ) {
        let prefix = format!("{}_w", name);
        if let Ok(entries) = std::fs::read_dir(&dir) {
            for entry in entries.flatten() {
                let fname = entry.file_name().to_string_lossy().into_owned();
                if fname.starts_with(&prefix)
                    && std::path::Path::new(&fname)
                        .extension()
                        .is_some_and(|ext| ext.eq_ignore_ascii_case("jpg"))
                    && std::fs::remove_file(entry.path()).is_ok()
                {
                    removed = true;
                }
            }
        }
        if std::fs::remove_file(dir.join(format!("{}.noart", name))).is_ok() {
            removed = true;
        }
        audio_cover_absent_map()
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .remove(&file_path);
    }
    if let Some(scrub_dir) = adjacent_scrub_dir(&file_path) {
        if scrub_dir.is_dir() && std::fs::remove_dir_all(&scrub_dir).is_ok() {
            removed = true;
        }
    }
    removed
}

/// 覆盖重建用：清掉节点缩略图缓存（内存 + 失败负缓存 + AppData 磁盘缓存）。
///
/// 节点侧封面走 [generate_thumbnail_bytes] 的三级缓存，不清理就会原样吐回旧图。
/// 内存与负缓存按「路径前缀」整批清：用户切换过清晰度时旧宽度的条目同样作废。
pub fn invalidate_node_thumbnail(file_path: String, width: u32) -> bool {
    let prefix = format!("{}|", file_path);
    let mut removed = false;
    {
        let mut map = node_thumb_lock()
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let keys: Vec<String> = map
            .keys()
            .filter(|key| key.starts_with(&prefix))
            .cloned()
            .collect();
        for key in keys {
            if let Some(entry) = map.remove(&key) {
                NODE_THUMB_TOTAL_BYTES.fetch_sub(entry.bytes.len() as u64, Ordering::Relaxed);
                removed = true;
            }
        }
    }
    {
        let mut fail = node_thumb_fail_lock()
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        let keys: Vec<String> = fail
            .keys()
            .filter(|key| key.starts_with(&prefix))
            .cloned()
            .collect();
        for key in keys {
            fail.remove(&key);
            removed = true;
        }
    }
    if let Ok(meta) = std::fs::metadata(&file_path) {
        let identity = file_identity(&meta);
        let disk = node_thumb_disk_path(&file_path, width, &identity);
        if std::fs::remove_file(&disk).is_ok() {
            removed = true;
        }
    }
    removed
}

/// 批量判定「封面是否已就绪」——一次 FFI 调用判一整批文件。
///
/// 为什么要批量：`ready_cover_thumbnail_path` 是每个文件一次跨语言调用，
/// 调用方对每个条目还要再调一次 `ensure_cover_thumbnail`（两次 FFI/文件）。
/// 一个目录几十个音频就是上百次往返，实测导入后封面队列的平均出图间隔
/// 被拖到 75 秒（而真正抽帧只要 2.7 秒），大头全耗在这些空转调用上。
/// 这里把「同一个宽度、同一批文件」合成一次调用，往返次数从 2N 降到 1。
///
/// 语义与逐个调用 `ready_cover_thumbnail_path` 完全一致：
/// 返回 `Some(路径)` = 磁盘已有可用封面（可直接显示）；
/// 返回 `None` = 未就绪或该文件压根没有封面（音频负缓存命中）。
/// 注意 `None` 同时覆盖"没有"和"还没做"，调用方要区分见
/// [`cover_readiness_batch`]。
pub fn ready_cover_thumbnail_paths(file_paths: Vec<String>, width: u32) -> Vec<Option<String>> {
    file_paths
        .iter()
        .map(|path| ready_cover_thumbnail_path(path.clone(), width))
        .collect()
}

/// 批量封面就绪状态，能区分「已有封面」「确定没有封面」「还没生成」三态。
///
/// 与 [`ready_cover_thumbnail_paths`] 的差别只在返回信息量：
/// 音频负缓存命中时它明确告诉调用方"这个文件永远不会有封面"，
/// 调用方据此直接标空、不再入队（避免每个无封面音频反复占用队列名额）。
///
/// 返回值与入参一一对应：`CoverReadiness`。
pub fn cover_readiness_batch(file_paths: Vec<String>, width: u32) -> Vec<CoverReadiness> {
    file_paths
        .iter()
        .map(|path| {
            let src_path = Path::new(path);
            if !src_path.is_file() {
                // 文件不在了：既不是"有封面"也不是"确定没有"，交给失败路径
                return CoverReadiness::Missing;
            }
            let lower = path.to_lowercase();
            let is_audio = lower.ends_with(".mp3")
                || lower.ends_with(".flac")
                || lower.ends_with(".aac")
                || lower.ends_with(".m4a")
                || lower.ends_with(".ogg")
                || lower.ends_with(".opus")
                || lower.ends_with(".wav")
                || lower.ends_with(".wma")
                || lower.ends_with(".ape")
                || lower.ends_with(".aiff")
                || lower.ends_with(".alac");
            if is_audio {
                if let Ok(meta) = std::fs::metadata(src_path) {
                    let identity = file_identity(&meta);
                    if audio_cover_absent_in_memory(path, &identity)
                        || audio_cover_absent_on_disk(src_path, &identity)
                    {
                        // 结论已定：这个文件没有内嵌封面，别再排队了
                        return CoverReadiness::NoCover;
                    }
                }
            }
            match adjacent_cache_path(src_path, width) {
                Some(cache) if is_valid_cache_hit(&cache) => CoverReadiness::Ready {
                    path: cache.to_string_lossy().into_owned(),
                },
                _ => CoverReadiness::Pending,
            }
        })
        .collect()
}

/// Generate (or retrieve from disk cache) a JPEG thumbnail for `file_path`
/// resized to `width` px (aspect-preserving). Returns the path to the cached
/// thumbnail, or `None` if the original file is not a supported image or
/// ffmpeg/image processing fails.
pub fn ensure_cover_thumbnail(file_path: String, width: u32) -> Option<String> {
    // ① quick extension check
    let lower = file_path.to_lowercase();
    let is_image = lower.ends_with(".jpg")
        || lower.ends_with(".jpeg")
        || lower.ends_with(".png")
        || lower.ends_with(".webp")
        || lower.ends_with(".bmp")
        || lower.ends_with(".gif")
        || lower.ends_with(".heic")
        || lower.ends_with(".heif")
        || lower.ends_with(".avif");
    let is_video = lower.ends_with(".mp4")
        || lower.ends_with(".mkv")
        || lower.ends_with(".mov")
        || lower.ends_with(".avi")
        || lower.ends_with(".webm")
        || lower.ends_with(".m4v")
        || lower.ends_with(".flv")
        || lower.ends_with(".wmv")
        || lower.ends_with(".ts")
        || lower.ends_with(".m2ts")
        || lower.ends_with(".mpg")
        || lower.ends_with(".mpeg");
    let is_audio = lower.ends_with(".mp3")
        || lower.ends_with(".flac")
        || lower.ends_with(".aac")
        || lower.ends_with(".m4a")
        || lower.ends_with(".ogg")
        || lower.ends_with(".opus")
        || lower.ends_with(".wav")
        || lower.ends_with(".wma")
        || lower.ends_with(".ape")
        || lower.ends_with(".aiff")
        || lower.ends_with(".alac");
    if !is_image && !is_video && !is_audio {
        sw_debug!("[thumb] skip non-visual: {}", file_path);
        return None;
    }

    // ② 缓存路径：资源旁的相邻缓存（跨设备可移植，随资源目录一起移动）
    let src_path = std::path::Path::new(&file_path);
    let adjacent_path = adjacent_cache_path(src_path, width);

    // ③ disk cache hit — 相邻缓存命中时不再重新生成
    if let Some(ref p) = adjacent_path {
        if is_valid_cache_hit(p) {
            sw_debug!(
                "[thumb] cache-hit(adjacent) 缓存命中不再重新生成 | src={} | w={}",
                file_path,
                width
            );
            return Some(p.to_string_lossy().into_owned());
        }
    }

    // 记录原始文件元数据（生成阶段的耗时日志 + 音频负缓存的文件身份都要用）：
    // 放在缓存命中判断之后，避免命中时也付一次 stat。
    let src_meta = std::fs::metadata(&file_path).ok();
    let orig_size = src_meta.as_ref().map(|m| m.len()).unwrap_or(0);

    // 音频负缓存前置检查：已经确认「没有内嵌封面」的文件直接返回。
    // 必须放在取信号量 / 标记任务 running 之前——命中也算任务结束，
    // 那时守卫会写一条 failed，启动恢复反而把它当成待重试的活儿。
    let audio_identity = if is_audio {
        src_meta.as_ref().map(file_identity)
    } else {
        None
    };
    if let Some(audio_identity) = audio_identity.as_deref() {
        if audio_cover_absent_in_memory(&file_path, audio_identity)
            || audio_cover_absent_on_disk(src_path, audio_identity)
        {
            sw_debug!(
                "[thumb] audio 无内嵌封面（负缓存命中，跳过抽取）| src={}",
                file_path
            );
            return None;
        }
    }

    // ③b 确定写入目标：相邻缓存目录；创建失败（只读盘等）时无法生成缓存
    let cache_path: std::path::PathBuf = match adjacent_path.as_ref() {
        Some(p) => {
            let mut writable = false;
            if let Some(dir) = p.parent() {
                if std::fs::create_dir_all(dir).is_ok() {
                    writable = true;
                    #[cfg(target_os = "windows")]
                    if let Some(sw_dir) = src_path.parent().map(|pp| pp.join(".SlimeWorks")) {
                        ensure_hidden_attr(&sw_dir);
                    }
                }
            }
            if writable {
                p.clone()
            } else {
                sw_warn!(
                    "[thumb] 相邻缓存目录不可写，跳过缓存生成 | src={}",
                    file_path
                );
                return None;
            }
        }
        None => {
            sw_warn!(
                "[thumb] 无法计算相邻缓存路径，跳过缓存生成 | src={}",
                file_path
            );
            return None;
        }
    };

    // ④ 取获并发信号量，限制同时运行的缩略图生成任务数
    acquire_thumb_permit();
    let _permit = ThumbPermit; // 自动释放信号量，无论从哪条路径返回

    // 标记任务为 running 并持久化（重启可恢复，failed/done 状态由 guard 在 drop 时写回）
    mark_thumbnail_task_running(&file_path, width);
    let mut task_guard = ThumbTaskGuard {
        file_path: file_path.clone(),
        width,
        settled: false,
    }; // drop 时自动调用 complete_thumbnail_task 持久化最终状态

    let t0 = std::time::Instant::now();
    sw_info!(
        "[thumb] generate | src={} | orig={}B | w={}",
        file_path,
        orig_size,
        width
    );

    // ⑤ for videos: extract a frame via ffmpeg (seek to 3s, fallback to 0s)
    if is_video {
        if try_ffmpeg_video_frame(&file_path, &cache_path, width, t0, orig_size) {
            task_guard.settled = true;
            return Some(cache_path.to_string_lossy().into_owned());
        }
        sw_warn!("[thumb] video frame extraction failed | src={}", file_path);
        return None;
    }

    // ④b for audio: extract embedded cover art via ffmpeg
    if is_audio {
        match try_ffmpeg_audio_cover(&file_path, &cache_path, width, t0, orig_size) {
            AudioCoverOutcome::Found => {
                task_guard.settled = true;
                return Some(cache_path.to_string_lossy().into_owned());
            }
            AudioCoverOutcome::NoArt => {
                if let Some(audio_identity) = audio_identity.as_deref() {
                    record_audio_cover_absent(&file_path, audio_identity);
                }
                sw_debug!(
                    "[thumb] audio has no embedded cover art | src={}",
                    file_path
                );
                // 「没有封面」是终局结论，不是等着重试的失败：任务记录照旧销掉，
                // 否则启动恢复会把它当 failed 反复入队。
                task_guard.settled = true;
                return None;
            }
            AudioCoverOutcome::Failed => {
                sw_warn!("[thumb] audio cover extraction failed | src={}", file_path);
                return None;
            }
        }
    }

    // ⑦ 统一 ffmpeg 优先（含常规位图）：未打包的 debug 构建里 image crate 慢一个数量级
    //    （release 实测 ~196ms/张，debug 实测 ~1.9s/张），而 ffmpeg 子进程不受构建
    //    profile 影响。代价是位图也占 ffmpeg 信号量、批量生成按并发上限串行，
    //    且 ffmpeg 缺失时仍会回退纯 Rust，不会丢功能。
    if try_ffmpeg_resize(&file_path, &cache_path, width, t0, orig_size) {
        task_guard.settled = true;
        return Some(cache_path.to_string_lossy().into_owned());
    }

    // ⑧ fallback: ffmpeg 不可用/解码失败时释放信号量，回退纯 Rust `image` crate
    drop(_permit);
    if try_rust_image_resize(&file_path, &cache_path, width, t0, orig_size) {
        task_guard.settled = true;
        return Some(cache_path.to_string_lossy().into_owned());
    }

    sw_warn!(
        "[thumb] all methods failed | src={} | w={} | elapsed={:?}",
        file_path,
        width,
        t0.elapsed()
    );
    None
}

/// 把视频指定时间点的画面截下来，写成该资源宽度档的封面缓存。
///
/// 与 `ensure_cover_thumbnail` 共用相邻缓存路径，覆盖旧文件后客户端无需
/// 清理任何索引即可读到新封面；返回写入的缓存路径，失败返回 `None`。
/// 截图设为封面后，清掉该源文件的节点内存缩略图。
///
/// 磁盘缓存 key 的身份额外包含自定义封面文件的 mtime（见
/// `node_thumb_identity`），所以截帧覆盖封面后会自然落到新文件，
/// 不需要遍历删除无法反推源路径的 FNV 哈希文件名。
fn invalidate_node_thumb_cache_for_source(file_path: &str) {
    if let Some(lock) = NODE_THUMB_CACHE.get() {
        if let Ok(mut map) = lock.lock() {
            let prefix = format!("{}|", file_path);
            let stale_keys: Vec<String> = map
                .keys()
                .filter(|key| key.starts_with(&prefix))
                .cloned()
                .collect();
            for key in stale_keys {
                if let Some(entry) = map.remove(&key) {
                    NODE_THUMB_TOTAL_BYTES
                        .fetch_sub(entry.bytes.len() as u64, Ordering::Relaxed);
                }
            }
        }
    }
}

/// 节点缩略图身份：源视频大小/mtime + 当前宽度自定义封面的 mtime。
///
/// 截图只覆盖 `.SlimeWorks/tmp/<name>_w<width>.jpg`，源文件本身不变；
/// 不把封面 mtime 纳入身份，节点重启后仍会命中旧的磁盘 JPEG。
fn node_thumb_identity(file_path: &str, width: u32, source_identity: &str) -> String {
    let cover_mtime = std::path::Path::new(file_path)
        .parent()
        .and_then(|_| adjacent_cache_path(std::path::Path::new(file_path), width))
        .and_then(|p| std::fs::metadata(p).ok())
        .and_then(|m| m.modified().ok())
        .and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok())
        .map(|d| d.as_millis())
        .unwrap_or(0);
    format!("{}|cover={}", source_identity, cover_mtime)
}

pub fn capture_video_cover_at(
    file_path: String,
    position_ms: u64,
    width: u32,
) -> Result<Option<String>, String> {
    let src = std::path::Path::new(&file_path);
    if !src.is_file() {
        return Err("视频文件不存在".to_string());
    }
    let width = width.max(64);
    let Some(cache_path) = adjacent_cache_path(src, width) else {
        return Err("无法计算封面缓存路径".to_string());
    };
    if let Some(dir) = cache_path.parent() {
        std::fs::create_dir_all(dir).map_err(|e| format!("创建封面缓存目录失败: {}", e))?;
        #[cfg(target_os = "windows")]
        if let Some(sw_dir) = src.parent().map(|pp| pp.join(".SlimeWorks")) {
            ensure_hidden_attr(&sw_dir);
        }
    }
    // 旧封面先删掉：ffmpeg 写失败时不能留下上一帧冒充新封面
    let _ = std::fs::remove_file(&cache_path);

    acquire_thumb_permit();
    let _permit = ThumbPermit;
    let seek = format!("{:.3}", position_ms as f64 / 1000.0);
    sw_info!(
        "[CaptureCover] 截帧 | src={} | pos={}ms | w={}",
        file_path,
        position_ms,
        width
    );
    let ok = run_tracked_command(
        std::process::Command::new(ffmpeg_cmd())
            .args([
                "-nostdin",
                "-ss",
                &seek,
                "-i",
                &file_path,
                "-an",
                "-sn",
                "-dn",
                "-vf",
                &format!("scale={}:-1", width),
                "-q:v",
                "2",
                "-frames:v",
                "1",
                "-y",
                &cache_path.to_string_lossy(),
            ])
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null()),
    )
    .map(|s| s.success())
    .unwrap_or(false);
    if ok && is_valid_cache_hit(&cache_path) {
        // 新封面已经落盘：清掉本进程旧缩略图，下一次列表请求立即读新图。
        invalidate_node_thumb_cache_for_source(&file_path);
        Ok(Some(cache_path.to_string_lossy().into_owned()))
    } else {
        let _ = std::fs::remove_file(&cache_path);
        Ok(None)
    }
}

/// 音频抽封面的结局。三态是负缓存的前提：只有 `NoArt`（文件里确实没有图像流）
/// 才值得记住；ffmpeg 缺失、解码出错都是环境问题，记住就把这个资源的封面永久封死了。
enum AudioCoverOutcome {
    Found,
    NoArt,
    Failed,
}

/// ffmpeg 报「没有可映射的图像流」的原文（实测 48kHz mp3：
/// `Stream map '' matches no streams.`）。除此以外的失败不当成「无封面」。
fn ffmpeg_reports_no_image_stream(stderr: &[u8]) -> bool {
    let text = String::from_utf8_lossy(stderr);
    text.contains("matches no streams") || text.contains("does not contain any stream")
}

fn try_ffmpeg_audio_cover(
    src: &str,
    dst: &std::path::Path,
    width: u32,
    t0: std::time::Instant,
    orig_size: u64,
) -> AudioCoverOutcome {
    // Extract embedded album art from audio file using ffmpeg.
    // The artwork is stored as a video stream (stream 0:v:0) in most formats.
    sw_info!("[ffmpeg-start] audio-cover | src={}", src);
    let output = run_tracked_command_output(
        std::process::Command::new(ffmpeg_cmd())
            .args([
                "-nostdin",
                "-i",
                src,
                "-map",
                "0:v:0",
                "-vf",
                &format!("scale={}:-1", width),
                "-q:v",
                "3",
                "-frames:v",
                "1",
                "-y",
                &dst.to_string_lossy(),
            ])
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            // stderr 要留下来判断到底是「没封面」还是「抽失败」
            .stderr(std::process::Stdio::piped()),
    );
    let Ok(output) = output else {
        sw_debug!("[thumb] audio-cover 无法启动 ffmpeg | src={}", src);
        return AudioCoverOutcome::Failed;
    };
    let success = output.status.success()
        && dst.exists()
        && dst.metadata().map(|m| m.len() > 0).unwrap_or(false);
    if success {
        let thumb_size = dst.metadata().map(|m| m.len()).unwrap_or(0);
        sw_debug!(
            "[thumb] audio-cover OK | orig={}B | thumb={}B | w={} | elapsed={:?}",
            orig_size,
            thumb_size,
            width,
            t0.elapsed()
        );
        return AudioCoverOutcome::Found;
    }
    if dst.exists() {
        let _ = std::fs::remove_file(dst);
    }
    if ffmpeg_reports_no_image_stream(&output.stderr) {
        AudioCoverOutcome::NoArt
    } else {
        sw_debug!(
            "[thumb] audio-cover failed | src={} | elapsed={:?}",
            src,
            t0.elapsed()
        );
        AudioCoverOutcome::Failed
    }
}

fn try_ffmpeg_video_frame(
    src: &str,
    dst: &std::path::Path,
    width: u32,
    t0: std::time::Instant,
    orig_size: u64,
) -> bool {
    // Try seeking to 3s first; if the output is empty/missing, fall back to t=0
    for seek_secs in &["00:00:03", "00:00:00"] {
        sw_info!("[ffmpeg-start] video-frame ss={} | src={}", seek_secs, src);
        let ok = run_tracked_command(
            std::process::Command::new(ffmpeg_cmd())
                .args([
                    "-nostdin",
                    "-ss",
                    seek_secs,
                    "-i",
                    src,
                    "-an",
                    "-sn",
                    "-dn",
                    "-vf",
                    &format!("scale={}:-1", width),
                    "-q:v",
                    "3",
                    "-frames:v",
                    "1",
                    "-y",
                    &dst.to_string_lossy(),
                ])
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null()),
        )
        .map(|s| s.success())
        .unwrap_or(false);
        let success = ok && dst.exists() && dst.metadata().map(|m| m.len() > 0).unwrap_or(false);
        if success {
            let thumb_size = dst.metadata().map(|m| m.len()).unwrap_or(0);
            sw_debug!(
                "[thumb] ffmpeg video-frame OK | ss={} | orig={}B | thumb={}B | w={} | elapsed={:?}",
                seek_secs, orig_size, thumb_size, width, t0.elapsed()
            );
            return true;
        }
        // Remove zero-byte artifact before retrying
        if dst.exists() {
            let _ = std::fs::remove_file(dst);
        }
    }
    sw_warn!(
        "[thumb] ffmpeg video-frame failed | src={} | elapsed={:?}",
        src,
        t0.elapsed()
    );
    false
}

fn try_ffmpeg_resize(
    src: &str,
    dst: &std::path::Path,
    width: u32,
    t0: std::time::Instant,
    orig_size: u64,
) -> bool {
    sw_info!("[ffmpeg-start] image-resize | src={}", src);
    let ok = run_tracked_command(
        std::process::Command::new(ffmpeg_cmd())
            .args([
                "-nostdin",
                "-i",
                src,
                "-vf",
                &format!("scale={}:-1", width),
                "-q:v",
                "3",
                "-frames:v",
                "1",
                "-y",
                &dst.to_string_lossy(),
            ])
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::null())
            .stderr(std::process::Stdio::null()),
    )
    .map(|s| s.success())
    .unwrap_or(false);
    let success = ok && dst.exists() && dst.metadata().map(|m| m.len() > 0).unwrap_or(false);
    if success {
        let thumb_size = dst.metadata().map(|m| m.len()).unwrap_or(0);
        let ratio = if orig_size > 0 {
            thumb_size * 100 / orig_size
        } else {
            0
        };
        sw_debug!(
            "[thumb] ffmpeg OK | orig={}B | thumb={}B | ratio={}% | w={} | elapsed={:?}",
            orig_size,
            thumb_size,
            ratio,
            width,
            t0.elapsed()
        );
    } else {
        sw_debug!(
            "[thumb] ffmpeg failed | src={} | elapsed={:?}",
            src,
            t0.elapsed()
        );
    }
    success
}

fn try_rust_image_resize(
    src: &str,
    dst: &std::path::Path,
    width: u32,
    t0: std::time::Instant,
    orig_size: u64,
) -> bool {
    let bytes = match std::fs::read(src) {
        Ok(b) => b,
        Err(e) => {
            sw_warn!("[thumb] rust-image read failed | src={} | err={}", src, e);
            return false;
        }
    };
    let img = match image::load_from_memory(&bytes) {
        Ok(i) => i,
        Err(e) => {
            sw_warn!("[thumb] rust-image decode failed | src={} | err={}", src, e);
            return false;
        }
    };
    let orig_w = img.width();
    let orig_h = img.height();
    let target_w = if width < orig_w { width } else { orig_w };
    let target_h = ((orig_h as f64) * (target_w as f64) / (orig_w as f64)) as u32;
    let resized = img.resize_exact(target_w, target_h, image::imageops::FilterType::Triangle);
    match resized.save_with_format(dst, image::ImageFormat::Jpeg) {
        Ok(_) => {
            let thumb_size = dst.metadata().map(|m| m.len()).unwrap_or(0);
            let ratio = if orig_size > 0 {
                thumb_size * 100 / orig_size
            } else {
                0
            };
            sw_debug!(
                "[thumb] rust-image OK | orig={}x{} | orig={}B | thumb={}B | ratio={}% | w={} | elapsed={:?}",
                orig_w, orig_h, orig_size, thumb_size, ratio, width, t0.elapsed()
            );
            dst.exists() && thumb_size > 0
        }
        Err(e) => {
            sw_warn!(
                "[thumb] rust-image save failed | src={} | err={} | elapsed={:?}",
                src,
                e,
                t0.elapsed()
            );
            false
        }
    }
}

// ── 节点服务期内存缩略图缓存（不落盘）─────────────────────────────────────────
//
// 节点对外服务 / bulk 预热只使用这份内存缓存：远程客户端请求什么宽度，
// 都不再把该宽度的 jpg 写进资源旁的 .SlimeWorks/tmp 邻近缓存，
// 避免远程请求宽度污染本地资源缩略图（邻近缓存只由本地链路按「本地缩略图质量」写入）。
// 条目最长存活 1 小时：读取时判过期 + 清扫线程每 5 分钟主动回收，保证到期释放。

/// 节点内存缩略图缓存条目。
struct NodeThumbEntry {
    bytes: Vec<u8>,
    inserted_at: std::time::Instant,
}

const NODE_THUMB_TTL_SECS: u64 = 60 * 60;
const NODE_THUMB_SWEEP_SECS: u64 = 5 * 60;
/// 内存占用上限：超过时按最早插入顺序逐出（缩略图单张几十 KB，64MB 可存约千张）。
const NODE_THUMB_MAX_BYTES: usize = 64 * 1024 * 1024;

static NODE_THUMB_CACHE: OnceLock<Mutex<HashMap<String, NodeThumbEntry>>> = OnceLock::new();
static NODE_THUMB_TOTAL_BYTES: AtomicU64 = AtomicU64::new(0);
static NODE_THUMB_TEMP_SEQ: AtomicU64 = AtomicU64::new(0);

/// 节点缩略图的磁盘缓存目录：`<AppData>/SlimeWorks/node_thumbs/`。
///
/// 内存缓存（1 小时 TTL）扛不住「关掉重开」：客户端的 imageCache 也只在
/// 当前会话有效，一旦节点重启或 TTL 过期，整屏封面就要重新解码生成一遍，
/// 那段时间上行几乎是空的。落一份到 AppData 后，第二次浏览直接读文件秒发。
///
/// 文件名带「源文件身份（大小+mtime）+ 宽度」，源文件被替换后自动失配重建，
/// 不需要任何失效逻辑。目录独立于用户的媒体目录，不污染资源原位置。
///
/// 目录本身只创建一次：这一层是每张封面都会走的路径，
/// 每次都 create_dir_all 等于每张图多付两次 stat。
fn node_thumb_disk_dir() -> &'static std::path::Path {
    static DIR: OnceLock<std::path::PathBuf> = OnceLock::new();
    DIR.get_or_init(|| {
        let dir = std::path::Path::new(&app_data_base())
            .join("SlimeWorks")
            .join("node_thumbs");
        let _ = std::fs::create_dir_all(&dir);
        dir
    })
}

/// 磁盘缓存 key：路径 + 源文件身份 + 宽度，用 FNV-1a 压成定长文件名。
///
/// 不用 sha2 是为了省一次依赖调用：这里只做缓存寻址，不需要抗碰撞强度。
fn node_thumb_disk_path(file_path: &str, width: u32, identity: &str) -> std::path::PathBuf {
    let key = format!("{}|{}|{}", file_path, identity, width);
    let mut hash: u64 = 0xcbf2_9ce4_8422_2325;
    for byte in key.as_bytes() {
        hash ^= *byte as u64;
        hash = hash.wrapping_mul(0x1000_0000_01b3);
    }
    node_thumb_disk_dir().join(format!("{hash:016x}_w{width}.jpg"))
}

fn node_thumb_disk_get(path: &std::path::Path) -> Option<Vec<u8>> {
    let meta = std::fs::metadata(path).ok()?;
    if !meta.is_file() || meta.len() == 0 {
        return None;
    }
    let bytes = std::fs::read(path).ok()?;
    // 历史版本用固定名的 .jpg.part 并发写，磁盘上可能已经躺着拼凑坏的图；
    // 命中坏缓存时删掉它，让本次走重新生成——否则这张封面永远坏下去。
    if !looks_like_jpeg(&bytes) {
        let _ = std::fs::remove_file(path);
        sw_warn!("[node-thumb] 磁盘缓存不是有效 JPEG，已删除并重新生成: {:?}", path);
        return None;
    }
    Some(bytes)
}

/// 写入磁盘缩略图缓存的临时文件名。
///
/// 必须是唯一名：同一张封面会被多个请求并发生成（客户端一屏几十张、超时重发
/// 都会撞同一 key），固定 `.jpg.part` 让两个线程写同一个临时文件，交错写入后
/// rename 出去的是一张拼凑的坏图，且它会被当作有效缓存长期下发。
/// pid + 原子计数足够区分进程内并发与跨进程（多个节点实例共用缓存目录）。
fn node_thumb_temp_path(path: &std::path::Path) -> std::path::PathBuf {
    static SEQ: AtomicU64 = AtomicU64::new(0);
    let seq = SEQ.fetch_add(1, Ordering::Relaxed);
    let file_name = path.file_name().and_then(|n| n.to_str()).unwrap_or("thumb");
    let temp_name = format!(".{}.{}.{}.part", file_name, std::process::id(), seq);
    path.with_file_name(temp_name)
}

/// 这份字节是不是一张完整的 JPEG。
///
/// 只判「非空」不够：并发写坏或被进程中途杀掉留下的半截文件同样非空，读出来
/// 是无法解码的图，客户端每次都要重试却又永远命中这份坏缓存。
/// 顶层只看 SOI 魔数与 EOI 结束标记，不做完整解码（这条路径每张封面都会走）。
fn looks_like_jpeg(bytes: &[u8]) -> bool {
    if bytes.len() < 4 {
        return false;
    }
    // node thumb 的输出固定走 image crate / ffmpeg 的 mjpeg，一定以 SOI(FFD8) 开头
    let starts = bytes[0] == 0xFF && bytes[1] == 0xD8;
    // 末尾应有 EOI(FFD9)；给某些编码器多写的填充字节留一小段余量
    let tail = &bytes[bytes.len().saturating_sub(16)..];
    let ends = tail.windows(2).any(|window| window == [0xFF, 0xD9]);
    starts && ends
}

/// 写磁盘缓存：失败不影响本次响应（只少了一次后续加速）。
fn node_thumb_disk_put(path: &std::path::Path, bytes: &[u8]) {
    // 不合格的字节不写盘：宁可不缓存，也不能让坏图占住这个 key
    if !looks_like_jpeg(bytes) {
        return;
    }
    if let Some(dir) = path.parent() {
        let _ = std::fs::create_dir_all(dir);
    }
    // 先写临时文件再改名：避免进程在写一半时被杀，留下半张图被当作有效缓存；
    // 临时名唯一化，防并发写同一 key 时互相覆盖成拼凑图。
    let tmp = node_thumb_temp_path(path);
    if std::fs::write(&tmp, bytes).is_ok() {
        if std::fs::rename(&tmp, path).is_err() {
            let _ = std::fs::remove_file(&tmp);
        }
    } else {
        let _ = std::fs::remove_file(&tmp);
    }
}

/// 清理过期的磁盘缩略图缓存（7 天未访问）。由内存清扫线程顺带执行。
///
/// 缓存是按「源文件身份」命名的，源文件改动会留下旧条目；不清理的话
/// 用户反复编辑资源时目录会无限膨胀。
fn prune_node_thumb_disk() {
    const MAX_AGE_SECS: u64 = 7 * 24 * 60 * 60;
    let dir = node_thumb_disk_dir();
    let Ok(entries) = std::fs::read_dir(dir) else {
        return;
    };
    let now = std::time::SystemTime::now();
    let mut removed = 0usize;
    for entry in entries.flatten() {
        let path = entry.path();
        let Ok(meta) = entry.metadata() else { continue };
        if !meta.is_file() {
            continue;
        }
        let stale = meta
            .modified()
            .ok()
            .and_then(|m| now.duration_since(m).ok())
            .map(|d| d.as_secs() >= MAX_AGE_SECS)
            .unwrap_or(false);
        if stale && std::fs::remove_file(&path).is_ok() {
            removed += 1;
        }
    }
    if removed > 0 {
        sw_info!("[node-thumb] 清理过期磁盘缓存 {} 个", removed);
    }
}

/// 获取（并按需启动）节点内存缓存的锁；首次初始化时拉起清扫线程。
fn node_thumb_lock() -> &'static Mutex<HashMap<String, NodeThumbEntry>> {
    NODE_THUMB_CACHE.get_or_init(|| {
        std::thread::spawn(|| loop {
            std::thread::sleep(std::time::Duration::from_secs(NODE_THUMB_SWEEP_SECS));
            prune_node_thumb_disk();
            if let Some(lock) = NODE_THUMB_CACHE.get() {
                let mut map = lock.lock().unwrap_or_else(|e| e.into_inner());
                let expired: Vec<String> = map
                    .iter()
                    .filter(|(_, e)| e.inserted_at.elapsed().as_secs() >= NODE_THUMB_TTL_SECS)
                    .map(|(k, _)| k.clone())
                    .collect();
                for k in expired {
                    if let Some(entry) = map.remove(&k) {
                        NODE_THUMB_TOTAL_BYTES
                            .fetch_sub(entry.bytes.len() as u64, Ordering::Relaxed);
                    }
                }
            }
        });
        Mutex::new(HashMap::new())
    })
}

fn node_thumb_get(key: &str) -> Option<Vec<u8>> {
    let mut map = node_thumb_lock().lock().unwrap_or_else(|e| e.into_inner());
    if let Some(entry) = map.get(key) {
        if entry.inserted_at.elapsed().as_secs() < NODE_THUMB_TTL_SECS {
            return Some(entry.bytes.clone());
        }
        // 已过期：移除并归还计数，走重新生成
        let len = map.remove(key).map(|e| e.bytes.len()).unwrap_or(0);
        NODE_THUMB_TOTAL_BYTES.fetch_sub(len as u64, Ordering::Relaxed);
    }
    None
}

/// 节点缩略图「生成失败」负缓存：key → 源文件身份。
///
/// 为什么要它：音频没有内嵌封面、容器里没有视频轨这类情况**永远**生成不出缩略图，
/// 但客户端每渲染一次卡片就会请求一次。没有负缓存时每轮都白跑一遍 ffmpeg
/// （日志里能看到同一批 mp3 在 18:14 / 18:51 / 18:52 反复 generate failed）。
///
/// 用源文件身份（size|mtime）做值：文件被换了（重新压过、补了封面）就自动失效，
/// 不需要用户手动清缓存。
fn node_thumb_fail_lock() -> &'static Mutex<HashMap<String, String>> {
    static MAP: OnceLock<Mutex<HashMap<String, String>>> = OnceLock::new();
    MAP.get_or_init(|| Mutex::new(HashMap::new()))
}

fn node_thumb_fail_get(key: &str, identity: &str) -> bool {
    let map = node_thumb_fail_lock()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    map.get(key).map(String::as_str) == Some(identity)
}

fn node_thumb_fail_put(key: &str, identity: &str) {
    let mut map = node_thumb_fail_lock()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    // 简单上限：负缓存条目极小，但也不能无限长（长期运行的节点会累积）
    if map.len() > 8192 {
        map.clear();
    }
    map.insert(key.to_string(), identity.to_string());
}

fn node_thumb_put(key: &str, bytes: Vec<u8>) {
    let mut map = node_thumb_lock().lock().unwrap_or_else(|e| e.into_inner());
    let mut total = NODE_THUMB_TOTAL_BYTES.load(Ordering::Relaxed) as usize;
    // 先清过期，再按最早插入逐出到容量以内
    let expired: Vec<String> = map
        .iter()
        .filter(|(_, e)| e.inserted_at.elapsed().as_secs() >= NODE_THUMB_TTL_SECS)
        .map(|(k, _)| k.clone())
        .collect();
    for k in &expired {
        if let Some(entry) = map.remove(k) {
            total = total.saturating_sub(entry.bytes.len());
        }
    }
    while total + bytes.len() > NODE_THUMB_MAX_BYTES {
        let oldest = map
            .iter()
            .min_by_key(|(_, e)| e.inserted_at)
            .map(|(k, _)| k.clone());
        match oldest {
            Some(k) => {
                if let Some(entry) = map.remove(&k) {
                    total = total.saturating_sub(entry.bytes.len());
                }
            }
            None => break,
        }
    }
    total = total.saturating_add(bytes.len());
    map.insert(
        key.to_string(),
        NodeThumbEntry {
            bytes,
            inserted_at: std::time::Instant::now(),
        },
    );
    NODE_THUMB_TOTAL_BYTES.store(total as u64, Ordering::Relaxed);
}

/// 生成节点服务用的 JPEG 缩略图字节：命中缓存直接返回，未命中则现场生成。
///
/// 三级缓存，从上到下逐级变慢：
/// 1. 进程内内存缓存（1 小时 TTL）—— 浏览期间重复请求走这里；
/// 2. AppData 下的磁盘缓存（按源文件身份寻址，7 天清理）—— 节点重启后不必重算；
/// 3. 现场生成（ffmpeg 优先，纯 Rust 兜底）。
///
/// **绝不写资源旁邻近缓存**（与 ensure_cover_thumbnail 的关键区别）：
/// 那是本机浏览用的路径，节点不该污染用户媒体目录。
/// 不支持的扩展名或生成失败返回 None。
pub fn generate_thumbnail_bytes(file_path: String, width: u32) -> Option<Vec<u8>> {
    let lower = file_path.to_lowercase();
    let is_plain_image = [".jpg", ".jpeg", ".png", ".webp", ".bmp", ".gif"]
        .iter()
        .any(|e| lower.ends_with(e));
    let is_image = is_plain_image
        || [".heic", ".heif", ".avif"]
            .iter()
            .any(|e| lower.ends_with(e));
    let is_video = [
        ".mp4", ".mkv", ".mov", ".avi", ".webm", ".m4v", ".flv", ".wmv", ".ts", ".m2ts", ".mpg",
        ".mpeg",
    ]
    .iter()
    .any(|e| lower.ends_with(e));
    let is_audio = [
        ".mp3", ".flac", ".aac", ".m4a", ".ogg", ".opus", ".wav", ".wma", ".ape", ".aiff", ".alac",
    ]
    .iter()
    .any(|e| lower.ends_with(e));
    if !is_image && !is_video && !is_audio {
        return None;
    }

    let key = format!("{}|{}", file_path, width);
    if let Some(cached) = node_thumb_get(&key) {
        return Some(cached);
    }

    let src_meta = std::fs::metadata(&file_path).ok();
    let orig_size = src_meta.as_ref().map(|m| m.len()).unwrap_or(0);
    // 磁盘缓存：源文件身份没变就直接读文件，跳过整条解码/转码链路。
    // 这一层决定「节点重启后第一次浏览」是否还要重新生成整屏封面。
    let source_identity = src_meta.as_ref().map(file_identity).unwrap_or_default();
    // 自定义封面（用户截图）变化也要让负缓存/磁盘缓存换 key。
    let identity = node_thumb_identity(&file_path, width, &source_identity);
    // 负缓存：同身份下已经判定过「生成不出来」就直接返回，别再跑一遍 ffmpeg
    if node_thumb_fail_get(&key, &identity) {
        sw_debug!(
            "[node-thumb] cache-hit(fail) | src={} | w={}",
            file_path,
            width
        );
        return None;
    }
    let disk_path = node_thumb_disk_path(&file_path, width, &identity);
    if let Some(bytes) = node_thumb_disk_get(&disk_path) {
        sw_debug!(
            "[node-thumb] cache-hit(disk) | src={} | w={} | bytes={}B",
            file_path,
            width,
            bytes.len()
        );
        // 回填内存缓存，后续命中不再付一次读盘
        node_thumb_put(&key, bytes.clone());
        return Some(bytes);
    }

    // 用户通过「截取当前画面作为封面」写入的相邻缓存优先。
    // 否则节点每次都从视频第 3 秒重新抽帧，截图永远不会出现在列表里。
    // 仅接受有效 JPEG；失败/零字节残留继续走自动抽帧。
    if is_video {
        let exact = adjacent_cache_path(std::path::Path::new(&file_path), width);
        let mut candidates: Vec<std::path::PathBuf> = exact.into_iter().collect();
        // 截图按网格封面宽度生成，而预览原图可能请求另一个宽度。
        // 精确档不存在时，复用同视频已有的任意有效自定义封面（仅这一个文件），
        // 避免「截图成功但大图/其它宽度仍显示自动抽帧的旧画面」。
        if let Some(parent) = std::path::Path::new(&file_path).parent() {
            let tmp_dir = parent.join(".SlimeWorks").join("tmp");
            let file_name = std::path::Path::new(&file_path)
                .file_name()
                .map(|n| n.to_string_lossy().to_string())
                .unwrap_or_default();
            if !file_name.is_empty() {
                if let Ok(entries) = std::fs::read_dir(tmp_dir) {
                    let suffix_prefix = format!("{}_w", file_name);
                    let mut others: Vec<_> = entries
                        .flatten()
                        .map(|e| e.path())
                        .filter(|p| {
                            p.file_name()
                                .and_then(|n| n.to_str())
                                .map(|n| n.starts_with(&suffix_prefix) && n.ends_with(".jpg"))
                                .unwrap_or(false)
                        })
                        .collect();
                    others.sort();
                    candidates.extend(others);
                }
            }
        }
        for custom_cover in candidates {
            let Ok(bytes) = std::fs::read(&custom_cover) else { continue };
            if bytes.is_empty() || !looks_like_jpeg(&bytes) {
                continue;
            }
            node_thumb_put(&key, bytes.clone());
            node_thumb_disk_put(&disk_path, &bytes);
            return Some(bytes);
        }
    }

    let t0 = std::time::Instant::now();
    // 统一先走 ffmpeg：常规位图用纯 Rust 的 image crate 解码缩放，release 约 196ms/张、
    // debug 约 1.9s/张，而 ffmpeg 子进程不受构建 profile 影响（实测快一个数量级）。
    // 远程列表一屏几十张封面时，这一档直接决定上行能不能被喂饱。
    // ffmpeg 缺失或解码失败时再回退纯 Rust，不丢功能。
    let generated = if is_plain_image {
        // 先 ffmpeg（内部自己取池），失败再回退纯 Rust 解码；
        // 回退路径同样占池：解码+缩放是 CPU 密集的，不设上限时一屏几十张
        // 同时解码会把节点 CPU 打满、其它请求一起被拖慢。
        generate_via_ffmpeg_temp(&file_path, width, is_video, is_audio, t0, orig_size)
            .or_else(|| {
                acquire_node_thumb_permit();
                let _permit = NodeThumbPermit;
                resize_to_jpeg_bytes(&file_path, width)
            })
    } else {
        // 视频/音频/HEIC/AVIF：ffmpeg 只能输出到文件，写系统临时文件、读完立即删除，不留持久产物
        generate_via_ffmpeg_temp(&file_path, width, is_video, is_audio, t0, orig_size)
    };

    match generated {
        Some(bytes) if !bytes.is_empty() => {
            sw_debug!(
                "[node-thumb] generate | src={} | w={} | bytes={}B | elapsed={:?}",
                file_path,
                width,
                bytes.len(),
                t0.elapsed()
            );
            // 落盘一份，下次（含节点重启后）直接读文件发出
            node_thumb_disk_put(&disk_path, &bytes);
            let out = bytes.clone();
            node_thumb_put(&key, bytes);
            Some(out)
        }
        _ => {
            sw_debug!(
                "[node-thumb] generate failed | src={} | w={}",
                file_path,
                width
            );
            // 失败也要记一笔负缓存：绝大多数失败是「音频没有内嵌封面」这类
            // 不可恢复的结论，源文件不变就永远生成不出来。不缓存的话客户端
            // 每次请求都会重跑一遍 ffmpeg（实测一屏音频每轮几十次白跑）。
            node_thumb_fail_put(&key, &identity);
            None
        }
    }
}

/// 纯内存位图缩放：解码 → 快速重采样 → JPEG 编码到内存缓冲，全程不落盘。
fn resize_to_jpeg_bytes(src: &str, width: u32) -> Option<Vec<u8>> {
    let bytes = std::fs::read(src).ok()?;
    let img = image::load_from_memory(&bytes).ok()?;
    let orig_w = img.width();
    let orig_h = img.height();
    if orig_w == 0 {
        return None;
    }
    let target_w = width.min(orig_w);
    let target_h = ((orig_h as f64) * (target_w as f64) / (orig_w as f64)) as u32;
    // thumbnail 是专为大比例缩小设计的快速重采样（整数箱式滤波），
    // 在「2400 万像素 → 240 宽」这种 20 倍以上缩小时比 resize_exact(Triangle)
    // 快数倍，观感差别在缩略图尺寸下看不出来。
    let resized = img.thumbnail(target_w.max(1), target_h.max(1));
    let mut buf = std::io::Cursor::new(Vec::new());
    resized.write_to(&mut buf, image::ImageFormat::Jpeg).ok()?;
    Some(buf.into_inner())
}

/// 借 ffmpeg 生成到系统临时文件（复用既有 try_ffmpeg_* 逻辑），读回字节后立即删除，
/// 不在资源旁留下任何缓存产物。
fn generate_via_ffmpeg_temp(
    src: &str,
    width: u32,
    is_video: bool,
    is_audio: bool,
    t0: std::time::Instant,
    orig_size: u64,
) -> Option<Vec<u8>> {
    let seq = NODE_THUMB_TEMP_SEQ.fetch_add(1, Ordering::Relaxed);
    let dst = std::env::temp_dir().join(format!(
        "slimeworks_node_thumb_{}_{:x}_w{}.jpg",
        std::process::id(),
        seq,
        width
    ));
    // 无封面的音频每来一次请求就重抽一趟 ffmpeg：先查进程内负缓存。
    // 节点侧一律不落磁盘产物，所以这份结论只在本进程有效（重启后重抽一次即可恢复）。
    let audio_identity = if is_audio {
        std::fs::metadata(src).ok().map(|m| file_identity(&m))
    } else {
        None
    };
    if let Some(audio_identity) = audio_identity.as_deref() {
        if audio_cover_absent_in_memory(src, audio_identity) {
            return None;
        }
    }
    acquire_node_thumb_permit();
    let _permit = NodeThumbPermit;
    let ok = if is_video {
        try_ffmpeg_video_frame(src, &dst, width, t0, orig_size)
    } else if is_audio {
        let outcome = try_ffmpeg_audio_cover(src, &dst, width, t0, orig_size);
        if matches!(outcome, AudioCoverOutcome::NoArt) {
            if let Some(audio_identity) = audio_identity.as_deref() {
                remember_audio_cover_absent(src, audio_identity);
            }
        }
        matches!(outcome, AudioCoverOutcome::Found)
    } else {
        try_ffmpeg_resize(src, &dst, width, t0, orig_size)
    };
    let bytes = if ok {
        std::fs::read(&dst).ok().filter(|b| !b.is_empty())
    } else {
        None
    };
    let _ = std::fs::remove_file(&dst);
    bytes
}

static MEDIA_COLLECTIONS: OnceLock<Arc<Mutex<Vec<MediaCollection>>>> = OnceLock::new();
/// MEDIA_ITEMS 使用可清除模式：OnceLock 持有 Mutex，Mutex 持有 Option<Vec>。
/// - None  = 未加载（首次或被 release_items_from_memory 清除后）
/// - Some  = 已从数据库加载到内存
/// 通过 release_items_from_memory() 可将 Option 设为 None，Vec 被 drop，内存立刻归还给 OS。
static MEDIA_ITEMS: OnceLock<Mutex<Option<Vec<MediaItem>>>> = OnceLock::new();
/// 最近一次访问 MEDIA_ITEMS 的 Unix 时间戳（秒）。供空闲检测使用。
static LAST_MEDIA_ITEMS_ACCESS_SECS: AtomicU64 = AtomicU64::new(0);
static MEDIA_FOLDERS: OnceLock<Arc<Mutex<Vec<MediaFolder>>>> = OnceLock::new();
/// 数据库初始化成功标记。只缓存「成功」结果：失败时不写入，
/// 下次调用会重试（若数据库文件被另一进程独占锁定，锁定解除后即可恢复，
/// 避免失败被永久缓存导致本进程内收藏等数据读写永久失效）。
static DB_INIT_RESULT: OnceLock<()> = OnceLock::new();
/// 首开串行锁：`DB_INIT_RESULT` 只防"成功后重复"，防不了**并发首开**——
/// 远程节点一次请求会并发送出 list_media_collections / folders / smart_folders
/// 三个动作，三线程同时 db_init 同一个 redb 文件时，独占锁只让一个赢家通过，
/// 其余全拿 "Failed to create/open database"，然后拿着没绑定的表把**空结果
/// 永久缓存进 OnceLock**（症状：移动端只见文件夹、不见资源）。
/// 后来者在这把锁上排队，等赢家开完再走人。
static DB_INIT_MUTEX: Mutex<()> = Mutex::new(());
/// 初始化失败期（磁盘/权限/别的进程占着库文件）各 getter 返回的兜底空表：
/// 不进真正的缓存 OnceLock，故障解除后下一次调用照常加载真数据——
/// 落册的永远是"至少初始化成功过"之后读到的内容，不会把故障期空态钉死。
static EMPTY_COLLECTIONS: OnceLock<Arc<Mutex<Vec<MediaCollection>>>> = OnceLock::new();
static EMPTY_FOLDERS: OnceLock<Arc<Mutex<Vec<MediaFolder>>>> = OnceLock::new();
static EMPTY_SMART_FOLDERS: OnceLock<Arc<Mutex<Vec<SmartFolder>>>> = OnceLock::new();

/// Returns the platform-specific default base dir for app data.
fn app_data_base() -> String {
    #[cfg(windows)]
    return std::env::var("APPDATA").unwrap_or_else(|_| ".".to_string());
    // iOS 与 macOS 共用 Apple 标准可写目录（容器内 Library/Application Support），
    // 不能用 Linux 的 XDG 约定（$HOME/.local/share 在 iOS 沙盒里建目录会被拒）。
    #[cfg(any(target_os = "macos", target_os = "ios"))]
    return {
        let home = std::env::var("HOME").unwrap_or_else(|_| ".".to_string());
        format!("{}/Library/Application Support", home)
    };
    #[cfg(not(any(windows, target_os = "macos", target_os = "ios")))]
    return std::env::var("XDG_DATA_HOME").unwrap_or_else(|_| {
        let home = std::env::var("HOME").unwrap_or_else(|_| ".".to_string());
        format!("{}/.local/share", home)
    });
}

/// Returns the platform-specific default path for the media DB file.
fn default_db_path() -> String {
    let dir = std::path::Path::new(&app_data_base()).join("SlimeWorks");
    let _ = std::fs::create_dir_all(&dir);
    dir.join("media.db").to_string_lossy().into_owned()
}

/// Returns the directory used for video thumbnails / scrub frames.
fn thumbnail_cache_dir() -> std::path::PathBuf {
    let dir = std::path::Path::new(&app_data_base())
        .join("SlimeWorks")
        .join("library")
        .join("media")
        .join("thumbnails");
    let _ = std::fs::create_dir_all(&dir);
    dir
}

/// 媒体库内部元数据表（迁移标记等）
fn meta_table_name() -> String {
    "media_meta".to_string()
}

/// 媒体库需要绑定的全部表。
fn media_table_names() -> Vec<String> {
    vec![
        collection_table_name(),
        item_table_name(),
        folder_table_name(),
        collection_order_table_name(),
        favorites_table_name(),
        smart_folder_table_name(),
        thumbnail_task_table_name(),
        meta_table_name(),
        collection_stats_table_name(),
        collection_paths_table_name(),
        collection_item_index_table_name(),
        item_tags_table_name(),
    ]
}

// ── 缩略图任务持久化（重启后可恢复）──────────────────────────────────────────

/// 缩略图任务状态。
/// - Pending: 已入队等待执行（持久化时直接写 running 字符串，未直接使用此变体）
/// - Running: 正在执行中（进程崩溃后重启会作为 pending 重投）
/// - Done: 已成功（理论上不入库，磁盘缓存即真相）
/// - Failed: 生成失败（重启时也会重新入队重试）
#[allow(dead_code)]
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum ThumbnailTaskStatus {
    Pending,
    Running,
    Done,
    Failed,
}

impl ThumbnailTaskStatus {
    fn as_str(&self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::Running => "running",
            Self::Done => "done",
            Self::Failed => "failed",
        }
    }
}

/// 缩略图任务持久化记录（存储于 media_thumbnail_tasks 表）。
#[derive(Debug, Clone, serde::Serialize, serde::Deserialize)]
pub struct ThumbnailTaskRecord {
    pub file_path: String,
    pub width: u32,
    pub status: String,
    pub retries: u32,
    pub updated_at: i64,
}

fn thumbnail_task_table_name() -> String {
    "media_thumbnail_tasks".to_string()
}

fn thumb_task_key(file_path: &str, width: u32) -> String {
    format!("{}|{}", file_path, width)
}

/// 本次会话内各缩略图任务的累计重试次数，key 同 `thumb_task_key`。
///
/// 取代 mark/complete 里各一次 `db_get`：读回旧记录纯粹只为了拿 retries，
/// 而这条记录刚刚就是本函数自己写的。放内存后单张缩略图的任务状态落库
/// 从 3 次事务降到 2 次。启动恢复与按路径清理时会同步维护，保证跨重启连续。
static THUMB_RETRY_COUNTS: OnceLock<Mutex<HashMap<String, u32>>> = OnceLock::new();

fn thumb_retry_map() -> &'static Mutex<HashMap<String, u32>> {
    THUMB_RETRY_COUNTS.get_or_init(|| Mutex::new(HashMap::new()))
}

fn bump_thumb_retry_count(key: &str) -> u32 {
    let mut map = thumb_retry_map()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let next = map.get(key).copied().unwrap_or(0) + 1;
    map.insert(key.to_string(), next);
    next
}

fn thumb_retry_count(key: &str) -> u32 {
    let map = thumb_retry_map()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    map.get(key).copied().unwrap_or(0)
}

fn forget_thumb_retry_count(key: &str) {
    if let Ok(mut map) = thumb_retry_map().lock() {
        map.remove(key);
    }
}

/// 标记缩略图任务为 running（若不存在则插入），retries 自增。
/// 在真正开始生成（acquire permit 后、调用 ffmpeg 之前）调用。
fn mark_thumbnail_task_running(file_path: &str, width: u32) {
    let key = thumb_task_key(file_path, width);
    let now = Utc::now().timestamp();
    let record = ThumbnailTaskRecord {
        file_path: file_path.to_string(),
        width,
        status: ThumbnailTaskStatus::Running.as_str().to_string(),
        retries: bump_thumb_retry_count(&key),
        updated_at: now,
    };
    if let Ok(json) = serde_json::to_string(&record) {
        let _ = db_module::db_set(thumbnail_task_table_name(), key, json);
    }
}

/// 标记缩略图任务结束（结论已定或失败）。
/// - 结论已定：删除任务记录（磁盘缓存/负缓存标记即真相，无需保留任务状态）
/// - 失败：更新为 failed 状态保留记录以便重启时重投重试
fn complete_thumbnail_task(file_path: &str, width: u32, settled: bool) {
    let key = thumb_task_key(file_path, width);
    if settled {
        forget_thumb_retry_count(&key);
        let _ = db_module::db_delete(thumbnail_task_table_name(), key);
        return;
    }
    let now = Utc::now().timestamp();
    let record = ThumbnailTaskRecord {
        file_path: file_path.to_string(),
        width,
        status: ThumbnailTaskStatus::Failed.as_str().to_string(),
        retries: thumb_retry_count(&key),
        updated_at: now,
    };
    if let Ok(json) = serde_json::to_string(&record) {
        let _ = db_module::db_set(thumbnail_task_table_name(), key, json);
    }
}

/// 获取所有未完成缩略图任务（pending/running/failed 全部）。
/// 用于应用启动时恢复未完成任务队列，failed 也会重新入队让用户能重试。
pub fn get_all_pending_thumbnail_tasks() -> Result<Vec<ThumbnailTaskRecord>, String> {
    ensure_db_initialized();
    let _ = db_module::db_register_table(thumbnail_task_table_name());
    let records = db_module::db_list_all(thumbnail_task_table_name())
        .map_err(|e| format!("读取缩略图任务表失败: {}", e))?;
    let mut result = Vec::new();
    for record in records {
        if let Ok(task) = serde_json::from_str::<ThumbnailTaskRecord>(&record.value) {
            if task.status != ThumbnailTaskStatus::Done.as_str() {
                // 顺带把 retries 灌回内存表，保证跨重启的重试计数连续
                // （见 `THUMB_RETRY_COUNTS`，落库路径上已不再回读 DB）。
                if let Ok(mut map) = thumb_retry_map().lock() {
                    map.entry(thumb_task_key(&task.file_path, task.width))
                        .or_insert(task.retries);
                }
                result.push(task);
            }
        }
    }
    Ok(result)
}

/// 按 file_path 删除所有关联的缩略图任务记录（含不同 width 的所有变体）。
/// 在删除集合/文件时调用，避免"幽灵任务"在重启后被重新入队反复重试已不存在的文件。
/// thumbnail_task_key 格式为 `file_path|width`，相同 file_path 的 key 共享前缀。
fn delete_thumbnail_tasks_for_file_path(file_path: &str) {
    delete_thumbnail_tasks_for_file_paths(std::slice::from_ref(&file_path.to_string()));
}

/// 批量版本：一趟 `db_list_all` + 一个删除事务。
/// 单路径版本被集合删除按文件逐个调用时，代价是「文件数 × 全表扫描」；
/// 合并后与文件数无关。
fn delete_thumbnail_tasks_for_file_paths(file_paths: &[String]) {
    if file_paths.is_empty() {
        return;
    }
    let _ = db_module::db_register_table(thumbnail_task_table_name());
    let targets: std::collections::HashSet<&str> = file_paths.iter().map(|p| p.as_str()).collect();
    let Ok(records) = db_module::db_list_all(thumbnail_task_table_name()) else {
        return;
    };
    // key 形如 `file_path|width`，width 不含 '|'，故按最后一段切分即可还原 file_path。
    // 用集合查找替代逐前缀比对，否则「文件数 × 记录数」的字符串比较又绕回原问题。
    let keys: Vec<String> = records
        .into_iter()
        .map(|r| r.key)
        .filter(|key| match key.rsplit_once('|') {
            Some((file_path, _)) => targets.contains(file_path),
            None => false,
        })
        .collect();
    if keys.is_empty() {
        return;
    }
    let deleted = keys.len();
    // 同步清掉内存里的重试计数，避免长期驻留
    if let Ok(mut map) = thumb_retry_map().lock() {
        for key in &keys {
            map.remove(key);
        }
    }
    // 音频「无封面」的进程内负缓存同理：文件都没了，结论也就没必要留着
    if let Ok(mut map) = audio_cover_absent_map().lock() {
        for target in targets.iter() {
            map.remove(*target);
        }
    }
    if let Err(error) = db_module::db_batch_write(thumbnail_task_table_name(), Vec::new(), keys) {
        sw_debug!("[thumb-task] 批量清理任务记录失败: {}", error);
        return;
    }
    sw_debug!(
        "[thumb-task] 清理 {} 个 file_path 关联任务 {} 条",
        file_paths.len(),
        deleted
    );
}

/// RAII 守卫：drop 时自动调用 complete_thumbnail_task 标记任务完成状态。
/// 配合 `settled` 字段，调用方在 return 前设置 settled=true 即可让 drop 自动销掉记录。
struct ThumbTaskGuard {
    file_path: String,
    width: u32,
    /// true = 结论已定（出了图，或确认资源根本没有封面），删除任务记录；
    /// false = 失败，保留 failed 供重启重试。
    settled: bool,
}

impl Drop for ThumbTaskGuard {
    fn drop(&mut self) {
        complete_thumbnail_task(&self.file_path, self.width, self.settled);
    }
}

/// Initialise the DB exactly once.  Returns the error string on failure.
/// Exposed publicly so Dart can call it explicitly at startup.
pub fn initialize_db() -> Result<(), String> {
    // 已成功过：直接返回（幂等）
    if DB_INIT_RESULT.get().is_some() {
        return Ok(());
    }
    // 首开串行化：上面那道检查挡不住并发——N 个线程一起走到这里，
    // 就会各自拿同一个 redb 文件去撞独占锁，只有赢家开得住，其余全拿
    // "Failed to create/open database" 回去，上层再把"读失败"当"库里没数据"
    // 缓存掉（本次节点事故的源头）。在这里排队，拿锁后复查，赢家的结果立即可用。
    // 持锁方万一 panic 也不该让后续调用全部跟着炸：从毒化中恢复继续走。
    let _guard = DB_INIT_MUTEX.lock().unwrap_or_else(|e| e.into_inner());
    if DB_INIT_RESULT.get().is_some() {
        return Ok(());
    }
    let path = default_db_path();
    sw_info!("[media_db] Initializing DB at: {}", path);
    match db_module::db_init(path.clone()) {
        Ok(_) => {
            sw_info!("[media_db] DB initialized successfully");
            // 将媒体库全部表绑定到 media.db，避免历史上多模块共享全局单例
            // 时因初始化顺序不同导致数据写入错误文件的问题
            let mut bind_failed: Option<String> = None;
            for table in media_table_names() {
                if let Err(e) = db_module::db_bind_table(table.clone(), path.clone()) {
                    sw_warn!("[media_db] 绑定表 {} 失败: {}", table, e);
                    bind_failed = Some(format!("{}: {}", table, e));
                }
            }
            // 绑定失败不能写初始化标记：否则所有读写会静默落到未绑定的表上。
            if let Some(err) = bind_failed {
                return Err(format!("初始化媒体数据库失败，绑定表失败: {err}"));
            }
            migrate_scattered_media_data(&path);
            // 仅在成功时写入标记；失败不缓存，下次调用可重试
            let _ = DB_INIT_RESULT.set(());
            Ok(())
        }
        Err(e) => {
            // {:?} 打出 anyhow 全链，定位到具体 OS 错误（权限/路径）
            sw_info!("[media_db] DB init failed: {:?}", e);
            Err(e)
        }
    }
}

/// 一次性迁移：历史上全局 db 单例「先到先得」时，媒体数据可能被写入其他模块的
/// 文件（如 music_player.db）。这里把散落记录合并回 media.db（幂等，只执行一次）。
fn migrate_scattered_media_data(media_db_path: &str) {
    // 幂等标记：已迁移过则跳过
    if let Ok(Some(flag)) = db_module::db_get(meta_table_name(), "scatter_merged_v1".to_string()) {
        if flag == "1" {
            return;
        }
    }

    let base = std::path::Path::new(&app_data_base()).join("SlimeWorks");
    let candidates = [base.join("music_player.db"), base.join("db.redb")];
    let tables: Vec<String> = media_table_names()
        .into_iter()
        .filter(|t| *t != meta_table_name())
        .collect();

    let dst_modified = std::fs::metadata(media_db_path)
        .and_then(|m| m.modified())
        .ok();

    let mut failed = false;
    for candidate in &candidates {
        let src = candidate.to_string_lossy().into_owned();
        if src == media_db_path || !candidate.exists() {
            continue;
        }
        // 常规表：只补齐目标缺失的记录，不覆盖已有数据
        match db_module::db_merge_tables(
            src.clone(),
            media_db_path.to_string(),
            tables.clone(),
            false,
        ) {
            Ok(n) if n > 0 => sw_info!("[media_db] 从 {} 合并散落记录 {} 条", src, n),
            Ok(_) => {}
            Err(e) => {
                // 失败不写完成标记，下次启动继续尝试，避免数据永久漏迁。
                failed = true;
                sw_warn!("[media_db] 合并 {} 失败: {}", src, e);
            }
        }
        // 收藏/排序：若候选文件比 media.db 更新，说明最近会话写在了候选文件，
        // 用候选文件的收藏与排序覆盖（取最新状态）
        let src_newer = match (
            std::fs::metadata(candidate).and_then(|m| m.modified()).ok(),
            dst_modified,
        ) {
            (Some(s), Some(d)) => s > d,
            _ => false,
        };
        if src_newer {
            for table in [favorites_table_name(), collection_order_table_name()] {
                match db_module::db_merge_tables(
                    src.clone(),
                    media_db_path.to_string(),
                    vec![table.clone()],
                    true,
                ) {
                    Ok(n) if n > 0 => {
                        sw_info!("[media_db] 从 {} 覆盖合并 {} {} 条", src, table, n)
                    }
                    Ok(_) => {}
                    Err(e) => {
                        failed = true;
                        sw_warn!("[media_db] 覆盖合并 {} 失败: {}", table, e);
                    }
                }
            }
        }
    }
    if !failed {
        let _ = db_module::db_set(
            meta_table_name(),
            "scatter_merged_v1".to_string(),
            "1".to_string(),
        );
    }
}

/// Ensures the DB is initialized (idempotent, no-op after first call).
fn ensure_db_initialized() {
    let _ = initialize_db();
}

/// Try to extract a single thumbnail frame from `video_path` using the system
/// ffmpeg binary.  The frame is cached at `thumbnails/{id}.jpg` and the path
/// returned on success.
#[allow(dead_code)]
fn try_extract_video_thumbnail(video_path: &str, thumb_id: &str) -> Option<String> {
    let dir = thumbnail_cache_dir();
    let out = dir.join(format!("{}.jpg", thumb_id));
    if out.exists() {
        return Some(out.to_string_lossy().into_owned());
    }
    let out_str = out.to_string_lossy().into_owned();
    // Try progressively earlier seek positions in case the video is short.
    // -ss 放 -i 之前（输入 seek）：放后面会从文件头解码丢弃到目标点，大文件上等于全量读盘。
    for seek in &["00:00:10", "00:00:03", "00:00:00"] {
        let ok = run_tracked_command(
            std::process::Command::new(ffmpeg_cmd())
                .args([
                    "-nostdin", "-ss", seek, "-i", video_path, "-an", "-sn", "-dn", "-vframes", "1",
                    "-q:v", "3", "-y", &out_str,
                ])
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null()),
        )
        .map(|s| s.success())
        .unwrap_or(false);
        if ok && out.exists() {
            return Some(out_str);
        }
    }
    None
}

/// Use ffprobe to get the video duration in seconds.
fn video_duration_secs(video_path: &str) -> Option<f64> {
    sw_info!("[ffprobe-start] duration | src={}", video_path);
    let out = run_tracked_command_output(
        std::process::Command::new(ffprobe_cmd())
            .args([
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "default=noprint_wrappers=1:nokey=1",
                video_path,
            ])
            .stdin(std::process::Stdio::null())
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::null()),
    )
    .ok()?;
    String::from_utf8_lossy(&out.stdout)
        .trim()
        .parse::<f64>()
        .ok()
}

/// 视频旁的邻近预览帧目录：`<视频父目录>/.SlimeWorks/video/tmp/scrub/<视频文件名>/`。
/// 与封面邻近缓存同属资源目录树，键只用文件名（不含路径），
/// 保证整个资源文件夹跨设备/跨盘符移动后缓存仍可命中。
fn adjacent_scrub_dir(video_path: &str) -> Option<std::path::PathBuf> {
    let parent = Path::new(video_path).parent()?;
    let file_name = Path::new(video_path).file_name()?;
    Some(
        parent
            .join(".SlimeWorks")
            .join("video")
            .join("tmp")
            .join("scrub")
            .join(file_name),
    )
}

/// Extract `frame_count` evenly-spaced frames from a video using system ffmpeg.
/// Frames are cached in `<视频父目录>/.SlimeWorks/video/tmp/scrub/<视频文件名>/frame_NN.jpg`.
/// Returns the list of frame file paths that were successfully created.
/// 受全局 ffmpeg 并发信号量控制，确保不会超过用户设置的并发上限。
pub fn extract_video_scrub_frames(
    video_path: String,
    frame_count: u32,
) -> Result<Vec<String>, String> {
    let n = (frame_count.max(2)) as usize;
    let frame_dir = adjacent_scrub_dir(&video_path)
        .ok_or_else(|| format!("无法计算视频邻近预览帧目录: {}", video_path))?;

    // Return cached frames if they all exist.
    let cached: Vec<String> = (0..n)
        .map(|i| {
            frame_dir
                .join(format!("frame_{:02}.jpg", i))
                .to_string_lossy()
                .into_owned()
        })
        .collect();
    if cached.iter().all(|p| std::path::Path::new(p).exists()) {
        return Ok(cached);
    }
    std::fs::create_dir_all(&frame_dir).map_err(|e| {
        format!(
            "创建预览帧目录失败（只读盘？）: {} | {}",
            frame_dir.display(),
            e
        )
    })?;
    #[cfg(target_os = "windows")]
    if let Some(sw_dir) = Path::new(&video_path)
        .parent()
        .map(|p| p.join(".SlimeWorks"))
    {
        ensure_hidden_attr(&sw_dir);
    }

    // 获取全局 ffmpeg 并发信号量（整个函数执行期间持有，内部串行启动 ffmpeg）
    acquire_thumb_permit();
    let _permit = ThumbPermit; // RAII 自动释放

    let duration = video_duration_secs(&video_path).unwrap_or(60.0).max(1.0);
    let mut paths = Vec::new();
    for i in 0..n {
        let out = frame_dir.join(format!("frame_{:02}.jpg", i));
        let out_str = out.to_string_lossy().into_owned();
        // 逐帧复用：已存在的帧直接复用，不再重复生成。
        // 避免「仅缺某一帧（如视频较短、末尾帧抽不出）就整套重抽」导致的反复重生成。
        if out.exists() {
            paths.push(out_str);
            continue;
        }
        let t = duration * i as f64 / (n - 1) as f64;
        let secs = t as u64;
        let seek = format!(
            "{:02}:{:02}:{:02}",
            secs / 3600,
            (secs % 3600) / 60,
            secs % 60
        );
        sw_info!(
            "[ffmpeg-start] scrub-frame {}/{} ss={} | src={}",
            i + 1,
            n,
            seek,
            video_path
        );
        // -ss 必须放在 -i **之前**（输入 seek，直接 seek 到最近关键帧再做小范围精确化）；
        // 放在 -i 之后是输出 seek，ffmpeg 必须从文件头开始**解码丢弃**一路到目标时间点。
        // 实测 8.8GB / 5.7 小时 / 60fps 的 SMB 网络盘视频抽 8 帧：
        //   输出 seek → 第 4 帧（约 25% 处）单帧就要 593s；
        //   输入 seek → 8 帧全部合计 3.55s（单帧 0.4~1.9s，与文件大小/远近距离无关）。
        // 卡点是「解码丢弃的路程」，不是网络传输，也不是 jpeg 编码。
        // 该文件的 GOP 是 1s，seek 到整秒恰好落在关键帧上，前置 seek 出来的帧与后置完全一致（PSNR inf）。
        // -an/-sn/-dn 顺手丢掉音轨/字幕/数据流，只为出一张图没必要顺带读一条 320kbps 的 AAC。
        let ok = run_tracked_command(
            std::process::Command::new(ffmpeg_cmd())
                .args([
                    "-nostdin",
                    "-ss",
                    &seek,
                    "-i",
                    &video_path,
                    "-an",
                    "-sn",
                    "-dn",
                    "-vframes",
                    "1",
                    "-vf",
                    "scale=320:-1",
                    "-q:v",
                    "5",
                    "-y",
                    &out_str,
                ])
                .stdin(std::process::Stdio::null())
                .stdout(std::process::Stdio::null())
                .stderr(std::process::Stdio::null()),
        )
        .map(|s| s.success())
        .unwrap_or(false);
        if ok && out.exists() {
            paths.push(out_str);
        }
    }
    if paths.is_empty() {
        Err("ffmpeg not available or failed to extract frames".to_string())
    } else {
        Ok(paths)
    }
}

fn normalize_folder_path(path: &Path) -> Result<String, String> {
    let canonical = std::fs::canonicalize(path).unwrap_or_else(|_| path.to_path_buf());
    Ok(normalize_path_string(&canonical.to_string_lossy()))
}

/// 纯字符串层面的路径规范化，**不碰文件系统**。
///
/// 存在的意义是让「同一条路径的不同写法」能相互匹配上：嵌套目录被删掉后
/// 重扫父目录时，DB 里存的历史集合路径可能带尾斜杠、混用分隔符或含 `.`/`..`，
/// 逐字比较会认不出来、于是又新建一个集合（用户看到的「幽灵集合」），
/// 而原集合还留着已删条目。
///
/// 刻意不做 canonicalize：重扫的目标目录可能已不存在（删除后重扫父目录时
/// 子目录刚被删），canonicalize 会失败并退回原样，等于什么都没规范化。
fn normalize_path_string(raw: &str) -> String {
    // 统一分隔符：Windows 上 / 与 \ 混用是常态
    let unified = raw.replace('\\', "/");
    // Windows canonicalize 的 \\?\ 前缀会陷在字符串里，剥掉才与普通写法一致
    let unified = unified.strip_prefix("//?/").unwrap_or(&unified).to_string();
    // 盘符统一大写，避免 C: / c: 分家
    let mut normalized = String::with_capacity(unified.len());
    let mut chars = unified.chars().peekable();
    if unified.len() >= 2 && unified.as_bytes()[1] == b':' {
        let drive = unified.chars().next().unwrap_or('\0');
        normalized.push(drive.to_ascii_uppercase());
        normalized.push(':');
        chars.next();
        chars.next();
    }
    // lexical 折叠 . 与 ..，不解析符号链接
    let rest: String = chars.collect();
    let absolute = rest.starts_with('/');
    let mut segments: Vec<&str> = Vec::new();
    for segment in rest.split('/') {
        match segment {
            "" | "." => continue,
            ".." => {
                // 绝对路径上多出来的 .. 直接丢弃（不能越过根）；相对路径则保留
                if matches!(segments.last(), Some(&last) if last != "..") {
                    segments.pop();
                } else if !absolute {
                    segments.push("..");
                }
            }
            other => segments.push(other),
        }
    }
    if absolute || normalized.ends_with(':') {
        normalized.push('/');
    }
    normalized.push_str(&segments.join("/"));
    // 尾斜杠统一去掉（根目录 "/" 除外），否则「/a/b」与「/a/b/」是两个集合
    while normalized.len() > 1 && normalized.ends_with('/') {
        if normalized == "/" {
            break;
        }
        normalized.pop();
    }
    if normalized.is_empty() {
        normalized.push('/');
    }
    normalized
}

/// 两条路径是否指向同一目录（按规范化后的字符串比较）。
fn paths_equivalent(left: &str, right: &str) -> bool {
    if left == right {
        return true;
    }
    normalize_path_string(left) == normalize_path_string(right)
}

fn collection_table_name() -> String {
    "media_collections".to_string()
}

fn item_table_name() -> String {
    "media_items".to_string()
}

/// 集合 → 条目 ID 列表的索引表（collection_id → JSON 字符串数组）。
///
/// 为什么需要它：`media_items` 按条目 ID 存，「取某个集合的条目」历史上只能
/// 把整张表（38 万条 / 511MB）冷加载进内存再过滤——点开一个集合就要付 1.3s+
/// 的整表代价，且节点空闲线程 5 分钟释放缓存后每次都要重付。
/// 有了这张小索引，单集合读只取自己那几百条记录，一个读事务搞定。
fn collection_item_index_table_name() -> String {
    "media_collection_item_index".to_string()
}

/// 索引表只注册一次（理由同 [ensure_aggregate_table_registered]）。
fn ensure_item_index_table_registered() {
    static REGISTERED: std::sync::Once = std::sync::Once::new();
    REGISTERED.call_once(|| {
        let _ = db_module::db_register_table(collection_item_index_table_name());
    });
}

/// 读单个集合的条目 ID 索引；读不到（旧库未回填）返回 None。
fn load_collection_item_ids(collection_id: &str) -> Option<Vec<String>> {
    ensure_item_index_table_registered();
    let record = db_module::db_get(
        collection_item_index_table_name(),
        collection_id.to_string(),
    )
    .ok()
    .flatten()?;
    serde_json::from_str::<Vec<String>>(&record).ok()
}

/// 写一批集合的条目 ID 索引（单事务）。空数组也要写：它表示「确认为空集合」，
/// 与「没记录（旧库待回填）」是两种语义。
fn persist_collection_item_ids(entries: &[(String, Vec<String>)]) -> Result<(), String> {
    if entries.is_empty() {
        return Ok(());
    }
    ensure_item_index_table_registered();
    let sets = entries
        .iter()
        .filter_map(|(collection_id, ids)| {
            serde_json::to_string(ids)
                .ok()
                .map(|value| db_module::DbRecord {
                    key: collection_id.clone(),
                    value,
                })
        })
        .collect::<Vec<_>>();
    db_module::db_batch_write(collection_item_index_table_name(), sets, Vec::new())
        .map(|_| ())
        .map_err(|e| e.to_string())
}

fn folder_table_name() -> String {
    "media_folders".to_string()
}

fn get_collections() -> &'static Arc<Mutex<Vec<MediaCollection>>> {
    // 初始化没成功就不落册：OnceLock 一旦在故障期吃进这张空表，
    // 之后哪怕库恢复了也永远读到 0 条（本次节点事故的放大器）。
    // 失败期返回不落册的空集合兜底，下次调用继续重试。
    if initialize_db().is_err() {
        return EMPTY_COLLECTIONS.get_or_init(|| Arc::new(Mutex::new(Vec::new())));
    }
    MEDIA_COLLECTIONS.get_or_init(|| {
        let collections = Arc::new(Mutex::new(Vec::new()));
        let _ = db_module::db_register_table(collection_table_name());
        if let Ok(records) = db_module::db_list_all(collection_table_name()) {
            if let Ok(mut guard) = collections.lock() {
                for record in records {
                    if let Ok(collection) = serde_json::from_str::<MediaCollection>(&record.value) {
                        guard.push(collection);
                    }
                }
            }
        }
        collections
    })
}

/// 取条目缓存锁。
///
/// 历史上这里直接 `lock()` 后 `map_err`，于是「某次持锁期间 panic」会把锁永久
/// 毒化：此后所有 lock 一律返回 Err，媒体库全功能瘫痪直到重启进程。锁内保护的
/// 只是一个 `Option<Vec<MediaItem>>`，即使 poison 也不可能留下半更新的结构，
/// 所以直接取回内层数据继续用（`into_inner`）——这才是这类纯数据锁的正确语义。
fn lock_items() -> std::sync::MutexGuard<'static, Option<Vec<MediaItem>>> {
    items_mutex().lock().unwrap_or_else(|e| e.into_inner())
}

/// 加载条目并确认缓存已就绪；失败返回中文 Err，不返回 panic。
///
/// 调用方拿到的仍是锁内的 `Option`，用 [items_or_err] 取引用而不是 `unwrap()`：
/// 在持锁期间 panic 会把 items_mutex 毒化（本轮修复的核心问题）。
/// 刻意返回 `Result<(), _>` 而不是 `Result<Vec<_>, _>`——整表是几十万条，
/// 无谓的 clone 代价远超这点语法糖。
fn ensure_items_ready(
    guard: &mut Option<Vec<MediaItem>>,
) -> Result<(), String> {
    ensure_items_loaded(guard)?;
    // 极少数情况下别的线程刚好把缓存清回 None（release_items_from_memory），
    // 再补一次加载；仍然拿不到才算真失败。
    ensure_items_loaded(guard)
}

/// 从已就绪的缓存里取条目引用；没就绪时报中文错误而不是 unwrap。
fn items_or_err(items: &Option<Vec<MediaItem>>) -> Result<&Vec<MediaItem>, String> {
    items
        .as_ref()
        .ok_or_else(|| "媒体条目缓存暂不可用，请稍后重试".to_string())
}

/// 返回 MEDIA_ITEMS 静态 Mutex 的引用。
/// OnceLock 保证 Mutex 本身只初始化一次；其内 Option<Vec> 可随时清空再重载。
fn items_mutex() -> &'static Mutex<Option<Vec<MediaItem>>> {
    MEDIA_ITEMS.get_or_init(|| {
        ensure_db_initialized();
        let _ = db_module::db_register_table(item_table_name());
        Mutex::new(None) // 不立即加载，懒加载以节省启动内存
    })
}

/// 若 guard 中的 Option 为 None，则从数据库中加载所有条目到内存；
/// 同时记录访问时间戳供空闲检测使用。
///
/// 返回 Err 表示「数据库没就绪、条目也没能加载出来」：调用方必须把这次失败
/// 当成一次普通错误上报，绝不能 `as_ref().unwrap()`——那会在**持锁期间** panic，
/// 把 items_mutex 毒化，媒体库从此永久瘫痪。
fn ensure_items_loaded(items: &mut Option<Vec<MediaItem>>) -> Result<(), String> {
    // 更新最近访问时间戳
    let now_secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    LAST_MEDIA_ITEMS_ACCESS_SECS.store(now_secs, Ordering::Relaxed);

    if items.is_none() {
        // 【临时埋点】冷加载整张 media_items 表：远程节点首次取数时的主要耗时来源
        let load_started = std::time::Instant::now();
        // 库还没开成先补一次初始化（首开竞态已被 initialize_db 的串行锁消掉，
        // 这里主要兜"整个进程第一次碰条目"的顺序问题）。
        // init_ok 与否决定读失败时的语义：开库成功时"表不存在"是新库的正常
        // 空态（首次写入才会建表），必须缓存成空表；开库都没成功才是故障期，
        // 不落册、下次重试。
        let init_ok = initialize_db().is_ok();
        match db_module::db_list_all(item_table_name()) {
            Ok(records) => {
                let mut data = Vec::new();
                for record in records {
                    if let Ok(item) = serde_json::from_str::<MediaItem>(&record.value) {
                        data.push(item);
                    }
                }
                sw_info!(
                    "[media_cache] 从数据库加载媒体条目到内存，共 {} 条(+{:.3}s)",
                    data.len(),
                    load_started.elapsed().as_secs_f64()
                );
                *items = Some(data);
            }
            Err(e) if init_ok => {
                // 库已开成，读失败按空态落册（与修复前的行为一致，调用方
                // 依赖 ensure_items_loaded 之后 guard 一定是 Some）
                sw_warn!("[media_cache] 媒体条目读取失败，按空表落册: {}", e);
                *items = Some(Vec::new());
            }
            // 库都没开成：不落 Some(空)，保持 None 下次访问再重试，
            // 免得把故障期的空态永久缓存（同 get_collections 的落册守卫）
            Err(e) => {
                sw_warn!(
                    "[media_cache] 加载媒体条目失败且数据库未就绪，本次不缓存，下次重试: {}",
                    e
                );
                return Err(format!("媒体数据库尚未就绪，无法加载媒体条目: {}", e));
            }
        }
    }
    Ok(())
}

/// 将 MEDIA_ITEMS 内存缓存清空（设回 None），Vec 被 drop，内存立即归还给 OS。
/// 下次调用 items_mutex() 后仍可通过 ensure_items_loaded 重新从 DB 加载。
pub fn release_items_from_memory() {
    if let Some(mutex) = MEDIA_ITEMS.get() {
        if let Ok(mut guard) = mutex.lock() {
            let count = guard.as_ref().map(|v| v.len()).unwrap_or(0);
            if count > 0 {
                *guard = None;
                LAST_MEDIA_ITEMS_ACCESS_SECS.store(0, Ordering::Relaxed);
                sw_info!("[media_cache] 已释放媒体条目内存缓存，共 {} 条", count);
            }
        }
    }
}

/// 若距最近一次访问超过 idle_threshold_secs 秒且缓存非空，则自动释放内存。
/// 供节点服务器空闲检测线程调用。返回是否触发了释放操作。
pub fn check_and_release_if_idle(idle_threshold_secs: u64) -> bool {
    let last_access = LAST_MEDIA_ITEMS_ACCESS_SECS.load(Ordering::Relaxed);
    if last_access == 0 {
        return false; // 未曾加载过，无需释放
    }
    let now_secs = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_secs();
    if now_secs.saturating_sub(last_access) > idle_threshold_secs {
        release_items_from_memory();
        true
    } else {
        false
    }
}

fn get_folders() -> &'static Arc<Mutex<Vec<MediaFolder>>> {
    // 同 get_collections：故障期不落册空表
    if initialize_db().is_err() {
        return EMPTY_FOLDERS.get_or_init(|| Arc::new(Mutex::new(Vec::new())));
    }
    MEDIA_FOLDERS.get_or_init(|| {
        let folders = Arc::new(Mutex::new(Vec::new()));
        let _ = db_module::db_register_table(folder_table_name());
        if let Ok(records) = db_module::db_list_all(folder_table_name()) {
            if let Ok(mut guard) = folders.lock() {
                for record in records {
                    if let Ok(folder) = serde_json::from_str::<MediaFolder>(&record.value) {
                        guard.push(folder);
                    }
                }
            }
        }
        folders
    })
}

fn persist_collection(collection: &MediaCollection) -> Result<(), String> {
    let json = serde_json::to_string(collection).map_err(|error| error.to_string())?;
    db_module::db_set(collection_table_name(), collection.id.clone(), json)
        .map_err(|error| error.to_string())
}

fn item_to_record(item: &MediaItem) -> Option<db_module::DbRecord> {
    serde_json::to_string(item)
        .ok()
        .map(|value| db_module::DbRecord {
            key: item.id.clone(),
            value,
        })
}

fn persist_folder(folder: &MediaFolder) -> Result<(), String> {
    let json = serde_json::to_string(folder).map_err(|error| error.to_string())?;
    db_module::db_set(folder_table_name(), folder.id.clone(), json)
        .map_err(|error| error.to_string())
}

/// 批量删除条目记录：合并为单个事务，避免逐条 delete 触发逐次磁盘刷写。
fn delete_items_from_db(item_ids: &[String]) {
    if item_ids.is_empty() {
        return;
    }
    if let Err(error) = db_module::db_batch_write(item_table_name(), Vec::new(), item_ids.to_vec())
    {
        sw_debug!("[media_scan] 批量删除媒体条目失败: {}", error);
    }
}

fn delete_collection_from_db(collection_id: &str) {
    let _ = db_module::db_delete(collection_table_name(), collection_id.to_string());
}

/// 删除集合的聚合记录与路径快照。放在条目删除之后调用，避免残留没人认领的数据。
fn delete_collection_aggregate_from_db(collection_id: &str) {
    ensure_aggregate_table_registered();
    let _ = db_module::db_delete(collection_stats_table_name(), collection_id.to_string());
    ensure_paths_table_registered();
    let _ = db_module::db_delete(collection_paths_table_name(), collection_id.to_string());
}

fn delete_folder_from_db(folder_id: &str) {
    let _ = db_module::db_delete(folder_table_name(), folder_id.to_string());
}

fn default_collection_title(path: &Path) -> String {
    path.file_name()
        .and_then(|value| value.to_str())
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| "未命名集合".to_string())
}

/// Choose cover: prefer first image item; fall back to first video path.
/// Actual video thumbnail generation happens lazily from the Dart side.
fn pick_cover_path(items: &[MediaItem]) -> Option<String> {
    items
        .iter()
        .find(|item| matches!(item.kind, MediaKind::Image))
        .or_else(|| items.first())
        .map(|item| item.file_path.clone())
}

/// 把本次扫描出的新条目里「文件还是同一个」的那些，换回库里旧条目的 ID。
///
/// 为什么 ID 必须稳定：客户端（含远程节点模式）拿到的是一份条目快照，后续的
/// 删除 / 改元数据 / 移动全部靠这份快照里的 ID 定位对象。upsert 是「整体删旧
/// 插新」，若每次重扫都给同一文件发新 ID，删掉集合里一条文件就会让**其余所有
/// 条目的 ID 同时失效**，客户端对它们逐个操作一律报「媒体条目不存在」——
/// 用户看到的就是「批量操作只有第一条生效」。
///
/// 匹配口径按**文件路径**（`path_spelling_variants` 双向比对，兼容软链、
/// `/var` vs `/private/var`、分隔符差异等历史写法）。路径变了（文件被改名或
/// 移动）视为删除旧条目 + 新增条目，不复用 ID，这符合「它已经不是同一个文件」
/// 的语义，同样不会影响其它条目的 ID。
///
/// 一个旧 ID 只认领一次（`used`）：若同一路径在库里存在多条重复记录，多出来的
/// 那批仍拿新 ID，不会出现两条新条目抢同一个主键。
fn reuse_existing_item_ids(collection_id: &str, items: &mut [MediaItem]) {
    // 旧条目：优先走集合索引（一个读事务取本集合），旧库没索引才退整表过滤
    let previous: Vec<MediaItem> = match load_collection_item_ids(collection_id) {
        Some(ids) => db_module::db_get_many(item_table_name(), ids)
            .unwrap_or_default()
            .into_iter()
            .flatten()
            .filter_map(|value| serde_json::from_str::<MediaItem>(&value).ok())
            .filter(|item| item.collection_id == collection_id)
            .collect(),
        None => {
            let mut guard = lock_items();
            if ensure_items_ready(&mut guard).is_err() {
                return;
            }
            match items_or_err(&guard) {
                Ok(stored) => stored
                    .iter()
                    .filter(|item| item.collection_id == collection_id)
                    .cloned()
                    .collect(),
                Err(_) => return,
            }
        }
    };
    if previous.is_empty() {
        return;
    }

    // 旧路径（规范化写法）→ 旧 ID。同一路径只有第一条生效，其余视为重复记录。
    let mut by_path: HashMap<String, String> = HashMap::with_capacity(previous.len());
    for item in &previous {
        for variant in path_spelling_variants(&item.file_path) {
            by_path.entry(variant).or_insert_with(|| item.id.clone());
        }
    }

    let mut used: std::collections::HashSet<String> = std::collections::HashSet::new();
    let mut reused = 0usize;
    for item in items.iter_mut() {
        let hit = path_spelling_variants(&item.file_path)
            .into_iter()
            .find_map(|variant| by_path.get(&variant).cloned());
        if let Some(old_id) = hit {
            if used.insert(old_id.clone()) {
                item.id = old_id;
                reused += 1;
            }
        }
    }
    sw_debug!(
        "[media_scan] 重扫条目 ID 复用: collection={} 复用 {} / 共 {} 条",
        collection_id,
        reused,
        items.len()
    );
}

fn upsert_collection_from_folder(
    folder: &Path,
    recursive: bool,
) -> Result<MediaCollection, String> {
    sw_debug!(
        "[media_scan] upsert_collection_from_folder: {:?} (recursive={})",
        folder,
        recursive
    );
    if !folder.exists() || !folder.is_dir() {
        let err = format!("Path is not a directory: {:?}", folder);
        sw_debug!("[media_scan] {}", err);
        return Err(err);
    }

    let normalized_path = normalize_folder_path(folder)?;
    sw_debug!("[media_scan] normalized_path = {:?}", normalized_path);

    // 按「规范化后的路径等价」匹配历史集合，而不是逐字比较：删除嵌套目录后
    // 重扫父目录时，库里那条记录的路径可能带尾斜杠/不同分隔符/含 ./..，
    // 逐字比会认不出来而新建一个集合（用户看到的「幽灵集合」），
    // 旧集合则继续留着已删条目。
    let existing = {
        let collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        collections
            .iter()
            .find(|collection| paths_equivalent(&collection.folder_path, &normalized_path))
            .cloned()
    };

    let collection_id = existing
        .as_ref()
        .map(|collection| collection.id.clone())
        .unwrap_or_else(|| format!("media_collection_{}", uuid::Uuid::new_v4()));

    let mut items = MediaFolderScanner::collect_media_items(&collection_id, folder, recursive)
        .map_err(|error| error.to_string())?;
    sw_debug!(
        "[media_scan] collect_media_items returned {} items for {:?}",
        items.len(),
        folder
    );
    // 条目 ID 必须在重扫后保持稳定：扫描器给每条新扫到的文件发的是随机 uuid
    // （`build_media_item` 的 `Uuid::new_v4()`），而 upsert 是「整体删旧插新」。
    // 两者叠加就会让**删掉集合里任意一条文件后，其余条目的 ID 全部换新**——
    // 客户端手里那份快照立刻作废，接着对任何一条做删除/改名/移动都会报
    // 「媒体条目不存在」；用户视角就是「批量删除只有第一条成功，剩下全失败」。
    //
    // 这里按「同一文件路径」把旧条目的 ID 认回来，让重扫对客户端透明：
    // - 选这条修法而不是把 id 改成确定性哈希，是因为它对已有历史库零迁移成本
    //   （旧 id 原样复用），也不必担心路径写法差异（见 `path_spelling_variants`）
    //   在哈希方案里算出一个与旧库对不上的新 id。
    // - 路径**变了**（文件被改名/移动）属于「删旧 + 加新」：旧路径查不到映射，
    //   自然发新 id，这条语义保持不变；同时也不会波及其它条目的 ID。
    reuse_existing_item_ids(&collection_id, &mut items);
    if items.is_empty() {
        let err = format!("No media found in {:?}", folder);
        sw_debug!("[media_scan] {}", err);
        return Err(err);
    }

    let items_persisted = {
        // 旧条目 ID 从索引取（没有索引的旧库退回整表过滤一次），
        // 导入不再为此把整张 media_items 冷加载进内存。
        let removed_ids = match load_collection_item_ids(&collection_id) {
            Some(ids) => ids,
            None => {
                let mut guard = lock_items();
                ensure_items_ready(&mut guard)?;
                items_or_err(&guard)?
                    .iter()
                    .filter(|item| item.collection_id == collection_id)
                    .map(|item| item.id.clone())
                    .collect::<Vec<String>>()
            }
        };

        // 同一次导入的增删合并到单个 redb 事务：逐条 db_set/db_delete 会让 N 个
        // 条目触发 N 次 commit（每次一趟磁盘刷写），导入上千文件时是分钟级差距。
        let sets = items.iter().filter_map(item_to_record).collect::<Vec<_>>();
        match db_module::db_batch_write(item_table_name(), sets, removed_ids) {
            Ok(_) => {
                // 内存缓存只在「已加载」时同步维护；未加载就保持 None，
                // 不为一次导入付出整表冷加载（下次真有全量需求时再加载）
                let mut guard = lock_items();
                if let Some(stored_items) = guard.as_mut() {
                    stored_items.retain(|item| item.collection_id != collection_id);
                    stored_items.extend(items.iter().cloned());
                }
                drop(guard);
                // 条目 ID 索引与条目同批落册，读路径从此走单集合快查
                if let Err(error) = persist_collection_item_ids(&[(
                    collection_id.clone(),
                    items.iter().map(|item| item.id.clone()).collect(),
                )]) {
                    sw_warn!("[media_index] 导入后写条目索引失败: {}", error);
                }
                true
            }
            Err(error) => {
                sw_debug!("[media_scan] 批量写入媒体条目失败: {}", error);
                false
            }
        }
    };

    let now = Utc::now();
    let updated_collection = MediaCollection {
        id: collection_id.clone(),
        title: existing
            .as_ref()
            .map(|collection| collection.title.clone())
            .unwrap_or_else(|| default_collection_title(folder)),
        folder_path: normalized_path,
        folder_id: existing
            .as_ref()
            .and_then(|collection| collection.folder_id.clone()),
        cover_path: pick_cover_path(&items),
        item_count: items.len(),
        created_at: existing
            .as_ref()
            .map(|collection| collection.created_at)
            .unwrap_or(now),
        updated_at: now,
    };

    {
        let mut collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        if let Some(existing_collection) = collections
            .iter_mut()
            .find(|collection| collection.id == updated_collection.id)
        {
            *existing_collection = updated_collection.clone();
        } else {
            collections.push(updated_collection.clone());
        }
    }
    persist_collection(&updated_collection)?;
    // 条目真的落库了才写体积，否则聚合值会领先于条目表；写失败只记日志：
    // 聚合表落后是可自愈的（下一次重扫/stat 会覆盖），不该让一次成功的导入报错。
    if items_persisted {
        if let Err(error) = record_collection_size(&collection_id, &items) {
            sw_warn!(
                "[media_stats] 记录集合体积失败 id={}: {}",
                collection_id,
                error
            );
        }
    }
    sw_debug!(
        "[media_scan] collection persisted: id={} title={:?} item_count={}",
        updated_collection.id,
        updated_collection.title,
        updated_collection.item_count
    );
    // 导入时预生成封面缩略图：懒创建资源旁的 .SlimeWorks 缓存目录，
    // 并预热封面缓存（命中磁盘缓存时开销极小，重复导入不会重复生成）
    if let Some(cover) = updated_collection.cover_path.as_deref() {
        match ensure_cover_thumbnail(cover.to_string(), 320) {
            Some(thumb) => sw_info!("[media_scan] 封面缩略图已预生成: {}", thumb),
            None => sw_debug!("[media_scan] 封面缩略图预生成失败或不支持: {}", cover),
        }
    }
    Ok(updated_collection)
}

pub fn get_all_media_folders() -> Result<Vec<MediaFolder>, String> {
    initialize_db()?;
    let folders = get_folders().lock().map_err(|error| error.to_string())?;
    let mut result = folders.clone();
    result.sort_by(|left, right| {
        left.order
            .cmp(&right.order)
            .then_with(|| left.name.to_lowercase().cmp(&right.name.to_lowercase()))
    });
    Ok(result)
}

pub fn get_child_media_folders(parent_id: String) -> Result<Vec<MediaFolder>, String> {
    initialize_db()?;
    let folders = get_folders().lock().map_err(|error| error.to_string())?;
    let mut result = folders
        .iter()
        .filter(|folder| folder.parent_id.as_deref() == Some(parent_id.as_str()))
        .cloned()
        .collect::<Vec<MediaFolder>>();
    result.sort_by(|left, right| {
        left.order
            .cmp(&right.order)
            .then_with(|| left.name.to_lowercase().cmp(&right.name.to_lowercase()))
    });
    Ok(result)
}

pub fn create_media_folder(name: String) -> Result<MediaFolder, String> {
    let normalized_name = name.trim();
    if normalized_name.is_empty() {
        return Err("文件夹名称不能为空".to_string());
    }

    let mut folders = get_folders().lock().map_err(|error| error.to_string())?;
    let folder = MediaFolder {
        id: format!("media_folder_{}", uuid::Uuid::new_v4()),
        name: normalized_name.to_string(),
        created_at: Utc::now(),
        order: folders
            .iter()
            .filter(|folder| folder.parent_id.is_none())
            .count() as i32,
        parent_id: None,
    };
    folders.push(folder.clone());
    persist_folder(&folder)?;
    Ok(folder)
}

pub fn create_child_media_folder(name: String, parent_id: String) -> Result<MediaFolder, String> {
    let normalized_name = name.trim();
    if normalized_name.is_empty() {
        return Err("文件夹名称不能为空".to_string());
    }

    let mut folders = get_folders().lock().map_err(|error| error.to_string())?;
    let folder = MediaFolder {
        id: format!("media_folder_{}", uuid::Uuid::new_v4()),
        name: normalized_name.to_string(),
        created_at: Utc::now(),
        order: folders
            .iter()
            .filter(|folder| folder.parent_id.as_deref() == Some(parent_id.as_str()))
            .count() as i32,
        parent_id: Some(parent_id),
    };
    folders.push(folder.clone());
    persist_folder(&folder)?;
    Ok(folder)
}

pub fn rename_media_folder(folder_id: String, name: String) -> Result<bool, String> {
    let normalized_name = name.trim();
    if normalized_name.is_empty() {
        return Err("文件夹名称不能为空".to_string());
    }

    let mut folders = get_folders().lock().map_err(|error| error.to_string())?;
    if let Some(folder) = folders.iter_mut().find(|folder| folder.id == folder_id) {
        folder.name = normalized_name.to_string();
        persist_folder(folder)?;
        Ok(true)
    } else {
        Ok(false)
    }
}

pub fn delete_media_folder(folder_id: String) -> Result<bool, String> {
    let parent_id = {
        let mut folders = get_folders().lock().map_err(|error| error.to_string())?;
        let parent_id = folders
            .iter()
            .find(|folder| folder.id == folder_id)
            .and_then(|folder| folder.parent_id.clone());
        let previous_len = folders.len();
        folders.retain(|folder| folder.id != folder_id);
        if folders.len() == previous_len {
            return Ok(false);
        }
        for child in folders
            .iter_mut()
            .filter(|folder| folder.parent_id.as_deref() == Some(folder_id.as_str()))
        {
            child.parent_id = parent_id.clone();
            persist_folder(child)?;
        }
        parent_id
    };

    {
        let mut collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        for collection in collections
            .iter_mut()
            .filter(|collection| collection.folder_id.as_deref() == Some(folder_id.as_str()))
        {
            collection.folder_id = parent_id.clone();
            persist_collection(collection)?;
        }
    }

    delete_folder_from_db(&folder_id);
    Ok(true)
}

pub fn move_media_collection_to_folder(
    collection_id: String,
    folder_id: Option<String>,
) -> Result<bool, String> {
    let mut collections = get_collections()
        .lock()
        .map_err(|error| error.to_string())?;
    if let Some(collection) = collections
        .iter_mut()
        .find(|collection| collection.id == collection_id)
    {
        collection.folder_id = folder_id;
        collection.updated_at = Utc::now();
        persist_collection(collection)?;
        Ok(true)
    } else {
        Ok(false)
    }
}

/// 集合登记过的磁盘目录（去重、保持出现顺序）。
///
/// 只拷字符串、不克隆整个结构体也不排序：节点侧每个媒体请求都要拿它判断
/// 「路径是否落在库内」，走 `get_all_media_collections` 等于为几个字符串
/// 付掉全量克隆 + O(n log n) 排序。
/// 读不到内存表时返回空表——调用方据此一律拒绝，宁可让节点暂时读不了文件，
/// 也不要在拿不到登记信息时放开任意路径。
pub fn list_collection_folder_paths() -> Vec<String> {
    let Ok(collections) = get_collections().lock() else {
        return Vec::new();
    };
    let mut paths: Vec<String> = Vec::with_capacity(collections.len());
    for collection in collections.iter() {
        let trimmed = collection.folder_path.trim();
        if trimmed.is_empty() {
            continue;
        }
        if !paths.iter().any(|existing| existing == trimmed) {
            paths.push(trimmed.to_string());
        }
    }
    paths
}

pub fn get_all_media_collections() -> Result<Vec<MediaCollection>, String> {
    // 初始化失败必须是错误，不能返回共享空集合让上层把「读失败」当「库里没数据」。
    initialize_db()?;
    let collections = get_collections()
        .lock()
        .map_err(|error| error.to_string())?;
    // 排序键先算好：把 `to_lowercase()` 写在比较函数里会让每次比较都新分配两个
    // String，一次排序就是 O(n log n) 次堆分配。
    let mut keyed = collections
        .iter()
        .map(|c| (c.updated_at, c.title.to_lowercase(), c.clone()))
        .collect::<Vec<_>>();
    keyed.sort_by(|left, right| right.0.cmp(&left.0).then_with(|| left.1.cmp(&right.1)));
    Ok(keyed.into_iter().map(|(_, _, c)| c).collect())
}

pub fn get_media_collection_items(collection_id: String) -> Result<Vec<MediaItem>, String> {
    // 快路径：查「集合 → 条目 ID」索引，一个读事务只取本集合的记录。
    // 不再为点开一个集合把整张 media_items（几十万条）冷加载进内存。
    if initialize_db().is_ok() {
        if let Some(ids) = load_collection_item_ids(&collection_id) {
            let values = db_module::db_get_many(item_table_name(), ids)
                .map_err(|error| error.to_string())?;
            let mut keyed: Vec<(i32, String, MediaItem)> = values
                .into_iter()
                .flatten()
                .filter_map(|value| serde_json::from_str::<MediaItem>(&value).ok())
                // 索引理论上与条目表同步；防御外部直改库导致的串数据
                .filter(|item| item.collection_id == collection_id)
                .map(|item| (item.order, item.title.to_lowercase(), item))
                .collect();
            keyed.sort_by(|left, right| {
                left.0.cmp(&right.0).then_with(|| left.1.cmp(&right.1))
            });
            return Ok(keyed.into_iter().map(|(_, _, item)| item).collect());
        }
    }

    // 慢路径（仅旧库首次访问该集合）：整表过滤一次，顺带把索引落册，
    // 之后这个集合永远走快路径。
    let mut guard = lock_items();
    ensure_items_ready(&mut guard)?;
    let items = items_or_err(&guard)?;
    let mut keyed = items
        .iter()
        .filter(|item| item.collection_id == collection_id)
        .map(|item| (item.order, item.title.to_lowercase(), item.clone()))
        .collect::<Vec<_>>();
    // 同上：排序键预计算，避免比较函数里反复 to_lowercase 分配
    keyed.sort_by(|left, right| left.0.cmp(&right.0).then_with(|| left.1.cmp(&right.1)));
    let result: Vec<MediaItem> = keyed.into_iter().map(|(_, _, item)| item).collect();
    if let Err(error) = persist_collection_item_ids(&[(
        collection_id.clone(),
        result.iter().map(|item| item.id.clone()).collect(),
    )]) {
        sw_warn!("[media_index] 条目索引回填失败 id={}: {}", collection_id, error);
    }
    Ok(result)
}

// CollectionStats / get_all_collection_stats 已删除（遗留死接口）：
// 整表冷加载 media_items + 全量路径跨 FFI 传输，生产链路已无人调用。
// 体积读聚合小表（get_all_collection_aggregates / get_cached_collection_live_stats），
// 路径按集合懒查（get_collection_file_paths）。

/// 集合体积/条数的落册表。
///
/// 历史做法是读的时候现算：`list_media_collections` 为了填一个 `total_size`，
/// 要把整张 `media_items` 冷加载进内存（`ensure_items_loaded`），而那张缓存
/// 5 分钟无访问就被 `check_and_release_if_idle` 释放 —— 闲置后的首次取数必然
/// 重付整表代价（节点取数耗时的主要来源）。聚合值改由写入路径算好入库，
/// 读路径只查这张小表。
fn collection_stats_table_name() -> String {
    "media_collection_stats".to_string()
}

/// 集合路径快照表（collection_id → JSON 字符串数组）。
///
/// 与体积聚合分表存：聚合行会被进页面的读路径整表扫一遍（几百条、几百字节），
/// 而路径快照是几十万条的大值——塞在同一行里会让「读体积」顺带把全库路径
/// 从 redb 里拖出来，跟原来的整表冷加载没本质区别。
fn collection_paths_table_name() -> String {
    "media_collection_paths".to_string()
}

/// 路径表只注册一次（理由同 [ensure_aggregate_table_registered]）。
fn ensure_paths_table_registered() {
    static REGISTERED: std::sync::Once = std::sync::Once::new();
    REGISTERED.call_once(|| {
        let _ = db_module::db_register_table(collection_paths_table_name());
    });
}

/// 读单个集合的路径快照；读不到（新库/旧库未回填）返回 None。
fn load_collection_paths(collection_id: &str) -> Option<Vec<String>> {
    ensure_paths_table_registered();
    let record = db_module::db_get(collection_paths_table_name(), collection_id.to_string())
        .ok()
        .flatten()?;
    serde_json::from_str::<Vec<String>>(&record).ok()
}

/// 写一批集合的路径快照（单事务）。
fn persist_collection_paths(entries: &[(String, Vec<String>)]) -> Result<(), String> {
    if entries.is_empty() {
        return Ok(());
    }
    ensure_paths_table_registered();
    let sets = entries
        .iter()
        .filter_map(|(collection_id, paths)| {
            serde_json::to_string(paths)
                .ok()
                .map(|value| db_module::DbRecord {
                    key: collection_id.clone(),
                    value,
                })
        })
        .collect::<Vec<_>>();
    db_module::db_batch_write(collection_paths_table_name(), sets, Vec::new())
        .map(|_| ())
        .map_err(|e| e.to_string())
}

/// 一个集合的聚合记录。体积有两个来源：
/// - `recorded_size`：条目 `file_size` 的记录值合计，导入/重扫时写入；
/// - `live_size`/`live_count`：最近一次逐文件 stat 的现存合计与条数（排除失效资源）。
///
/// 展示口径取 `live_size.unwrap_or(recorded_size)`：磁盘上已删的资源不计入，
/// 而这台设备如果从未扫过就退回记录值（旧库升级后的第一次取数就是这个状态）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
pub struct CollectionAggregate {
    pub collection_id: String,
    #[serde(default)]
    pub recorded_size: u64,
    #[serde(default)]
    pub live_size: Option<u64>,
    #[serde(default)]
    pub live_count: Option<u32>,
    /// live 值出自哪一次扫描（Unix 秒），None = 从未 stat 过
    #[serde(default)]
    pub live_checked_at: Option<i64>,
}

impl CollectionAggregate {
    /// 展示体积：这台设备 stat 过就用现存合计，否则退回条目记录值合计。
    pub fn display_size(&self) -> u64 {
        self.live_size.unwrap_or(self.recorded_size)
    }
}

fn aggregate_to_record(aggregate: &CollectionAggregate) -> Option<db_module::DbRecord> {
    serde_json::to_string(aggregate)
        .ok()
        .map(|value| db_module::DbRecord {
            key: aggregate.collection_id.clone(),
            value,
        })
}

/// 聚合表只注册一次。`db_register_table` 每次调用都要泄漏一个表名字符串，
/// 而读聚合是节点每次取数都走的路径，不能放在那儿反复调。
fn ensure_aggregate_table_registered() {
    static REGISTERED: std::sync::Once = std::sync::Once::new();
    REGISTERED.call_once(|| {
        let _ = db_module::db_register_table(collection_stats_table_name());
    });
}

/// 读全部聚合行。表还从没写过时 redb 的读事务会报错，那不是故障而是
/// 「一条都还没有」，按空表处理 —— 否则空库上的第一次取数会直接失败。
fn load_collection_aggregates() -> HashMap<String, CollectionAggregate> {
    ensure_aggregate_table_registered();
    let records = match db_module::db_list_all(collection_stats_table_name()) {
        Ok(records) => records,
        Err(error) => {
            sw_debug!("[media_stats] 聚合表暂不可读，按空表处理: {}", error);
            return HashMap::new();
        }
    };
    let mut map = HashMap::new();
    for record in records {
        if let Ok(aggregate) = serde_json::from_str::<CollectionAggregate>(&record.value) {
            map.insert(aggregate.collection_id.clone(), aggregate);
        }
    }
    map
}

fn persist_collection_aggregates(aggregates: &[CollectionAggregate]) -> Result<(), String> {
    if aggregates.is_empty() {
        return Ok(());
    }
    ensure_aggregate_table_registered();
    // 单事务批量写：逐条 db_set 等于每条记录一次磁盘刷写
    let sets = aggregates
        .iter()
        .filter_map(aggregate_to_record)
        .collect::<Vec<_>>();
    db_module::db_batch_write(collection_stats_table_name(), sets, Vec::new())
        .map(|_| ())
        .map_err(|e| e.to_string())
}

/// 导入/重扫后写记录体积。`live_*` 一并作废：条目集合已经变了，
/// 旧的 stat 结论不再描述现状，等下一次后台重扫重新填。
/// 文件路径列表在同一趟写入时顺带落册：浏览层的文件名智能文件夹/
/// 深度搜索/悬停预览需要它，但整库几十万条路径不能每次进页面都
/// 冷加载条目表现算再跨 FFI 全量传输——路径只在导入/重扫时变化，
/// 落进聚合行后读路径按需查这张小表即可。
fn record_collection_size(collection_id: &str, items: &[MediaItem]) -> Result<(), String> {
    let aggregate = CollectionAggregate {
        collection_id: collection_id.to_string(),
        recorded_size: items.iter().map(|item| item.file_size).sum(),
        live_size: None,
        live_count: None,
        live_checked_at: None,
    };
    persist_collection_aggregates(std::slice::from_ref(&aggregate))?;
    // 路径快照另表落册（见 collection_paths_table_name 注释）
    persist_collection_paths(&[(
        collection_id.to_string(),
        items.iter().map(|item| item.file_path.clone()).collect(),
    )])
}

/// 读全部集合的聚合值。**旧库升级兼容**：集合表里有、聚合表里没记录的，
/// 补算一趟整表并落册 —— 只有真缺时才付这一次整表代价，之后无论缓存怎么释放
/// 都不会再走条目表。
///
/// 路径快照**不**在这里回填：整库几十万条路径一次性写回是个大 IO，
/// 而绝大多数会话根本用不到它（只有文件名智能文件夹/深度搜索/悬停预览要）。
/// 旧行缺路径时由 [get_collection_file_paths] 按集合懒回填。
pub fn get_all_collection_aggregates() -> Result<Vec<CollectionAggregate>, String> {
    let mut map = load_collection_aggregates();
    let missing: Vec<String> = {
        let collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        collections
            .iter()
            .filter(|collection| !map.contains_key(&collection.id))
            .map(|collection| collection.id.clone())
            .collect()
    };
    if missing.is_empty() {
        return Ok(map.into_values().collect());
    }

    // 补算走整表：一趟读把所有集合的记录体积算齐，顺带修掉历史漂移
    let sums: HashMap<String, u64> = {
        let mut guard = lock_items();
        ensure_items_ready(&mut guard)?;
        let mut sums: HashMap<String, u64> = HashMap::new();
        if let Some(items) = guard.as_ref() {
            for item in items.iter() {
                *sums.entry(item.collection_id.clone()).or_default() += item.file_size;
            }
        }
        sums
    };
    let mut refreshed: Vec<CollectionAggregate> = Vec::with_capacity(sums.len());
    for (collection_id, recorded_size) in sums {
        let mut aggregate = map
            .remove(&collection_id)
            .unwrap_or_else(|| CollectionAggregate {
                collection_id: collection_id.clone(),
                ..Default::default()
            });
        aggregate.recorded_size = recorded_size;
        map.insert(collection_id.clone(), aggregate.clone());
        refreshed.push(aggregate);
    }
    sw_info!(
        "[media_stats] 聚合表补齐 {} 条（本次缺少 {} 个集合的记录）",
        refreshed.len(),
        missing.len()
    );
    persist_collection_aggregates(&refreshed)?;
    Ok(map.into_values().collect())
}

/// 把逐文件 stat 的结论回写聚合表，供读路径直接查表。
/// 只动 `live_*`，不覆盖 `recorded_size` 与路径快照。
///
/// 两趟之间做一次比较：库没变时整批一行都不写，免得每次进媒体库都刷一次盘。
/// 聚合表里还没有这个集合（旧库尚未补算）时不插入半行 —— 那样会把
/// `recorded_size` 永久留在 0，补算逻辑也因为「有记录」而不再触发。
fn persist_live_stats(stats: &[CollectionLiveStats]) -> Result<(), String> {
    let map = load_collection_aggregates();
    let checked_at = Utc::now().timestamp();
    let mut changed: Vec<CollectionAggregate> = Vec::new();
    for stat in stats {
        let Some(existing) = map.get(&stat.collection_id) else {
            continue;
        };
        if existing.live_size == Some(stat.live_size)
            && existing.live_count == Some(stat.live_count)
            && existing.live_checked_at.is_some()
        {
            continue;
        }
        changed.push(CollectionAggregate {
            live_size: Some(stat.live_size),
            live_count: Some(stat.live_count),
            live_checked_at: Some(checked_at),
            ..existing.clone()
        });
    }
    persist_collection_aggregates(&changed)
}

/// 全库现存资源重扫的最小间隔：SMB/外置卷上几十万次 stat 是分钟级开销，
/// 每次进页面都跑一遍毫无必要——磁盘变化由导入/重扫/删除的写入点实时回写，
/// 这趟全量扫只兜「用户在文件管理器里直接删改」的底。
static LIVE_STATS_RESCAN_SECS: u64 = 30 * 60;

/// 后台重扫是否在跑（进程内防重入）。
static LIVE_STATS_RESCAN_RUNNING: std::sync::atomic::AtomicBool =
    std::sync::atomic::AtomicBool::new(false);

/// 读缓存版现存统计：只查聚合小表，毫秒级返回；数据太旧时后台补一轮全量 stat。
///
/// 这是客户端进媒体库的读路径。旧实现每次都同步跑 `get_all_collection_live_stats`
/// （冷加载 511MB 条目表 + 38 万次网络卷 stat），页面因此每次打开都卡分钟级。
/// 返回的行里 `live_size == None` 表示该集合从未 stat 过，调用方退回记录值。
pub fn get_cached_collection_live_stats() -> Result<Vec<CollectionAggregate>, String> {
    let aggregates = get_all_collection_aggregates()?;
    maybe_spawn_live_stats_rescan(&aggregates);
    Ok(aggregates)
}

/// 聚合数据超过阈值没刷新时起一个后台线程补全量 stat；已在跑/还新鲜则不动。
fn maybe_spawn_live_stats_rescan(aggregates: &[CollectionAggregate]) {
    let now = Utc::now().timestamp();
    let stale = aggregates.iter().any(|aggregate| {
        // 没有任何条目记录的空集合不参与判旧
        aggregate.live_checked_at.map_or(true, |checked| {
            now.saturating_sub(checked) > LIVE_STATS_RESCAN_SECS as i64
        })
    });
    if !stale {
        return;
    }
    if LIVE_STATS_RESCAN_RUNNING
        .compare_exchange(
            false,
            true,
            std::sync::atomic::Ordering::SeqCst,
            std::sync::atomic::Ordering::SeqCst,
        )
        .is_err()
    {
        return;
    }
    let spawned = std::thread::Builder::new()
        .name("media-live-stats".into())
        .spawn(|| {
            let started = std::time::Instant::now();
            match get_all_collection_live_stats() {
                Ok(stats) => sw_info!(
                    "[media_stats] 后台现存资源重扫完成：{} 个集合(+{:.3}s)",
                    stats.len(),
                    started.elapsed().as_secs_f64()
                ),
                Err(error) => sw_warn!("[media_stats] 后台现存资源重扫失败: {}", error),
            }
            LIVE_STATS_RESCAN_RUNNING.store(false, std::sync::atomic::Ordering::SeqCst);
        });
    if spawned.is_err() {
        LIVE_STATS_RESCAN_RUNNING.store(false, std::sync::atomic::Ordering::SeqCst);
    }
}

/// 按需取单个集合的文件路径快照（文件名智能文件夹/深度搜索/悬停预览用）。
/// 优先查路径表；旧库未回填时退回条目表现算，并把快照落册，
/// 下次直接查表，不再反复冷加载条目表。
pub fn get_collection_file_paths(collection_id: String) -> Result<Vec<String>, String> {
    if let Some(paths) = load_collection_paths(&collection_id) {
        if !paths.is_empty() {
            return Ok(paths);
        }
    }
    let items = get_media_collection_items(collection_id.clone())?;
    let paths: Vec<String> = items.iter().map(|item| item.file_path.clone()).collect();
    if !paths.is_empty() {
        if let Err(error) =
            persist_collection_paths(&[(collection_id.clone(), paths.clone())])
        {
            sw_warn!("[media_stats] 路径快照回填失败 id={}: {}", collection_id, error);
        }
    }
    Ok(paths)
}

/// Per-collection stats counting only resources that still exist on disk.
/// 库里记录的 `file_size` 在文件被外部删除后仍是旧值，父级文件夹要如实汇总
/// 「现存资源体积」就必须逐条 stat，而不是信数据库。
pub struct CollectionLiveStats {
    pub collection_id: String,
    pub live_size: u64,
    pub live_count: u32,
}

/// 把逐条「存在 → 字节数 / 不存在 → None」的判定汇总成每个集合的现存体积与条数。
/// 纯计算，供单测覆盖；`None` 的条目只登记集合、不累计。
fn aggregate_live_stats<'a, I: IntoIterator<Item = (&'a str, Option<u64>)>>(
    entries: I,
) -> Vec<CollectionLiveStats> {
    let mut map: HashMap<&str, (u64, u32)> = HashMap::new();
    for (collection_id, live_size) in entries {
        let entry = map.entry(collection_id).or_default();
        if let Some(bytes) = live_size {
            entry.0 += bytes;
            entry.1 += 1;
        }
    }
    let mut stats = map
        .into_iter()
        .map(
            |(collection_id, (live_size, live_count))| CollectionLiveStats {
                collection_id: collection_id.to_string(),
                live_size,
                live_count,
            },
        )
        .collect::<Vec<_>>();
    stats.sort_by(|left, right| left.collection_id.cmp(&right.collection_id));
    stats
}

/// 汇总每个集合「磁盘上仍然存在」的资源体积与条数（失效资源不计入）。
/// 快照改从路径表逐集合取（不再 ensure_items_loaded 整表冷加载），
/// 取完再放开集合锁并发 stat，避免卡住其它 FFI。
pub fn get_all_collection_live_stats() -> Result<Vec<CollectionLiveStats>, String> {
    // 逐集合取 (collection_id, file_path) 快照：优先路径表；缺行/空行的集合
    // 用集合表 item_count 判别——记录为 0 的是真空集合直接跳过，否则视为
    // 旧库未回填，退回 get_media_collection_items 的索引快路径取一次并落册。
    let collection_meta: Vec<(String, usize)> = {
        let collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        collections
            .iter()
            .map(|collection| (collection.id.clone(), collection.item_count))
            .collect()
    };
    let mut snapshot: Vec<(String, String)> = Vec::new();
    for (collection_id, item_count) in collection_meta {
        if let Some(paths) = load_collection_paths(&collection_id) {
            if !paths.is_empty() {
                snapshot.extend(paths.into_iter().map(|path| (collection_id.clone(), path)));
                continue;
            }
        }
        // 路径表无行/空行且集合表记录为 0：真空集合，没有可 stat 的资源
        if item_count == 0 {
            continue;
        }
        // 旧库未回填：走条目索引快路径（索引也缺时才由它兜底整表一次），
        // 并把路径快照落册，下一轮重扫不再进条目表
        let items = get_media_collection_items(collection_id.clone())?;
        let paths: Vec<String> = items.iter().map(|item| item.file_path.clone()).collect();
        if let Err(error) =
            persist_collection_paths(&[(collection_id.clone(), paths.clone())])
        {
            sw_warn!("[media_stats] 路径快照回填失败 id={}: {}", collection_id, error);
        }
        snapshot.extend(paths.into_iter().map(|path| (collection_id.clone(), path)));
    }

    // IO 等待为主，线程再多也没收益；上限 8 防止大机器上打爆文件描述符
    let workers = std::thread::available_parallelism()
        .map(|count| count.get().clamp(1, 8))
        .unwrap_or(4);
    let chunk_size = snapshot.len().div_ceil(workers).max(1);
    let mut verdicts: Vec<(&str, Option<u64>)> = Vec::with_capacity(snapshot.len());
    std::thread::scope(|scope| {
        let handles = snapshot
            .chunks(chunk_size)
            .map(|chunk| {
                scope.spawn(|| {
                    chunk
                        .iter()
                        .map(|(collection_id, file_path)| {
                            // 目录/管道等不算资源；stat 失败即视为已失效
                            let live = std::fs::metadata(file_path)
                                .ok()
                                .filter(|meta| meta.is_file())
                                .map(|meta| meta.len());
                            (collection_id.as_str(), live)
                        })
                        .collect::<Vec<_>>()
                })
            })
            .collect::<Vec<_>>();
        for handle in handles {
            if let Ok(partial) = handle.join() {
                verdicts.extend(partial);
            }
        }
    });

    let stats = aggregate_live_stats(verdicts);
    // stat 结论回写聚合表：读路径（节点 list_media_collections）由此不再需要
    // 逐文件 stat，也不必冷加载条目表。回写失败不影响本次返回值，只降级为
    // 「下一次仍要现算」。
    if let Err(error) = persist_live_stats(&stats) {
        sw_warn!("[media_stats] live 体积回写失败: {}", error);
    }
    Ok(stats)
}

/// 轻量级集合统计（不含文件路径列表），用于轮询检测文件数量变化。
#[derive(Debug, Clone)]
pub struct CollectionCount {
    pub collection_id: String,
    pub item_count: u32,
    pub total_size: u64,
}

pub fn get_all_collection_counts() -> Result<Vec<CollectionCount>, String> {
    // 与 get_all_collection_aggregates 同口径：查聚合小表，不再整表冷加载。
    // 条数口径：live_count（stat 过）→ 集合表 item_count（记录值）。
    let aggregates: HashMap<String, CollectionAggregate> = get_all_collection_aggregates()?
        .into_iter()
        .map(|aggregate| (aggregate.collection_id.clone(), aggregate))
        .collect();
    let collections = get_collections()
        .lock()
        .map_err(|error| error.to_string())?;
    Ok(collections
        .iter()
        .map(|collection| {
            let aggregate = aggregates.get(&collection.id);
            CollectionCount {
                collection_id: collection.id.clone(),
                item_count: aggregate
                    .and_then(|a| a.live_count)
                    .unwrap_or(collection.item_count as u32),
                total_size: aggregate
                    .map(|a| a.recorded_size)
                    .unwrap_or(0),
            }
        })
        .collect())
}

pub fn check_paths_exist(paths: Vec<String>) -> Vec<bool> {
    paths
        .iter()
        .map(|p| std::path::Path::new(p).exists())
        .collect()
}

pub fn import_media_folder(folder_path: String) -> Result<MediaCollection, String> {
    let normalized = normalize_folder_path(Path::new(&folder_path))?;
    if is_collection_path_imported(&normalized) {
        sw_debug!(
            "[media_scan] import_media_folder: folder already imported: {:?}",
            folder_path
        );
        return Err(format!("该文件夹已导入: {}", folder_path));
    }
    upsert_collection_from_folder(Path::new(&folder_path), true)
}

/// 找出「包含某路径」的已导入集合：路径前缀匹配、取最长（最深）的那个。
///
/// 删除任意层级下的文件后，重扫的必须是这个集合的根目录。历史上重扫的是
/// 文件父目录：文件在 `/相册/2024/pages/` 这种未导入的中间层时，upsert 会
/// 在那个中间层**新建一个集合**（幽灵集合），而真正拥有这条目的大集合
/// 一直挂着已删条目。
/// 同一路径的多种字符串写法：原样规范化 + 「父目录 canonicalize 后再拼回」。
///
/// macOS 上 `/var` 是 `/private/var` 的软链，集合的 folder_path 存的是导入时
/// canonicalize 过的形式，而条目里的文件路径可能是走原样 walk 得到的另一种
/// 写法；只比一种会把本来属于该集合的文件判成「不属于」。
/// 父目录 canonicalize 在文件已删除时仍可用（父目录还在），这是删文件后唯一的
/// 可行时机——文件本身已经不存在，canonicalize 它必然失败。
fn path_spelling_variants(raw: &str) -> Vec<String> {
    let mut variants = vec![normalize_path_string(raw)];
    if let Some(parent) = Path::new(raw).parent() {
        if let (Ok(canonical_parent), Some(name)) =
            (std::fs::canonicalize(parent), Path::new(raw).file_name())
        {
            let joined = canonical_parent.join(name);
            let normalized = normalize_path_string(&joined.to_string_lossy());
            if !variants.contains(&normalized) {
                variants.push(normalized);
            }
        }
    }
    variants
}

/// 找出「包含某路径」的已导入集合实体（路径最长即最深的那一个）。
///
/// 返回整条集合记录而不只是路径：删文件后除了要重扫它的根目录，还得按它的
/// **id** 重算聚合值（见 [delete_media_item_file]），路径字符串再反查一次
/// 既多一趟锁、又可能因为同一目录两种写法而取错对象。
fn find_owning_collection(target_path: &str) -> Option<MediaCollection> {
    // 两种写法都要试，理由见 path_spelling_variants
    let candidates = path_spelling_variants(target_path);

    let collections = get_collections().lock().ok()?;
    collections
        .iter()
        .filter(|collection| {
            let root = normalize_path_string(&collection.folder_path);
            if root.is_empty() {
                return false;
            }
            // 必须按路径分隔符边界匹配，避免 /相册 命中 /相册备份
            let prefix = if root.ends_with('/') {
                root.clone()
            } else {
                format!("{}/", root)
            };
            candidates
                .iter()
                .any(|target| *target == root || target.starts_with(&prefix))
        })
        .max_by_key(|collection| collection.folder_path.len())
        .cloned()
}

/// `upsert_collection_from_folder` 对「目录里一条媒体都不剩」返回的错误。
///
/// ★ 对「删掉集合里最后一条文件」这条路径它**不是故障**：集合确实空了，
/// 只是 upsert 在 items 为空时提前 return Err，走不到它自己那一步写聚合值。
/// 所以这里既不能把它当成功掩盖过去（重扫确实没做任何事），也不能当失败
/// 跳过收口——聚合值由 [delete_media_item_file] / purge 补写。
fn is_empty_media_folder_error(error: &str) -> bool {
    error.contains("No media found")
}

/// 把已删除的物理文件从**所有包含它的集合**里摘掉（条目表 + 索引 + 路径快照
/// + 内存缓存），并给因此清空的集合把聚合值重算写实。
///
/// 嵌套集合是常态（`/相册` 与 `/相册/2024` 都可能被导入），同一个文件因此
/// 可能同时属于多个集合；重扫只修拥有它的那一个，其余集合里就留下幽灵条目
/// （点开一片空白、条数却还算着）。
///
/// 刻意**不做整表扫描**：这条路径由 `#[frb(sync)]` 的删除接口同步调用，
/// 整表几十万条记录扫一次就把 Dart UI isolate 卡死。候选集合由集合表现算
/// （几百条），再按集合索引批量取条目，代价只与命中集合数成正比。
fn purge_missing_paths_from_collections(paths: &[String]) {
    if paths.is_empty() {
        return;
    }
    let normalized_targets: Vec<String> = paths
        .iter()
        .flat_map(|path| path_spelling_variants(path))
        .collect();

    // 候选集合：根目录是其中某个路径的祖先（含自身）
    let candidates: Vec<String> = {
        let Ok(collections) = get_collections().lock() else {
            return;
        };
        collections
            .iter()
            .filter(|collection| {
                let root = normalize_path_string(&collection.folder_path);
                if root.is_empty() {
                    return false;
                }
                let prefix = if root.ends_with('/') {
                    root.clone()
                } else {
                    format!("{}/", root)
                };
                normalized_targets
                    .iter()
                    .any(|target| *target == root || target.starts_with(&prefix))
            })
            .map(|collection| collection.id.clone())
            .collect()
    };
    if candidates.is_empty() {
        return;
    }

    let mut stale_ids: Vec<String> = Vec::new();
    let mut index_updates: Vec<(String, Vec<String>)> = Vec::new();
    for collection_id in &candidates {
        let Some(ids) = load_collection_item_ids(collection_id) else {
            continue;
        };
        let Ok(values) = db_module::db_get_many(item_table_name(), ids.clone()) else {
            continue;
        };
        let mut kept: Vec<String> = Vec::with_capacity(ids.len());
        for (id, value) in ids.iter().zip(values.into_iter()) {
            let Some(value) = value else {
                // 记录本身已不在表里，索引里的这一项同样是死的
                continue;
            };
            let Ok(item) = serde_json::from_str::<MediaItem>(&value) else {
                continue;
            };
            // 条目里存的写法可能与传入参数不同（软链/规范化差异），双向比一遍
            let item_variants = path_spelling_variants(&item.file_path);
            if item_variants
                .iter()
                .any(|variant| normalized_targets.iter().any(|target| target == variant))
            {
                stale_ids.push(id.clone());
            } else {
                kept.push(id.clone());
            }
        }
        if kept.len() != ids.len() {
            index_updates.push((collection_id.clone(), kept));
        }
    }
    if stale_ids.is_empty() {
        return;
    }

    delete_items_from_db(&stale_ids);
    if let Err(error) = persist_collection_item_ids(&index_updates) {
        sw_warn!("[media_scan] 清理幽灵条目的集合索引失败: {}", error);
    }
    // 条目被删空的集合必须把聚合值与集合记录一起写实。
    //
    // 只摘条目是不够的：`upsert_collection_from_folder` 在 items 为空时会提前
    // `return Err("No media found ...")`，根本走不到它自己那步
    // `record_collection_size`，聚合表就永久停在删除前的体积与条数。而节点
    // `list_media_collections` 与本地 `get_cached_collection_live_stats` 读的
    // 都是这张表，用户看到的就是「点开集合一片空白、返回上一级还显示
    // 1 个文件 270KB」。
    //
    // 口径与 `delete_collection_local_files` 末尾那次重算一致（那里调
    // `refresh_collection_live_stats` 把 0 写实）；这里省掉逐文件 stat——条目
    // 已经一条不剩，现存体积与条数铁定是 0，没必要再 stat 一遍。
    for (collection_id, kept) in &index_updates {
        if kept.is_empty() {
            write_empty_collection_stats(collection_id);
        }
    }
    // 内存缓存同步：索引已经干净了，但已加载的缓存里还留着这些死条目
    let mut guard = lock_items();
    if let Some(items) = guard.as_mut() {
        items.retain(|item| !stale_ids.contains(&item.id));
    }
    drop(guard);
    sw_info!("[media_scan] 清理 {} 条指向已删文件的幽灵条目", stale_ids.len());
}

/// 重新扫描已导入集合的物理目录：跳过"已导入"拦截，直接走 upsert 覆盖入库。
/// 条目按集合整体删旧插新，磁盘新增文件被拾取、已删文件被清理，天然不产生重复。
pub fn rescan_media_folder(folder_path: String) -> Result<MediaCollection, String> {
    let normalized = normalize_folder_path(Path::new(&folder_path))?;
    sw_debug!(
        "[media_scan] rescan_media_folder: 重新扫描 {:?}",
        normalized
    );
    upsert_collection_from_folder(Path::new(&normalized), true)
}

/// 重新扫描已导入集合的目录，并**接受「目录已被清空」这一结果**。
///
/// 与 [rescan_media_folder] 的唯一差别在「目录里一条媒体都没有」时：
/// upsert 在 items 为空时提前 `return Err("No media found ...")`，走不到它自己
/// 那一步写聚合值，库里的旧条目与体积/条数就永久停在删除前的值（点开一片
/// 空白、返回上一级还显示「1 个文件 270KB」）。
///
/// 对「用户把 NAS/服务器上的文件全删了，然后点重新扫描」这条路径，空目录正是
/// **预期结果**，不能报成失败；但也不能假成功——集合记录保留（目录还在，只是
/// 空了），条目表清空，聚合值/路径快照/条数一律写实为 0，返回 item_count=0。
///
/// 目录**不存在**（还是 0 条媒体，但连目录都没了）与「库里没有这个集合」不走
/// 这条收口：前者照常透出底层错误，后者说明这个路径压根没导入过，重扫无从谈起。
pub fn rescan_media_folder_allow_empty(folder_path: String) -> Result<MediaCollection, String> {
    let normalized = normalize_folder_path(Path::new(&folder_path))?;
    sw_debug!(
        "[media_scan] rescan_media_folder_allow_empty: 重新扫描 {:?}",
        normalized
    );
    // 目录本身必须还在：不存在时是「路径写错/盘掉了」，与「被清空」是两回事
    if !Path::new(&normalized).is_dir() {
        return Err(format!("目录不存在或不是目录: {}", normalized));
    }
    match upsert_collection_from_folder(Path::new(&normalized), true) {
        Ok(collection) => Ok(collection),
        Err(error) if is_empty_media_folder_error(&error) => {
            // 只有「库里已经有这个集合的登记」才算被清空；否则确实是没东西可扫
            let existing = {
                let collections = get_collections()
                    .lock()
                    .map_err(|lock_error| lock_error.to_string())?;
                collections
                    .iter()
                    .find(|collection| paths_equivalent(&collection.folder_path, &normalized))
                    .cloned()
            };
            let Some(mut collection) = existing else {
                return Err(error);
            };
            // 清掉库里残留的条目记录（它们指向的物理文件已经不在了）
            if let Some(ids) = load_collection_item_ids(&collection.id) {
                delete_items_from_db(&ids);
            } else {
                // 旧库没有条目索引：退回整表过滤一次，把属于本集合的条目全删
                let mut guard = lock_items();
                ensure_items_ready(&mut guard)?;
                let ids: Vec<String> = items_or_err(&guard)?
                    .iter()
                    .filter(|item| item.collection_id == collection.id)
                    .map(|item| item.id.clone())
                    .collect();
                drop(guard);
                delete_items_from_db(&ids);
            }
            // 条目、聚合值、路径快照、集合条数/封面一次性写实为 0
            write_empty_collection_stats(&collection.id);
            // 上面写实改了集合记录，回读一份最新的（item_count=0、cover 已清）
            if let Ok(collections) = get_collections().lock() {
                if let Some(fresh) = collections
                    .iter()
                    .find(|candidate| candidate.id == collection.id)
                {
                    collection = fresh.clone();
                }
            }
            sw_info!(
                "[media_scan] 集合目录已清空，重扫结果按 0 条收口: id={} path={}",
                collection.id,
                collection.folder_path
            );
            Ok(collection)
        }
        Err(error) => Err(error),
    }
}

pub fn scan_media_folders(folder_path: String) -> Result<Vec<MediaCollection>, String> {
    let root = Path::new(&folder_path);
    sw_debug!("[media_scan] scan_media_folders called: {:?}", root);
    sw_debug!(
        "[media_scan] root.exists()={} root.is_dir()={}",
        root.exists(),
        root.is_dir()
    );
    let directories = MediaFolderScanner::scan_media_directories(root).map_err(|error| {
        sw_debug!("[media_scan] scan_media_directories error: {}", error);
        error.to_string()
    })?;
    sw_debug!(
        "[media_scan] scan_media_directories found {} dirs with media under {:?}",
        directories.len(),
        root
    );
    for (i, dir) in directories.iter().enumerate() {
        sw_debug!("[media_scan]   dir[{}] = {:?}", i, dir);
    }
    let mut collections = Vec::new();
    let mut skipped = 0;
    for directory in &directories {
        let normalized = match normalize_folder_path(directory) {
            Ok(p) => p,
            Err(e) => {
                sw_debug!(
                    "[media_scan] skip directory (normalization failed): {:?}: {}",
                    directory,
                    e
                );
                continue;
            }
        };
        if is_collection_path_imported(&normalized) {
            sw_debug!(
                "[media_scan] scan_media_folders: skipping already imported: {:?}",
                directory
            );
            skipped += 1;
            continue;
        }
        match upsert_collection_from_folder(directory, false) {
            Ok(collection) => {
                sw_debug!(
                    "scan_media_folders: imported '{}' from {:?}",
                    collection.title,
                    directory
                );
                collections.push(collection);
            }
            Err(error) => sw_debug!("scan_media_folders: failed {:?}: {}", directory, error),
        }
    }
    sw_debug!(
        "scan_media_folders: result {}/{} collections imported, {} skipped (already imported)",
        collections.len(),
        directories.len(),
        skipped
    );
    collections.sort_by(|left, right| right.updated_at.cmp(&left.updated_at));
    Ok(collections)
}

fn is_collection_path_imported(normalized_path: &str) -> bool {
    if let Ok(collections) = get_collections().lock() {
        // 同 upsert：路径等价即视为已导入，避免同一目录被两种写法重复导入
        collections
            .iter()
            .any(|c| paths_equivalent(&c.folder_path, normalized_path))
    } else {
        false
    }
}

pub fn rename_media_collection(collection_id: String, title: String) -> Result<bool, String> {
    let normalized_title = title.trim();
    if normalized_title.is_empty() {
        return Err("集合名称不能为空".to_string());
    }

    let mut collections = get_collections()
        .lock()
        .map_err(|error| error.to_string())?;
    if let Some(collection) = collections
        .iter_mut()
        .find(|collection| collection.id == collection_id)
    {
        collection.title = normalized_title.to_string();
        collection.updated_at = Utc::now();
        persist_collection(collection)?;
        Ok(true)
    } else {
        Ok(false)
    }
}

pub fn delete_media_collection(collection_id: String) -> Result<bool, String> {
    {
        let mut collections = get_collections()
            .lock()
            .map_err(|error| error.to_string())?;
        let previous_len = collections.len();
        collections.retain(|collection| collection.id != collection_id);
        if collections.len() == previous_len {
            return Ok(false);
        }
    }

    // 待删条目（id + file_path）：优先走索引快路径，不再为删一个集合
    // 冷加载整张 media_items；旧库没索引才退回整表过滤一次。
    let removed: Vec<(String, String)> = match load_collection_item_ids(&collection_id) {
        Some(ids) => db_module::db_get_many(item_table_name(), ids)
            .map_err(|error| error.to_string())?
            .into_iter()
            .flatten()
            .filter_map(|value| serde_json::from_str::<MediaItem>(&value).ok())
            .filter(|item| item.collection_id == collection_id)
            .map(|item| (item.id, item.file_path))
            .collect(),
        None => {
            let mut guard = lock_items();
            ensure_items_ready(&mut guard)?;
            items_or_err(&guard)?
                .iter()
                .filter(|item| item.collection_id == collection_id)
                .map(|item| (item.id.clone(), item.file_path.clone()))
                .collect()
        }
    };

    {
        // 内存缓存只在已加载时同步；未加载保持 None，不触发整表冷加载
        if let Some(items) = lock_items().as_mut() {
            items.retain(|item| item.collection_id != collection_id);
        }
        let removed_ids: Vec<String> = removed.iter().map(|(id, _)| id.clone()).collect();
        delete_items_from_db(&removed_ids);
    }

    // 同步清理关联的缩略图任务记录，避免重启后被重新入队反复重试已不存在的文件
    let file_paths_to_clean: Vec<String> = removed.into_iter().map(|(_, path)| path).collect();
    delete_thumbnail_tasks_for_file_paths(&file_paths_to_clean);

    delete_collection_from_db(&collection_id);
    delete_collection_aggregate_from_db(&collection_id);
    // 条目索引行同步删掉，避免残留指向已删条目的幽灵索引
    ensure_item_index_table_registered();
    let _ = db_module::db_delete(collection_item_index_table_name(), collection_id.clone());
    Ok(true)
}

/// 删除单个媒体文件的物理文件，然后重新导入集合目录以同步数据库。
/// 返回「物理文件是否真的被删掉」（文件早已不存在时返回 false）。
pub fn delete_media_item_file(item_file_path: String) -> Result<bool, String> {
    let path = std::path::Path::new(&item_file_path);
    let deleted = if path.exists() {
        std::fs::remove_file(path).map_err(|e| format!("删除文件失败: {}", e))?;
        true
    } else {
        false
    };
    // 同步清理关联的缩略图任务记录，避免重启后被重新入队反复重试已不存在的文件
    delete_thumbnail_tasks_for_file_path(&item_file_path);
    // 重新扫描**拥有这条目的那个集合根目录**，而不是文件父目录：
    // 文件位于集合内未单独导入的中间层时（如 /相册/2024/pages/），
    // 重扫父目录会让 upsert 在中间层新建一个集合——用户看到的幽灵集合，
    // 而真正拥有它的大集合仍挂着已删条目。
    // 必须走 rescan：`import_media_folder` 对已导入路径直接报「该文件夹已导入」，
    // 条目永远留在库里，集合体积/条数也就一直停在删除前的值。
    let owner = find_owning_collection(&item_file_path);
    // 重扫撞上真故障（权限/IO）时集合可能还有条目挂着已删路径，
    // 那种情况才值得再付一次逐文件 stat；正常删除不该为它买单（见下）。
    let mut rescan_hard_failed = false;
    match owner.as_ref() {
        Some(collection) => {
            // 这行曾经的写法是 `let _ = rescan_media_folder(...)`，把「目录里一条
            // 媒体都不剩」的那个 Err 也一并吞了 —— 而它恰好是删掉最后一条文件时
            // 必然出现的结果，于是失败路径彻底无声：聚合值永久停在删除前。
            // 现在分三档：空目录错误属预期（下方 purge/收口负责写实）、其它错误
            // 记 warn、成功也留一行 debug 便于追。
            match rescan_media_folder(collection.folder_path.clone()) {
                Ok(_) => sw_debug!(
                    "[media_scan] 删除文件后重扫集合完成: {}",
                    collection.folder_path
                ),
                Err(error) if is_empty_media_folder_error(&error) => sw_debug!(
                    "[media_scan] 集合已无媒体文件，聚合值交由收口步骤写实: id={} ({})",
                    collection.id,
                    error
                ),
                Err(error) => {
                    rescan_hard_failed = true;
                    sw_warn!(
                        "[media_scan] 删除文件后重扫集合失败 id={} path={}: {}",
                        collection.id,
                        collection.folder_path,
                        error
                    );
                }
            }
        }
        None => sw_debug!("[media_scan] 删除的文件不属于任何已导入集合，跳过重扫: {}", item_file_path),
    }
    // 兜底：文件已经删了，任何集合都不该再认它（含重扫没覆盖到的兄弟集合）。
    // 它内部会给被摘空的集合同步写实聚合值/路径快照/条数。
    purge_missing_paths_from_collections(std::slice::from_ref(&item_file_path));
    // 收口：**删掉最后一条文件时聚合值永久停在删前值**，根因就在上面那趟重扫
    // 提前 `return Err("No media found ...")`，走不到它自己那步
    // `record_collection_size`；而 purge 又可能因为条目早已不在库里而直接返回。
    // 这里按集合当下的条目实况分档，口径与 `delete_collection_local_files`
    // 末尾那次重算一致，但只在真有必要时才付出代价：
    // - 条目已一条不剩（最后一条被删的主场景）：直接写实 0，无需逐文件 stat；
    // - 重扫撞硬故障：条目可能还挂着已删路径，逐文件 stat 一次把 live 值校准；
    // - 其余（重扫成功）：`record_collection_size` 已写好记录体积，display
    //   口径会退回它，再 stat 一遍纯属浪费（外置卷上每个文件一次睡眠级 stat）。
    if let Some(collection) = owner.as_ref() {
        match get_media_collection_items(collection.id.clone()) {
            Ok(items) if items.is_empty() => write_empty_collection_stats(&collection.id),
            Ok(_) if rescan_hard_failed => {
                if let Err(error) = refresh_collection_live_stats(&collection.id) {
                    sw_warn!(
                        "[media_scan] 删除文件后现存体积回写失败 id={}: {}",
                        collection.id,
                        error
                    );
                }
            }
            Ok(_) => {}
            Err(error) => sw_warn!(
                "[media_scan] 删除文件后读取集合条目失败 id={}: {}",
                collection.id,
                error
            ),
        }
    }
    Ok(deleted)
}

/// 删除集合内所有媒体文件的物理文件，返回已删除的文件数量。
/// 资源清完后顺带清理该集合目录树内的 `.SlimeWorks` 缓存目录，集合目录因此变空时
/// 连目录一起删（只删集合目录自身，不碰上级目录）。
/// 条目记录刻意留在库里（集合仍是目录册），但聚合表的 live 体积/条数会重算成
/// 「磁盘上还剩多少」，读路径据此展示。
pub fn delete_collection_local_files(collection_id: String) -> Result<usize, String> {
    let items = get_media_collection_items(collection_id.clone())?;
    let mut deleted_count = 0;
    let mut deleted_paths = Vec::new();
    for item in &items {
        let path = std::path::Path::new(&item.file_path);
        if path.exists() {
            match std::fs::remove_file(path) {
                Ok(_) => {
                    // 物理文件删除成功后同步清理缩略图任务记录（循环外一次性批量清）
                    deleted_paths.push(item.file_path.clone());
                    deleted_count += 1;
                }
                Err(e) => sw_warn!(
                    "[delete_collection_local_files] 删除失败: {} err={}",
                    item.file_path,
                    e
                ),
            }
        }
    }
    delete_thumbnail_tasks_for_file_paths(&deleted_paths);
    // 即使一个文件都没删到（DB 有记录但文件早已被外部清掉）也要走目录清理，
    // 否则残留的空集合目录和 .SlimeWorks 永远没人收。
    cleanup_collection_physical_dirs(&collection_id);
    // 文件已经不在了，聚合表里的记录体积却还停在删除前：节点的
    // `list_media_collections` 只查这张表填 total_size/item_count，
    // 不在这儿收尾，远程客户端删完文件返回上一级看到的仍是旧体积。
    if let Err(error) = refresh_collection_live_stats(&collection_id) {
        sw_warn!("[delete_collection_local_files] 现存体积回写失败: {}", error);
    }
    Ok(deleted_count)
}

/// 重算单个集合「磁盘上仍然存在」的体积与条数并回写聚合表。
///
/// 全库那趟 stat（`get_all_collection_live_stats`）只有客户端进媒体库时才会跑，
/// 纯当节点用的机器可能一辈子都没跑过；而删除物理文件正是「磁盘现状变了」的
/// 写入点，所以由它自己把 live 值写实，读路径才不用再去逐文件 stat。
///
/// 聚合表里还没有这个集合时补齐整行（`recorded_size` 取条目记录值合计）：
/// 只写 live 会留下一行 recorded=0 的半行，节点从未 stat 过的集合会因此显示 0。
fn refresh_collection_live_stats(collection_id: &str) -> Result<(), String> {
    let items = get_media_collection_items(collection_id.to_string())?;
    let mut recorded_size = 0u64;
    let mut live_size = 0u64;
    let mut live_count = 0u32;
    for item in &items {
        recorded_size += item.file_size;
        // 口径与全库 stat 一致：只认普通文件，并按磁盘实际长度计
        if let Ok(meta) = std::fs::metadata(&item.file_path) {
            if meta.is_file() {
                live_size += meta.len();
                live_count += 1;
            }
        }
    }
    let existing = load_collection_aggregates().remove(collection_id);
    let aggregate = match existing {
        Some(current) => CollectionAggregate {
            live_size: Some(live_size),
            live_count: Some(live_count),
            live_checked_at: Some(Utc::now().timestamp()),
            ..current
        },
        None => CollectionAggregate {
            collection_id: collection_id.to_string(),
            recorded_size,
            live_size: Some(live_size),
            live_count: Some(live_count),
            live_checked_at: Some(Utc::now().timestamp()),
        },
    };
    persist_collection_aggregates(std::slice::from_ref(&aggregate))
}

/// 集合的条目已一条不剩时，把「体积/条数」三处口径一次性写实为 0。
///
/// 起因见 [delete_media_item_file]：删掉集合里**最后一条**文件时，
/// `upsert_collection_from_folder` 在 items 为空处提前 `return Err`，走不到
/// 它自己那步 `record_collection_size`，于是三处全都停在删除前的值：
/// - 聚合表 `recorded_size`/`live_size`/`live_count` → 节点 `list_media_collections`
///   与本地集合卡读它，表现为「1 个文件 270KB」；
/// - 路径快照 `media_collection_paths` → 文件名智能文件夹、深度搜索、悬停预览
///   仍按旧路径匹配，等于对一个已删文件做匹配；
/// - 集合记录 `MediaCollection.item_count` → 未经 stat 的旧库/旧客户端直接读它。
///
/// 这些写入都应当「要么都成、要么都记日志」，但彼此独立：单条失败不该连带
/// 拖垮其它口径（聚合表写失败时条目表已经干净了，此时报错也没有可回滚的对象）。
fn write_empty_collection_stats(collection_id: &str) {
    // 1) 聚合表：现存与记录两份体积都是 0，live 结论直接写实（无需逐文件 stat）
    let aggregate = CollectionAggregate {
        collection_id: collection_id.to_string(),
        recorded_size: 0,
        live_size: Some(0),
        live_count: Some(0),
        live_checked_at: Some(Utc::now().timestamp()),
    };
    if let Err(error) = persist_collection_aggregates(std::slice::from_ref(&aggregate)) {
        sw_warn!(
            "[media_stats] 清空集合聚合值失败 id={}: {}",
            collection_id,
            error
        );
    }
    // 2) 路径快照写空数组：与「没记录（旧库待回填）」区别开，别让它回退去读条目表
    if let Err(error) = persist_collection_paths(&[(collection_id.to_string(), Vec::new())]) {
        sw_warn!(
            "[media_stats] 清空集合路径快照失败 id={}: {}",
            collection_id,
            error
        );
    }
    // 3) 集合记录：条数归零、封面清掉（封面文件本身已经删了，留着是死引用）
    let updated = {
        let mut collections = match get_collections().lock() {
            Ok(guard) => guard,
            Err(error) => {
                sw_warn!(
                    "[media_stats] 清空集合条数失败（集合表锁不可用）id={}: {}",
                    collection_id,
                    error
                );
                return;
            }
        };
        let Some(collection) = collections
            .iter_mut()
            .find(|collection| collection.id == collection_id)
        else {
            return;
        };
        collection.item_count = 0;
        collection.cover_path = None;
        collection.updated_at = Utc::now();
        collection.clone()
    };
    if let Err(error) = persist_collection(&updated) {
        sw_warn!(
            "[media_stats] 清空集合条数落库失败 id={}: {}",
            collection_id,
            error
        );
    }
    sw_info!(
        "[media_stats] 集合已清空，体积/条数归零: id={}",
        collection_id
    );
}

/// 收集 `root` 目录树内**所有** `.SlimeWorks` 缓存目录（广度优先，限深限条目）。
///
/// 与 [find_collection_config_dir] 只取首个命中不同：缓存是按媒体文件的父目录就近
/// 懒创建的，一个集合树内可能存在多个，清理时必须收全。
fn collect_collection_config_dirs(root: &Path) -> Vec<std::path::PathBuf> {
    const MAX_DEPTH: usize = 8;
    const MAX_ENTRIES: usize = 20000;
    let mut found = Vec::new();
    let mut queue = std::collections::VecDeque::new();
    queue.push_back((root.to_path_buf(), 0usize));
    let mut visited_entries = 0usize;
    while let Some((dir, depth)) = queue.pop_front() {
        if depth >= MAX_DEPTH {
            continue;
        }
        let entries = match std::fs::read_dir(&dir) {
            Ok(entries) => entries,
            Err(_) => continue,
        };
        for entry in entries.flatten() {
            visited_entries += 1;
            if visited_entries > MAX_ENTRIES {
                sw_warn!("[delete_collection_local_files] 目录树过大，缓存目录搜索提前结束");
                return found;
            }
            let path = entry.path();
            if !path.is_dir() {
                continue;
            }
            let name = entry.file_name();
            if name == ".SlimeWorks" {
                found.push(path);
                continue;
            }
            // 隐藏目录不递归（缓存目录自身已单独处理），命中概率极低且省扫描开销
            if name.to_string_lossy().starts_with('.') {
                continue;
            }
            queue.push_back((path, depth + 1));
        }
    }
    found
}

/// 清理集合的物理目录残留：先删掉目录树内的 `.SlimeWorks` 缓存目录，再在集合目录
/// 已空时删除该目录本身；集合目录被删掉后继续向上收拢空目录。
fn cleanup_collection_physical_dirs(collection_id: &str) {
    let Ok(collections) = get_collections().lock() else {
        return;
    };
    let Some(folder_path) = collections
        .iter()
        .find(|collection| collection.id == collection_id)
        .map(|collection| collection.folder_path.clone())
    else {
        return;
    };
    // 记下其他集合的路径：向上收拢时凡是被它们覆盖的目录一律保留，
    // 这是「绝不动别人的目录」唯一可靠的判据
    let sibling_paths: Vec<std::path::PathBuf> = collections
        .iter()
        .filter(|collection| collection.id != collection_id)
        .map(|collection| std::path::PathBuf::from(&collection.folder_path))
        .collect();
    drop(collections);

    let root = std::path::PathBuf::from(&folder_path);
    cleanup_empty_collection_dir(&root);
    // 集合目录自己被删掉后，它的父级可能也空了——用户看到的「文件夹还在」
    // 正是这一层：集合常挂在子目录里（照片/旅行/），删空的是「旅行」，
    // 而界面上那个「照片」文件夹没人收。
    if !root.exists() {
        prune_empty_ancestors(&root, &sibling_paths);
    }
}

/// 自底向上删除集合目录的**空**祖先，遇到第一个非空目录或仍被其他集合占用的目录即停。
///
/// 三重保险，宁可留着也不误删：
/// 1. 只删确实为空的目录（`remove_dir` 本身对非空目录也会失败）
/// 2. 该目录仍被其他集合的 `folder_path` 覆盖（等于或在其下）→ 保留
/// 3. 该目录里还有任何 `.SlimeWorks` 之外的残留（如隐藏文件）→ 由第 1 条自然挡住
///
/// 另外永远不碰这些有特殊意义的目录：磁盘根、当前工作目录、家目录，
/// 以及它们的直接子级（macOS 的 ~/Desktop 之类）。
fn prune_empty_ancestors(removed: &Path, sibling_paths: &[std::path::PathBuf]) {
    let protected: Vec<std::path::PathBuf> = {
        let mut list = Vec::new();
        if let Ok(cwd) = std::env::current_dir() {
            list.push(cwd);
        }
        if let Some(home) = std::env::var_os("HOME").map(std::path::PathBuf::from) {
            list.push(home);
        }
        #[cfg(target_os = "windows")]
        if let Some(profile) = std::env::var_os("USERPROFILE").map(std::path::PathBuf::from) {
            list.push(profile);
        }
        list
    };
    let Some(mut current) = removed.parent().map(Path::to_path_buf) else {
        return;
    };
    // 防御异常深的目录链，同时保证不会一路删到卷根
    for _ in 0..64 {
        // 盘根（/ 或 C:\）永远不动
        if current.parent().is_none() {
            return;
        }
        // 受保护目录本身及其一级子目录（~/Desktop、~/Downloads…）一律不动
        if protected
            .iter()
            .any(|p| p == &current || current.parent() == Some(p.as_path()))
        {
            return;
        }
        // 还有别的集合住在这个目录（或它的子目录）里 → 停
        if sibling_paths
            .iter()
            .any(|sibling| sibling == &current || sibling.starts_with(&current))
        {
            return;
        }
        if !current.is_dir() {
            return;
        }
        // 目录非空时 remove_dir 会失败，正是我们要的保守行为
        if std::fs::remove_dir(&current).is_err() {
            return;
        }
        sw_info!(
            "[delete_collection_local_files] 空父目录一并删除: {}",
            current.display()
        );
        let Some(parent) = current.parent().map(Path::to_path_buf) else {
            return;
        };
        current = parent;
    }
}

/// 删除 `root` 目录树内所有 `.SlimeWorks` 缓存目录，并在 `root` 因此变空时删掉它。
///
/// 刻意只判断 `root` 自身、只删这一层，绝不向上传播删除父目录——上层的扫描根目录
/// 可能还挂着其他集合，删错不可恢复。
fn cleanup_empty_collection_dir(root: &Path) {
    if !root.is_dir() {
        return;
    }

    for config_dir in collect_collection_config_dirs(root) {
        match std::fs::remove_dir_all(&config_dir) {
            Ok(_) => sw_info!(
                "[delete_collection_local_files] 已删除缓存目录: {}",
                config_dir.display()
            ),
            Err(e) => sw_warn!(
                "[delete_collection_local_files] 缓存目录删除失败: {} err={}",
                config_dir.display(),
                e
            ),
        }
    }

    // 媒体文件是按子目录分布的，缓存清完后集合内会剩一串空壳目录，
    // 不先收掉它们集合根永远判不为空。
    let root_now_empty = prune_empty_dirs_inside(root, 0);
    if !root_now_empty {
        return;
    }
    match std::fs::remove_dir(root) {
        Ok(_) => sw_info!(
            "[delete_collection_local_files] 集合目录已空，一并删除: {}",
            root.display()
        ),
        Err(e) => sw_warn!(
            "[delete_collection_local_files] 空集合目录删除失败: {} err={}",
            root.display(),
            e
        ),
    }
}

/// 自底向上删除 `dir` 内部已变空的子目录，返回处理完后 `dir` 自身是否为空。
///
/// 递归严格以 `dir` 为界，不会删除 `dir` 本身，也就永远不会波及集合目录的上级。
/// 限深只为防御异常深的目录树导致递归过深；超限的分支直接按"非空"处理，宁可不删。
fn prune_empty_dirs_inside(dir: &Path, depth: usize) -> bool {
    const MAX_DEPTH: usize = 32;
    if depth >= MAX_DEPTH {
        return false;
    }
    let Ok(entries) = std::fs::read_dir(dir) else {
        return false;
    };
    let sub_dirs: Vec<std::path::PathBuf> = entries
        .flatten()
        .map(|entry| entry.path())
        .filter(|path| path.is_dir())
        .collect();
    for sub_dir in sub_dirs {
        if prune_empty_dirs_inside(&sub_dir, depth + 1) {
            // 符号链接指向的目录 remove_dir 会失败，失败即保留，保守不误删
            let _ = std::fs::remove_dir(&sub_dir);
        }
    }
    std::fs::read_dir(dir)
        .map(|mut entries| entries.next().is_none())
        .unwrap_or(false)
}

/// 清空本地媒体库：单事务清空各业务表（保留 media_meta 迁移标记），
/// 同时清空内存中 MEDIA_COLLECTIONS / MEDIA_ITEMS / MEDIA_FOLDERS / SMART_FOLDERS。
/// 可选清理缩略图缓存：
/// - clear_app_thumbnail_cache：清理应用数据目录内的 thumbnail_cache_dir()
/// - clear_resource_thumbnail_cache：清理各 collection.folder_path 父目录下的 .SlimeWorks/tmp
/// 不删除任何原始媒体文件。返回 (清空表数, 已清理缓存文件数)。
pub fn clear_all_local_media(
    clear_app_thumbnail_cache: bool,
    clear_resource_thumbnail_cache: bool,
) -> Result<(u32, u32), String> {
    ensure_db_initialized();

    // 先收集所有集合的 folder_path（清空后无法再获取），用于资源缓存清理
    let folder_paths: Vec<String> = if clear_resource_thumbnail_cache {
        let collections = get_collections().lock().map_err(|e| e.to_string())?;
        collections.iter().map(|c| c.folder_path.clone()).collect()
    } else {
        Vec::new()
    };

    // 每表一次事务清空（远好于逐条删除）
    let tables_to_clear = vec![
        collection_table_name(),
        item_table_name(),
        folder_table_name(),
        collection_order_table_name(),
        favorites_table_name(),
        smart_folder_table_name(),
        thumbnail_task_table_name(), // 同步清空缩略图任务，避免幽灵任务在重启后被重新入队
        collection_stats_table_name(), // 聚合体积随条目一起归零，否则旧库残留会让补算逻辑跳过
        collection_paths_table_name(), // 路径快照同理，否则删库后旧路径会被当成有效缓存
        collection_item_index_table_name(), // 条目索引同理，避免幽灵索引指向已删条目
    ];
    let mut cleared_tables = 0u32;
    for table_name in &tables_to_clear {
        let _ = db_module::db_register_table(table_name.clone());
        match db_module::db_clear_table(table_name.clone()) {
            Ok(_) => cleared_tables += 1,
            Err(e) => sw_warn!("[clear_all] 清空表 {} 失败: {}", table_name, e),
        }
    }

    // 清空内存缓存（保留 media_meta 表）
    if let Some(mutex) = MEDIA_COLLECTIONS.get() {
        if let Ok(mut guard) = mutex.lock() {
            guard.clear();
        }
    }
    if let Some(mutex) = MEDIA_ITEMS.get() {
        if let Ok(mut guard) = mutex.lock() {
            *guard = None; // 直接 drop 内部 Vec，下次访问时懒加载
        }
    }
    if let Some(mutex) = MEDIA_FOLDERS.get() {
        if let Ok(mut guard) = mutex.lock() {
            guard.clear();
        }
    }
    if let Some(mutex) = SMART_FOLDERS.get() {
        if let Ok(mut guard) = mutex.lock() {
            guard.clear();
        }
    }
    sw_info!("[clear_all] 已清空 {} 张表 + 内存缓存", cleared_tables);

    // 可选：清理应用数据目录内的缩略图缓存
    let mut cleared_files = 0u32;
    if clear_app_thumbnail_cache {
        let cache_dir = thumbnail_cache_dir();
        cleared_files += cleanup_dir_contents(&cache_dir);
    }

    // 可选：清理各资源目录 .SlimeWorks/tmp（向上查找首个命中目录）
    if clear_resource_thumbnail_cache {
        let mut visited: std::collections::HashSet<std::path::PathBuf> =
            std::collections::HashSet::new();
        for folder_path in &folder_paths {
            let path = std::path::Path::new(folder_path);
            let mut current = Some(path);
            while let Some(dir) = current {
                let sw_tmp = dir.join(".SlimeWorks").join("tmp");
                if sw_tmp.exists() && sw_tmp.is_dir() {
                    // 用 canonicalize 去重，避免同目录被多个 collection 重复清理
                    if let Ok(canonical) = sw_tmp.canonicalize() {
                        if visited.insert(canonical.clone()) {
                            cleared_files += cleanup_dir_contents(&canonical);
                        }
                    }
                    break; // 命中后停止向上查找
                }
                current = dir.parent();
            }
        }
    }

    Ok((cleared_tables, cleared_files))
}

/// 清空指定目录下所有文件与子目录（递归删除），保留目录本身。
/// 返回已删除的条目数（文件或子目录均计 +1）。
fn cleanup_dir_contents(dir: &std::path::Path) -> u32 {
    if !dir.exists() {
        return 0;
    }
    let entries = match std::fs::read_dir(dir) {
        Ok(e) => e,
        Err(e) => {
            sw_warn!("[cleanup] 读取目录失败: {:?} err={}", dir, e);
            return 0;
        }
    };
    let mut count = 0u32;
    for entry in entries.flatten() {
        let path = entry.path();
        let result = if path.is_dir() {
            std::fs::remove_dir_all(&path)
        } else {
            std::fs::remove_file(&path)
        };
        if result.is_ok() {
            count += 1;
        } else if let Err(e) = result {
            sw_warn!("[cleanup] 删除失败: {:?} err={}", path, e);
        }
    }
    count
}

/// 集合转移的结果统计。
///
/// 历史上只返回 success_count，且把它无条件 `+= 1`——「重新导入失败」的集合
/// 也算成功，于是 Dart 侧提示「成功转移 N 个」时用户回到目录却看不到东西。
/// 失败必须单列，让上层能如实提示。
#[derive(Debug, Clone, Copy, Default, serde::Serialize, serde::Deserialize)]
pub struct TransferOutcome {
    /// 真正完成转移（文件已挪走 + 数据库已重建）的集合数
    pub success_count: u32,
    /// 中途失败的集合数（创建目录/取条目/重新导入任一步失败）
    pub fail_count: u32,
}

/// 将集合物理转移到目标目录，包括文件移动和数据库更新。
/// 返回成功转移的集合数量（保留旧签名给既有 FFI 绑定用）。
pub fn transfer_collections(
    collection_ids: Vec<String>,
    target_dir: String,
) -> Result<usize, String> {
    transfer_collections_with_stats(collection_ids, target_dir)
        .map(|outcome| outcome.success_count as usize)
}

/// 同 [transfer_collections]，但同时上报失败数量。
pub fn transfer_collections_with_stats(
    collection_ids: Vec<String>,
    target_dir: String,
) -> Result<TransferOutcome, String> {
    let target = std::path::Path::new(&target_dir);
    if !target.exists() {
        std::fs::create_dir_all(target).map_err(|e| format!("创建目标目录失败: {}", e))?;
    }
    let mut outcome = TransferOutcome::default();
    let collections = get_collections().lock().map_err(|e| e.to_string())?.clone();
    for col_id in &collection_ids {
        let collection = match collections.iter().find(|c| &c.id == col_id) {
            Some(c) => c.clone(),
            None => continue,
        };
        let dest_dir = target.join(&collection.title);
        if let Err(e) = std::fs::create_dir_all(&dest_dir) {
            sw_warn!(
                "[transfer] 创建目标子目录失败: {} err={}",
                dest_dir.display(),
                e
            );
            outcome.fail_count += 1;
            continue;
        }
        let items = match get_media_collection_items(collection.id.clone()) {
            Ok(items) => items,
            Err(e) => {
                sw_warn!("[transfer] 获取集合项失败: {} err={}", collection.id, e);
                outcome.fail_count += 1;
                continue;
            }
        };
        for item in &items {
            let src = std::path::Path::new(&item.file_path);
            if !src.exists() {
                continue;
            }
            let file_name = match src.file_name() {
                Some(n) => n.to_owned(),
                None => continue,
            };
            let dest = dest_dir.join(&file_name);
            // 优先 rename（同分区快速），失败则 copy+delete
            if let Err(_) = std::fs::rename(src, &dest) {
                if let Err(e) = std::fs::copy(src, &dest).and_then(|_| std::fs::remove_file(src)) {
                    sw_warn!("[transfer] copy+delete 失败: {} err={}", item.file_path, e);
                    continue;
                }
            }
        }
        // 重新导入目标目录以在数据库中创建新记录
        match import_media_folder(dest_dir.to_string_lossy().into_owned()) {
            Ok(new_collection) => {
                // 将新集合移动到原集合所属的文件夹
                if collection.folder_id.is_some() {
                    let _ = move_media_collection_to_folder(
                        new_collection.id.clone(),
                        collection.folder_id.clone(),
                    );
                }
                // 删除旧集合记录
                let _ = delete_media_collection(collection.id.clone());
                // 尝试删除空的原目录
                let old_dir = std::path::Path::new(&collection.folder_path);
                if old_dir.exists() {
                    if let Ok(mut entries) = std::fs::read_dir(old_dir) {
                        if entries.next().is_none() {
                            let _ = std::fs::remove_dir(old_dir);
                        }
                    }
                }
            }
            Err(e) => {
                sw_warn!("[transfer] 重新导入失败: {} err={}", dest_dir.display(), e);
                // 文件已搬走但库里没有对应集合：这是明确的失败，绝不能算成功，
                // 否则上层提示「成功转移 N 个」而用户看不到任何东西。
                outcome.fail_count += 1;
                continue;
            }
        }
        outcome.success_count += 1;
    }
    Ok(outcome)
}

/// 打开文件所在目录（跨平台）
pub fn open_in_file_manager(file_path: String) -> Result<(), String> {
    let path = std::path::Path::new(&file_path);
    // 文件不存在时直接报错，避免 Explorer 打开错误目录（如“文档”）
    if !path.exists() {
        return Err("文件不存在，可能已被删除或移动".to_string());
    }
    #[cfg(target_os = "macos")]
    {
        std::process::Command::new("open")
            .arg("-R")
            .arg(path)
            .spawn()
            .map_err(|e| format!("打开失败: {}", e))?;
    }
    #[cfg(target_os = "windows")]
    {
        use std::os::windows::process::CommandExt;
        // 规范化路径并剥离 \\?\ 前缀，保证 Explorer 可识别
        let select_path = match path.canonicalize() {
            Ok(p) => {
                let s = p.to_string_lossy().into_owned();
                s.strip_prefix(r"\\?\").map(str::to_string).unwrap_or(s)
            }
            Err(_) => path.display().to_string(),
        };
        // 用 raw_arg 绕过 Command 的自动加引号：否则 "/select,路径" 会被整体加引号，
        // Explorer 无法解析 /select 开关，会回退打开默认目录（文档）
        let spawn_result = std::process::Command::new("explorer.exe")
            .raw_arg(format!("/select,{}", select_path))
            .spawn();
        if spawn_result.is_err() {
            // 回退：直接打开父目录（不选中文件）
            if let Some(parent) = path.parent() {
                std::process::Command::new("explorer.exe")
                    .arg(parent)
                    .spawn()
                    .map_err(|e| format!("打开失败: {}", e))?;
            }
        }
    }
    #[cfg(target_os = "linux")]
    {
        std::process::Command::new("xdg-open")
            .arg(path.parent().unwrap_or(path))
            .spawn()
            .map_err(|e| format!("打开失败: {}", e))?;
    }
    Ok(())
}

// ── 集合排序持久化 ────────────────────────────────────────────────────────────

fn collection_order_table_name() -> String {
    "media_collection_orders".to_string()
}

/// 获取指定 orderKey 的集合排序 ID 列表。
pub fn get_collection_order(order_key: String) -> Result<Vec<String>, String> {
    ensure_db_initialized();
    let _ = db_module::db_register_table(collection_order_table_name());
    match db_module::db_get(collection_order_table_name(), order_key.clone()) {
        Ok(Some(json)) => {
            let ids: Vec<String> = serde_json::from_str(&json).unwrap_or_default();
            Ok(ids)
        }
        _ => Ok(Vec::new()),
    }
}

/// 保存指定 orderKey 的集合排序 ID 列表。
pub fn save_collection_order(order_key: String, ids: Vec<String>) -> Result<(), String> {
    ensure_db_initialized();
    let _ = db_module::db_register_table(collection_order_table_name());
    if ids.is_empty() {
        let _ = db_module::db_delete(collection_order_table_name(), order_key);
    } else {
        let json = serde_json::to_string(&ids).map_err(|e| e.to_string())?;
        db_module::db_set(collection_order_table_name(), order_key, json)
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

/// 获取所有集合排序记录（用于批量加载）。
pub fn get_all_collection_orders() -> Result<Vec<(String, Vec<String>)>, String> {
    ensure_db_initialized();
    let _ = db_module::db_register_table(collection_order_table_name());
    match db_module::db_list_all(collection_order_table_name()) {
        Ok(records) => {
            let result: Vec<(String, Vec<String>)> = records
                .into_iter()
                .filter_map(|rec| {
                    let ids: Vec<String> = serde_json::from_str(&rec.value).ok()?;
                    Some((rec.key, ids))
                })
                .collect();
            Ok(result)
        }
        Err(e) => Err(e.to_string()),
    }
}

// ── 收藏集合持久化 ────────────────────────────────────────────────────────────

fn favorites_table_name() -> String {
    "media_library_favorites".to_string()
}

/// 获取收藏集合 ID 列表。
pub fn get_favorite_collection_ids() -> Result<Vec<String>, String> {
    initialize_db()?;
    let _ = db_module::db_register_table(favorites_table_name());
    match db_module::db_get(favorites_table_name(), "favorites".to_string()) {
        Ok(Some(json)) => {
            let ids: Vec<String> = serde_json::from_str(&json).unwrap_or_default();
            Ok(ids)
        }
        Ok(None) => Ok(Vec::new()),
        // 读失败不能当「没有收藏」：否则远程列表会静默清空收藏标记。
        Err(e) => Err(format!("读取收藏失败: {}", e)),
    }
}

/// 保存收藏集合 ID 列表。
pub fn save_favorite_collection_ids(ids: Vec<String>) -> Result<(), String> {
    initialize_db()?;
    let _ = db_module::db_register_table(favorites_table_name());
    if ids.is_empty() {
        let _ = db_module::db_delete(favorites_table_name(), "favorites".to_string());
    } else {
        let json = serde_json::to_string(&ids).map_err(|e| e.to_string())?;
        db_module::db_set(favorites_table_name(), "favorites".to_string(), json)
            .map_err(|e| e.to_string())?;
    }
    Ok(())
}

// ── 资源标签持久化 ────────────────────────────────────────────────────────────

fn item_tags_table_name() -> String {
    "media_library_item_tags".to_string()
}

/// 读取全部资源标签（key = 资源文件路径）。
///
/// 客户端进入集合时一次取回整张表，再按当前集合的路径过滤；
/// 逐条目发请求会在远程节点上放大成几十次往返。
pub fn get_all_media_item_tags() -> Result<Vec<(String, Vec<String>)>, String> {
    initialize_db()?;
    let _ = db_module::db_register_table(item_tags_table_name());
    match db_module::db_list_all(item_tags_table_name()) {
        Ok(records) => Ok(records
            .into_iter()
            .filter_map(|rec| {
                let tags: Vec<String> = serde_json::from_str(&rec.value).ok()?;
                if tags.is_empty() {
                    None
                } else {
                    Some((rec.key, tags))
                }
            })
            .collect()),
        // redb 的表在首次写入前并不存在，此时按“没有标签”处理；
        // 其余读失败不能当空表，否则界面会把已打的标签静默清空
        Err(e) if e.contains("does not exist") => Ok(Vec::new()),
        Err(e) => Err(format!("读取资源标签失败: {}", e)),
    }
}

/// 保存单个资源的标签；空列表等价于删除该条记录。
pub fn set_media_item_tags(file_path: String, tags: Vec<String>) -> Result<(), String> {
    if file_path.trim().is_empty() {
        return Err("资源路径为空".to_string());
    }
    initialize_db()?;
    let _ = db_module::db_register_table(item_tags_table_name());
    let mut cleaned: Vec<String> = Vec::new();
    for tag in tags {
        let tag = tag.trim().to_string();
        if tag.is_empty() || cleaned.contains(&tag) {
            continue;
        }
        cleaned.push(tag);
    }
    if cleaned.is_empty() {
        db_module::db_delete(item_tags_table_name(), file_path).map_err(|e| e.to_string())?;
    } else {
        let json = serde_json::to_string(&cleaned).map_err(|e| e.to_string())?;
        db_module::db_set(item_tags_table_name(), file_path, json).map_err(|e| e.to_string())?;
    }
    Ok(())
}

// ── 智能文件夹 CRUD ──────────────────────────────────────────────────────────

static SMART_FOLDERS: OnceLock<Arc<Mutex<Vec<SmartFolder>>>> = OnceLock::new();

fn smart_folder_table_name() -> String {
    "smart_folders".to_string()
}

fn get_smart_folders() -> &'static Arc<Mutex<Vec<SmartFolder>>> {
    // 同 get_collections：故障期不落册空表
    if initialize_db().is_err() {
        return EMPTY_SMART_FOLDERS.get_or_init(|| Arc::new(Mutex::new(Vec::new())));
    }
    SMART_FOLDERS.get_or_init(|| {
        let folders = Arc::new(Mutex::new(Vec::new()));
        let _ = db_module::db_register_table(smart_folder_table_name());
        if let Ok(records) = db_module::db_list_all(smart_folder_table_name()) {
            if let Ok(mut guard) = folders.lock() {
                for record in records {
                    if let Ok(sf) = serde_json::from_str::<SmartFolder>(&record.value) {
                        guard.push(sf);
                    }
                }
            }
        }
        folders
    })
}

fn persist_smart_folder(sf: &SmartFolder) -> Result<(), String> {
    let json = serde_json::to_string(sf).map_err(|error| error.to_string())?;
    db_module::db_set(smart_folder_table_name(), sf.id.clone(), json)
        .map_err(|error| error.to_string())
}

fn delete_smart_folder_from_db(id: &str) {
    let _ = db_module::db_delete(smart_folder_table_name(), id.to_string());
}

/// 迁移旧 JSON 文件数据到 redb（仅执行一次）
fn migrate_smart_folders_from_json() {
    let path = get_app_data_path("smart_folders_data.json");
    if !std::path::Path::new(&path).exists() {
        return;
    }
    let content = match std::fs::read_to_string(&path) {
        Ok(c) => c,
        Err(_) => return,
    };
    if content.trim().is_empty() {
        return;
    }
    let legacy_list: Vec<serde_json::Value> = match serde_json::from_str(&content) {
        Ok(v) => v,
        Err(_) => return,
    };
    // 只在 redb 表为空时迁移
    {
        let sfs = get_smart_folders();
        if let Ok(guard) = sfs.lock() {
            if !guard.is_empty() {
                return;
            }
        }
    }
    let mut count = 0;
    if let Ok(mut guard) = get_smart_folders().lock() {
        for item in &legacy_list {
            if let Ok(mut sf) = serde_json::from_value::<SmartFolder>(item.clone()) {
                // 修正旧格式 ID：sf_ 前缀改为 smart-folder: 前缀
                if sf.id.starts_with("sf_") {
                    sf.id = format!("smart-folder:{}", &sf.id[3..]);
                }
                if persist_smart_folder(&sf).is_ok() {
                    guard.push(sf);
                    count += 1;
                }
            }
        }
    }
    if count > 0 {
        sw_info!("[smart_folder] 从 JSON 迁移 {} 条记录到 redb", count);
        // 迁移成功后删除旧文件
        let _ = std::fs::rename(&path, format!("{}.migrated", path));
    }
}

/// 获取 App 数据路径（与 node_server/handlers.rs 中的 get_app_data_path 一致）
fn get_app_data_path(filename: &str) -> String {
    let dir = std::path::Path::new(&app_data_base()).join("SlimeWorks");
    dir.join(filename).to_string_lossy().into_owned()
}

pub fn get_all_smart_folders() -> Result<Vec<SmartFolder>, String> {
    // 首次访问时尝试从 JSON 迁移
    migrate_smart_folders_from_json();
    let sfs = get_smart_folders()
        .lock()
        .map_err(|error| error.to_string())?;
    Ok(sfs.clone())
}

pub fn create_smart_folder(
    name: String,
    regex_pattern: String,
    keywords: Vec<String>,
    regex_target: String,
    file_type_filter: String,
    target_folder_ids: Vec<String>,
) -> Result<SmartFolder, String> {
    let normalized_name = name.trim();
    if normalized_name.is_empty() {
        return Err("智能文件夹名称不能为空".to_string());
    }

    let sf = SmartFolder {
        id: format!("smart-folder:{}", uuid::Uuid::new_v4()),
        name: normalized_name.to_string(),
        regex_pattern: regex_pattern.trim().to_string(),
        keywords,
        regex_target: SmartFolderRegexTarget::from_str_name(&regex_target),
        file_type_filter: SmartFolderFileType::from_str_name(&file_type_filter),
        target_folder_ids,
    };

    let mut sfs = get_smart_folders()
        .lock()
        .map_err(|error| error.to_string())?;
    persist_smart_folder(&sf)?;
    sfs.push(sf.clone());
    Ok(sf)
}

pub fn update_smart_folder(
    id: String,
    name: String,
    regex_pattern: String,
    keywords: Vec<String>,
    regex_target: String,
    file_type_filter: String,
    target_folder_ids: Vec<String>,
) -> Result<SmartFolder, String> {
    let normalized_name = name.trim();
    if normalized_name.is_empty() {
        return Err("智能文件夹名称不能为空".to_string());
    }

    let mut sfs = get_smart_folders()
        .lock()
        .map_err(|error| error.to_string())?;
    let idx = sfs
        .iter()
        .position(|sf| sf.id == id)
        .ok_or_else(|| format!("智能文件夹不存在: {}", id))?;

    let updated = SmartFolder {
        id: id.clone(),
        name: normalized_name.to_string(),
        regex_pattern: regex_pattern.trim().to_string(),
        keywords,
        regex_target: SmartFolderRegexTarget::from_str_name(&regex_target),
        file_type_filter: SmartFolderFileType::from_str_name(&file_type_filter),
        target_folder_ids,
    };

    persist_smart_folder(&updated)?;
    sfs[idx] = updated.clone();
    Ok(updated)
}

pub fn delete_smart_folder(id: String) -> Result<bool, String> {
    let mut sfs = get_smart_folders()
        .lock()
        .map_err(|error| error.to_string())?;
    let previous_len = sfs.len();
    sfs.retain(|sf| sf.id != id);
    if sfs.len() == previous_len {
        return Ok(false);
    }
    delete_smart_folder_from_db(&id);
    Ok(true)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    // ── default_collection_title ───────────────────────────────────────────

    #[test]
    fn default_title_uses_folder_name() {
        let path = Path::new("/some/深夜影院");
        assert_eq!(default_collection_title(path), "深夜影院");
    }

    #[test]
    fn default_title_uses_plain_directory_name() {
        let path = Path::new("/Users/user/Pictures/Vacation");
        assert_eq!(default_collection_title(path), "Vacation");
    }

    #[test]
    fn default_title_trims_whitespace() {
        // 使用 OsStr 路径模拟名称带空格的目录
        let path = Path::new("/tmp/ test ");
        // file_name 返回整个 " test " 字符串，trim 后应为 "test"
        assert_eq!(default_collection_title(path), "test");
    }

    #[test]
    fn default_title_fallback_when_empty() {
        // 根路径无 file_name
        let path = Path::new("/");
        assert_eq!(default_collection_title(path), "未命名集合");
    }

    // ── aggregate_live_stats ─────────────────────────────────────────────

    #[test]
    fn live_stats_skip_missing_and_merge_by_collection() {
        // None = 文件已不在磁盘上：既不计条数也不计体积，但集合仍要出现
        let stats = aggregate_live_stats([
            ("c1", Some(100)),
            ("c1", None),
            ("c1", Some(50)),
            ("c2", None),
        ]);
        assert_eq!(stats.len(), 2);
        assert_eq!(stats[0].collection_id, "c1");
        assert_eq!(stats[0].live_size, 150);
        assert_eq!(stats[0].live_count, 2);
        assert_eq!(stats[1].collection_id, "c2");
        assert_eq!(stats[1].live_size, 0);
        assert_eq!(stats[1].live_count, 0);
    }

    #[test]
    fn live_stats_output_is_order_stable() {
        // HashMap 迭代顺序随机，输出必须按集合 ID 排好，否则 Dart 侧每次刷新都在抖动
        let stats = aggregate_live_stats([("b", Some(1)), ("a", Some(1)), ("c", Some(1))]);
        assert_eq!(
            stats
                .iter()
                .map(|s| s.collection_id.as_str())
                .collect::<Vec<_>>(),
            vec!["a", "b", "c"]
        );
    }

    #[test]
    fn node_thumb_identity_changes_when_custom_cover_changes() {
        let dir = std::env::temp_dir().join(format!(
            "sw_cover_identity_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let video = dir.join("a.mp4");
        std::fs::create_dir_all(dir.join(".SlimeWorks/tmp")).unwrap();
        std::fs::write(&video, b"video").unwrap();
        let source = "7|100";
        let before = node_thumb_identity(video.to_str().unwrap(), 480, source);
        assert!(before.ends_with("cover=0"), "无封面时: {}", before);

        let cover = adjacent_cache_path(&video, 480).unwrap();
        std::fs::write(&cover, b"new-cover").unwrap();
        // 新建封面的 mtime 必然晚于 UNIX_EPOCH，与「无封面」的 0 不同；
        // 不依赖文件系统时间精度，也不引入额外测试依赖。
        let after = node_thumb_identity(video.to_str().unwrap(), 480, source);
        assert_ne!(before, after, "截图覆盖封面后缓存身份必须变化");

        std::fs::remove_dir_all(&dir).ok();
    }

    // ── adjacent_cache_path ──────────────────────────────────────────────
    #[test]
    fn adjacent_cache_path_basic() {
        // 拼接规则：<资源父目录>/.SlimeWorks/tmp/<文件名>_w<宽度>.jpg
        let p = Path::new("/media/photos/a.jpg");
        assert_eq!(
            adjacent_cache_path(p, 320),
            Some(std::path::PathBuf::from(
                "/media/photos/.SlimeWorks/tmp/a.jpg_w320.jpg"
            ))
        );
    }

    #[test]
    fn adjacent_cache_path_key_ignores_full_path() {
        // key 只含文件名+宽度：同一文件改换盘符/挂载点不影响缓存文件名（跨设备可移植）
        let p1 = Path::new("D:/Photos/a.jpg");
        let p2 = Path::new("E:/Photos/a.jpg");
        let name1 = adjacent_cache_path(p1, 320).unwrap();
        let name2 = adjacent_cache_path(p2, 320).unwrap();
        assert_eq!(name1.file_name(), name2.file_name());
        assert_eq!(name1.file_name().unwrap(), "a.jpg_w320.jpg");
    }

    #[test]
    fn adjacent_cache_path_falls_back_when_no_parent() {
        // 根路径无父目录/文件名 → 回退全局缓存（返回 None）
        let p = Path::new("/");
        assert_eq!(adjacent_cache_path(p, 320), None);
    }

    // ── pick_cover_path ────────────────────────────────────────────────────

    fn make_item(id: &str, kind: MediaKind, path: &str) -> MediaItem {
        use chrono::Utc;
        MediaItem {
            id: id.to_string(),
            collection_id: "col".to_string(),
            title: id.to_string(),
            file_path: path.to_string(),
            kind,
            file_size: 0,
            modified_at: Utc::now(),
            width: None,
            height: None,
            duration_ms: None,
            order: 0,
        }
    }

    #[test]
    fn pick_cover_prefers_first_image_over_video() {
        let items = vec![
            make_item("v1", MediaKind::Video, "/a/b/clip.mp4"),
            make_item("i1", MediaKind::Image, "/a/b/cover.jpg"),
        ];
        assert_eq!(pick_cover_path(&items), Some("/a/b/cover.jpg".to_string()));
    }

    #[test]
    fn pick_cover_falls_back_to_first_item_when_no_image() {
        let items = vec![
            make_item("v1", MediaKind::Video, "/a/b/clip.mp4"),
            make_item("v2", MediaKind::Video, "/a/b/clip2.mp4"),
        ];
        assert_eq!(pick_cover_path(&items), Some("/a/b/clip.mp4".to_string()));
    }

    #[test]
    fn pick_cover_returns_none_for_empty_list() {
        assert_eq!(pick_cover_path(&[]), None);
    }

    // ── normalize_folder_path（无文件系统依赖的分支）─────────────────────

    #[test]
    fn normalize_folder_path_returns_string_without_error() {
        // 路径不存在时，canonicalize 会失败，函数应回退到原始路径字符串
        let path = Path::new("/nonexistent/path/slime_test_8675309");
        let result = normalize_folder_path(path);
        assert!(result.is_ok());
        let s = result.unwrap();
        // 应包含路径末段
        assert!(s.contains("slime_test_8675309"), "got: {s}");
    }

    // ── 条目锁毒化不再永久瘫痪（P0-4）──────────────────────────────────────

    /// 回归：锁被 poison 后，读取必须照常工作（取回内层数据），而不是此后所有
    /// 调用都返回 Err、媒体库全功能瘫痪到进程重启。
    #[test]
    fn poisoned_items_mutex_still_serves_reads() {
        let _serial = lock_db_test_serial();
        // 先在锁内 panic 一次，把 Mutex 打成 poison
        let poisoned = std::panic::catch_unwind(|| {
            let _guard = lock_items();
            panic!("故意 panic 以毒化条目锁");
        });
        assert!(poisoned.is_err());
        assert!(
            items_mutex().is_poisoned(),
            "前提：锁此时必须是 poison 状态，否则本用例没测到东西"
        );

        // 毒化之后：拿锁与加载条目都必须照常（修复前这里 map_err 一路 Err）
        let mut guard = lock_items();
        assert!(
            ensure_items_ready(&mut guard).is_ok(),
            "毒化后加载条目必须成功而不是 panic/Err"
        );
    }

    /// ensure_items_ready 在缓存为 None 且数据库不可用时返回中文 Err（而不是
    /// 让调用方 unwrap 出 panic）。这里用「未就绪的 Option + 无法加载」构造：
    /// 直接验证 items_or_err 的兜底语义。
    #[test]
    fn items_or_err_reports_chinese_error_instead_of_panicking() {
        let empty: Option<Vec<MediaItem>> = None;
        let result = items_or_err(&empty);
        assert!(result.is_err(), "缓存缺失时必须返回 Err");
        let message = result.unwrap_err();
        assert!(
            message.contains("媒体条目"),
            "错误信息应为中文可读文案，实际: {message}"
        );
        // 有值时正常给出引用
        let filled: Option<Vec<MediaItem>> = Some(Vec::new());
        assert!(items_or_err(&filled).is_ok());
    }

    // ── 路径规范化 / 幽灵集合（P2-9）──────────────────────────────────────

    #[test]
    fn normalize_path_string_collapses_trailing_slash_and_dot_segments() {
        // 尾斜杠：DB 历史记录可能带，重扫时的路径不带
        assert_eq!(normalize_path_string("/media/album/"), "/media/album");
        assert_eq!(normalize_path_string("/media/album"), "/media/album");
        // 分隔符混用（Windows 习惯）
        assert_eq!(normalize_path_string(r"C:\Media\Album"), "C:/Media/Album");
        // 盘符大小写统一
        assert_eq!(normalize_path_string("c:/Media"), "C:/Media");
        // . 与 .. 折叠
        assert_eq!(normalize_path_string("/media/./album"), "/media/album");
        assert_eq!(normalize_path_string("/media/x/../album"), "/media/album");
        // 绝对路径上多余的 .. 不能越过根
        assert_eq!(normalize_path_string("/../media"), "/media");
        // 重复分隔符
        assert_eq!(normalize_path_string("/media//album//"), "/media/album");
        // 根目录保持为 "/"
        assert_eq!(normalize_path_string("/"), "/");
    }

    #[test]
    fn paths_equivalent_matches_different_spellings_of_same_dir() {
        assert!(paths_equivalent("/media/album", "/media/album/"));
        assert!(paths_equivalent("/media//album", "/media/album"));
        assert!(paths_equivalent("/media/./album", "/media/album"));
        assert!(paths_equivalent("/media/a/../album", "/media/album"));
        // 前缀相似但不是同一目录，绝不能判等（否则会并错集合）
        assert!(!paths_equivalent("/media/album", "/media/album2"));
        assert!(!paths_equivalent("/media/album/sub", "/media/album"));
    }

    /// 嵌套目录删除后重扫父目录：不能再造一个「幽灵集合」。
    /// upsert 的匹配必须按规范化路径命中已有集合。
    #[test]
    fn rescan_of_nested_folder_reuses_existing_collection() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("nested_rescan");
        let sub = root.join("2024");
        std::fs::create_dir_all(&sub).unwrap();
        write_test_image(&root.join("a.bmp"));
        write_test_image(&sub.join("b.bmp"));

        let collection = import_media_folder(root.to_string_lossy().into_owned()).unwrap();
        assert_eq!(collection.item_count, 2);

        // 删掉嵌套目录里的文件后重扫**根目录**（生产路径：find_owning_collection 的结果）
        std::fs::remove_file(sub.join("b.bmp")).unwrap();
        let rescanned = rescan_media_folder(root.to_string_lossy().into_owned()).unwrap();
        assert_eq!(rescanned.id, collection.id, "重扫必须复用同一个集合");
        assert_eq!(rescanned.item_count, 1);

        // 集合总数不变：没有新增幽灵集合
        //（集合里存的是导入时 canonicalize 过的路径，macOS 上 /var 会变成
        //  /private/var，所以断言用归属查询而不是逐字比较）
        let all = get_collections().lock().unwrap().clone();
        let mine = all
            .iter()
            .filter(|c| paths_equivalent(&c.folder_path, &normalize_folder_path(&root).unwrap()))
            .count();
        assert_eq!(mine, 1, "同一目录只能有一个集合");

        let _ = std::fs::remove_dir_all(&root);
    }

    /// 「目录被清空后重新扫描」必须成功收口为 item_count=0，而不是报错。
    ///
    /// 这是节点 `rescan_media_folder` action 依赖的语义：用户在 NAS/服务器上直接
    /// 把集合里的文件全删了，再点「重新扫描」——此时 upsert 会提前
    /// `return Err("No media found")`，裸的 rescan_media_folder 会把它当失败透出。
    /// 但空目录正是**预期结果**，所以 allow_empty 版本要走清空收口：
    /// 集合记录保留、条目清空、聚合值（体积/条数）写实为 0、封面清掉。
    #[test]
    fn rescan_allow_empty_zeroes_emptied_collection() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("rescan_allow_empty");
        std::fs::create_dir_all(&root).unwrap();
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("b.bmp"));

        let collection = import_media_folder(root.to_string_lossy().into_owned()).unwrap();
        assert_eq!(collection.item_count, 2);
        // 导入后聚合表有记录体积
        let before = get_all_collection_aggregates()
            .unwrap()
            .into_iter()
            .find(|a| a.collection_id == collection.id)
            .expect("导入后应有聚合记录");
        assert!(before.recorded_size > 0, "导入后记录体积必须大于 0");

        // 用户把磁盘上的文件全删了，然后点「重新扫描」
        for name in ["a.bmp", "b.bmp"] {
            std::fs::remove_file(root.join(name)).unwrap();
        }
        let rescanned =
            rescan_media_folder_allow_empty(root.to_string_lossy().into_owned()).unwrap();
        // 集合仍是同一个（不能变成"不存在"或新建一个空集合）
        assert_eq!(rescanned.id, collection.id, "空目录重扫必须复用同一个集合");
        assert_eq!(rescanned.item_count, 0, "清空后条数必须归零");
        assert!(rescanned.cover_path.is_none(), "封面已删，不能再留死引用");

        // 条目表真的空了
        assert!(
            get_media_collection_items(collection.id.clone())
                .unwrap()
                .is_empty(),
            "条目必须被清掉，否则点开集合会看到一片指向已删文件的幽灵条目"
        );

        // 聚合值写实为 0：节点的 list_media_collections 只读这张表，
        // 不写实的话用户返回上一级仍看到旧体积/旧条数
        let after = get_all_collection_aggregates()
            .unwrap()
            .into_iter()
            .find(|a| a.collection_id == collection.id)
            .expect("清空后聚合行仍应在（只是值归零）");
        assert_eq!(after.recorded_size, 0, "记录体积必须归零");
        assert_eq!(after.live_size, Some(0), "现存体积必须写实为 0");
        assert_eq!(after.live_count, Some(0), "现存条数必须写实为 0");

        // 集合本身还在库里（只是空了）
        assert!(
            get_all_media_collections()
                .unwrap()
                .iter()
                .any(|c| c.id == collection.id),
            "集合记录必须保留：目录还在，重扫只是发现它空了"
        );

        // 清场：单测共用同一个测试库，留下的集合会让后续「全库只有 N 个集合」
        // 一类断言（如 delete_media_item_file_rescans_owning_collection_not_parent）
        // 无辜失败。自己的记录自己收干净。
        let _ = delete_media_collection(collection.id.clone());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// allow_empty 不能把「目录根本不存在」也当成功：那是路径写错/盘掉了。
    #[test]
    fn rescan_allow_empty_rejects_missing_directory() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("rescan_allow_empty_missing");
        std::fs::create_dir_all(&root).unwrap();
        let missing = root.join("not_here");
        let err = rescan_media_folder_allow_empty(missing.to_string_lossy().into_owned())
            .expect_err("不存在的目录必须报错，不能假成功");
        assert!(
            err.contains("目录不存在"),
            "错误文案应说清目录不存在，实际: {err}"
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 删除文件后必须重扫「拥有该条目的集合根」，而不是文件的父目录——
    /// 否则中间层会被当成新集合导入（幽灵集合），大集合仍挂着已删条目。
    #[test]
    fn delete_media_item_file_rescans_owning_collection_not_parent() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("owning_rescan");
        let deep = root.join("pages").join("deep");
        std::fs::create_dir_all(&deep).unwrap();
        write_test_image(&root.join("keep.bmp"));
        write_test_image(&deep.join("gone.bmp"));

        let collection = import_media_folder(root.to_string_lossy().into_owned()).unwrap();
        assert_eq!(collection.item_count, 2);

        // 归属查询应命中集合根，而不是 deep 或 pages
        let target = deep.join("gone.bmp").to_string_lossy().into_owned();
        let owner = find_owning_collection(&target)
            .expect("应能定位所属集合")
            .folder_path;
        assert!(
            paths_equivalent(&owner, &normalize_folder_path(&root).unwrap()),
            "应重扫集合根 {root:?}，实际 {owner}"
        );

        assert!(delete_media_item_file(target.clone()).unwrap());
        // 集合数不变（pages/deep 不得变成新集合），条目数减一。
        // 单测共享同一个测试库：只统计本用例根目录下的集合，否则其他用例
        // 留下的记录会让「集合数」断言随执行顺序/并行度变化而失败。
        // 注意：要比较规范化后的路径（macOS 上 /tmp 会解析成 /private/tmp）。
        let own_root = normalize_folder_path(&root).unwrap();
        let own_prefix = format!("{own_root}{}", std::path::MAIN_SEPARATOR);
        let all = get_collections().lock().unwrap().clone();
        let own: Vec<_> = all
            .iter()
            .filter(|c| c.folder_path == own_root || c.folder_path.starts_with(&own_prefix))
            .collect();
        assert_eq!(
            own.len(),
            1,
            "不得产生幽灵集合，实际: {:?}",
            own.iter().map(|c| &c.folder_path).collect::<Vec<_>>()
        );
        let items = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(items.len(), 1);
        assert!(items[0].file_path.ends_with("keep.bmp"));

        let _ = delete_media_collection(collection.id.clone());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 归属查询要按路径分隔符边界匹配：/相册 不能命中 /相册备份。
    #[test]
    fn find_owning_collection_requires_path_boundary() {
        let _serial = lock_db_test_serial();
        let base = fake_media_root("owning_boundary");
        let album = base.join("album");
        let backup = base.join("album_backup");
        std::fs::create_dir_all(&album).unwrap();
        std::fs::create_dir_all(&backup).unwrap();
        write_test_image(&album.join("x.bmp"));
        write_test_image(&backup.join("y.bmp"));
        let album_collection = import_media_folder(album.to_string_lossy().into_owned()).unwrap();

        // album_backup 里的文件不属于 album 集合
        let target = backup.join("y.bmp").to_string_lossy().into_owned();
        let owner = find_owning_collection(&target).map(|collection| collection.folder_path);
        assert!(
            owner.is_none(),
            "album_backup 不该被当成 album 的子路径，实际: {owner:?}"
        );

        // 清场：共享测试库，别把 album 集合留给后续断言
        let _ = delete_media_collection(album_collection.id.clone());
        let _ = std::fs::remove_dir_all(&base);
    }

    /// 嵌套集合（/相册 与 /相册/2024 都导入过）里删掉同一区域的物理文件后，
    /// 所有包含该路径的集合都不该再认它（否则那些集合留着幽灵条目）。
    #[test]
    fn purge_removes_deleted_path_from_all_containing_collections() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("purge_multi");
        let sub = root.join("2024");
        std::fs::create_dir_all(&sub).unwrap();
        write_test_image(&root.join("top.bmp"));
        write_test_image(&sub.join("inner.bmp"));

        // 两个集合：外层 /root 与内层 /root/2024
        let outer = import_media_folder(root.to_string_lossy().into_owned()).unwrap();
        let inner = import_media_folder(sub.to_string_lossy().into_owned()).unwrap();
        assert_eq!(outer.item_count, 2);
        assert_eq!(inner.item_count, 1);

        // 删掉内层文件后，两个集合的条目都应清掉它
        let gone = sub.join("inner.bmp").to_string_lossy().into_owned();
        std::fs::remove_file(&gone).unwrap();
        purge_missing_paths_from_collections(std::slice::from_ref(&gone));

        let outer_items = get_media_collection_items(outer.id.clone()).unwrap();
        let inner_items = get_media_collection_items(inner.id.clone()).unwrap();
        assert!(
            outer_items.iter().all(|i| !i.file_path.ends_with("inner.bmp")),
            "外层集合不得再认已删文件: {:?}",
            outer_items.iter().map(|i| &i.file_path).collect::<Vec<_>>()
        );
        assert!(inner_items.is_empty(), "内层集合应被清空");

        // 清场：共享测试库，两个集合都要收干净
        let _ = delete_media_collection(outer.id.clone());
        let _ = delete_media_collection(inner.id.clone());
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 删到最后一条：聚合值必须归零（幽灵体积回归）───────────────────────

    /// 删掉集合里**最后一条**文件后，聚合值/路径快照/集合条数必须立刻归零。
    ///
    /// 这是「幽灵体积」的直接回归：`upsert_collection_from_folder` 在 items 为空时
    /// 提前 `return Err("No media found ...")`，走不到它自己那步
    /// `record_collection_size`；而 `delete_media_item_file` 当时用
    /// `let _ = rescan_media_folder(...)` 把这个 Err 静默吞掉，
    /// `purge_missing_paths_from_collections` 又完全不碰聚合表。
    /// 结果：条目确实空了，节点 `list_media_collections` 却照旧回报
    /// 「1 个文件 270KB」——用户点开一片空白、返回上一级体积不变。
    ///
    /// 断言覆盖三条读路径各自的口径，缺一条都可能让某个客户端继续显示旧值：
    /// 1. 聚合表 live_size/live_count（节点 list_media_collections、本地集合卡）
    /// 2. 聚合表 recorded_size（未 stat 过时 display_size 的兜底）
    /// 3. 集合记录 item_count（未经聚合表的旧读路径）
    #[test]
    fn db_delete_last_item_file_zeroes_collection_aggregates() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("last_item_zero");
        std::fs::create_dir_all(&root).unwrap();
        write_test_image(&root.join("only.bmp"));

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(collection.item_count, 1, "前提：单文件集合");

        let file_path_bytes = std::fs::metadata(root.join("only.bmp")).unwrap().len();
        // 导入后聚合表的记录体积先对得上
        let before: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id).expect("导入应写聚合行"),
        )
        .unwrap();
        assert_eq!(before.recorded_size, file_path_bytes);

        // 删掉唯一一条（生产路径：节点 delete_media_item_local_file / 本地 FFI）
        let target = root.join("only.bmp").to_string_lossy().into_owned();
        assert!(delete_media_item_file(target.clone()).unwrap());

        // 条目确实空了（修复前这里就已经是空的，正是缺陷的对照面）
        assert!(
            get_media_collection_items(collection.id.clone())
                .unwrap()
                .is_empty(),
            "条目表应已清空"
        );

        // 1+2) 聚合表：现存与记录两份体积、条数全部归零
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id)
                .expect("删到空集合后必须仍有聚合行（要写实，不是删行）"),
        )
        .unwrap();
        assert_eq!(stored.live_size, Some(0), "现存体积必须归零");
        assert_eq!(stored.live_count, Some(0), "现存条数必须归零");
        assert_eq!(stored.recorded_size, 0, "记录体积也必须归零");
        assert_eq!(stored.display_size(), 0, "展示口径必须归零");

        // 节点 list_media_collections 就是用这两处拼 item_count/total_size 的
        let counts = get_all_collection_counts().unwrap();
        let count = counts
            .iter()
            .find(|c| c.collection_id == collection.id)
            .expect("集合应仍在统计里");
        assert_eq!(count.item_count, 0, "节点回报条数必须为 0");
        assert_eq!(count.total_size, 0, "节点回报体积必须为 0");

        // 3) 集合记录本身
        let listed = get_all_media_collections()
            .unwrap()
            .into_iter()
            .find(|c| c.id == collection.id)
            .expect("集合记录应保留（不删集合，只归零）");
        assert_eq!(listed.item_count, 0, "集合记录条数必须归零");
        assert!(listed.cover_path.is_none(), "封面指向已删文件，应清掉");

        // 路径快照也要写空：文件名智能文件夹/深度搜索/悬停预览读的是它，
        // 留着旧路径等于对一个已删文件做匹配。
        assert!(
            get_collection_file_paths(collection.id.clone())
                .unwrap()
                .is_empty(),
            "路径快照必须清空"
        );

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 删非最后一条时，聚合值必须同步递减而不是整体归零/停在原值。
    /// 与上一条配对：修法若把「空集合」的判断写宽（例如 purge 时一律写 0），
    /// 这条会立刻红。
    #[test]
    fn db_delete_non_last_item_file_decrements_aggregates() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("non_last_item");
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("b.bmp"));

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        assert_eq!(collection.item_count, 2);
        let total: u64 = ["a.bmp", "b.bmp"]
            .iter()
            .map(|name| std::fs::metadata(root.join(name)).unwrap().len())
            .sum();

        let first = root.join("a.bmp").to_string_lossy().into_owned();
        let removed = std::fs::metadata(root.join("a.bmp")).unwrap().len();
        assert!(delete_media_item_file(first).unwrap());

        // 集合还剩一条，记录体积应精确少掉被删文件的大小
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id).expect("应有聚合行"),
        )
        .unwrap();
        assert_eq!(
            stored.recorded_size,
            total - removed,
            "记录体积应只减掉被删的那一条"
        );
        let listed = get_all_media_collections()
            .unwrap()
            .into_iter()
            .find(|c| c.id == collection.id)
            .unwrap();
        assert_eq!(listed.item_count, 1, "还剩一条，条数应为 1");
        assert_eq!(
            get_media_collection_items(collection.id.clone()).unwrap().len(),
            1
        );

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 条目 ID 稳定性（删一条不能让其余 ID 全部换新）─────────────────────

    /// 重扫同一个目录后，同一文件的条目 ID 必须原样保留。
    ///
    /// 缺陷形态：`build_media_item` 每次扫描都用 `Uuid::new_v4()` 生成新 ID，
    /// upsert 又是「整体删旧插新」，于是任何一次重扫都会让整集合的 ID 换新。
    /// 这条直接盯住 upsert 的 ID 复用逻辑：rescan 两次，ID 集合必须逐字相同。
    ///
    /// 同时钉住「文件改名 = 删旧 + 加新」：改名后的那条要拿到新 ID（它已不是
    /// 同一个文件），但**其它条目的 ID 不能因此变化**。
    #[test]
    fn db_rescan_keeps_item_ids_stable() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("rescan_stable_ids");
        for name in ["a.bmp", "b.bmp", "c.bmp"] {
            write_test_image(&root.join(name));
        }

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        let before = sorted_ids(get_media_collection_items(collection.id.clone()).unwrap());
        assert_eq!(before.len(), 3, "前提：三条条目");

        // 重扫两次：ID 必须逐字相同（修复前这里每次都换一批新 UUID）
        for round in 1..=2 {
            rescan_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
            let after = sorted_ids(get_media_collection_items(collection.id.clone()).unwrap());
            assert_eq!(
                after, before,
                "第 {} 次重扫后条目 ID 必须保持不变（否则客户端快照全部失效）",
                round
            );
        }

        // 改名 a.bmp → renamed.bmp：改名的那条拿新 ID，其余两条 ID 不动
        // 先把改名前的「路径 → ID」记下来当对照基准
        let before_map: HashMap<String, String> = get_media_collection_items(collection.id.clone())
            .unwrap()
            .into_iter()
            .map(|item| (item.file_path.clone(), item.id))
            .collect();
        std::fs::rename(root.join("a.bmp"), root.join("renamed.bmp")).unwrap();
        rescan_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        let items = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(items.len(), 3, "改名后条数不变");
        let id_by_name = |items: &[MediaItem], name: &str| {
            items
                .iter()
                .find(|item| item.file_path.ends_with(name))
                .map(|item| item.id.clone())
                .unwrap_or_else(|| panic!("找不到 {} 的条目", name))
        };
        assert!(
            !before.contains(&id_by_name(&items, "renamed.bmp")),
            "改名后的文件应视为新条目（新 ID），不复用旧 ID"
        );
        for name in ["b.bmp", "c.bmp"] {
            let old_id = items
                .iter()
                .find(|item| item.file_path.ends_with(name))
                .and_then(|item| before_map.get(&item.file_path).cloned())
                .unwrap_or_else(|| panic!("对照基准里找不到 {}", name));
            assert_eq!(
                id_by_name(&items, name),
                old_id,
                "{} 没被改名，ID 必须保持不变（不能被别的文件的增删波及）",
                name
            );
        }

        assert!(delete_media_collection(collection.id.clone()).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 删掉集合里**一条**之后，其余条目的 ID 必须逐一不变；并且拿删除前那份
    /// 快照里的 ID 逐个串行删除，每一步都要成功直到删空。
    ///
    /// 这正是用户撞到的场景：集合里 3 条，逐条点删除 → 只有第一条成功，后两条
    /// 报「媒体条目不存在」。根因是删第一条触发重扫，把剩下两条的 ID 换掉了。
    /// 修复后同一批快照 ID 必须能一路用到空，且聚合值归零不回归。
    #[test]
    fn db_delete_one_item_keeps_other_ids() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("delete_one_keeps_ids");
        for name in ["a.bmp", "b.bmp", "c.bmp"] {
            write_test_image(&root.join(name));
        }

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        // 客户端手里那份快照：id + 路径，顺序按列表展示（order）
        let snapshot: Vec<(String, String)> = get_media_collection_items(collection.id.clone())
            .unwrap()
            .into_iter()
            .map(|item| (item.id, item.file_path))
            .collect();
        assert_eq!(snapshot.len(), 3, "前提：三条条目");

        // 用户逐条点删除：每次都用**快照里的旧 ID** 去定位条目（节点/FFI 就是
        // 按 ID 反查路径的），任何一步 ID 失效都会在这里暴露。
        for (step, (snapshot_id, expected_path)) in snapshot.iter().enumerate() {
            let items = get_media_collection_items(collection.id.clone()).unwrap();
            let target = items
                .iter()
                .find(|item| &item.id == snapshot_id)
                .unwrap_or_else(|| {
                    panic!(
                        "第 {} 次删除失败：快照 ID {} 已失效（其余条目 ID 被重生成）",
                        step + 1,
                        snapshot_id
                    )
                });
            assert_eq!(&target.file_path, expected_path, "同一条 ID 必须指向同一个文件");
            // 与节点 delete_media_item_local_file 走同一个底层函数
            assert!(delete_media_item_file(target.file_path.clone()).unwrap());

            // 其余未被删除的条目，ID 必须仍与快照一致
            let remain = get_media_collection_items(collection.id.clone()).unwrap();
            for (other_id, _) in snapshot.iter().skip(step + 1) {
                assert!(
                    remain.iter().any(|item| &item.id == other_id),
                    "第 {} 次删除后，其余条目 ID {} 必须保持不变",
                    step + 1,
                    other_id
                );
            }
        }

        // 删到空：条目清空、聚合值归零、集合记录保留
        assert!(
            get_media_collection_items(collection.id.clone())
                .unwrap()
                .is_empty(),
            "三步删完必须一条不剩"
        );
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id)
                .expect("删到空集合后必须仍有聚合行"),
        )
        .unwrap();
        assert_eq!(stored.live_size, Some(0), "现存体积必须归零");
        assert_eq!(stored.live_count, Some(0), "现存条数必须归零");
        assert_eq!(stored.display_size(), 0, "展示口径必须归零");
        let counts = get_all_collection_counts().unwrap();
        let count = counts
            .iter()
            .find(|c| c.collection_id == collection.id)
            .expect("集合应仍在统计里");
        assert_eq!(count.item_count, 0, "节点回报条数必须为 0");
        assert_eq!(count.total_size, 0, "节点回报体积必须为 0");

        assert!(delete_media_collection(collection.id.clone()).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 取条目 ID 列表并排序，便于逐字比较（顺序本身由 order/标题决定，不比）。
    fn sorted_ids(items: Vec<MediaItem>) -> Vec<String> {
        let mut ids = items.into_iter().map(|item| item.id).collect::<Vec<_>>();
        ids.sort();
        ids
    }

    /// purge 直接清空某个集合时（不走 delete_media_item_file，例如文件被外部
    /// 删除后由别的路径触发），聚合值同样要归零——这条覆盖「purge 内部写实」
    /// 那一分支，而不是靠 delete_media_item_file 末尾的显式收口。
    #[test]
    fn purge_zeroes_aggregates_of_emptied_collection() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("purge_zero");
        write_test_image(&root.join("only.bmp"));

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        // 绕过 delete_media_item_file：模拟文件在文件管理器里被直接删掉
        let gone = root.join("only.bmp").to_string_lossy().into_owned();
        std::fs::remove_file(&gone).unwrap();
        purge_missing_paths_from_collections(std::slice::from_ref(&gone));

        assert!(get_media_collection_items(collection.id.clone())
            .unwrap()
            .is_empty());
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id)
                .expect("purge 清空后必须写下聚合行"),
        )
        .unwrap();
        assert_eq!(stored.live_count, Some(0), "purge 后现存条数应归零");
        assert_eq!(stored.live_size, Some(0), "purge 后现存体积应归零");
        assert_eq!(stored.display_size(), 0, "展示口径应归零");

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 节点缩略图磁盘缓存并发安全（P2-10）────────────────────────────────

    #[test]
    fn node_thumb_temp_path_is_unique_per_call() {
        let base = std::path::Path::new("/tmp/slime_thumb_abc_w320.jpg");
        let a = node_thumb_temp_path(base);
        let b = node_thumb_temp_path(base);
        assert_ne!(a, b, "并发写同一 key 必须用不同临时文件名");
        // 临时文件与目标同目录，rename 才是原子的（不跨文件系统）
        assert_eq!(a.parent(), base.parent());
        assert!(a.to_string_lossy().ends_with(".part"));
    }

    /// 只有完整 JPEG 才允许进缓存：半截/垃圾字节写进去会让这张封面永久坏掉。
    #[test]
    fn node_thumb_disk_cache_rejects_non_jpeg_bytes() {
        let root = fake_media_root("thumb_magic");
        let target = root.join("cached.jpg");

        // 垃圾字节：不写盘
        node_thumb_disk_put(&target, b"not-a-jpeg-at-all");
        assert!(!target.exists(), "非 JPEG 不得写入缓存");

        // 有 SOI 没有 EOI（写到一半被杀）：同样不写盘
        node_thumb_disk_put(&target, &[0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10]);
        assert!(!target.exists(), "半截 JPEG 不得写入缓存");

        // 合法 JPEG：写盘后可读回
        let valid: Vec<u8> = vec![0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x10, 0x4A, 0x46, 0x49, 0x46, 0x00, 0xFF, 0xD9];
        node_thumb_disk_put(&target, &valid);
        assert!(target.exists(), "合法 JPEG 应写入缓存");
        assert_eq!(node_thumb_disk_get(&target).unwrap(), valid);

        let _ = std::fs::remove_dir_all(&root);
    }

    /// 磁盘上已存在的坏缓存必须被识别并删除，让本次走重新生成——
    /// 否则历史版本留下的拼凑图会让这张封面永远显示不出来。
    #[test]
    fn node_thumb_disk_get_deletes_corrupt_cached_file() {
        let root = fake_media_root("thumb_corrupt");
        let target = root.join("corrupt.jpg");
        // 模拟旧版固定名 .part 并发写留下的拼凑文件
        std::fs::write(&target, b"garbage-not-jpeg").unwrap();

        assert!(node_thumb_disk_get(&target).is_none(), "坏缓存不得被当成命中");
        assert!(!target.exists(), "坏缓存必须被删除");

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 传输导入结果统计（P2-11）──────────────────────────────────────────

    #[test]
    fn transfer_outcome_separates_success_from_failure() {
        // 默认值：什么都没转移
        let outcome = TransferOutcome::default();
        assert_eq!(outcome.success_count, 0);
        assert_eq!(outcome.fail_count, 0);
        // 序列化契约：Dart / 节点侧读的是 success_count / fail_count 两个字段
        let json = serde_json::to_value(TransferOutcome {
            success_count: 2,
            fail_count: 1,
        })
        .unwrap();
        assert_eq!(json["success_count"], 2);
        assert_eq!(json["fail_count"], 1);
    }

    /// 重新导入失败的集合不能计入成功数（历史上无条件 +1，用户看到「成功转移 N 个」
    /// 却找不到任何东西）。这里用一个不含媒体的空目录触发重新导入失败。
    #[test]
    fn transfer_counts_failure_when_reimport_has_no_media() {
        let _serial = lock_db_test_serial();
        let source_root = fake_media_root("transfer_src");
        let album = source_root.join("album");
        std::fs::create_dir_all(&album).unwrap();
        write_test_image(&album.join("shot.bmp"));
        let collection = import_media_folder(album.to_string_lossy().into_owned()).unwrap();

        // 目标目录里预置一个同名目录且清空源文件：转移后目标目录无媒体 →
        // import_media_folder 会报「No media found」，本次必须计失败
        let target_root = fake_media_root("transfer_dst");
        std::fs::remove_file(album.join("shot.bmp")).unwrap();

        let outcome = transfer_collections_with_stats(
            vec![collection.id.clone()],
            target_root.to_string_lossy().into_owned(),
        )
        .unwrap();
        assert_eq!(outcome.success_count, 0, "没有媒体的集合不该算转移成功");
        assert_eq!(outcome.fail_count, 1);

        let _ = std::fs::remove_dir_all(&source_root);
        let _ = std::fs::remove_dir_all(&target_root);
    }

    // ── cleanup_empty_collection_dir / collect_collection_config_dirs ──────

    /// 在临时目录下搭一棵独立的集合目录树，返回 (集合根目录, 其父目录)。
    /// 父目录里放一个兄弟目录，用来断言清理绝不会波及上级。
    /// 固定名（case 全局唯一，不再拼 pid）+ 开跑前清旧 + 用例结尾删除归零
    fn make_collection_tree(case: &str) -> (std::path::PathBuf, std::path::PathBuf) {
        let parent = std::env::temp_dir().join(format!("slime_sw_cleanup_{}", case));
        let root = parent.join("vol01");
        let _ = std::fs::remove_dir_all(&parent);
        std::fs::create_dir_all(parent.join("sibling")).unwrap();
        std::fs::create_dir_all(root.join("pages")).unwrap();
        std::fs::create_dir_all(root.join(".SlimeWorks/tmp")).unwrap();
        std::fs::create_dir_all(root.join("pages/.SlimeWorks/tmp")).unwrap();
        std::fs::write(root.join(".SlimeWorks/tmp/a.jpg_w320.jpg"), b"x").unwrap();
        std::fs::write(root.join("pages/.SlimeWorks/tmp/b.jpg_w320.jpg"), b"x").unwrap();
        (root, parent)
    }

    #[test]
    fn collect_config_dirs_finds_all_nested_cache_dirs() {
        let (root, parent) = make_collection_tree("collect_all");
        let mut found = collect_collection_config_dirs(&root);
        found.sort();
        let names: Vec<String> = found
            .iter()
            .map(|p| p.strip_prefix(&root).unwrap().display().to_string())
            .collect();
        assert_eq!(
            names,
            vec![".SlimeWorks".to_string(), "pages/.SlimeWorks".to_string()],
            "嵌套的缓存目录必须全部收齐，got: {names:?}"
        );
        let _ = std::fs::remove_dir_all(&parent);
    }

    #[test]
    fn cleanup_removes_cache_dirs_and_empty_collection_dir() {
        let (root, parent) = make_collection_tree("all_empty");
        // 媒体文件按子目录分布，真实流程里由 delete_collection_local_files 逐个删；
        // 这里模拟删完后的状态：只剩空壳子目录和缓存目录
        std::fs::write(root.join("pages/001.jpg"), b"x").unwrap();
        std::fs::remove_file(root.join("pages/001.jpg")).unwrap();

        cleanup_empty_collection_dir(&root);

        assert!(!root.exists(), "集合目录已空时应连目录一起删除");
        assert!(
            parent.join("sibling").exists() && parent.exists(),
            "父级目录必须原样保留，不得向上传播删除"
        );
        let _ = std::fs::remove_dir_all(&parent);
    }

    #[test]
    fn cleanup_prunes_empty_subdirs_but_keeps_dir_with_content() {
        let (root, parent) = make_collection_tree("partial_left");
        // 集合根里留一个非媒体残留文件，子目录 pages 则彻底空掉
        std::fs::write(root.join("说明.txt"), b"x").unwrap();

        cleanup_empty_collection_dir(&root);

        assert!(!root.join(".SlimeWorks").exists(), "缓存目录应先被清掉");
        assert!(
            !root.join("pages").exists(),
            "空壳子目录必须收掉，否则集合根永远判不为空"
        );
        assert!(root.join("说明.txt").exists());
        assert!(root.exists(), "仍有残留内容时不得删除集合目录");
        let _ = std::fs::remove_dir_all(&parent);
    }

    // ── prune_empty_ancestors：删空集合后向上收拢空父目录 ──────────────────

    #[test]
    fn prune_ancestors_removes_empty_parent_chain() {
        // 模拟「照片/旅行/」这种集合挂在子目录里的格局
        let base = std::env::temp_dir().join(format!("slime_sw_prune_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let nested = base.join("照片/旅行");
        std::fs::create_dir_all(&nested).unwrap();

        // 集合目录已被删掉（cleanup 的前一步），从它出发向上收拢
        let removed = nested.clone();
        std::fs::remove_dir(&nested).unwrap();
        prune_empty_ancestors(&removed, &[]);

        // 空链会一路收到临时根：这正是「用户只剩下空目录」时应有的结果
        assert!(!base.join("照片").exists(), "空父目录链应一路收掉");
        assert!(!base.exists(), "自身也已空且无其他集合占用时同样收掉");
        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn prune_ancestors_stops_at_dir_holding_other_collection() {
        let base = std::env::temp_dir().join(format!("slime_sw_prune_keep_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let nested = base.join("照片/旅行");
        let other = base.join("照片/婚礼");
        std::fs::create_dir_all(&nested).unwrap();
        std::fs::create_dir_all(&other).unwrap();

        let removed = nested.clone();
        std::fs::remove_dir(&nested).unwrap();
        // 另一个集合仍住在 照片/婚礼 下
        prune_empty_ancestors(&removed, std::slice::from_ref(&other));

        assert!(!base.join("照片/旅行").exists());
        assert!(base.join("照片").exists(), "还有别的集合在，父目录必须保留");
        assert!(other.exists());
        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn prune_ancestors_keeps_dir_with_leftover_file() {
        let base = std::env::temp_dir().join(format!("slime_sw_prune_file_{}", std::process::id()));
        let _ = std::fs::remove_dir_all(&base);
        let nested = base.join("照片/旅行");
        std::fs::create_dir_all(&nested).unwrap();
        std::fs::write(base.join("照片/说明.txt"), b"x").unwrap();

        let removed = nested.clone();
        std::fs::remove_dir(&nested).unwrap();
        prune_empty_ancestors(&removed, &[]);

        assert!(base.join("照片/说明.txt").exists(), "有残留文件时不得删目录");
        let _ = std::fs::remove_dir_all(&base);
    }

    #[test]
    fn cleanup_is_noop_when_collection_dir_missing() {
        // 固定名，任何用例都不会创建该目录
        let parent = std::env::temp_dir().join("slime_sw_cleanup_missing");
        // 目录压根不存在时不应 panic，也不应凭空造出父目录
        cleanup_empty_collection_dir(&parent.join("vol01"));
        assert!(!parent.exists());
    }

    // ════════════════════════════ DB 隔离环境 ════════════════════════════
    //
    // default_db_path() 完全由 $HOME 推导（macOS: ~/Library/Application Support/SlimeWorks/media.db），
    // 且 db_module 的实例表/表路由是进程级静态。这里在所有 DB 用例第一次触发
    // initialize_db 之前，把 HOME 重定向到独立临时目录：
    // - 媒体表全部绑定到临时目录下的 redb 文件，真实用户库文件从头到尾不会被打开；
    // - OnceLock 之后取 db_path 自校验确实位于临时 HOME 内，双保险；
    // - 所有走 DB / 进程全局静态（ffmpeg 路径、PID 表、内存任务表）的用例统一持
    //   DB_TEST_LOCK 串行执行，避免共享表与内存缓存互踩。

    /// DB 用例全局串行锁
    static DB_TEST_LOCK: Mutex<()> = Mutex::new(());

    struct DbTestEnv {
        /// 隔离 HOME 路径（固定名临时目录，每次运行开跑前清旧重建，避免按
        /// 随机后缀在系统临时目录里无限累积）
        #[allow(dead_code)]
        home_path: std::path::PathBuf,
        #[allow(dead_code)]
        db_path: String,
    }

    /// 初始化（且只初始化一次）隔离 DB 环境
    fn db_test_env() -> &'static DbTestEnv {
        static ENV: OnceLock<DbTestEnv> = OnceLock::new();
        ENV.get_or_init(|| {
            let home_path = std::env::temp_dir().join("media_db_test_home");
            assert_eq!(
                home_path.parent(),
                Some(std::env::temp_dir().as_path()),
                "清理目标必须恰好位于系统临时目录下，防误删"
            );
            let _ = std::fs::remove_dir_all(&home_path);
            std::fs::create_dir_all(&home_path).expect("创建隔离 HOME 失败");
            // edition 2021：set_var 是安全接口；只在 OnceLock 初始化闭包里调用一次，
            // 之后 HOME 永不再变化，DB 用例又全部串行，不存在反复改环境变量的竞态
            std::env::set_var("HOME", &home_path);
            // Windows 的 app_data_base 读 %APPDATA% 而不是 HOME，只改 HOME 等于
            // 没隔离：这行 initialize_db 会去开真实用户库（应用正在运行时直接失败，
            // 空闲时则把用例写在用户数据上）。
            #[cfg(windows)]
            std::env::set_var("APPDATA", &home_path);
            initialize_db().expect("隔离 HOME 下 initialize_db 应成功");
            // initialize_db 必须幂等
            initialize_db().expect("initialize_db 应幂等");
            let db_path = default_db_path();
            assert!(
                db_path.starts_with(home_path.to_string_lossy().as_ref()),
                "DB 路径必须位于隔离 HOME 内，绝不触碰真实用户库: {db_path}"
            );
            DbTestEnv { home_path, db_path }
        })
    }

    /// 取 DB 串行锁，并在持锁状态下确保隔离环境已初始化
    fn lock_db_test_serial() -> std::sync::MutexGuard<'static, ()> {
        let guard = DB_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner());
        db_test_env();
        guard
    }

    /// 生成一张可解码的位图（未压缩 BMP，约 300KB）：
    /// 满足 scanner 的 ≥10KB / ≥100x100 阈值，且 image crate 一定能解码，
    /// 缩略图生成（ffmpeg 成功或纯 Rust 回退）不依赖 ffmpeg 是否存在
    fn write_test_image(path: &Path) {
        let img = image::RgbImage::from_fn(320, 240, |x, y| {
            image::Rgb([
                (x as u32 * 73 ^ y as u32 * 151) as u8,
                (x as u32 * 17 + y as u32 * 91) as u8,
                (x as u32 * 223 ^ y as u32 * 3) as u8,
            ])
        });
        img.save(path).expect("写入测试图片失败");
        assert!(
            std::fs::metadata(path).unwrap().len() >= 10 * 1024 + 1,
            "测试图片必须超过 scanner 的 10KB 过滤阈值"
        );
    }

    /// 在系统临时目录（非隔离 HOME）下建一棵独立媒体目录树，返回其根目录。
    /// 固定名（case 全局唯一，不再拼 pid）+ 开跑前清旧 + 用例结尾 remove_dir_all 归零
    fn fake_media_root(case: &str) -> std::path::PathBuf {
        let root = std::env::temp_dir().join(format!("slime_mc_{}", case));
        let _ = std::fs::remove_dir_all(&root);
        std::fs::create_dir_all(&root).unwrap();
        root
    }

    fn db_row(table: String, key: &str) -> Option<String> {
        db_module::db_get(table, key.to_string()).unwrap()
    }

    fn row_count_for_collection(table: String, collection_id: &str) -> usize {
        let marker = format!("\"collection_id\":\"{}\"", collection_id);
        db_module::db_list_all(table)
            .unwrap_or_default()
            .into_iter()
            .filter(|r| r.value.contains(&marker))
            .count()
    }

    // ── 文件夹 CRUD 落库 ───────────────────────────────────────────────────

    #[test]
    fn db_folder_crud_persists_to_real_table() {
        let _serial = lock_db_test_serial();
        let tag = format!("folder_{}", std::process::id());

        // 空名字/纯空白拒绝
        assert!(create_media_folder("   ".to_string()).is_err());

        let root = create_media_folder(format!("根目录 {tag}")).unwrap();
        let child = create_child_media_folder(format!("子目录 {tag}"), root.id.clone()).unwrap();
        assert_eq!(child.parent_id.as_deref(), Some(root.id.as_str()));

        // 内存列表可见 + 独立子节点查询
        let children = get_child_media_folders(root.id.clone()).unwrap();
        assert!(children.iter().any(|f| f.id == child.id));

        // 真正落库：直接从 media_folders 表读回 JSON 并反解
        let raw = db_row(folder_table_name(), &root.id).expect("根文件夹应已落库");
        let stored: MediaFolder = serde_json::from_str(&raw).unwrap();
        assert_eq!(stored.name, format!("根目录 {tag}"));

        // 改名：DB 侧应同步更新
        assert!(rename_media_folder(child.id.clone(), format!("改名 {tag}")).unwrap());
        let raw = db_row(folder_table_name(), &child.id).unwrap();
        let stored: MediaFolder = serde_json::from_str(&raw).unwrap();
        assert_eq!(stored.name, format!("改名 {tag}"));
        // 不存在的 id → false
        assert!(!rename_media_folder("no_such_folder".into(), "x".into()).unwrap());

        // 删除父目录：子目录应上挂（parent 变 None）且 DB 同步
        assert!(delete_media_folder(root.id.clone()).unwrap());
        assert!(db_row(folder_table_name(), &root.id).is_none());
        let raw = db_row(folder_table_name(), &child.id).expect("子目录不应被连带删除");
        let stored: MediaFolder = serde_json::from_str(&raw).unwrap();
        assert!(stored.parent_id.is_none());
        assert!(!delete_media_folder(root.id.clone()).unwrap());

        // 清理本用例数据
        let _ = delete_media_folder(child.id);
    }

    #[test]
    fn db_smart_folder_crud_persists_to_db() {
        let _serial = lock_db_test_serial();
        let tag = format!("sf_{}", std::process::id());

        let sf = create_smart_folder(
            format!("智能夹 {tag}"),
            "关键词".into(),
            vec!["k1".into()],
            "fileName".into(),
            "images".into(),
            vec!["folder_1".into()],
        )
        .unwrap();
        assert!(sf.id.starts_with("smart-folder:"));
        assert_eq!(sf.regex_target, SmartFolderRegexTarget::FileName);
        assert_eq!(sf.file_type_filter, SmartFolderFileType::Images);

        // 落库校验：smart_folders 表可直接读回
        let raw = db_row(smart_folder_table_name(), &sf.id).expect("智能文件夹应落库");
        let stored: SmartFolder = serde_json::from_str(&raw).unwrap();
        assert_eq!(stored.name, format!("智能夹 {tag}"));

        // 更新后 DB 同步；名称空白拒绝；不存在报错
        assert!(create_smart_folder(
            "  ".into(),
            String::new(),
            vec![],
            String::new(),
            String::new(),
            vec![]
        )
        .is_err());
        let updated = update_smart_folder(
            sf.id.clone(),
            format!("改名 {tag}"),
            ".*".into(),
            vec![],
            "collectionName".into(),
            "all".into(),
            vec![],
        )
        .unwrap();
        assert_eq!(updated.file_type_filter, SmartFolderFileType::All);
        let raw = db_row(smart_folder_table_name(), &sf.id).unwrap();
        assert!(raw.contains(&format!("改名 {tag}")));
        assert!(update_smart_folder(
            "no_such_id".into(),
            "x".into(),
            String::new(),
            vec![],
            String::new(),
            String::new(),
            vec![]
        )
        .is_err());

        assert!(get_all_smart_folders()
            .unwrap()
            .iter()
            .any(|s| s.id == sf.id));
        assert!(delete_smart_folder(sf.id.clone()).unwrap());
        assert!(!delete_smart_folder(sf.id.clone()).unwrap());
        assert!(db_row(smart_folder_table_name(), &sf.id).is_none());
    }

    // ── 集合排序 / 收藏 持久化 ────────────────────────────────────────────

    #[test]
    fn db_collection_order_roundtrip_delete_and_corruption() {
        let _serial = lock_db_test_serial();
        let key = format!("order_case_{}", std::process::id());

        // 未写入时为空列表
        assert_eq!(
            get_collection_order(key.clone()).unwrap(),
            Vec::<String>::new()
        );

        // 保存 → 读回 + 确认落库
        save_collection_order(key.clone(), vec!["a".into(), "b".into()]).unwrap();
        assert_eq!(
            get_collection_order(key.clone()).unwrap(),
            vec!["a".to_string(), "b".to_string()]
        );
        let raw = db_row(collection_order_table_name(), &key)
            .expect("排序应落在 media_collection_orders 表");
        let stored_ids: Vec<String> = serde_json::from_str(&raw).unwrap();
        assert_eq!(stored_ids, vec!["a".to_string(), "b".to_string()]);

        // 全量列表接口应包含本条
        let all = get_all_collection_orders().unwrap();
        assert!(all.iter().any(|(k, ids)| k == &key && ids.len() == 2));

        // 损坏 JSON 容错：读取侧回退空列表而不是报错
        db_module::db_set(collection_order_table_name(), key.clone(), "{坏数据".into()).unwrap();
        assert_eq!(
            get_collection_order(key.clone()).unwrap(),
            Vec::<String>::new()
        );

        // 空列表 = 删除语义
        save_collection_order(key.clone(), vec![]).unwrap();
        assert!(db_row(collection_order_table_name(), &key).is_none());
    }

    #[test]
    fn db_favorite_collection_ids_persist() {
        let _serial = lock_db_test_serial();
        let id = format!("fav_{}", std::process::id());
        save_favorite_collection_ids(vec![id.clone()]).unwrap();
        assert_eq!(get_favorite_collection_ids().unwrap(), vec![id.clone()]);
        assert!(db_row(favorites_table_name(), "favorites")
            .unwrap()
            .contains(&id));
        // 空列表清掉记录
        save_favorite_collection_ids(vec![]).unwrap();
        assert!(db_row(favorites_table_name(), "favorites").is_none());
        assert!(get_favorite_collection_ids().unwrap().is_empty());
    }

    // ── 导入/重扫/删除 主链路（走真实 DB + 文件落盘）──────────────────────

    #[test]
    fn db_import_rescan_delete_full_cycle() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("import_cycle");
        std::fs::create_dir_all(root.join("sub")).unwrap();
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("sub/b.bmp"));
        std::fs::write(root.join("readme.txt"), b"not media").unwrap();

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection =
            import_media_folder(folder_path.to_string_lossy().into_owned()).expect("导入应成功");
        assert_eq!(collection.item_count, 2, "只应统计受支持的媒体文件");
        assert_eq!(
            collection.title,
            root.file_name().unwrap().to_string_lossy(),
            "默认标题取集合目录名"
        );
        assert_eq!(collection.folder_path, folder_path.to_string_lossy());
        assert!(collection.cover_path.is_some(), "首个图片应被选为封面");

        // 集合与条目均已落库
        assert!(db_row(collection_table_name(), &collection.id)
            .expect("集合应落 media_collections 表")
            .contains("import_cycle"));
        assert_eq!(
            row_count_for_collection(item_table_name(), &collection.id),
            2,
            "两条条目应落 media_items 表"
        );

        // 导入链路应已预生成封面邻近缓存（不依赖 ffmpeg：Rust 回退兜底）
        let cache =
            adjacent_cache_path(Path::new(&collection.cover_path.clone().unwrap()), 320).unwrap();
        assert!(
            is_valid_cache_hit(&cache),
            "导入后封面缩略图应已写入: {}",
            cache.display()
        );

        // 统计组装：改查聚合表 + 路径快照表（原 get_all_collection_stats 已删，
        // 断言口径不变：路径条数与记录体积合计）
        let paths = load_collection_paths(&collection.id).expect("导入应落册路径快照");
        assert_eq!(paths.len(), 2);
        let expected_size: u64 = paths
            .iter()
            .map(|p| std::fs::metadata(p).unwrap().len())
            .sum();
        let aggregate = get_all_collection_aggregates()
            .unwrap()
            .into_iter()
            .find(|a| a.collection_id == collection.id)
            .expect("聚合应包含本集合");
        assert_eq!(aggregate.recorded_size, expected_size);
        let counts = get_all_collection_counts()
            .unwrap()
            .into_iter()
            .find(|c| c.collection_id == collection.id)
            .expect("counts 应包含本集合");
        assert_eq!(counts.item_count, 2);
        assert_eq!(counts.total_size, expected_size);

        // 重复导入被拦截
        let err = import_media_folder(folder_path.to_string_lossy().into_owned())
            .expect_err("重复导入应报错");
        assert!(err.contains("已导入"), "got: {err}");

        // 重扫：同 id 覆盖，新增文件被拾取且不产生重复条目
        write_test_image(&root.join("c.bmp"));
        let rescanned =
            rescan_media_folder(folder_path.to_string_lossy().into_owned()).expect("重扫应成功");
        assert_eq!(rescanned.id, collection.id, "重扫应复用既有集合 id");
        assert_eq!(rescanned.item_count, 3);
        assert_eq!(
            row_count_for_collection(item_table_name(), &collection.id),
            3
        );
        let items = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(items.len(), 3);
        assert_eq!(
            items.iter().map(|i| i.title.as_str()).collect::<Vec<_>>(),
            vec!["a", "c", "b"],
            "条目应按扫描排序后的 order 稳定输出（根目录文件先于子目录）"
        );

        // 删除集合：内存 + 两张表 + 关联缩略图任务全部清理
        assert!(delete_media_collection(collection.id.clone()).unwrap());
        assert!(db_row(collection_table_name(), &collection.id).is_none());
        assert_eq!(
            row_count_for_collection(item_table_name(), &collection.id),
            0
        );
        assert!(!delete_media_collection("no_such_collection".into()).unwrap());
        let pending = get_all_pending_thumbnail_tasks().unwrap();
        assert!(
            !pending.iter().any(|t| t
                .file_path
                .starts_with(&root.to_string_lossy().into_owned())
                || t.file_path.starts_with(
                    &std::fs::canonicalize(&root)
                        .unwrap()
                        .to_string_lossy()
                        .into_owned()
                )),
            "删除集合后不应残留该目录的缩略图任务: {pending:?}"
        );
        assert!(
            get_all_collection_aggregates()
                .unwrap()
                .iter()
                .all(|a| a.collection_id != collection.id),
            "聚合不应再包含已删集合"
        );

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 集合聚合体积：写路径入库、读路径查表 ──────────────────────────────

    #[test]
    fn db_collection_aggregate_persisted_and_read_without_items_scan() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("aggregate");
        std::fs::create_dir_all(root.join("sub")).unwrap();
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("sub/b.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();

        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        let size_of = |p: &Path| std::fs::metadata(p).unwrap().len();
        let size_one = size_of(&root.join("a.bmp"));
        let size_both = size_one + size_of(&root.join("sub/b.bmp"));

        // 导入即落册：聚合行不依赖读 media_items
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id).expect("导入后应立刻有聚合记录"),
        )
        .unwrap();
        assert_eq!(stored.collection_id, collection.id);
        assert_eq!(stored.recorded_size, size_both);
        assert_eq!(stored.live_size, None, "没 stat 过不应有 live 值");
        assert_eq!(stored.display_size(), size_both, "无 stat 结论时退回记录值");
        // 路径快照另表落册（不进聚合行，避免读体积时顺带拖出全库路径）
        assert_eq!(
            load_collection_paths(&collection.id).map(|p| p.len()),
            Some(2),
            "导入时应同步落册路径快照"
        );

        // 按需路径读：缓存释放后也不应触发条目表冷加载
        release_items_from_memory();
        let paths = get_collection_file_paths(collection.id.clone()).unwrap();
        assert_eq!(paths.len(), 2);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "路径快照命中路径表，不应加载 media_items"
        );

        // 读路径只查表：条目缓存被释放后取聚合，不应再冷加载整张 media_items
        release_items_from_memory();
        let aggregate = get_all_collection_aggregates()
            .unwrap()
            .into_iter()
            .find(|a| a.collection_id == collection.id)
            .expect("聚合列表应包含本集合");
        assert_eq!(aggregate.recorded_size, size_both);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "查聚合表不应触发 media_items 整表加载"
        );

        // live stat 回写：现存合计/条数进表，展示口径随之切到 stat 结论
        get_all_collection_live_stats().unwrap();
        let stored: CollectionAggregate =
            serde_json::from_str(&db_row(collection_stats_table_name(), &collection.id).unwrap())
                .unwrap();
        assert_eq!(stored.live_size, Some(size_both));
        assert_eq!(stored.live_count, Some(2));
        assert!(stored.live_checked_at.is_some());
        assert_eq!(stored.recorded_size, size_both, "回写 live 不应覆盖记录值");

        // 磁盘上删掉一个文件（库里条目还在）：失效资源不计入展示体积
        std::fs::remove_file(root.join("sub/b.bmp")).unwrap();
        get_all_collection_live_stats().unwrap();
        let stored: CollectionAggregate =
            serde_json::from_str(&db_row(collection_stats_table_name(), &collection.id).unwrap())
                .unwrap();
        assert_eq!(stored.live_size, Some(size_one));
        assert_eq!(stored.live_count, Some(1));
        assert_eq!(
            stored.recorded_size, size_both,
            "条目记录值不因磁盘删除而变"
        );
        assert_eq!(stored.display_size(), size_one, "展示取现存合计");

        // 重扫：条目集合变了，旧的 stat 结论作废，记录值按新条目重算
        let rescanned =
            rescan_media_folder(folder_path.to_string_lossy().into_owned()).expect("重扫应成功");
        assert_eq!(rescanned.id, collection.id);
        let stored: CollectionAggregate =
            serde_json::from_str(&db_row(collection_stats_table_name(), &collection.id).unwrap())
                .unwrap();
        assert_eq!(stored.recorded_size, size_one);
        assert_eq!(stored.live_size, None, "重扫后旧 stat 结论不再描述现状");
        assert_eq!(stored.live_count, None);
        assert_eq!(stored.live_checked_at, None);

        // 删集合：聚合行一并清掉
        assert!(delete_media_collection(collection.id.clone()).unwrap());
        assert!(
            db_row(collection_stats_table_name(), &collection.id).is_none(),
            "删除集合后不应残留体积"
        );
        assert!(
            db_row(collection_item_index_table_name(), &collection.id).is_none(),
            "删除集合后不应残留条目索引"
        );

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn db_collection_items_read_via_index_without_full_scan() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("item_index");
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("b.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        // 导入即落索引
        assert_eq!(
            load_collection_item_ids(&collection.id).map(|ids| ids.len()),
            Some(2),
            "导入时应写条目索引"
        );

        // 核心回归：整表缓存释放后读单集合条目，不再冷加载 media_items
        release_items_from_memory();
        let items = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(items.len(), 2);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "索引命中时读条目不应触发整表冷加载"
        );

        // 旧库兼容：索引缺失时退回整表过滤一次并回填，此后走快路径
        db_module::db_delete(collection_item_index_table_name(), collection.id.clone()).ok();
        release_items_from_memory();
        let legacy_items = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(legacy_items.len(), 2, "旧库无索引也应读到条目");
        assert!(
            load_collection_item_ids(&collection.id).is_some(),
            "慢路径应回填索引"
        );
        release_items_from_memory();
        let again = get_media_collection_items(collection.id.clone()).unwrap();
        assert_eq!(again.len(), 2);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "回填后应走索引快路径"
        );

        // 删除集合也不应冷加载整表
        release_items_from_memory();
        assert!(delete_media_collection(collection.id.clone()).unwrap());
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "索引命中时删集合不应触发整表冷加载"
        );
        assert_eq!(row_count_for_collection(item_table_name(), &collection.id), 0);

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn db_live_stats_snapshot_from_paths_table_without_full_scan() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("live_paths");
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("b.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        let expected: u64 = ["a.bmp", "b.bmp"]
            .iter()
            .map(|name| std::fs::metadata(root.join(name)).unwrap().len())
            .sum();

        // 核心回归：条目缓存释放后跑全量 live stat，快照来自路径表，
        // 不再触发 media_items 整表冷加载
        release_items_from_memory();
        let stats = get_all_collection_live_stats().unwrap();
        let mine = stats
            .iter()
            .find(|s| s.collection_id == collection.id)
            .expect("live 统计应包含本集合");
        assert_eq!(mine.live_size, expected);
        assert_eq!(mine.live_count, 2);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "路径表命中时 live 快照不应加载 media_items"
        );

        // 旧库未回填：删掉路径行后退回条目索引快路径，结果不变且回填路径行
        ensure_paths_table_registered();
        db_module::db_delete(collection_paths_table_name(), collection.id.clone()).ok();
        release_items_from_memory();
        let stats = get_all_collection_live_stats().unwrap();
        let mine = stats
            .iter()
            .find(|s| s.collection_id == collection.id)
            .expect("路径行缺失也应统计到本集合");
        assert_eq!(mine.live_size, expected);
        assert_eq!(mine.live_count, 2);
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "条目索引在，退回路径也不应整表冷加载"
        );
        assert_eq!(
            load_collection_paths(&collection.id).map(|p| p.len()),
            Some(2),
            "退回应把路径快照落册，下一轮直接查表"
        );

        // 回填后再跑一轮：完全走路径表
        release_items_from_memory();
        get_all_collection_live_stats().unwrap();
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "回填后应走路径表快路径"
        );

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn db_collection_aggregate_backfills_legacy_rows_once() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("aggregate_backfill");
        write_test_image(&root.join("a.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();
        let expected = std::fs::metadata(root.join("a.bmp")).unwrap().len();

        // 模拟旧库：聚合行不存在，条目表仍在
        db_module::db_delete(collection_stats_table_name(), collection.id.clone()).ok();
        release_items_from_memory();

        let aggregate = get_all_collection_aggregates()
            .unwrap()
            .into_iter()
            .find(|a| a.collection_id == collection.id)
            .expect("缺记录时应补算出本集合");
        assert_eq!(aggregate.recorded_size, expected);
        assert!(
            db_row(collection_stats_table_name(), &collection.id).is_some(),
            "补算结果必须落册，否则每次取数都要重付整表代价"
        );

        // 落册之后再释放缓存：这次完全不碰条目表
        release_items_from_memory();
        get_all_collection_aggregates().unwrap();
        assert_eq!(
            LAST_MEDIA_ITEMS_ACCESS_SECS.load(std::sync::atomic::Ordering::Relaxed),
            0,
            "补齐后不应再冷加载 media_items"
        );

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn db_clear_all_local_media_empties_aggregate_table() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("aggregate_clear");
        write_test_image(&root.join("a.bmp"));
        let collection = import_media_folder(
            std::fs::canonicalize(&root)
                .unwrap()
                .to_string_lossy()
                .into_owned(),
        )
        .unwrap();
        assert!(db_row(collection_stats_table_name(), &collection.id).is_some());

        clear_all_local_media(false, false).unwrap();
        assert!(
            db_row(collection_stats_table_name(), &collection.id).is_none(),
            "清空本地库后不应残留旧体积 —— 残留会让补算逻辑误判「已有记录」"
        );

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn db_scan_media_folders_imports_each_media_dir() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("scan_root");
        std::fs::create_dir_all(root.join("volA")).unwrap();
        std::fs::create_dir_all(root.join("volB/nested")).unwrap();
        std::fs::create_dir_all(root.join("notes")).unwrap();
        write_test_image(&root.join("volA/a.bmp"));
        write_test_image(&root.join("volB/b1.bmp"));
        write_test_image(&root.join("volB/b2.bmp"));
        std::fs::write(root.join("notes/readme.txt"), b"x").unwrap();

        // 递归=false：只有直接含媒体的目录各自成集合；notes 与空根目录被排除
        let collections = scan_media_folders(root.to_string_lossy().into_owned()).unwrap();
        let titles: Vec<&str> = collections.iter().map(|c| c.title.as_str()).collect();
        assert!(
            titles.contains(&"volA") && titles.contains(&"volB"),
            "got: {titles:?}"
        );
        assert!(!titles.contains(&"notes"));
        let vol_b = collections.iter().find(|c| c.title == "volB").unwrap();
        assert_eq!(vol_b.item_count, 2);

        // 已导入的目录再扫一遍：全部跳过，返回空列表
        let again = scan_media_folders(root.to_string_lossy().into_owned()).unwrap();
        assert!(again.is_empty(), "重复扫描应跳过所有已导入目录");

        for c in collections {
            assert!(delete_media_collection(c.id).unwrap());
        }
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 本地文件删除（走 DB 拿条目 + 纯文件断言）──────────────────────────

    #[test]
    fn db_delete_collection_local_files_removes_only_media_and_caches() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("local_files");
        std::fs::create_dir_all(root.join("sub")).unwrap();
        write_test_image(&root.join("a.bmp"));
        write_test_image(&root.join("sub/b.bmp"));
        std::fs::write(root.join("stray.txt"), b"keep me").unwrap();

        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        let deleted = delete_collection_local_files(collection.id.clone()).unwrap();
        assert_eq!(deleted, 2, "只应删除媒体文件");
        assert!(!root.join("a.bmp").exists());
        assert!(!root.join("sub").exists(), "空壳子目录应被收掉");
        assert!(
            !root.join(".SlimeWorks").exists(),
            "资源旁缓存目录应一并清理"
        );
        assert!(root.join("stray.txt").exists(), "非媒体残留文件不得误删");
        assert!(root.exists(), "目录非空时不得删除集合根目录");
        assert!(root.parent().unwrap().exists(), "清理绝不向上传播到父目录");

        // 本函数刻意不动数据库：集合与条目记录仍在库里（后续由 delete_media_collection 收口）
        assert!(db_row(collection_table_name(), &collection.id).is_some());
        assert_eq!(
            row_count_for_collection(item_table_name(), &collection.id),
            2
        );

        // 但聚合表的现存口径必须跟着磁盘变：节点的 list_media_collections 只读这张表
        // 填 total_size/item_count，留着删除前的旧值，远程客户端删完文件返回上一级
        // 看到的就还是原来的文件夹体积。
        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id)
                .expect("删除后应写下聚合记录"),
        )
        .unwrap();
        assert_eq!(stored.live_size, Some(0), "文件全删完，现存体积应为 0");
        assert_eq!(stored.live_count, Some(0), "文件全删完，现存条数应为 0");
        assert!(
            stored.recorded_size > 0,
            "条目记录仍在库里，recorded 口径不应被清空"
        );
        assert_eq!(stored.display_size(), 0, "展示口径应切到现存值");

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    /// 文件早已被外部删掉时（本次一个都没删到），体积口径同样要归位。
    /// 这条路径正是远程客户端「删完节点本地文件，返回上一级体积没变」的成因：
    /// 删除数对不上集合条数，客户端判成部分删除而不重取，节点侧也没人改写聚合表。
    #[test]
    fn db_delete_collection_local_files_zeroes_live_stats_when_files_already_gone() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("local_files_gone");
        write_test_image(&root.join("a.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        std::fs::remove_file(root.join("a.bmp")).unwrap();
        let deleted = delete_collection_local_files(collection.id.clone()).unwrap();
        assert_eq!(deleted, 0, "文件已不在磁盘上，不应计入删除数");

        let stored: CollectionAggregate = serde_json::from_str(
            &db_row(collection_stats_table_name(), &collection.id)
                .expect("即使没删到文件也要写下聚合记录"),
        )
        .unwrap();
        assert_eq!(stored.live_size, Some(0));
        assert_eq!(stored.live_count, Some(0));
        assert_eq!(stored.display_size(), 0, "展示体积不该再留着已消失的文件");

        assert!(delete_media_collection(collection.id).unwrap());
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── clear_all_local_media：表清空 + 资源缓存清理，绝不动原始媒体 ──────

    #[test]
    fn db_clear_all_local_media_keeps_original_files() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("clear_all");
        write_test_image(&root.join("a.bmp"));
        let folder_path = std::fs::canonicalize(&root).unwrap();
        let collection = import_media_folder(folder_path.to_string_lossy().into_owned()).unwrap();

        // 模拟历史残留的资源缓存文件（另有导入链路生成的封面缓存同目录）
        let tmp_dir = root.join(".SlimeWorks").join("tmp");
        std::fs::create_dir_all(&tmp_dir).unwrap();
        std::fs::write(tmp_dir.join("stale.jpg_w200.jpg"), b"stale").unwrap();
        // 顺带制造一些其他表数据
        let folder = create_media_folder(format!("clear_probe_{}", std::process::id())).unwrap();
        save_collection_order("clear_probe_key".into(), vec!["x".into()]).unwrap();

        let (tables, files) = clear_all_local_media(false, true).unwrap();
        assert_eq!(
            tables, 10,
            "应清空 10 张业务表（保留 media_meta）：集合/条目/文件夹/排序/收藏/智能夹/缩略图任务/聚合体积/路径快照/条目索引"
        );
        assert!(files >= 2, "stale + 封面缓存至少清掉 2 个文件, got {files}");

        // 原始媒体文件必须原样保留
        assert!(root.join("a.bmp").exists(), "清库绝不删除用户原始媒体文件");
        assert!(!tmp_dir.join("stale.jpg_w200.jpg").exists());
        assert!(tmp_dir.exists(), "只清缓存内容，保留 tmp 目录本身");

        // 各表与内存缓存均已清空
        assert!(db_row(collection_table_name(), &collection.id).is_none());
        assert!(db_row(folder_table_name(), &folder.id).is_none());
        assert!(db_row(collection_order_table_name(), "clear_probe_key").is_none());
        assert!(get_all_media_collections().unwrap().is_empty());
        assert!(get_all_media_folders().unwrap().is_empty());
        assert!(get_all_pending_thumbnail_tasks().unwrap().is_empty());

        // 清库后"已导入"拦截同步失效：同一目录可再次导入
        let reimported = import_media_folder(folder_path.to_string_lossy().into_owned())
            .expect("清库后应允许重新导入");
        assert_ne!(reimported.id, collection.id);
        assert!(delete_media_collection(reimported.id).unwrap());

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 缩略图任务持久化（失败重投链路）───────────────────────────────────

    #[test]
    fn db_failed_thumbnail_task_persists_and_completes() {
        let _serial = lock_db_test_serial();
        let root = fake_media_root("thumb_task");
        // 内容是垃圾数据的 .jpg：ffmpeg 与纯 Rust 解码都必然失败，结果不依赖 ffmpeg
        let bogus = root.join("bogus.jpg");
        std::fs::write(&bogus, b"this is definitely not a jpeg").unwrap();
        let bogus_str = bogus.to_string_lossy().into_owned();

        assert!(ensure_cover_thumbnail(bogus_str.clone(), 320).is_none());

        // 失败任务应持久化为 failed + 重试计数自增
        let pending = get_all_pending_thumbnail_tasks().unwrap();
        let task = pending
            .iter()
            .find(|t| t.file_path == bogus_str && t.width == 320)
            .expect("失败任务应留在 media_thumbnail_tasks 表");
        assert_eq!(task.status, "failed");
        assert_eq!(task.retries, 1);
        assert_eq!(thumb_retry_count(&thumb_task_key(&bogus_str, 320)), 1);

        // 再试一次：重试计数应连续累加（内存表跨调用保持）
        assert!(ensure_cover_thumbnail(bogus_str.clone(), 320).is_none());
        let pending = get_all_pending_thumbnail_tasks().unwrap();
        let task = pending
            .iter()
            .find(|t| t.file_path == bogus_str && t.width == 320)
            .unwrap();
        assert_eq!(task.retries, 2);

        // 任务记录在表里真实存在（非仅内存）
        assert!(db_row(
            thumbnail_task_table_name(),
            &thumb_task_key(&bogus_str, 320)
        )
        .is_some());

        // 成功语义：删除记录 + 忘掉重试计数（磁盘缓存即真相）
        complete_thumbnail_task(&bogus_str, 320, true);
        assert!(db_row(
            thumbnail_task_table_name(),
            &thumb_task_key(&bogus_str, 320)
        )
        .is_none());
        assert_eq!(thumb_retry_count(&thumb_task_key(&bogus_str, 320)), 0);

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── ensure_cover_thumbnail：不依赖 ffmpeg 的分支 ──────────────────────

    #[test]
    fn cover_thumb_cache_hit_returns_without_touching_db() {
        // 本用例走的是 mark_thumbnail_task_running 之前的提前返回分支，不触碰 DB
        let root = fake_media_root("thumb_hit");
        let src = root.join("cover_src.bmp");
        write_test_image(&src);
        // 预先塞一个非空邻近缓存 → 应直接命中并原样返回
        let cached = adjacent_cache_path(&src, 250).unwrap();
        std::fs::create_dir_all(cached.parent().unwrap()).unwrap();
        std::fs::write(&cached, b"cached-bytes").unwrap();
        assert_eq!(
            ensure_cover_thumbnail(src.to_string_lossy().into_owned(), 250),
            Some(cached.to_string_lossy().into_owned())
        );
        // 命中时不得改写缓存内容
        assert_eq!(std::fs::read(&cached).unwrap(), b"cached-bytes");

        // 不支持的扩展名在入口就被拒绝（返回 None，不建任何缓存目录）
        let txt = root.join("note.txt");
        std::fs::write(&txt, b"x").unwrap();
        assert!(ensure_cover_thumbnail(txt.to_string_lossy().into_owned(), 320).is_none());
        assert!(!root.join("sub").exists());

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 批量封面就绪判定（cover_readiness_batch）──────────────────────────

    #[test]
    fn cover_readiness_batch_distinguishes_three_states() {
        let root = fake_media_root("readiness_batch");
        std::fs::create_dir_all(&root).unwrap();

        // ① 已就绪：图片 + 预先写好的邻近缓存
        let ready_src = root.join("ready.bmp");
        write_test_image(&ready_src);
        let ready_cache = adjacent_cache_path(&ready_src, 240).unwrap();
        std::fs::create_dir_all(ready_cache.parent().unwrap()).unwrap();
        std::fs::write(&ready_cache, b"cached-bytes").unwrap();

        // ② 待生成：图片但还没有缓存
        let pending_src = root.join("pending.bmp");
        write_test_image(&pending_src);

        // ③ 确定没有封面：音频 + 负缓存标记命中
        let noart_src = root.join("noart.mp3");
        std::fs::write(&noart_src, b"fake-mp3").unwrap();
        let meta = std::fs::metadata(&noart_src).unwrap();
        let identity = file_identity(&meta);
        record_audio_cover_absent(&noart_src.to_string_lossy(), &identity);

        // ④ 文件不存在
        let missing = root.join("nope.bmp");

        let input: Vec<String> = [
            &ready_src,
            &pending_src,
            &noart_src,
            &missing,
        ]
        .iter()
        .map(|p| p.to_string_lossy().into_owned())
        .collect();
        let got = cover_readiness_batch(input, 240);

        assert_eq!(got.len(), 4, "返回必须与入参一一对应");
        assert!(
            matches!(&got[0], CoverReadiness::Ready { path } if path == &ready_cache.to_string_lossy()),
            "缓存命中应报 Ready 并给出缓存路径，实际={:?}",
            got[0]
        );
        assert_eq!(got[1], CoverReadiness::Pending, "无缓存应报 Pending");
        assert_eq!(
            got[2],
            CoverReadiness::NoCover,
            "音频负缓存命中应报 NoCover（别再排队）"
        );
        assert_eq!(got[3], CoverReadiness::Missing, "文件不存在应报 Missing");

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn cover_readiness_batch_matches_single_path_variant() {
        // 批量版与逐个版必须同源同判：同样的输入给出同样的"是否就绪"结论，
        // 否则调用方换用批量接口后会出现「有的封面突然不显示了」。
        let root = fake_media_root("readiness_parity");
        std::fs::create_dir_all(&root).unwrap();
        let ready_src = root.join("a.bmp");
        write_test_image(&ready_src);
        let cache = adjacent_cache_path(&ready_src, 200).unwrap();
        std::fs::create_dir_all(cache.parent().unwrap()).unwrap();
        std::fs::write(&cache, b"bytes").unwrap();
        let pending_src = root.join("b.bmp");
        write_test_image(&pending_src);

        let input: Vec<String> = [&ready_src, &pending_src]
            .iter()
            .map(|p| p.to_string_lossy().into_owned())
            .collect();

        let singly = ready_cover_thumbnail_paths(input.clone(), 200);
        let tri = cover_readiness_batch(input, 200);

        for (i, single) in singly.iter().enumerate() {
            let ready_from_tri = matches!(tri[i], CoverReadiness::Ready { .. });
            assert_eq!(
                single.is_some(),
                ready_from_tri,
                "第 {i} 项：单个版 is_some={} 与批量版 Ready={} 不一致",
                single.is_some(),
                ready_from_tri
            );
            if let (Some(path), CoverReadiness::Ready { path: tri_path }) = (single, &tri[i]) {
                assert_eq!(path, tri_path, "第 {i} 项给出的缓存路径必须相同");
            }
        }

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 节点缩略图失败负缓存 ───────────────────────────────────────────────

    #[test]
    fn node_thumb_fail_cache_is_keyed_by_source_identity() {
        // 用独立 key，避免与并发的真实请求串味
        let key = format!("fail-cache-test|{}|320", std::process::id());
        let id_v1 = "100|1000";
        let id_v2 = "200|2000";

        // 未记录 → 未命中
        assert!(!node_thumb_fail_get(&key, id_v1));

        // 记下 v1 身份 → 同身份命中
        node_thumb_fail_put(&key, id_v1);
        assert!(node_thumb_fail_get(&key, id_v1));

        // 文件被换掉（身份变了）→ 自动失效，允许重新尝试
        assert!(!node_thumb_fail_get(&key, id_v2));

        // 记录新身份后按新身份命中
        node_thumb_fail_put(&key, id_v2);
        assert!(node_thumb_fail_get(&key, id_v2));
        assert!(!node_thumb_fail_get(&key, id_v1));
    }

    #[test]
    fn node_thumb_fail_cache_hit_skips_generation() {
        // 端到端语义：无内嵌封面的音频第一次尝试失败后，第二次必须直接返回 None
        // 且不再触发生成（不会因为重复请求把 ffmpeg 反复拉起来）。
        let root = fake_media_root("node_thumb_fail_skip");
        let src = root.join("noart.mp3");
        // 伪造一个「音频但没有封面」的文件：ffmpeg 也解不出来
        std::fs::write(&src, b"not-a-real-mp3").unwrap();
        let src_str = src.to_string_lossy().into_owned();

        let first = generate_thumbnail_bytes(src_str.clone(), 240);
        assert!(first.is_none(), "无封面的音频不应产出缩略图");
        // 生产侧写入的是 node_thumb_identity（源身份 + 自定义封面 mtime），
        // 测试必须用同一个身份读取，否则永远命中不了负缓存。
        let source_identity = std::fs::metadata(&src)
            .ok()
            .map(|m| file_identity(&m))
            .unwrap_or_default();
        let identity = node_thumb_identity(&src_str, 240, &source_identity);
        let key = format!("{}|{}", src_str, 240);

        // 第一轮失败后应当留下负缓存
        assert!(
            node_thumb_fail_get(&key, &identity),
            "生成失败必须写入负缓存，否则每次请求都会重跑 ffmpeg"
        );

        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn is_valid_cache_hit_semantics() {
        let root = fake_media_root("cache_hit");
        // 不存在 → false
        assert!(!is_valid_cache_hit(&root.join("missing.jpg")));
        // 非空文件 → true
        let ok = root.join("ok.jpg");
        std::fs::write(&ok, b"x").unwrap();
        assert!(is_valid_cache_hit(&ok));
        // 零字节残留 → false 且当场删除，给重新生成让路
        let zero = root.join("zero.jpg");
        std::fs::write(&zero, b"").unwrap();
        assert!(!is_valid_cache_hit(&zero));
        assert!(!zero.exists(), "零字节缓存残留应被删除");
        // 目录不是有效命中
        assert!(!is_valid_cache_hit(&root));
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── is_cover_thumbnail_ready：只查不生成 ──────────────────────────────

    #[test]
    fn ready_cover_thumbnail_path_reports_disk_cache_without_generating() {
        let root = fake_media_root("thumb_ready");
        let src = root.join("photo.jpg");
        std::fs::write(&src, b"not-a-real-jpeg").unwrap();
        let src_str = src.to_string_lossy().to_string();

        // 缓存不存在 → 未就绪，且调用本身绝不能生成任何东西
        assert_eq!(ready_cover_thumbnail_path(src_str.clone(), 320), None);
        let cache = adjacent_cache_path(&src, 320).unwrap();
        assert!(!cache.exists(), "查询接口不得生成缓存文件");

        // 手工放一份缓存 → 就绪
        std::fs::create_dir_all(cache.parent().unwrap()).unwrap();
        std::fs::write(&cache, b"x").unwrap();
        assert_eq!(
            ready_cover_thumbnail_path(src_str.clone(), 320),
            Some(cache.to_string_lossy().into_owned())
        );

        // 宽度不同视为另一档缓存，各自独立
        assert_eq!(ready_cover_thumbnail_path(src_str.clone(), 480), None);

        // 源文件不存在 → 永远未就绪（交给生成路径去判失败）
        std::fs::remove_file(&src).unwrap();
        assert_eq!(ready_cover_thumbnail_path(src_str, 320), None);

        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 音频「无内嵌封面」负缓存 ───────────────────────────────────────────

    #[test]
    fn ffmpeg_no_image_stream_signature_reads_real_output() {
        // 本机 ffmpeg 对无封面 mp3 的原文
        assert!(ffmpeg_reports_no_image_stream(
            b"Stream map '' matches no streams.\r\nTo ignore this, add a trailing '?' to the map.\r\n"
        ));
        assert!(ffmpeg_reports_no_image_stream(
            b"Output file #0 does not contain any stream"
        ));
        // 真故障绝不能当成「没封面」：一次环境问题会把这资源的封面永久封死
        assert!(!ffmpeg_reports_no_image_stream(
            b"Invalid data found when processing input"
        ));
        assert!(!ffmpeg_reports_no_image_stream(b""));
    }

    #[test]
    fn audio_cover_absence_marker_tracks_file_identity() {
        let root = fake_media_root("audio_noart");
        let song = root.join("song.mp3");
        std::fs::write(&song, b"not-really-audio").unwrap();
        let src = song.to_string_lossy().into_owned();
        let identity = file_identity(&std::fs::metadata(&song).unwrap());

        // 没记过：两层都不认
        assert!(!audio_cover_absent_in_memory(&src, &identity));
        assert!(!audio_cover_absent_on_disk(&song, &identity));

        record_audio_cover_absent(&src, &identity);
        assert!(audio_cover_absent_in_memory(&src, &identity));
        // 标记与缩略图同目录，内容就是文件身份
        let marker = audio_cover_absence_marker_path(&song).unwrap();
        assert_eq!(std::fs::read_to_string(&marker).unwrap(), identity);

        // 内容变了（这里改大小）→ 身份失配，负缓存必须让路、重新抽一次
        std::fs::write(&song, b"not-really-audio-but-id3-with-art").unwrap();
        let fresh = file_identity(&std::fs::metadata(&song).unwrap());
        assert!(!audio_cover_absent_in_memory(&src, &fresh));
        assert!(!audio_cover_absent_on_disk(&song, &fresh));
        let _ = std::fs::remove_dir_all(&root);
    }

    #[cfg(unix)]
    #[test]
    fn audio_cover_negative_cache_stops_repeated_ffmpeg_extraction() {
        use std::os::unix::fs::PermissionsExt;
        // 要改全局 ffmpeg 路径，必须与其它用例串行
        let _serial = lock_db_test_serial();
        let original = ffmpeg_cmd();
        let root = fake_media_root("audio_noart_e2e");
        let song = root.join("song.mp3");
        std::fs::write(&song, b"pretend-mp3-no-art").unwrap();
        // 假 ffmpeg：每被起一次就往 sentinel 记一笔，然后照抄真 ffmpeg 的「无图像流」原文失败
        let sentinel = root.join("ffmpeg_calls");
        let stub = root.join("fake_ffmpeg.sh");
        std::fs::write(
            &stub,
            format!(
                "#!/bin/sh\necho call >> '{}'\necho \"Stream map '' matches no streams.\" >&2\nexit 1\n",
                sentinel.display()
            ),
        )
        .unwrap();
        std::fs::set_permissions(&stub, std::fs::Permissions::from_mode(0o755)).unwrap();
        register_ffmpeg_path(stub.to_string_lossy().into_owned());

        let call_count = || -> usize {
            std::fs::read_to_string(&sentinel)
                .map(|s| s.lines().count())
                .unwrap_or(0)
        };
        let src = song.to_string_lossy().into_owned();

        // 第一次：真的起进程抽封面，抽完确认「没有」
        assert!(ensure_cover_thumbnail(src.clone(), 300).is_none());
        assert_eq!(call_count(), 1, "首次应当真抽一次");
        let marker = audio_cover_absence_marker_path(&song).unwrap();
        assert_eq!(
            std::fs::read_to_string(&marker).unwrap(),
            file_identity(&std::fs::metadata(&song).unwrap()),
            "标记内容就是文件身份"
        );

        // 之后再显示多少次都不该再起进程
        assert!(ensure_cover_thumbnail(src.clone(), 300).is_none());
        assert_eq!(call_count(), 1, "负缓存没生效，又起了一次 ffmpeg");
        // 「没有封面」与宽度无关，换宽度同样短路
        assert!(ensure_cover_thumbnail(src.clone(), 640).is_none());
        assert_eq!(call_count(), 1);

        // 文件内容变了 → 身份失配 → 允许重抽一次（这是唯一该付的重复劳动）
        std::fs::write(&song, b"pretend-mp3-now-it-has-id3-art-worked").unwrap();
        assert!(ensure_cover_thumbnail(src, 300).is_none());
        assert_eq!(call_count(), 2, "文件变了应当重新抽一次");

        register_ffmpeg_path(original);
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── 节点内存缩略图缓存（纯内存，不落盘，不依赖 ffmpeg）───────────────

    #[test]
    fn generate_thumbnail_bytes_plain_image_and_memory_cache() {
        let root = fake_media_root("node_thumb");
        let img = root.join("plain.bmp");
        write_test_image(&img);
        let img_str = img.to_string_lossy().into_owned();
        let key = format!("{}|200", img_str);

        // 首次：唯一路径必然未命中内存缓存，走纯 Rust 缩放（BMP 属位图，不经过 ffmpeg）
        let bytes = generate_thumbnail_bytes(img_str.clone(), 200).expect("应能生成缩略图字节");
        assert!(
            bytes.len() > 2 && bytes[0] == 0xFF && bytes[1] == 0xD8,
            "输出应是 JPEG 字节流"
        );

        // 用哨兵值污染内存缓存：再次调用应原样返回哨兵 → 证明命中走的是内存缓存
        let probe = b"__mem_cache_probe__".to_vec();
        node_thumb_put(&key, probe.clone());
        assert_eq!(
            generate_thumbnail_bytes(img_str.clone(), 200).unwrap(),
            probe
        );
        // 不同宽度是另一个 key，不受哨兵影响
        assert_ne!(
            generate_thumbnail_bytes(img_str.clone(), 99).unwrap(),
            probe
        );

        // 全程不落盘：内存缓存路径绝不能在资源旁建 .SlimeWorks
        assert!(
            !root.join(".SlimeWorks").exists(),
            "节点内存缓存不得向资源目录写任何文件"
        );

        // 不支持的扩展名 → None
        assert!(
            generate_thumbnail_bytes(root.join("x.txt").to_string_lossy().into_owned(), 200)
                .is_none()
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── find / ensure_collection_config_dir 边界补充 ──────────────────────

    #[test]
    fn config_dir_search_skips_hidden_and_respects_depth() {
        // 根目录不存在：find/ensure 都是 None（固定名，任何用例都不会创建它）
        let missing = std::env::temp_dir().join("slime_mc_cfg_missing");
        assert!(find_collection_config_dir(missing.to_string_lossy().into_owned()).is_none());
        assert!(ensure_collection_config_dir(missing.to_string_lossy().into_owned()).is_none());

        let root = fake_media_root("cfg_search");
        // 藏在隐藏目录里的 .SlimeWorks：BFS 不进入隐藏目录 → 找不到
        std::fs::create_dir_all(root.join(".hidden/.SlimeWorks")).unwrap();
        assert!(find_collection_config_dir(root.to_string_lossy().into_owned()).is_none());
        // ensure 找不到现成的就在根目录新建
        let ensured = ensure_collection_config_dir(root.to_string_lossy().into_owned()).unwrap();
        assert_eq!(ensured, root.join(".SlimeWorks").to_string_lossy());
        assert!(Path::new(&ensured).is_dir());
        // 已有根级命中时 ensure 不再重复创建、也不改变位置
        assert_eq!(
            ensure_collection_config_dir(root.to_string_lossy().into_owned()).unwrap(),
            ensured
        );
        let _ = std::fs::remove_dir_all(&root);

        // 深度边界：MAX_DEPTH=8 → 第 7 层可见、第 8 层不可见
        let root2 = fake_media_root("cfg_depth");
        let mut at_depth7 = root2.clone();
        for i in 0..7 {
            at_depth7 = at_depth7.join(format!("d{}", i));
        }
        std::fs::create_dir_all(at_depth7.join(".SlimeWorks")).unwrap();
        assert!(find_collection_config_dir(root2.to_string_lossy().into_owned()).is_some());
        let root3 = fake_media_root("cfg_depth_overflow");
        let mut deep = root3.clone();
        for i in 0..8 {
            deep = deep.join(format!("d{}", i));
        }
        std::fs::create_dir_all(deep.join(".SlimeWorks")).unwrap();
        assert!(
            find_collection_config_dir(root3.to_string_lossy().into_owned()).is_none(),
            "超过 MAX_DEPTH 的分支应按未命中处理"
        );
        let _ = std::fs::remove_dir_all(&root2);
        let _ = std::fs::remove_dir_all(&root3);
    }

    // ── check_paths_exist / cleanup_dir_contents ──────────────────────────

    #[test]
    fn check_paths_exist_mixes_existing_and_missing() {
        let root = fake_media_root("paths_exist");
        let file = root.join("f.txt");
        std::fs::write(&file, b"x").unwrap();
        let dir = root.join("d");
        std::fs::create_dir_all(&dir).unwrap();
        let result = check_paths_exist(vec![
            file.to_string_lossy().into_owned(),
            dir.to_string_lossy().into_owned(),
            root.join("missing").to_string_lossy().into_owned(),
            String::new(),
        ]);
        assert_eq!(result, vec![true, true, false, false]);
        assert!(check_paths_exist(vec![]).is_empty());
        let _ = std::fs::remove_dir_all(&root);
    }

    #[test]
    fn cleanup_dir_contents_removes_entries_but_keeps_dir() {
        let root = fake_media_root("cleanup_contents");
        std::fs::create_dir_all(root.join("sub/inner")).unwrap();
        std::fs::write(root.join("a.jpg"), b"x").unwrap();
        std::fs::write(root.join("sub/b.jpg"), b"x").unwrap();
        // 一个目录条目 + 一个文件条目，各计 1
        assert_eq!(cleanup_dir_contents(&root), 2);
        assert!(root.exists(), "目录本身必须保留");
        assert!(!root.join("sub").exists(), "子目录应被递归删除");
        // 空目录再清 → 0；不存在的路径 → 0
        assert_eq!(cleanup_dir_contents(&root), 0);
        assert_eq!(cleanup_dir_contents(&root.join("nope")), 0);
        let _ = std::fs::remove_dir_all(&root);
    }

    // ── ffmpeg 全局路径注册 / 进程清理 ────────────────────────────────────

    #[test]
    fn ffmpeg_path_registration_roundtrip_with_restore() {
        // 与其他用例串行，避免中途改全局路径影响并发缩略图链路
        let _serial = lock_db_test_serial();
        let original = ffmpeg_cmd();
        let probe = format!("/tmp/fake_ffmpeg_{}", std::process::id());
        register_ffmpeg_path(probe.clone());
        assert_eq!(ffmpeg_cmd(), probe);
        // 还原，避免污染同进程其他用例
        register_ffmpeg_path(original.clone());
        assert_eq!(ffmpeg_cmd(), original);
        // ffprobe 独立注册互不串台
        let ffprobe_original = ffprobe_cmd();
        register_ffprobe_path("/tmp/fake_ffprobe".into());
        assert_eq!(ffprobe_cmd(), "/tmp/fake_ffprobe");
        assert_ne!(ffmpeg_cmd(), ffprobe_cmd());
        register_ffprobe_path(ffprobe_original);
    }

    #[cfg(unix)]
    #[test]
    fn kill_all_terminates_tracked_child_process() {
        use std::os::unix::process::ExitStatusExt;
        let _serial = lock_db_test_serial();
        // 起一个真实子进程并登记 PID，验证 kill_all 会终止它并清空跟踪列表
        let mut child = std::process::Command::new("sleep")
            .arg("30")
            .spawn()
            .expect("应能启动 sleep 子进程");
        let pid = child.id();
        assert!(pid > 0);
        track_ffmpeg_pid(pid);
        kill_all_ffmpeg_processes();
        let status = child.wait().expect("等待被杀子进程回收");
        assert!(
            status.signal().is_some(),
            "跟踪列表中的 PID 应被 SIGKILL 终止"
        );
        // 跟踪列表已清空：再调一次是安全空操作
        kill_all_ffmpeg_processes();
        assert!(FFMPEG_PIDS.read().unwrap().is_empty());
    }
}

// ── faststart 探测与重封装（远程播放卡顿的结构性修复）───────────────────────
//
// 背景：`moov` 在文件末尾（非 faststart）时，播放器必须先跳到文件尾部读索引
// 才能开始解码。远程访问每次跳转都是一趟网络往返，叠加节点「一个连接只服务
// 一个请求」的约定，表现为「打开要等半天、之后播放还断续」。
// 实测同目录 16 个同编码（h264 High/720p/AAC）视频中，卡顿的 5 个全是
// `ftyp,free,mdat,moov`，流畅的 11 个全是 `ftyp,moov,...`——与编码无关。

/// 判定 MP4/MOV 的 `moov` 是否在 `mdat` 之前（单测在 node_server 侧覆盖）。
fn mp4_moov_before_mdat(path: &std::path::Path) -> Option<bool> {
    use std::io::{BufReader, Read, Seek, SeekFrom};
    let file = std::fs::File::open(path).ok()?;
    let total = file.metadata().ok()?.len();
    let mut reader = BufReader::new(file);
    let mut offset: u64 = 0;
    // 顶层 atom 一般十几个，扫 32 个足够，也防异常文件死循环
    for _ in 0..32 {
        if offset.saturating_add(8) > total {
            return None;
        }
        reader.seek(SeekFrom::Start(offset)).ok()?;
        let mut header = [0u8; 8];
        reader.read_exact(&mut header).ok()?;
        let size32 = u32::from_be_bytes([header[0], header[1], header[2], header[3]]);
        let kind = &header[4..8];
        let size = match size32 {
            0 => total - offset,
            1 => {
                let mut ext = [0u8; 8];
                reader.read_exact(&mut ext).ok()?;
                u64::from_be_bytes(ext)
            }
            s => s as u64,
        };
        if size < 8 {
            return None; // 结构损坏，不做判断
        }
        match kind {
            b"moov" => return Some(true),
            b"mdat" => return Some(false),
            _ => {}
        }
        offset = offset.checked_add(size)?;
    }
    None
}

/// 判定视频容器是否已 faststart；非 MP4/MOV 容器返回 None（无从判断/无需处理）。
///
/// 异步执行：SMB/外置卷上的 open + seek 是网络往返，不能挂 UI 线程。
pub async fn video_is_faststart(file_path: String) -> Result<Option<bool>, String> {
    let lower = file_path.to_lowercase();
    if !(lower.ends_with(".mp4") || lower.ends_with(".m4v") || lower.ends_with(".mov")) {
        return Ok(None);
    }
    // media_collection 不依赖 tokio：用 std 线程 + 通道把阻塞 IO 挪出调用线程，
    // 对外仍是 async 签名（FRB 会把它放在自己的线程池上等）。
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::Builder::new()
        .name("faststart-probe".into())
        .spawn(move || {
            let _ = tx.send(mp4_moov_before_mdat(std::path::Path::new(&file_path)));
        })
        .map_err(|error| format!("faststart 探测线程启动失败: {}", error))?;
    rx.recv()
        .map_err(|_| "faststart 探测线程异常退出".to_string())
}

/// 把非 faststart 的 MP4 重封装成 faststart 副本，返回副本路径。
///
/// - 已是 faststart / 非 MP4：返回 None（调用方继续用原文件）；
/// - 纯 `-c copy` 重封装，不重编码、画质无损；
/// - 副本写资源旁 `.SlimeWorks/faststart/<文件名>`，**绝不修改原文件**；
/// - 副本 mtime 不早于源文件时直接复用，源被替换（mtime 变新）才重建；
/// - 生成用全局 ffmpeg 信号量，与封面/抽帧共享并发上限。
pub async fn ensure_faststart_copy(file_path: String) -> Result<Option<String>, String> {
    // ffmpeg 重封装是分钟级阻塞活：开 std 线程干活，调用线程（FRB 池）只等结果，
    // 不把池线程占在 Command::status 上。
    let (tx, rx) = std::sync::mpsc::channel();
    std::thread::Builder::new()
        .name("faststart-remux".into())
        .spawn(move || {
            let _ = tx.send(ensure_faststart_copy_blocking(&file_path));
        })
        .map_err(|error| format!("faststart 重封装线程启动失败: {}", error))?;
    rx.recv()
        .map_err(|_| "faststart 重封装线程异常退出".to_string())?
}

/// [ensure_faststart_copy] 的同步实现（节点后台线程直接调用）。
///
/// 逻辑与异步版完全一致，抽出来避免两套代码漂移：
/// 异步版负责「不占调用线程」，本函数负责真正干活。
pub fn ensure_faststart_copy_blocking(file_path: &str) -> Result<Option<String>, String> {
    let src = std::path::PathBuf::from(file_path);
    if !src.is_file() {
        return Ok(None);
    }
    match mp4_moov_before_mdat(&src) {
        Some(true) | None => return Ok(None),
        Some(false) => {}
    }
    let parent = match src.parent() {
        Some(p) => p,
        None => return Ok(None),
    };
    let name = match src.file_name() {
        Some(n) => n,
        None => return Ok(None),
    };
    let dir = parent.join(".SlimeWorks").join("faststart");
    let dst = dir.join(name);
    let fresh = match (dst.metadata(), src.metadata()) {
        (Ok(d), Ok(s)) => match (d.modified(), s.modified()) {
            (Ok(dm), Ok(sm)) => dm >= sm,
            _ => false,
        },
        _ => false,
    };
    if fresh {
        return Ok(Some(dst.to_string_lossy().into_owned()));
    }
    std::fs::create_dir_all(&dir).map_err(|e| format!("创建 faststart 缓存目录失败: {}", e))?;
    let tmp = dir.join(format!(".{}.tmp", name.to_string_lossy()));
    acquire_thumb_permit();
    let status = std::process::Command::new(ffmpeg_cmd())
        .args([
            "-y",
            "-v",
            "error",
            "-i",
            &src.to_string_lossy(),
            "-c",
            "copy",
            "-movflags",
            "+faststart",
            "-f",
            "mp4",
            &tmp.to_string_lossy(),
        ])
        .stdin(std::process::Stdio::null())
        .stdout(std::process::Stdio::null())
        .stderr(std::process::Stdio::null())
        .status();
    release_thumb_permit();
    let ok = matches!(status, Ok(s) if s.success());
    if !ok {
        let _ = std::fs::remove_file(&tmp);
        return Err("faststart 重封装失败（ffmpeg 退出异常）".to_string());
    }
    std::fs::rename(&tmp, &dst).map_err(|e| format!("faststart 副本落盘失败: {}", e))?;
    sw_info!("[faststart] 已生成重封装副本: {}", dst.display());
    Ok(Some(dst.to_string_lossy().into_owned()))
}
