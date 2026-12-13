pub mod bridge;
pub mod device;
pub mod external_backend;
pub mod history;
pub mod protocol;
pub mod session;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub mod map_search;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub mod runtime;

/// 首次枚举时两个后端都不可用；USB 与无线的安装方式不同，不能只提示 go-ios。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
pub fn missing_enumeration_tools_error() -> String {
    format!(
        "DEVICE_TOOLS_NOT_INSTALLED: USB 可安装 go-ios 组件；Wi-Fi 需由节点管理员自行安装 pymobiledevice3。{}",
        external_backend::INSTALL_GUIDE
    )
}
