//! 调度器：全局并发上限、排队领取、取消、扫描线程与运行中进度聚合。
//!
//! - 单进程单调度器：按数据目录加文件锁，避免同一数据库被两个调度器同时消费；
//! - 任务在独立工作线程里跑，取消时结束 FFmpeg 进程树，再落 cancelled；
//! - 正常退出结束子进程并把任务持久化为 interrupted，重启后按恢复规则继续；
//! - 累计实际耗时只统计「至少有一个任务在跑」的墙钟并集，并发时不把多文件耗时相加。

use crate::pipeline;
use crate::process;
use crate::recovery;
use crate::scanner;
use crate::store::{self, jobs};
use crate::types::{JobProgress, JobRow, JobState, RunningJobView, Stage};
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Condvar, Mutex};
use std::time::{Duration, Instant};

struct RunningHandle {
    job_id: String,
    directory_id: String,
    source_path: String,
    source_size: i64,
    cancel: Arc<AtomicBool>,
    pid: Arc<Mutex<Option<u32>>>,
    started_at: i64,
}

struct ScanHandle {
    directory_id: String,
    cancel: Arc<AtomicBool>,
}

struct SchedulerState {
    running: Vec<RunningHandle>,
    scans: Vec<ScanHandle>,
    stopping: bool,
    active_since: Option<Instant>,
    thread_alive: bool,
}

static STATE: Mutex<SchedulerState> = Mutex::new(SchedulerState {
    running: Vec::new(),
    scans: Vec::new(),
    stopping: false,
    active_since: None,
    thread_alive: false,
});
static CONDVAR: Condvar = Condvar::new();
static PROGRESS: Mutex<Vec<JobProgress>> = Mutex::new(Vec::new());
/// 调度器文件锁：同一数据目录只允许一个调度器
static LOCK_FILE: Mutex<Option<PathBuf>> = Mutex::new(None);

fn lock_state() -> std::sync::MutexGuard<'static, SchedulerState> {
    STATE.lock().unwrap_or_else(|e| e.into_inner())
}

fn lock_progress() -> std::sync::MutexGuard<'static, Vec<JobProgress>> {
    PROGRESS.lock().unwrap_or_else(|e| e.into_inner())
}

/// 唤醒调度循环（新增目录/重试/并发变化后调用）。
pub fn notify() {
    CONDVAR.notify_all();
}

/// 启动调度线程（幂等）。`data_dir` 用于加调度器文件锁。
pub fn ensure_started(data_dir: &std::path::Path) -> Result<(), String> {
    if !store::is_ready() {
        return Err("压缩模块未初始化".to_string());
    }
    {
        let state = lock_state();
        if state.thread_alive {
            return Ok(());
        }
    }
    acquire_process_lock(data_dir)?;
    {
        let mut state = lock_state();
        if state.thread_alive {
            return Ok(());
        }
        state.thread_alive = true;
        state.stopping = false;
    }
    std::thread::Builder::new()
        .name("compression-scheduler".to_string())
        .spawn(|| scheduler_loop())
        .map_err(|e| format!("启动压缩调度线程失败: {}", e))?;
    Ok(())
}

/// 调度器文件锁：内容为本进程 PID，残留时按进程存活判断。
fn acquire_process_lock(data_dir: &std::path::Path) -> Result<(), String> {
    let path = data_dir.join("scheduler.lock");
    if let Some(parent) = path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|e| format!("创建调度锁目录失败: {}", e))?;
    }
    let pid = std::process::id();
    for _ in 0..2 {
        match std::fs::OpenOptions::new()
            .write(true)
            .create_new(true)
            .open(&path)
        {
            Ok(mut file) => {
                use std::io::Write;
                let _ = writeln!(file, "{}", pid);
                if let Ok(mut guard) = LOCK_FILE.lock() {
                    *guard = Some(path);
                }
                return Ok(());
            }
            Err(err) if err.kind() == std::io::ErrorKind::AlreadyExists => {
                let existing = std::fs::read_to_string(&path)
                    .ok()
                    .and_then(|text| text.trim().parse::<u32>().ok())
                    .unwrap_or(0);
                if existing != pid && process::pid_alive(existing) {
                    return Err("另一个压缩调度器正在使用同一数据目录".to_string());
                }
                // 残留锁：持有者已不在，清掉后重试一次
                let _ = std::fs::remove_file(&path);
            }
            Err(err) => return Err(format!("创建调度锁失败: {}", err)),
        }
    }
    Err("无法获取压缩调度锁".to_string())
}

