use flutter_rust_bridge::frb;

use super::logger::{cleanup_old_logs, get_log_dir, init_logger, log_error, log_info};
use super::module_loader::CaptureProxyModule;

/// 捕获的数据类型
#[derive(Debug, Clone)]
pub enum CaptureType {
    Video,
    Image,
    Json,
    Javascript,
}

/// 捕获统计数据
#[derive(Debug, Clone)]
pub struct CaptureStats {
    pub total: i32,
    pub videos: i32,
    pub images: i32,
    pub json: i32,
    pub javascript: i32,
}

/// 获取应用安装目录
fn get_install_dir() -> Result<String, String> {
    // TODO(#44): 安装目录由 path_provider/节点配置注入，避免依赖固定路径或进程环境。
    // 临时使用固定路径，实际应该从 path_provider 获取
    #[cfg(target_os = "windows")]
    {
        let appdata = std::env::var("APPDATA").unwrap_or_else(|_| "C:\\ProgramData".to_string());
        Ok(format!("{}\\SlimeWorks", appdata))
    }

    #[cfg(not(target_os = "windows"))]
    {
        // 首先尝试使用环境变量 TMPDIR（iOS/Android 在 sandbox 中会设置为 app 可写的临时目录）
        if let Ok(tmpdir) = std::env::var("TMPDIR") {
            let mut p = std::path::PathBuf::from(tmpdir);
            p.push("slimeworks");
            return Ok(p.to_string_lossy().to_string());
        }

        // 回退到系统临时目录（尽量保证可写），避免在根目录写入
        let mut tmp = std::env::temp_dir();
        tmp.push("slimeworks");
        Ok(tmp.to_string_lossy().to_string())
    }
}

/// 启动代理服务器（通过动态模块）
#[frb(sync)]
pub fn start_capture_proxy(port: u16, install_dir: Option<String>) -> Result<String, String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());

    // 初始化日志系统
    match init_logger(&dir) {
        Ok(msg) => log_info(&format!("Logger initialized: {}", msg)),
        Err(e) => log_error(&format!("Failed to init logger: {}", e)),
    }

    log_info(&format!(
        "Starting capture proxy on port {} with install_dir: {}",
        port, dir
    ));

    match CaptureProxyModule::start(port, &dir) {
        Ok(msg) => {
            log_info(&format!("Proxy started: {}", msg));
            Ok(msg)
        }
        Err(e) => {
            log_error(&format!("Failed to start proxy: {}", e));
            Err(e)
        }
    }
}

/// 停止代理服务器
#[frb(sync)]
pub fn stop_capture_proxy(install_dir: Option<String>) -> Result<String, String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::stop(&dir)
}

/// 获取捕获状态
#[frb(sync)]
pub fn is_proxy_running(install_dir: Option<String>) -> bool {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::is_running(&dir).unwrap_or(false)
}

/// 获取所有捕获的视频链接
#[frb(sync)]
pub fn get_captured_videos(install_dir: Option<String>) -> Vec<String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::get_videos(&dir).unwrap_or_default()
}

/// 获取所有捕获的图片链接
#[frb(sync)]
pub fn get_captured_images(_install_dir: Option<String>) -> Vec<String> {
    // TODO(#3): 在 capture_proxy C ABI 补齐该数据接口，未支持时明确报错而非返回空数据。
    Vec::new()
}

/// 获取所有捕获的JSON数据
#[frb(sync)]
pub fn get_captured_json(_install_dir: Option<String>) -> Vec<String> {
    // TODO(#3): 在 capture_proxy C ABI 补齐该数据接口，未支持时明确报错而非返回空数据。
    Vec::new()
}

/// 获取所有捕获的JavaScript文件
#[frb(sync)]
pub fn get_captured_javascript(_install_dir: Option<String>) -> Vec<String> {
    // TODO(#3): 在 capture_proxy C ABI 补齐该数据接口，未支持时明确报错而非返回空数据。
    Vec::new()
}

/// 清除所有捕获的数据
#[frb(sync)]
pub fn clear_captured_data(install_dir: Option<String>) -> Result<(), String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::clear_data(&dir)
}

