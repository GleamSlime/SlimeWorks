//! 用户自行安装的 pymobiledevice3 外部 CLI。
//!
//! SlimeWorks 不分发、不自动下载该 GPL 程序，也不导入其 Python API；
//! 这里只构造公开命令行参数并解析稳定的文本状态。

use crate::bridge::validate_udid;
use std::io::{BufRead, BufReader};
use std::path::{Path, PathBuf};
use std::process::{Child, Stdio};
use std::sync::mpsc;
use std::time::{Duration, Instant};

pub const MIN_PYMOBILEDEVICE3_VERSION: &str = "11.76.0";
pub const INSTALL_GUIDE: &str =
    "请由节点管理员自行安装 pymobiledevice3 >= 11.76.0，并确保 pymobiledevice3 在节点 PATH 中";

pub fn uses_external_backend(connection_type: &str) -> bool {
    connection_type.eq_ignore_ascii_case("Network")
}

/// 在受信任的安装目录中查找 CLI。目录来自管理员配置、PATH 和当前用户目录，
/// 不接受设备、远程控制端传入的可执行文件路径。
pub fn find_program_in_dirs(explicit: Option<&Path>, search_dirs: &[PathBuf]) -> Option<PathBuf> {
    let executable = if cfg!(windows) {
        "pymobiledevice3.exe"
    } else {
        "pymobiledevice3"
    };
    if let Some(path) = explicit {
        if path.is_file() {
            return Some(path.to_path_buf());
        }
    }
    for dir in search_dirs {
        let candidate = dir.join(executable);
        if candidate.is_file() {
            return Some(candidate);
        }
    }
    None
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ExternalLocationCommand {
    Set,
    Clear,
    Version,
    ListDevices,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct ExternalCommand {
    pub program: String,
    pub args: Vec<String>,
}

pub fn build_command(
    program: &str,
    udid: &str,
    kind: ExternalLocationCommand,
    latitude: Option<&str>,
    longitude: Option<&str>,
) -> Result<ExternalCommand, String> {
    validate_udid(udid)?;
    let mut args = Vec::new();
    match kind {
        ExternalLocationCommand::Version => args.push("version".to_string()),
        ExternalLocationCommand::ListDevices => {
            args.extend(["usbmux".to_string(), "list".to_string()]);
        }
        ExternalLocationCommand::Set | ExternalLocationCommand::Clear => {
            args.extend([
                "developer".to_string(),
                "dvt".to_string(),
                "simulate-location".to_string(),
                if kind == ExternalLocationCommand::Set {
                    "set".to_string()
                } else {
                    "clear".to_string()
                },
                "--userspace".to_string(),
                "--udid".to_string(),
                udid.to_string(),
            ]);
            if kind == ExternalLocationCommand::Set {
                let latitude = latitude.ok_or("缺少纬度")?;
                let longitude = longitude.ok_or("缺少经度")?;
                args.extend([
                    "--".to_string(),
                    latitude.to_string(),
                    longitude.to_string(),
                ]);
            }
        }
    }
    Ok(ExternalCommand {
        program: program.to_string(),
        args,
    })
}

/// 只接受数字点分版本，避免把任意 CLI 输出当成可用版本。
pub fn version_supported(output: &str) -> bool {
    let version = output
        .lines()
        .map(str::trim)
        .find(|line| !line.is_empty())
        .unwrap_or_default()
        .trim_start_matches('v');
    let parse = |value: &str| -> Option<(u64, u64, u64)> {
        let mut parts = value.split('.');
        let major = parts.next()?.parse().ok()?;
        let minor = parts.next()?.parse().ok()?;
        let patch_text = parts.next()?;
        let patch = patch_text
            .split(|c: char| !c.is_ascii_digit())
            .next()?
            .parse()
            .ok()?;
        if parts.next().is_some() {
            return None;
        }
        Some((major, minor, patch))
    };
    let Some(actual) = parse(version) else {
        return false;
    };
    let Some(minimum) = parse(MIN_PYMOBILEDEVICE3_VERSION) else {
        return false;
    };
    actual >= minimum
}

/// 就绪行只表示坐标已发送且进程开始保持会话；真正生效仍由手机地图确认。
pub fn is_ready_output(output: &str) -> bool {
    output
        .lines()
        .any(|line| line.contains("Press Ctrl+C to send a SIGINT"))
}

pub fn is_missing_executable(error: &std::io::Error) -> bool {
    error.kind() == std::io::ErrorKind::NotFound
}

pub fn command(program: &str) -> std::process::Command {
    let mut command = std::process::Command::new(program);
    // CLI 的就绪提示需要实时通过管道读取，不能等待 Python 缓冲区填满。
    command.env("PYTHONUNBUFFERED", "1");
    // 定位外部工具不应继承高德搜索密钥。
    command.env_remove("AMAP_WEB_KEY");
    command
}

/// macOS 图形界面启动的节点通常拿不到终端 shell 的 PATH。
/// Python.org 安装包和 `pip install --user` 会把 CLI 放在版本子目录，
/// 因此在固定的受信任根目录下枚举 `*/bin`，不接受控制端传入的路径。
#[cfg(target_os = "macos")]
pub fn python_bin_dirs_in_roots(roots: &[PathBuf]) -> Vec<PathBuf> {
    let mut dirs = Vec::new();
    for root in roots {
        let Ok(entries) = std::fs::read_dir(root) else {
            continue;
        };
        for entry in entries.flatten() {
            let name = entry.file_name();
            let Some(version) = name.to_str() else {
                continue;
            };
            if !version
                .split('.')
                .all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit()))
            {
                continue;
            }
            let bin = entry.path().join("bin");
            if bin.is_dir() {
                dirs.push(bin);
            }
        }
    }
    dirs
}

