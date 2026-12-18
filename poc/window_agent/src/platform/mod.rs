//! 平台后端选择；Windows/macOS 模块仅在对应平台编译。

use crate::mock::MockBackend;
use crate::traits::Backend;
use anyhow::{bail, Result};

#[cfg(windows)]
pub mod windows;
#[cfg(windows)]
pub mod windows_enum;
#[cfg(windows)]
pub mod windows_mf;
#[cfg(windows)]
pub mod windows_wgc;

#[cfg(target_os = "macos")]
pub mod macos;

/// 当前平台默认后端名。
pub fn default_backend_name() -> &'static str {
    #[cfg(windows)]
    {
        "windows"
    }
    #[cfg(target_os = "macos")]
    {
        "macos"
    }
    #[cfg(not(any(windows, target_os = "macos")))]
    {
        "mock"
    }
}

/// 按名称创建后端；不支持的平台后端给出明确错误，不静默回退。
pub fn make_backend(name: &str) -> Result<Box<dyn Backend>> {
    match name.to_ascii_lowercase().as_str() {
        "mock" => Ok(Box::new(MockBackend)),
        "auto" => make_backend(default_backend_name()),
        "windows" => make_windows_backend(),
        "macos" => make_macos_backend(),
        other => bail!(
            "unknown backend '{other}'; supported: mock, windows (Windows only), macos (macOS only)"
        ),
    }
}

#[cfg(windows)]
fn make_windows_backend() -> Result<Box<dyn Backend>> {
    Ok(Box::new(windows::WindowsBackend))
}

#[cfg(not(windows))]
fn make_windows_backend() -> Result<Box<dyn Backend>> {
    bail!("the Windows backend requires Windows (WGC + Media Foundation) and is not available on this platform")
}

#[cfg(target_os = "macos")]
fn make_macos_backend() -> Result<Box<dyn Backend>> {
    Ok(Box::new(macos::MacOsBackend))
}

#[cfg(not(target_os = "macos"))]
fn make_macos_backend() -> Result<Box<dyn Backend>> {
    bail!("the macOS backend requires macOS 12.3+ (ScreenCaptureKit + VideoToolbox helper) and is not available on this platform")
}