/// 获取捕获统计
#[frb(sync)]
pub fn get_capture_stats(_install_dir: Option<String>) -> Option<CaptureStats> {
    // TODO(#3): 在 capture_proxy C ABI 补齐该数据接口，未支持时明确报错而非返回空数据。
    Some(CaptureStats {
        total: 0,
        videos: 0,
        images: 0,
        json: 0,
        javascript: 0,
    })
}

/// 安装CA证书
#[frb(sync)]
pub fn install_ca_certificate(
    password: String,
    install_dir: Option<String>,
) -> Result<String, String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::install_certificate(&password, &dir)?;
    Ok("证书安装成功".to_string())
}

/// 检查CA证书是否已安装
#[frb(sync)]
pub fn is_ca_certificate_installed(install_dir: Option<String>) -> bool {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    CaptureProxyModule::is_certificate_installed(&dir).unwrap_or(false)
}

/// 检查是否以管理员身份运行（Windows）
#[frb(sync)]
#[cfg(target_os = "windows")]
pub fn is_running_as_administrator() -> bool {
    use winapi::um::handleapi::CloseHandle;
    use winapi::um::processthreadsapi::{GetCurrentProcess, OpenProcessToken};
    use winapi::um::securitybaseapi::GetTokenInformation;
    use winapi::um::winnt::{TokenElevation, TOKEN_ELEVATION, TOKEN_QUERY};

    unsafe {
        let mut token_handle = std::ptr::null_mut();
        if OpenProcessToken(GetCurrentProcess(), TOKEN_QUERY, &mut token_handle) == 0 {
            return false;
        }

        let mut elevation = TOKEN_ELEVATION { TokenIsElevated: 0 };
        let mut return_length = 0;

        let result = GetTokenInformation(
            token_handle,
            TokenElevation,
            &mut elevation as *mut _ as *mut _,
            std::mem::size_of::<TOKEN_ELEVATION>() as u32,
            &mut return_length,
        );

        CloseHandle(token_handle);

        result != 0 && elevation.TokenIsElevated != 0
    }
}

/// 检查是否以管理员身份运行（Windows）
#[cfg(not(target_os = "windows"))]
#[frb(sync)]
pub fn is_running_as_administrator() -> bool {
    false
}

/// 初始化日志系统
#[frb(sync)]
pub fn initialize_logger(install_dir: Option<String>) -> Result<String, String> {
    let dir = install_dir.unwrap_or_else(|| get_install_dir().unwrap());
    init_logger(&dir)
}

/// 获取日志目录
#[frb(sync)]
pub fn get_logger_directory() -> Option<String> {
    get_log_dir()
}

/// 清理旧日志文件（保留最近 N 天）
#[frb(sync)]
pub fn cleanup_logger_old_files(days_to_keep: u32) -> Result<i32, String> {
    cleanup_old_logs(days_to_keep).map(|count| count as i32)
}

/// 写入信息日志
#[frb(sync)]
pub fn write_log_info(message: String) {
    log_info(&message);
}

/// 写入错误日志
#[frb(sync)]
pub fn write_log_error(message: String) {
    log_error(&message);
}

/// 批量写入 Dart 侧日志（一次 FFI 调用写多行）。
///
/// 为什么需要批量：Dart 的 `Loggers` 原本只 `debugPrint` + 内存环形缓冲，
/// **完全不落文件**——release 版里队列调度、封面入队这些关键信息在日志文件里
/// 一片空白，排查性能问题时会误判成"功能没生效"。
/// 但 `write_log_info` 是 sync FFI，每行调用一次会把 UI 线程卡在
/// 「取 Mutex + write + flush」上（Rust 侧自身也在高频写同一个文件，
/// 锁竞争会把主线程拖住）。所以这里收成一个批量入口：
/// Dart 侧攒够一批或定时器到点才调一次，把 N 行压成 1 次跨语言调用。
///
/// 每行由 Dart 侧拼好 `[级别] 内容`，这里只补时间戳前缀，
/// 保证与 Rust 侧日志同一格式、同一文件、同一天滚动。
#[frb(sync)]
pub fn write_log_lines(lines: Vec<String>) {
    if lines.is_empty() {
        return;
    }
    slime_logger::write_log_lines(&lines);
}
