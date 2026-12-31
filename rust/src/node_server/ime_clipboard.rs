//! 输入法 / 跨端剪切板模块的节点侧数据目录与惰性初始化兜底。
//!
//! 与 compression 一致：无头节点不跑 Flutter，首次被 action 或下载路由触达时
//! 才用节点数据目录初始化，避免为从未使用过的节点白建库。独立成文件，避免
//! `handlers.rs` 继续膨胀（文件规模棘轮）。

use super::handlers::get_app_data_path;
use std::path::PathBuf;
#[cfg(test)]
use std::{fs, path::Path};

/// 模块数据目录的唯一出口。
///
/// 生产路径固定为 `get_app_data_path(module)`，绝不接受客户端传入目录；
/// 仅 `cfg(test)` 时切到进程级共享临时根目录，避免用例写到真实用户数据目录，
/// 以及同进程多个模块单例被不同用例分别初始化后互相踩踏。
fn module_data_dir(module: &str) -> PathBuf {
    #[cfg(test)]
    {
        test_data_root().join(module)
    }
    #[cfg(not(test))]
    {
        get_app_data_path(module)
    }
}

/// 测试专用的共享数据根目录（每进程仅创建一次）。
///
/// 输入法 / 剪切板的初始化状态是进程级静态单例，同一测试二进制里的所有用例
/// 必须共用同一个临时根目录，否则先跑的用例会把单例固定到自己的目录上。
#[cfg(test)]
pub(crate) fn test_data_root() -> &'static Path {
    static ROOT: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();
    ROOT.get_or_init(|| {
        let dir = std::env::temp_dir().join(format!(
            "slime_node_ime_clipboard_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("创建输入法/剪切板测试数据根目录失败");
        dir
    })
    .as_path()
}

/// 输入法模块的数据目录（`<data_root>/ime`），下载路由与初始化共用同一口径。
pub(crate) fn ime_module_dir() -> PathBuf {
    module_data_dir("ime")
}

/// 剪切板模块的数据目录（`<data_root>/clipboard`），下载路由与初始化共用同一口径。
pub(crate) fn clipboard_module_dir() -> PathBuf {
    module_data_dir("clipboard")
}

/// 输入法模块惰性初始化兜底（节点动作与 `/node/ime/dict` 路由共用）。
///
/// 模块内部虽有初始化锁，这里再加一层互斥做双重检查：并发首次调用时只会有
/// 一个线程真正执行 init，其余线程等锁后看到 `is_ready()` 直接返回。
pub(crate) fn ensure_ime_ready() -> Result<(), String> {
    if ime_module::api::is_ready() {
        return Ok(());
    }
    static INIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    if ime_module::api::is_ready() {
        return Ok(());
    }
    let dir = ime_module_dir();
    ime_module::api::init_with_ime_dir(&dir.to_string_lossy())
        .map_err(|e| format!("初始化输入法模块失败: {e}"))?;
    slime_logger::sw_info!("[ime] 节点输入法模块初始化: {}", dir.display());
    Ok(())
}

/// 剪切板模块惰性初始化兜底（节点动作与 `/node/clipboard/blob` 路由共用）。
pub(crate) fn ensure_clipboard_ready() -> Result<(), String> {
    if clipboard_module::api::is_ready() {
        return Ok(());
    }
    static INIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    if clipboard_module::api::is_ready() {
        return Ok(());
    }
    let dir = clipboard_module_dir();
    clipboard_module::api::init_with_clipboard_dir(&dir.to_string_lossy())
        .map_err(|e| format!("初始化剪切板模块失败: {e}"))?;
    slime_logger::sw_info!("[clipboard] 节点剪切板模块初始化: {}", dir.display());
    Ok(())
}
