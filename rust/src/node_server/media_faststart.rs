/// faststart 重封装副本调度。
///
/// 从 `media_handler.rs` 拆出的后台重封装与在途去重逻辑：
/// 请求路径只做快速判定，重封装交给后台线程，绝不阻塞本次响应。

use std::collections::HashSet;
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{LazyLock, Mutex};

use super::mp4_is_faststart;

/// 全局在途重封装任务表（key = 源文件路径）。
///
/// 触发条件要点：本函数有两条早返回（副本新鲜可用、源已 faststart/判不了），
/// 所以**不是每个请求都起线程**；真正会起线程的是「副本缺失或过期」那一刻。
/// 而那一刻往往被并发撞上——播放一个视频就是几十上百次 Range 请求，
/// 首个请求排上重封装后，后续请求在副本落盘前仍会走到同一分支，
/// 各自再起一条线程写**同一个**目标文件：先完成者 rename、其余继续写已改名文件
/// → 副本内容错乱；而坏副本 mtime 比源新，于是被永久当 fresh 下发，
/// 用户侧表现为「这个视频永远打不开」。所以登记点必须在这里（确认要 spawn 之后），
/// 放在函数入口会误伤「副本已可直发」的绝大多数正常请求。
pub static FASTSTART_INFLIGHT: LazyLock<Mutex<HashSet<String>>> =
    LazyLock::new(|| Mutex::new(HashSet::new()));

/// 在途表的 RAII 守卫：线程无论正常结束还是提前返回，drop 时都会摘掉 key。
pub struct FaststartInflightGuard(String);

impl Drop for FaststartInflightGuard {
    fn drop(&mut self) {
        if let Ok(mut set) = FASTSTART_INFLIGHT.lock() {
            set.remove(&self.0);
        }
    }
}

/// 尝试把源路径登记为「重封装在途」；已有同名在途任务时返回 None。
pub fn try_register_faststart_inflight(key: &str) -> Option<FaststartInflightGuard> {
    let mut set = FASTSTART_INFLIGHT
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    if !set.insert(key.to_string()) {
        return None;
    }
    Some(FaststartInflightGuard(key.to_string()))
}

/// 判断已有副本是否真的能播：非空 + 顶层 atom 顺序确实是 faststart。
///
/// 只读文件头几十字节，成本可以忽略；不信任 mtime —— 并发写坏的那批副本
/// 恰恰 mtime 比源新，光看时间戳永远发现不了。
pub fn faststart_copy_is_usable(dst: &Path) -> bool {
    match fs::metadata(dst) {
        Ok(meta) if meta.is_file() && meta.len() > 0 => mp4_is_faststart(dst) == Some(true),
        _ => false,
    }
}

/// 当前在途的重封装任务数（测试与排查用）。
pub fn faststart_inflight_count() -> usize {
    FASTSTART_INFLIGHT
        .lock()
        .unwrap_or_else(|e| e.into_inner())
        .len()
}

/// 单任务闸门：同一时刻最多放行一个后台任务。
///
/// 守卫持有引用；静态实例得到的是 `'static` 借用，可以直接 move 进工作线程。
/// 用原子变量而不是 `MutexGuard`，正是因为 guard 需要跨线程转移。
pub struct SingleWorkerGate {
    busy: AtomicBool,
}

pub struct SingleWorkerPermit<'a> {
    gate: &'a SingleWorkerGate,
}

impl SingleWorkerGate {
    pub const fn new() -> Self {
        Self {
            busy: AtomicBool::new(false),
        }
    }

    /// 尝试占用唯一名额；已被占用时返回 None（不等待、不阻塞请求线程）。
    pub fn try_acquire(&self) -> Option<SingleWorkerPermit<'_>> {
        if self
            .busy
            .compare_exchange(false, true, Ordering::AcqRel, Ordering::Acquire)
            .is_err()
        {
            return None;
        }
        Some(SingleWorkerPermit { gate: self })
    }
}

impl Drop for SingleWorkerPermit<'_> {
    fn drop(&mut self) {
        self.gate.busy.store(false, Ordering::Release);
    }
}