fn release_process_lock() {
    if let Ok(mut guard) = LOCK_FILE.lock() {
        if let Some(path) = guard.take() {
            let _ = std::fs::remove_file(path);
        }
    }
}

fn scheduler_loop() {
    recovery::recover_all();
    loop {
        {
            let state = lock_state();
            if state.stopping {
                break;
            }
        }
        dispatch_ready_jobs();
        let guard = lock_state();
        let _ = CONDVAR.wait_timeout(guard, Duration::from_millis(700));
    }
    // 线程退出前把累计运行区间落库
    let union_ms = {
        let mut state = lock_state();
        state
            .active_since
            .take()
            .map(|since| since.elapsed().as_millis() as i64)
            .unwrap_or(0)
    };
    if union_ms > 0 {
        jobs::add_scheduler_active_ms(union_ms);
    }
    let mut state = lock_state();
    state.thread_alive = false;
    drop(state);
    release_process_lock();
}

fn dispatch_ready_jobs() {
    let concurrency = store::concurrency().max(1) as usize;
    loop {
        let running = lock_state().running.len();
        if running >= concurrency {
            return;
        }
        match jobs::claim_next_queued() {
            Ok(Some(job)) => spawn_worker(job),
            Ok(None) => return,
            Err(err) => {
                slime_logger::sw_error!("[compression] 领取排队任务失败: {}", err);
                return;
            }
        }
    }
}

fn spawn_worker(job: JobRow) {
    let job_id = job.id.clone();
    let directory_id = job.directory_id.clone();
    let source_path = job.source_path.clone();
    let source_size = job.source_size;
    let cancel = Arc::new(AtomicBool::new(false));
    let pid_slot = Arc::new(Mutex::new(None::<u32>));
    {
        let mut state = lock_state();
        if state.active_since.is_none() {
            state.active_since = Some(Instant::now());
        }
        state.running.push(RunningHandle {
            job_id: job_id.clone(),
            directory_id,
            source_path,
            source_size,
            cancel: cancel.clone(),
            pid: pid_slot.clone(),
            started_at: store::now_ms(),
        });
    }
    let thread_cancel = cancel.clone();
    let thread_pid = pid_slot.clone();
    let thread_job = job.clone();
    let spawned = std::thread::Builder::new()
        .name(format!("compression-{}", &job_id[job_id.len().saturating_sub(6)..]))
        .spawn(move || {
            let recorded = AtomicBool::new(false);
            let result = pipeline::execute(&thread_job, &thread_cancel, &thread_pid, |progress| {
                if !recorded.swap(true, Ordering::SeqCst) {
                    if let Some(pid) = *thread_pid.lock().unwrap_or_else(|e| e.into_inner()) {
                        jobs::record_process(&thread_job.id, pid);
                    }
                }
                record_progress(progress.clone());
            });
            if let Err(err) = result {
                slime_logger::sw_error!(
                    "[compression] 任务 {} 执行失败: {}",
                    thread_job.id,
                    err
                );
                let _ = jobs::finish_job(
                    &thread_job.id,
                    JobState::Failed,
                    Stage::Done,
                    "internal_error",
                    &err,
                );
            }
            jobs::clear_process(&thread_job.id);
            worker_finished(&thread_job.id);
        });
    if let Err(err) = spawned {
        // 线程起不来：任务不能一直挂在 running
        slime_logger::sw_error!("[compression] 启动转码线程失败: {}", err);
        let _ = jobs::finish_job(
            &job_id,
            JobState::Failed,
            Stage::Done,
            "thread_spawn_failed",
            &format!("启动转码线程失败: {}", err),
        );
        worker_finished(&job_id);
    }
}

