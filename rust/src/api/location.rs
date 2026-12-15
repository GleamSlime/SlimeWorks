//! iOS 虚拟定位的 FFI 入口。
//!
//! 桌面端直接执行设备逻辑；移动端保留同名符号以满足 FRB 生成的统一分发，
//! 但不编译外部进程/SQLite 实现，也绝不尝试访问控制端手机本身的定位。

#[cfg(not(any(target_os = "android", target_os = "ios")))]
use lazy_static::lazy_static;
#[cfg(not(any(target_os = "android", target_os = "ios")))]
use std::path::PathBuf;

#[cfg(not(any(target_os = "android", target_os = "ios")))]
lazy_static! {
    static ref RUNTIME: location_module::runtime::LocationRuntime = {
        let data_dir = default_data_dir();
        // 桌面 App/开发环境可从进程环境提供；不把 Web Key 编译进客户端。
        location_module::runtime::configure_amap_web_key(std::env::var("AMAP_WEB_KEY").ok());
        location_module::runtime::LocationRuntime::initialize(data_dir)
            .expect("初始化虚拟定位数据库失败")
    };
}

#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn default_data_dir() -> PathBuf {
    #[cfg(target_os = "macos")]
    {
        let home = std::env::var("HOME").unwrap_or_default();
        PathBuf::from(home).join("Library/Application Support/com.slime.works")
    }
    #[cfg(target_os = "windows")]
    {
        let appdata = std::env::var("APPDATA").unwrap_or_default();
        PathBuf::from(appdata).join("slimeworks")
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let home = std::env::var("HOME").unwrap_or_default();
        PathBuf::from(home).join(".local/share/slimeworks")
    }
}

/// 所有定位能力共用一个 JSON 契约，和 Node `location_*` action 完全一致。
///
/// 这里是定位 FFI 的唯一出口：设备会话、usbmuxd 子进程与 SQLite 都在下面，
/// panic 不能穿过 FRB 胶水层，统一转成错误返回。
#[flutter_rust_bridge::frb(sync)]
pub fn location_invoke(action: String, params: String) -> Result<String, String> {
    crate::panic_boundary::guard_blocking("虚拟定位 FFI", || {
        location_invoke_inner(action, params)
    })?
}

fn location_invoke_inner(action: String, params: String) -> Result<String, String> {
    #[cfg(any(target_os = "android", target_os = "ios"))]
    {
        let _ = (action, params);
        return Err("REMOTE_NODE_REQUIRED: 移动控制端不能直接连接目标 iPhone，请在页面顶部选择已连接设备的桌面节点".to_string());
    }

    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    {
        let params: serde_json::Value = serde_json::from_str(&params)
            .map_err(|e| format!("定位参数不是合法 JSON: {e}"))?;
        if !params.is_object() {
            return Err("定位参数必须是 JSON 对象".to_string());
        }
        if action == "location_shutdown" {
            RUNTIME.shutdown_all();
            return Ok(r#"{"stopped":true}"#.to_string());
        }
        let result = RUNTIME.invoke(&action, params)?;
        serde_json::to_string(&result).map_err(|e| format!("序列化定位结果失败: {e}"))
    }
}

/// App 退出前调用；移动端为空操作。
#[flutter_rust_bridge::frb(sync)]
pub fn location_shutdown() {
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    RUNTIME.shutdown_all();
}