#[cfg(target_os = "macos")]
pub fn python_bin_dirs(home: &Path) -> Vec<PathBuf> {
    python_bin_dirs_in_roots(&[
        PathBuf::from("/Library/Frameworks/Python.framework/Versions"),
        home.join("Library").join("Python"),
    ])
}

pub fn resolve_program() -> Option<PathBuf> {
    let explicit = std::env::var_os("SLIME_PYMOBILEDEVICE3").map(PathBuf::from);
    let mut dirs = Vec::new();
    if let Some(path) = std::env::var_os("PATH") {
        dirs.extend(std::env::split_paths(&path));
    }
    if let Some(home) = std::env::var_os("HOME") {
        let home = PathBuf::from(home);
        dirs.push(home.join(".local").join("bin"));
        dirs.push(home.join("bin"));
        #[cfg(target_os = "macos")]
        dirs.extend(python_bin_dirs(&home));
    }
    if cfg!(windows) {
        if let Some(app_data) = std::env::var_os("APPDATA") {
            dirs.push(PathBuf::from(app_data).join("Python").join("Scripts"));
        }
        if let Some(profile) = std::env::var_os("USERPROFILE") {
            dirs.push(PathBuf::from(profile).join(".local").join("bin"));
        }
    }
    if cfg!(target_os = "macos") {
        dirs.push(PathBuf::from("/opt/homebrew/bin"));
        dirs.push(PathBuf::from("/usr/local/bin"));
    }
    find_program_in_dirs(explicit.as_deref(), &dirs)
}