fn record_progress(progress: JobProgress) {
    let mut list = lock_progress();
    if let Some(existing) = list.iter_mut().find(|item| item.job_id == progress.job_id) {
        *existing = progress;
    } else {
        list.push(progress);
    }
}

fn worker_finished(job_id: &str) {
    let union_ms = {
        let mut state = lock_state();
        state.running.retain(|handle| handle.job_id != job_id);
        if state.running.is_empty() {
            state
                .active_since
                .take()
                .map(|since| since.elapsed().as_millis() as i64)
                .unwrap_or(0)
        } else {
            0
        }
    };
    if union_ms > 0 {
        jobs::add_scheduler_active_ms(union_ms);
    }
    lock_progress().retain(|item| item.job_id != job_id);
    notify();
}

/// 取消单个文件。排队中的立即取消；运行中的先结束进程树，再由工作线程落终态。
pub fn cancel_job(job_id: &str) -> Result<String, String> {
    let handle_info = {
        let state = lock_state();
        state
            .running
            .iter()
            .find(|handle| handle.job_id == job_id)
            .map(|handle| (handle.cancel.clone(), handle.pid.clone()))
    };
    if let Some((cancel, pid)) = handle_info {
        cancel.store(true, Ordering::SeqCst);
        if let Some(peer) = *pid.lock().unwrap_or_else(|e| e.into_inner()) {
            process::kill_process_tree(peer);
        }
        return Ok("cancelling".to_string());
    }
    let current = jobs::cancel_job(job_id)?;
    notify();
    Ok(current.as_str().to_string())
}

/// 取消目录全部未完成任务：运行中的结束进程树，排队的直接取消。
pub fn cancel_directory(directory_id: &str) -> Result<i64, String> {
    cancel_scan(directory_id);
    let running: Vec<(Arc<AtomicBool>, Arc<Mutex<Option<u32>>>)> = {
        let state = lock_state();
        state
            .running
            .iter()
            .filter(|handle| handle.directory_id == directory_id)
            .map(|handle| (handle.cancel.clone(), handle.pid.clone()))
            .collect()
    };
    for (cancel, pid) in running {
        cancel.store(true, Ordering::SeqCst);
        if let Some(peer) = *pid.lock().unwrap_or_else(|e| e.into_inner()) {
            process::kill_process_tree(peer);
        }
    }
    let cancelled = jobs::cancel_directory_queued(directory_id)?;
    notify();
    Ok(cancelled)
}

/// 启动后台扫描线程（幂等：同一目录只保留一个扫描）。
pub fn start_scan(directory_id: String) {
    let already = {
        let state = lock_state();
        state.scans.iter().any(|scan| scan.directory_id == directory_id)
    };
    if already {
        return;
    }
    let cancel = Arc::new(AtomicBool::new(false));
    {
        let mut state = lock_state();
        state.scans.push(ScanHandle {
            directory_id: directory_id.clone(),
            cancel: cancel.clone(),
        });
    }
    let scan_cancel = cancel.clone();
    let scan_id = directory_id.clone();
    let spawned = std::thread::Builder::new()
        .name("compression-scan".to_string())
        .spawn(move || {
            let result = scanner::scan_directory(&directory_id, &scan_cancel);
            if let Err(err) = result {
                slime_logger::sw_error!("[compression] 扫描目录失败: {}", err);
                let _ = crate::store::dirs::set_scan_state(
                    &directory_id,
                    "failed",
                    &err,
                    0,
                    0,
                    0,
                );
            }
            {
                let mut state = lock_state();
                state.scans.retain(|scan| scan.directory_id != directory_id);
            }
            notify();
        });
    if spawned.is_err() {
        let mut state = lock_state();
        state.scans.retain(|scan| scan.directory_id != scan_id);
    }
}

pub fn cancel_scan(directory_id: &str) {
    let state = lock_state();
    for scan in state.scans.iter().filter(|scan| scan.directory_id == directory_id) {
        scan.cancel.store(true, Ordering::SeqCst);
    }
}

