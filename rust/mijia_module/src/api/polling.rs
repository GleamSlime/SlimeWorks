use std::time::Duration;

use slime_logger::{sw_info, sw_warn};

use super::*;
use crate::session;

/// 启动轮询；未登录时只保留采集开关，不创建会反复失败的后台任务。
pub(super) async fn start() -> Result<(), String> {
    let manager = get_manager()?;
    if manager.status.read().map(|s| s.polling).unwrap_or(false) {
        return Ok(());
    }
    let current_session = manager.session.read().map_err(|e| format!("{}", e))?.clone();
    if !MijiaManager::session_valid(&current_session) {
        if let Ok(mut status) = manager.status.write() {
            status.polling = false;
            if !status.logged_in {
                status.last_result = "尚未登录，登录成功后按采集开关自动恢复".to_string();
            }
        }
        return Ok(());
    }
    stop().await?;

    let mgr = manager.clone();
    // 任务建立即视为在轮询，避免首抓未完成时 UI 闪「未轮询」
    if let Ok(mut status) = manager.status.write() {
        status.polling = true;
    }
    let handle = tokio::spawn(async move {
        sw_info!("[mijia] 轮询已启动");
        loop {
            if let Ok(cfg) = mgr.config.read() {
                if !cfg.enabled {
                    sw_info!("[mijia] 配置已关闭，停止轮询");
                    break;
                }
            }
            if let Err(error) = mgr.fetch_all_inner().await {
                if session::is_expired_error(&error) {
                    sw_warn!("[mijia] 会话已失效，轮询停止；重新登录后自动恢复");
                    break;
                }
                sw_warn!("[mijia] 轮询抓取失败: {}", error);
            }
            let next_interval = mgr
                .config
                .read()
                .map(|cfg| Duration::from_secs(cfg.interval_secs.max(60)))
                .unwrap_or_else(|_| Duration::from_secs(300));
            tokio::time::sleep(next_interval).await;
        }
        if let Ok(mut status) = mgr.status.write() {
            status.polling = false;
        }
    });
    *manager.scheduler_handle.lock().await = Some(handle);
    Ok(())
}

/// 停止轮询并立即更新状态，供开关和登录恢复共用。
pub(super) async fn stop() -> Result<(), String> {
    let manager = get_manager()?;
    let mut handle = manager.scheduler_handle.lock().await;
    if let Some(handle) = handle.take() {
        handle.abort();
        sw_info!("[mijia] 轮询已停止");
    }
    if let Ok(mut status) = manager.status.write() {
        status.polling = false;
    }
    Ok(())
}
