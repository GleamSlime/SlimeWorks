//! FFmpeg 子进程：启动、进度解析、取消与进程树终止。
//!
//! 约束（PRD §4.5 / §4.6）：
//! - `-progress pipe:1 -nostats` 读取 `out_time_us`/`speed`/`frame`/`bitrate`；
//! - 每个任务独立子进程，Unix 独立进程组、Windows 进程树，取消时终止整棵树；
//! - 崩溃后只按持久化的 PID + 启动时间 + 临时路径核对残留进程，禁止 `pkill ffmpeg`；
//! - 不逐条记录进度日志。

use crate::types::JobProgress;
use std::io::{BufRead, BufReader, Read};
use std::process::{Command, Stdio};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::mpsc::{self, RecvTimeoutError};
use std::sync::Mutex;
use std::time::{Duration, Instant};

#[cfg(windows)]
fn suppress_console(cmd: &mut Command) {
    use std::os::windows::process::CommandExt;
    const CREATE_NO_WINDOW: u32 = 0x0800_0000;
    cmd.creation_flags(CREATE_NO_WINDOW);
}

#[cfg(not(windows))]
fn suppress_console(_cmd: &mut Command) {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum RunStatus {
    Success,
    Failed(i32),
    Cancelled,
}

pub struct RunOutcome {
    pub status: RunStatus,
    /// 截断后的 stderr（最多约 4 KB），用于错误摘要，不整段入库
    pub stderr: String,
}

/// 进度解析器：`-progress pipe:1` 每行 `key=value`。
#[derive(Debug, Clone, Default)]
pub struct ProgressTracker {
    pub duration_ms: i64,
    pub media_time_ms: i64,
    pub speed: f64,
    pub fps: f64,
    pub bitrate_kbps: f64,
    /// 指数移动平均后的速度，用于稳定 ETA
    ema_speed: f64,
}

impl ProgressTracker {
    pub fn new(duration_ms: i64) -> Self {
        Self {
            duration_ms,
            ..Default::default()
        }
    }

    /// 喂一行 ffmpeg 进度输出；返回 true 表示有可用进展。
    pub fn ingest(&mut self, line: &str) -> bool {
        let Some((key, value)) = line.split_once('=') else {
            return false;
        };
        let key = key.trim();
        let value = value.trim();
        match key {
            // ffmpeg 的 out_time_us / out_time_ms 都是微秒
            "out_time_us" | "out_time_ms" => {
                if let Ok(micros) = value.parse::<i64>() {
                    self.media_time_ms = (micros / 1000).max(0);
                }
            }
            "speed" => {
                let parsed = value.trim_end_matches('x').trim().parse::<f64>().unwrap_or(0.0);
                if parsed.is_finite() && parsed > 0.0 {
                    self.speed = parsed;
                    self.ema_speed = if self.ema_speed <= 0.0 {
                        parsed
                    } else {
                        self.ema_speed * 0.7 + parsed * 0.3
                    };
                }
            }
            "fps" => {
                self.fps = value.parse::<f64>().unwrap_or(0.0);
            }
            "bitrate" => {
                self.bitrate_kbps = value
                    .trim_end_matches("kbits/s")
                    .trim()
                    .parse::<f64>()
                    .unwrap_or(0.0);
            }
            _ => return false,
        }
        true
    }

    /// 百分比：未知时长时返回 None（UI 显示不确定进度，不伪造 100%）。
    pub fn percent(&self) -> Option<f64> {
        if self.duration_ms <= 0 {
            return None;
        }
        let percent = self.media_time_ms as f64 / self.duration_ms as f64 * 100.0;
        Some(percent.clamp(0.0, 99.9))
    }

    /// 单文件剩余时间：剩余媒体秒数 / 平滑后的编码速度。
    pub fn eta_seconds(&self) -> Option<i64> {
        if self.duration_ms <= 0 || self.ema_speed <= 0.0 {
            return None;
        }
        let remaining_ms = (self.duration_ms - self.media_time_ms).max(0);
        if remaining_ms == 0 {
            return Some(0);
        }
        let seconds = (remaining_ms as f64 / 1000.0) / self.ema_speed;
        if seconds.is_finite() && seconds >= 0.0 {
            Some(seconds.round() as i64)
        } else {
            None
        }
    }

    pub fn snapshot(&self, job_id: &str) -> JobProgress {
        JobProgress {
            job_id: job_id.to_string(),
            percent: self.percent().unwrap_or(0.0),
            media_time_ms: self.media_time_ms,
            duration_ms: self.duration_ms,
            speed: self.ema_speed,
            fps: self.fps,
            bitrate_kbps: self.bitrate_kbps,
            eta_seconds: self.eta_seconds(),
            updated_at: crate::store::now_ms(),
        }
    }
}

/// 启动 ffmpeg 并等待结束，期间解析进度、响应取消。
pub fn run_ffmpeg(
    args: &[String],
    duration_ms: i64,
    job_id: &str,
    cancel: &AtomicBool,
    pid_slot: &Mutex<Option<u32>>,
    mut on_progress: impl FnMut(&JobProgress),
) -> Result<RunOutcome, String> {
    let executable = db_module::ffmpeg::ffmpeg_cmd();
    let mut cmd = Command::new(&executable);
    cmd.args(args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped());
    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        // 独立进程组：取消时能连同 ffmpeg 派生的子进程一起结束
        unsafe {
            cmd.pre_exec(|| {
                libc::setsid();
                Ok(())
            });
        }
    }
    suppress_console(&mut cmd);
    let mut child = cmd
        .spawn()
        .map_err(|e| format!("启动 ffmpeg 失败（{}）: {}", executable, e))?;
    let pid = child.id();
    if let Ok(mut slot) = pid_slot.lock() {
        *slot = Some(pid);
    }

    let stderr = child.stderr.take();
    let stderr_handle = stderr.map(|stderr| {
        std::thread::spawn(move || {
            let mut reader = BufReader::new(stderr);
            let mut text = String::new();
            let mut line = String::new();
            while reader.read_line(&mut line).unwrap_or(0) > 0 {
                if text.len() < 4096 {
                    text.push_str(&line);
                }
                line.clear();
            }
            text
        })
    });

    let stdout = child.stdout.take();
    let (sender, receiver) = mpsc::channel::<String>();
    let reader_handle = stdout.map(|stdout| {
        std::thread::spawn(move || {
            let reader = BufReader::new(stdout);
            for line in reader.lines() {
                match line {
                    Ok(line) => {
                        if sender.send(line).is_err() {
                            break;
                        }
                    }
                    Err(_) => break,
                }
            }
        })
    });

    let mut tracker = ProgressTracker::new(duration_ms);
    let mut cancelled = false;
    let mut last_emit = Instant::now();
    loop {
        if cancel.load(Ordering::SeqCst) {
            cancelled = true;
            kill_process_tree(pid);
            break;
        }
        match receiver.recv_timeout(Duration::from_millis(400)) {
            Ok(line) => {
                tracker.ingest(&line);
                crate::fault::hit(crate::fault::FaultPoint::Encoding);
                // 进度回调 ~400ms 一次即可，避免高频重建与写库
                if last_emit.elapsed() >= Duration::from_millis(400) {
                    last_emit = Instant::now();
                    on_progress(&tracker.snapshot(job_id));
                }
            }
            Err(RecvTimeoutError::Timeout) => continue,
            Err(RecvTimeoutError::Disconnected) => break,
        }
    }
    // 取消时可能仍有子进程在写管道，先确保进程树退出再收尾
    if cancelled {
        kill_process_tree_hard(pid);
    }
    if let Some(handle) = reader_handle {
        let _ = handle.join();
    }
    let status = child
        .wait()
        .map_err(|e| format!("等待 ffmpeg 退出失败: {}", e))?;
    let stderr_text = stderr_handle
        .and_then(|handle| handle.join().ok())
        .unwrap_or_default();
    if let Ok(mut slot) = pid_slot.lock() {
        *slot = None;
    }
    if cancelled {
        return Ok(RunOutcome {
            status: RunStatus::Cancelled,
            stderr: stderr_text,
        });
    }
    let code = status.code().unwrap_or(-1);
    Ok(RunOutcome {
        status: if status.success() {
            RunStatus::Success
        } else {
            RunStatus::Failed(code)
        },
        stderr: stderr_text.chars().take(4096).collect(),
    })
}