fn wait_for_output(mut child: Child, timeout: Duration) -> Option<std::process::Output> {
    let started = Instant::now();
    loop {
        if let Ok(Some(_)) = child.try_wait() {
            return child.wait_with_output().ok();
        }
        if started.elapsed() >= timeout {
            let _ = child.kill();
            return child.wait_with_output().ok();
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

pub fn check_version(program: &Path) -> Result<String, String> {
    let request = build_command(
        &program.to_string_lossy(),
        "00000000-0000-0000-0000-000000000000",
        ExternalLocationCommand::Version,
        None,
        None,
    )?;
    let child = command(&request.program)
        .args(&request.args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| {
            if is_missing_executable(&error) {
                missing_tool_error()
            } else {
                "WIRELESS_TOOL_FAILED: 无法执行外部定位工具，请检查安装权限".to_string()
            }
        })?;
    let output = wait_for_output(child, Duration::from_secs(15))
        .ok_or_else(|| "WIRELESS_TOOL_FAILED: 版本探测超时".to_string())?;
    let stdout = String::from_utf8_lossy(&output.stdout);
    let stderr = String::from_utf8_lossy(&output.stderr);
    let version = if output.status.success() {
        stdout.trim()
    } else {
        stderr.trim()
    };
    if !output.status.success() || !version_supported(version) {
        return Err(format!(
            "WIRELESS_TOOL_VERSION_UNSUPPORTED: 需要 pymobiledevice3 {MIN_PYMOBILEDEVICE3_VERSION} 或更新版本"
        ));
    }
    Ok(version.chars().take(40).collect())
}

pub fn parse_external_devices(stdout: &str) -> Result<Vec<crate::device::ConnectedDevice>, String> {
    let list: Vec<serde_json::Value> =
        serde_json::from_str(stdout.trim()).map_err(|_| "解析外部 iOS 设备列表失败".to_string())?;
    Ok(crate::device::merge_devices(&list))
}

pub fn list_devices(program: &Path) -> Result<Vec<crate::device::ConnectedDevice>, String> {
    let request = build_command(
        &program.to_string_lossy(),
        "00000000-0000-0000-0000-000000000000",
        ExternalLocationCommand::ListDevices,
        None,
        None,
    )?;
    let child = command(&request.program)
        .args(&request.args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|_| missing_tool_error())?;
    let output = wait_for_output(child, Duration::from_secs(30))
        .ok_or_else(|| "DEVICE_LIST_FAILED: 外部组件枚举设备超时".to_string())?;
    if !output.status.success() {
        return Err("DEVICE_LIST_FAILED: 外部组件枚举设备失败".to_string());
    }
    parse_external_devices(&String::from_utf8_lossy(&output.stdout))
}

pub fn missing_tool_error() -> String {
    format!("WIRELESS_TOOL_NOT_INSTALLED: {INSTALL_GUIDE}")
}

pub enum SessionEvent {
    Ready,
    Exited(String),
    Output(String),
}

/// 启动进程并逐行消费输出，避免管道阻塞；就绪后线程继续排空输出。
pub fn spawn_session(
    program: &Path,
    udid: &str,
    latitude: &str,
    longitude: &str,
) -> Result<(Child, mpsc::Receiver<SessionEvent>), String> {
    let request = build_command(
        &program.to_string_lossy(),
        udid,
        ExternalLocationCommand::Set,
        Some(latitude),
        Some(longitude),
    )?;
    let mut child = command(&request.program)
        .args(&request.args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|error| {
            if is_missing_executable(&error) {
                missing_tool_error()
            } else {
                "WIRELESS_TOOL_FAILED: 无法启动无线定位会话".to_string()
            }
        })?;
    let (sender, receiver) = mpsc::channel();
    for stream in [
        child
            .stdout
            .take()
            .map(|out| Box::new(out) as Box<dyn std::io::Read + Send + 'static>),
        child
            .stderr
            .take()
            .map(|err| Box::new(err) as Box<dyn std::io::Read + Send + 'static>),
    ]
    .into_iter()
    .flatten()
    {
        let sender = sender.clone();
        std::thread::spawn(move || {
            let reader = BufReader::new(stream);
            for line in reader.lines().map_while(Result::ok) {
                if is_ready_output(&line) {
                    let _ = sender.send(SessionEvent::Ready);
                }
                let _ = sender.send(SessionEvent::Output(line));
            }
        });
    }
    Ok((child, receiver))
}

pub fn clear_location(program: &Path, udid: &str) -> Result<(), String> {
    let request = build_command(
        &program.to_string_lossy(),
        udid,
        ExternalLocationCommand::Clear,
        None,
        None,
    )?;
    let child = command(&request.program)
        .args(&request.args)
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|_| "WIRELESS_TOOL_NOT_INSTALLED: 外部无线定位工具不可用".to_string())?;
    let output = wait_for_output(child, Duration::from_secs(60))
        .ok_or_else(|| "WIRELESS_CLEAR_FAILED: 无线还原超时".to_string())?;
    if output.status.success() {
        Ok(())
    } else {
        Err(
            "WIRELESS_CLEAR_FAILED: 无线还原指令失败，请确认手机解锁、同一 Wi-Fi 后重试"
                .to_string(),
        )
    }
}
