use super::*;

impl LocationRuntime {
    pub(super) fn apply_wireless(
        &self,
        params: &Value,
        udid: &str,
        coordinate: crate::protocol::Coordinate,
    ) -> Result<Value, String> {
        let program = self.ensure_wireless_tool()?;
        let alias = self.alias_for_udid(udid)?;
        let mut previous_child = self
            .lock()?
            .sessions
            .remove(udid)
            .and_then(|session| session.child);
        if let Some(child) = previous_child.as_mut() {
            stop_child(child);
        }
        let (mut child, events) = external_backend::spawn_session(
            &program,
            udid,
            &coordinate.cli_latitude(),
            &coordinate.cli_longitude(),
        )?;
        let started = Instant::now();
        let mut diagnostic = String::new();
        let mut ready = false;
        while started.elapsed() < Duration::from_secs(90) {
            if let Ok(Some(status)) = child.try_wait() {
                stop_child(&mut child);
                let detail = redact_diagnostic(&diagnostic, 2000, Some(udid));
                slime_logger::sw_warn!(
                    "[location] 无线定位会话提前退出，status={status}，输出={detail}"
                );
                return Err(
                    "WIRELESS_SESSION_FAILED: 无线定位连接失败，请确认手机解锁、与节点同一 Wi-Fi，并已完成首次配对"
                        .to_string(),
                );
            }
            match events.recv_timeout(Duration::from_millis(200)) {
                Ok(external_backend::SessionEvent::Ready) => {
                    ready = true;
                    break;
                }
                Ok(external_backend::SessionEvent::Output(line)) => {
                    if diagnostic.len() < 4000 {
                        diagnostic.push_str(&line);
                        diagnostic.push('\n');
                    }
                }
                Ok(external_backend::SessionEvent::Exited(_)) => break,
                Err(std::sync::mpsc::RecvTimeoutError::Timeout) => {}
                Err(std::sync::mpsc::RecvTimeoutError::Disconnected) => break,
            }
        }
        if !ready {
            stop_child(&mut child);
            let detail = redact_diagnostic(&diagnostic, 2000, Some(udid));
            slime_logger::sw_warn!("[location] 无线定位会话就绪超时，输出={detail}");
            return Err(
                "WIRELESS_SESSION_TIMEOUT: 等待无线定位会话就绪超时，请确认同一 Wi-Fi 后重试"
                    .to_string(),
            );
        }
        let now = chrono::Utc::now().timestamp_millis();
        let mut snapshot =
            SessionSnapshot::new(&alias, udid, coordinate.latitude, coordinate.longitude)
                .with_phase(SessionPhase::Running);
        snapshot.started_at = now;
        let session = ChildSession {
            snapshot: snapshot.clone(),
            child: Some(child),
            backend: DeviceBackend::ExternalWireless,
        };
        {
            let mut inner = self.lock()?;
            inner.sessions.insert(udid.to_string(), session);
            let name = optional_string_param(params, "name");
            let address = optional_string_param(params, "address");
            let favorite = params["favorite"].as_bool().unwrap_or(false);
            inner
                .history
                .record_apply(SavePlaceInput {
                    name,
                    address,
                    latitude: coordinate.latitude,
                    longitude: coordinate.longitude,
                    favorite,
                })
                .map_err(|e| format!("保存定位历史失败: {e}"))?;
        }
        Ok(json!({
            "session": public_snapshot(&snapshot),
            "backend": "pymobiledevice3",
            "message": "无线定位会话已启动；请在目标 iPhone 的地图 App 中确认"
        }))
    }
}