/// 终止整个进程树：Unix 走进程组，Windows 走 taskkill /T。
pub fn kill_process_tree(pid: u32) {
    if pid == 0 {
        return;
    }
    #[cfg(unix)]
    {
        unsafe {
            // 先礼后兵：SIGTERM 让 ffmpeg 正常收尾写 moov
            libc::kill(-(pid as i32), libc::SIGTERM);
            libc::kill(pid as i32, libc::SIGTERM);
        }
        std::thread::sleep(Duration::from_millis(300));
    }
    #[cfg(windows)]
    {
        let _ = run_taskkill(pid, false);
        std::thread::sleep(Duration::from_millis(200));
    }
}

/// 强杀（取消后确保彻底退出）。
pub fn kill_process_tree_hard(pid: u32) {
    if pid == 0 {
        return;
    }
    #[cfg(unix)]
    {
        unsafe {
            libc::kill(-(pid as i32), libc::SIGKILL);
            libc::kill(pid as i32, libc::SIGKILL);
        }
    }
    #[cfg(windows)]
    {
        let _ = run_taskkill(pid, true);
    }
}

#[cfg(windows)]
fn run_taskkill(pid: u32, force: bool) -> std::io::Result<()> {
    let mut cmd = Command::new("taskkill");
    if force {
        cmd.args(["/F", "/T", "/PID", &pid.to_string()]);
    } else {
        cmd.args(["/T", "/PID", &pid.to_string()]);
    }
    cmd.stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::null());
    suppress_console(&mut cmd);
    cmd.status().map(|_| ())
}