/// 全局 ffmpeg 重封装闸门。
///
/// 按源文件去重只解决「同一个视频被上百次 Range 请求重复起线程」；不同视频
/// 同时首次播放时，旧逻辑仍会并行起多个 ffmpeg。`-c copy` 虽不做重编码，
/// 但要持续读写整段文件，机械盘/NAS 上多个并发任务会把磁盘 IO 打满，
/// 正在播放的视频分片反而拿不到带宽。这里限制为全局同时最多 1 个任务：
/// 重封装是后台优化，不该和播放抢 IO；没拿到名额的视频本次仍走原文件，
/// 下次请求再尝试排队。
static FASTSTART_WORKER_GATE: SingleWorkerGate = SingleWorkerGate::new();

/// 非 faststart 的 MP4 优先发送 `.SlimeWorks/faststart/<文件名>` 重封装副本。
///
/// 行为约定（**绝不阻塞本次请求**）：
/// - 副本已存在且不旧于源文件 → 直接返回副本路径；
/// - 没有副本且源确实非 faststart → 后台线程排一个重封装任务，本次仍返回源路径；
/// - 非 MP4/已 faststart/判不了 → 原样返回源路径。
///
/// 为什么不在请求里同步等：重封装是分钟级（613MB/118min 实测 236s），
/// 请求线程等它等于把远程播放卡死；复制是纯 `-c copy`，生成期间原文件照常可播。
pub fn prefer_faststart_variant(file_path: &str) -> String {
    let lower = file_path.to_lowercase();
    if !(lower.ends_with(".mp4") || lower.ends_with(".m4v") || lower.ends_with(".mov")) {
        return file_path.to_string();
    }
    let src = Path::new(file_path);
    let Some(parent) = src.parent() else {
        return file_path.to_string();
    };
    let Some(name) = src.file_name() else {
        return file_path.to_string();
    };
    let dst = parent.join(".SlimeWorks").join("faststart").join(name);
    if let Ok(meta) = dst.metadata() {
        // 副本比源新（或不旧）才敢用：源被替换后 mtime 会变新，此时走重建
        let fresh = match (meta.modified(), src.metadata().and_then(|m| m.modified())) {
            (Ok(dm), Ok(sm)) => dm >= sm,
            _ => false,
        };
        if fresh && faststart_copy_is_usable(&dst) {
            return dst.to_string_lossy().into_owned();
        }
        if fresh {
            // mtime 新但内容不可用 ⇒ 这是历史并发写坏留下的损坏副本。
            // 删掉它再重建：不然 ensure 那里也会把「mtime 新」当成 fresh 直接跳过，
            // 用户磁盘上那份坏副本会被永久下发（视频永远打不开）。
            let _ = fs::remove_file(&dst);
        }
    }
    // 没有可用副本：确认它确实需要重封装，再排后台任务（不阻塞本次请求）
    if mp4_is_faststart(src) == Some(false) {
        // 在途去重：同一个源文件同时只允许一条重封装线程。
        // 登记失败说明已有任务在跑，本次请求直接返回源路径即可——
        // 那个正在跑的任务完成后的下一次请求就会命中副本。
        if let Some(guard) = try_register_faststart_inflight(file_path) {
            // 不同源文件之间也要限流：全局同时只跑一个 ffmpeg，避免多路视频
            // 首次播放时后台重封装把磁盘 IO 抢光。拿不到名额就不登记在途，
            // 本次直接发原文件；后续 Range 请求会再次尝试。
            let Some(worker_permit) = FASTSTART_WORKER_GATE.try_acquire() else {
                return file_path.to_string();
            };
            let owned = file_path.to_string();
            let spawn_result = std::thread::Builder::new()
                .name("faststart-ensure".into())
                .spawn(move || {
                    // guard 必须 move 进线程：线程退出（含 panic 展开）时才摘 key
                    let _guard = guard;
                    let _permit = worker_permit;
                    let _ = crate::api::media_collection::ensure_faststart_copy_blocking(&owned);
                });
            // 线程起不来时 guard 已随 spawn 的 Err 一起被 drop（不进闭包），此处无需额外处理
            let _ = spawn_result;
        }
    }
    file_path.to_string()
}
