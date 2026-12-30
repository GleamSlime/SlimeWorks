//! 会话自动续期与带重试的云端调用封装。
//!
//! serviceToken 过期时先用落库的 passToken 静默换新会话并重试原请求一次；
//! 只有 passToken 也失效才清空会话，要求用户重新扫码登录。

use serde_json::Value;
use slime_logger::{sw_info, sw_warn};

use crate::client::XiaomiCloudClient;
use crate::session;
use crate::storage;
use crate::types::{MijiaDevice, MijiaSession};

use super::MijiaManager;

impl MijiaManager {
    pub(super) fn session_valid(sess: &Option<MijiaSession>) -> bool {
        sess.as_ref()
            .map(|s| !s.service_token.is_empty() && !s.ssecurity.is_empty())
            .unwrap_or(false)
    }

    pub(super) fn mark_session_expired(&self) {
        sw_warn!("[mijia] 会话过期且无法自动续期，停止轮询并等待重新登录");
        if let Ok(mut sess) = self.session.write() {
            *sess = None;
        }
        if storage::is_ready() {
            if let Err(error) = storage::clear_session() {
                sw_warn!("[mijia] 清除失效会话失败: {}", error);
            }
        }
        if let Ok(mut s) = self.status.write() {
            s.logged_in = false;
            s.polling = false;
            s.session_saved = false;
            s.last_result = "会话过期，请重新登录小米账号".to_string();
        }
    }

    /// serviceToken 过期后使用 passToken 续期。并发调用时只续期一次，其余复用新会话。
    pub(super) async fn refresh_session_after_expired(
        &self,
        stale: &MijiaSession,
    ) -> Result<MijiaSession, String> {
        let _guard = self.session_refresh_lock.lock().await;
        let current = self.session.read().map_err(|e| format!("{}", e))?.clone();
        let Some(cur) = current else {
            self.mark_session_expired();
            return Err("SESSION_EXPIRED：米家会话不存在，请重新登录小米账号".to_string());
        };
        // 其他并发请求已经续期成功时直接复用，避免重复消耗 passToken。
        if cur.service_token != stale.service_token && Self::session_valid(&Some(cur.clone())) {
            return Ok(cur);
        }
        if cur.pass_token.is_empty() || cur.user_id.is_empty() {
            self.mark_session_expired();
            return Err(
                "SESSION_EXPIRED：会话已过期且没有可用的续期凭据，请重新扫码登录小米账号"
                    .to_string(),
            );
        }

        let client = XiaomiCloudClient::new();
        match client.refresh_session(&cur).await {
            Ok(next) => {
                if let Ok(mut sess) = self.session.write() {
                    *sess = Some(next.clone());
                }
                let persist = self.config.read().map(|c| c.persist).unwrap_or(false);
                let mut saved = false;
                if persist && storage::is_ready() {
                    match storage::save_session(&next) {
                        Ok(()) => saved = true,
                        Err(e) => sw_warn!("[mijia] 保存续期会话失败: {}", e),
                    }
                }
                if let Ok(mut st) = self.status.write() {
                    st.logged_in = true;
                    st.session_saved = saved || !persist;
                    st.last_result = "会话已自动续期".to_string();
                }
                self.push_log(true, "小米云会话已自动续期");
                sw_info!("[mijia] 使用 passToken 自动续期会话成功");
                Ok(next)
            }
            Err(e) if session::is_expired_error(&e) || e.contains("SESSION_EXPIRED") => {
                sw_warn!("[mijia] passToken 续期失效，需要重新登录: {}", e);
                self.mark_session_expired();
                Err("SESSION_EXPIRED：会话已过期且自动续期失败，请重新扫码登录小米账号".to_string())
            }
            Err(e) => {
                // 网络/服务端暂时异常时保留会话，等下一轮轮询或操作继续尝试续期。
                sw_warn!("[mijia] 会话自动续期暂时失败: {}", e);
                Err(format!("小米云会话续期失败（可稍后重试）: {}", e))
            }
        }
    }

    pub(super) async fn prop_get_with_refresh(
        &self,
        client: &XiaomiCloudClient,
        session: &MijiaSession,
        props: &[(String, u8, u8)],
    ) -> Result<Vec<Value>, String> {
        match client.prop_get(props, session).await {
            Ok(r) => Ok(r),
            Err(e) if session::is_expired_error(&e) => {
                let renewed = self.refresh_session_after_expired(session).await?;
                match client.prop_get(props, &renewed).await {
                    Ok(r) => Ok(r),
                    Err(e2) if session::is_expired_error(&e2) => {
                        self.mark_session_expired();
                        Err(
                            "SESSION_EXPIRED：会话续期后仍无法访问小米云，请重新登录小米账号"
                                .to_string(),
                        )
                    }
                    Err(e2) => Err(e2),
                }
            }
            Err(e) => Err(e),
        }
    }

    pub(super) async fn get_all_devices_with_refresh(
        &self,
        client: &XiaomiCloudClient,
        session: &MijiaSession,
    ) -> Result<Vec<MijiaDevice>, String> {
        match client.get_all_devices(session).await {
            Ok(d) => Ok(d),
            Err(e) if session::is_expired_error(&e) => {
                let renewed = self.refresh_session_after_expired(session).await?;
                match client.get_all_devices(&renewed).await {
                    Ok(d) => Ok(d),
                    Err(e2) if session::is_expired_error(&e2) => {
                        self.mark_session_expired();
                        Err(
                            "SESSION_EXPIRED：会话续期后仍无法读取设备列表，请重新登录小米账号"
                                .to_string(),
                        )
                    }
                    Err(e2) => Err(e2),
                }
            }
            Err(e) => Err(e),
        }
    }

    pub(super) async fn prop_set_with_refresh(
        &self,
        client: &XiaomiCloudClient,
        did: &str,
        siid: u8,
        piid: u8,
        value: Value,
        session: &MijiaSession,
    ) -> Result<(), String> {
        match client
            .prop_set(did, siid, piid, value.clone(), session)
            .await
        {
            Ok(()) => Ok(()),
            Err(e) if session::is_expired_error(&e) => {
                let renewed = self.refresh_session_after_expired(session).await?;
                match client.prop_set(did, siid, piid, value, &renewed).await {
                    Ok(()) => Ok(()),
                    Err(e2) if session::is_expired_error(&e2) => {
                        self.mark_session_expired();
                        Err(
                            "SESSION_EXPIRED：会话续期后仍无法控制设备，请重新登录小米账号"
                                .to_string(),
                        )
                    }
                    Err(e2) => Err(e2),
                }
            }
            Err(e) => Err(e),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::types::MijiaConfig;

    #[tokio::test]
    async fn missing_pass_token_marks_session_expired_instead_of_looping() {
        let mut config = MijiaConfig::default();
        config.persist = false;
        let manager = MijiaManager::new(config);
        let stale = MijiaSession {
            user_id: "10001".into(),
            service_token: "old-token".into(),
            ssecurity: "ss".into(),
            saved_at: 1,
            pass_token: String::new(),
            c_user_id: String::new(),
            device_id: String::new(),
        };
        *manager.session.write().unwrap() = Some(stale.clone());
        let err = manager
            .refresh_session_after_expired(&stale)
            .await
            .unwrap_err();
        assert!(err.contains("SESSION_EXPIRED"));
        assert!(manager.session.read().unwrap().is_none());
        let status = manager.status.read().unwrap();
        assert!(!status.logged_in);
        assert!(status.last_result.contains("重新登录"));
    }
}
