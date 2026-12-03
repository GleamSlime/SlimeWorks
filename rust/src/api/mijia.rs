use flutter_rust_bridge::frb;

/// 米家模块 FFI 转发：本机（桌面+移动）直连小米云；节点侧走同名 action
/// 口令参数只在内存中转，Rust 侧不落盘、不进日志

#[frb(sync)]
pub fn mijia_init(config_json: String) -> Result<String, String> {
    mijia_module::api::mijia_init(config_json)
}

pub async fn mijia_login(username: String, password: String) -> Result<String, String> {
    mijia_module::api::mijia_login(username, password).await
}

/// 发起扫码登录，返回 {login_url, expires_in} JSON；确认动作由模块后台任务轮询
pub async fn mijia_qr_start() -> Result<String, String> {
    mijia_module::api::mijia_qr_start().await
}

/// 扫码状态查询：{status: none|pending|scanned|success|expired|error, message, login_url, expires_in}
#[frb(sync)]
pub fn mijia_qr_status() -> Result<String, String> {
    mijia_module::api::mijia_qr_status()
}

/// 取消在途扫码
#[frb(sync)]
pub fn mijia_qr_cancel() -> Result<(), String> {
    mijia_module::api::mijia_qr_cancel()
}

#[frb(sync)]
pub fn mijia_logout() -> Result<(), String> {
    mijia_module::api::mijia_logout()
}

pub async fn mijia_refresh_devices() -> Result<String, String> {
    mijia_module::api::mijia_refresh_devices().await
}

#[frb(sync)]
pub fn mijia_get_overviews() -> Result<String, String> {
    mijia_module::api::mijia_get_overviews()
}

pub async fn mijia_fetch_once() -> Result<String, String> {
    mijia_module::api::mijia_fetch_once().await
}

pub async fn mijia_start_polling() -> Result<(), String> {
    mijia_module::api::mijia_start_polling().await
}

pub async fn mijia_stop_polling() -> Result<(), String> {
    mijia_module::api::mijia_stop_polling().await
}

pub async fn mijia_set_switch(did: String, on: bool) -> Result<(), String> {
    mijia_module::api::mijia_set_switch(did, on).await
}

#[frb(sync)]
pub fn mijia_get_trend(did: String, range: String) -> Result<String, String> {
    mijia_module::api::mijia_get_trend(did, range)
}

#[frb(sync)]
pub fn mijia_get_energy_stats(did: String, preset: String, anchor: String) -> Result<String, String> {
    mijia_module::api::mijia_get_energy_stats(did, preset, anchor)
}

#[frb(sync)]
pub fn mijia_get_summary(did: String) -> Result<String, String> {
    mijia_module::api::mijia_get_summary(did)
}

#[frb(sync)]
pub fn mijia_update_config(config_json: String) -> Result<(), String> {
    mijia_module::api::mijia_update_config(config_json)
}

#[frb(sync)]
pub fn mijia_get_config() -> Result<String, String> {
    mijia_module::api::mijia_get_config()
}

#[frb(sync)]
pub fn mijia_set_enabled(enabled: bool) -> Result<(), String> {
    mijia_module::api::mijia_set_enabled(enabled)
}

#[frb(sync)]
pub fn mijia_get_status() -> Result<String, String> {
    mijia_module::api::mijia_get_status()
}

#[frb(sync)]
pub fn mijia_get_logs() -> Result<String, String> {
    mijia_module::api::mijia_get_logs()
}

#[frb(sync)]
pub fn mijia_clear_logs() -> Result<(), String> {
    mijia_module::api::mijia_clear_logs()
}