/// 进程是否仍然存活。
pub fn pid_alive(pid: u32) -> bool {
    if pid == 0 {
        return false;
    }
    #[cfg(unix)]
    {
        unsafe { libc::kill(pid as i32, 0) == 0 }
    }
    #[cfg(windows)]
    {
        let mut cmd = Command::new("tasklist");
        cmd.args(["/FI", &format!("PID eq {}", pid), "/NH"])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        suppress_console(&mut cmd);
        match cmd.output() {
            Ok(output) => {
                let text = String::from_utf8_lossy(&output.stdout);
                text.contains(&pid.to_string())
            }
            Err(_) => false,
        }
    }
}

/// 进程启动时间标识：用于崩溃恢复时核对「还是不是当初那个进程」。
pub fn process_signature(pid: u32) -> Option<String> {
    if pid == 0 {
        return None;
    }
    #[cfg(target_os = "linux")]
    {
        let stat = std::fs::read_to_string(format!("/proc/{pid}/stat")).ok()?;
        // 第 22 个字段是 starttime；comm 里可能有空格，从右往左数更稳
        let close = stat.rfind(')')?;
        let rest = stat.get(close + 1..)?.trim();
        let start_time = rest.split_whitespace().nth(19)?;
        return Some(format!("linux-starttime:{start_time}"));
    }
    #[cfg(target_os = "macos")]
    {
        let mut cmd = Command::new("ps");
        cmd.args(["-o", "lstart=", "-p", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let output = cmd.output().ok()?;
        if !output.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
        if text.is_empty() {
            None
        } else {
            Some(format!("macos-lstart:{text}"))
        }
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        None
    }
}

/// 进程命令行（用于核对残留进程是否属于本任务的临时文件）。
pub fn process_command_line(pid: u32) -> Option<String> {
    if pid == 0 {
        return None;
    }
    #[cfg(target_os = "linux")]
    {
        let raw = std::fs::read(format!("/proc/{pid}/cmdline")).ok()?;
        let text: Vec<String> = raw
            .split(|byte| *byte == 0)
            .filter(|chunk| !chunk.is_empty())
            .map(|chunk| String::from_utf8_lossy(chunk).to_string())
            .collect();
        return Some(text.join(" "));
    }
    #[cfg(target_os = "macos")]
    {
        let mut cmd = Command::new("ps");
        cmd.args(["-o", "command=", "-p", &pid.to_string()])
            .stdin(Stdio::null())
            .stdout(Stdio::piped())
            .stderr(Stdio::null());
        let output = cmd.output().ok()?;
        if !output.status.success() {
            return None;
        }
        let text = String::from_utf8_lossy(&output.stdout).trim().to_string();
        return if text.is_empty() { None } else { Some(text) };
    }
    #[cfg(not(any(target_os = "linux", target_os = "macos")))]
    {
        None
    }
}

/// 读取文件尾部内容（ffmpeg stderr 已经截断，这里仅供测试工具使用）。
pub fn read_tail(path: &std::path::Path, max: usize) -> String {
    let Ok(mut file) = std::fs::File::open(path) else {
        return String::new();
    };
    let mut buffer = Vec::new();
    let _ = file.read_to_end(&mut buffer);
    if buffer.len() > max {
        buffer = buffer[buffer.len() - max..].to_vec();
    }
    String::from_utf8_lossy(&buffer).to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn tracker_parses_progress_lines_and_eta() {
        let mut tracker = ProgressTracker::new(100_000);
        assert!(tracker.ingest("out_time_us=25000000"));
        assert_eq!(tracker.media_time_ms, 25_000);
        assert!(tracker.ingest("speed=2.0x"));
        assert_eq!(tracker.percent(), Some(25.0));
        assert_eq!(tracker.eta_seconds(), Some(38));
        // out_time_ms 同样是微秒
        assert!(tracker.ingest("out_time_ms=50000000"));
        assert_eq!(tracker.media_time_ms, 50_000);
        // 未知 key 返回 false
        assert!(!tracker.ingest("progress=continue"));
    }

    #[test]
    fn tracker_with_unknown_duration_has_no_percent_or_eta() {
        let mut tracker = ProgressTracker::new(0);
        tracker.ingest("out_time_us=1000000");
        tracker.ingest("speed=1.0x");
        assert_eq!(tracker.percent(), None);
        assert_eq!(tracker.eta_seconds(), None);
    }

    #[test]
    fn percent_never_reports_fake_completion() {
        let mut tracker = ProgressTracker::new(1000);
        tracker.ingest("out_time_us=2000000");
        assert_eq!(tracker.percent(), Some(99.9));
    }

    #[test]
    fn speed_ema_smooths_spikes() {
        let mut tracker = ProgressTracker::new(10_000);
        tracker.ingest("speed=1.0x");
        tracker.ingest("speed=100.0x");
        assert!(tracker.ema_speed > 1.0 && tracker.ema_speed < 100.0);
    }

    #[test]
    fn pid_helpers_handle_invalid_pid() {
        assert!(!pid_alive(0));
        assert!(process_signature(0).is_none());
        assert!(process_command_line(0).is_none());
        // 当前进程应存活
        assert!(pid_alive(std::process::id()));
    }
}