pub fn is_scanning(directory_id: &str) -> bool {
    lock_state()
        .scans
        .iter()
        .any(|scan| scan.directory_id == directory_id)
}

/// 运行中任务视图（悬浮面板 / iOS 只读态）；进度来自内存，避免高频读库。
pub fn running_views() -> Vec<RunningJobView> {
    let handles: Vec<(String, String, String, i64, i64)> = {
        let state = lock_state();
        state
            .running
            .iter()
            .map(|handle| {
                let name = PathBuf::from(&handle.source_path)
                    .file_name()
                    .map(|name| name.to_string_lossy().to_string())
                    .unwrap_or_default();
                (
                    handle.job_id.clone(),
                    handle.directory_id.clone(),
                    name,
                    handle.source_size,
                    handle.started_at,
                )
            })
            .collect()
    };
    let progress = lock_progress().clone();
    handles
        .into_iter()
        .map(|(job_id, directory_id, file_name, source_size, started_at)| {
            let item = progress.iter().find(|item| item.job_id == job_id);
            RunningJobView {
                job_id,
                directory_id,
                directory_name: String::new(),
                file_name,
                percent: item.map(|progress| progress.percent).unwrap_or(0.0),
                elapsed_ms: (store::now_ms() - started_at).max(0),
                eta_seconds: item.and_then(|progress| progress.eta_seconds),
                speed: item.map(|progress| progress.speed).unwrap_or(0.0),
                source_size,
            }
        })
        .collect()
}

pub fn progress_for(job_id: &str) -> Option<JobProgress> {
    lock_progress()
        .iter()
        .find(|item| item.job_id == job_id)
        .cloned()
}

/// 正常退出：停止调度、结束子进程、把运行中任务持久化为 interrupted。
pub fn stop() {
    crate::SHUTTING_DOWN.store(true, Ordering::SeqCst);
    let ids: Vec<String> = {
        let mut state = lock_state();
        state.stopping = true;
        for handle in &state.running {
            handle.cancel.store(true, Ordering::SeqCst);
            if let Some(pid) = *handle.pid.lock().unwrap_or_else(|e| e.into_inner()) {
                process::kill_process_tree(pid);
            }
        }
        for scan in &state.scans {
            scan.cancel.store(true, Ordering::SeqCst);
        }
        state.running.iter().map(|handle| handle.job_id.clone()).collect()
    };
    CONDVAR.notify_all();
    // 等调度线程与工作线程收尾（结束子进程 + 落 interrupted），最多 5 秒
    for _ in 0..50 {
        let (alive, running) = {
            let state = lock_state();
            (state.thread_alive, state.running.len())
        };
        if !alive && running == 0 {
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
    for id in ids {
        let _ = jobs::update_state(&id, JobState::Interrupted, Stage::Encoding, "", "");
        jobs::clear_process(&id);
    }
    lock_progress().clear();
    crate::SHUTTING_DOWN.store(false, Ordering::SeqCst);
}

/// 是否有任务在跑（测试与状态查询用）。
pub fn running_count() -> usize {
    lock_state().running.len()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::store::tests::with_test_store;

    #[test]
    fn scan_registry_is_idempotent_and_cancellable() {
        with_test_store(|| {
            start_scan("dir-not-exist".to_string());
            start_scan("dir-not-exist".to_string());
            // 扫描线程会因目录不存在立即失败并清理登记
            for _ in 0..50 {
                if !is_scanning("dir-not-exist") {
                    break;
                }
                std::thread::sleep(Duration::from_millis(20));
            }
            assert!(!is_scanning("dir-not-exist"));
        });
    }

    #[test]
    fn cancel_unknown_job_reports_error() {
        with_test_store(|| {
            assert!(cancel_job("job_missing").is_err());
        });
    }

    #[test]
    fn running_views_are_empty_without_workers() {
        with_test_store(|| {
            assert!(running_views().is_empty());
            assert_eq!(running_count(), 0);
        });
    }
}
