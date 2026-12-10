use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SessionPhase {
    Starting,
    Running,
    Updating,
    Stopping,
    Stopped,
    Error,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
pub struct SessionSnapshot {
    pub device_id: String,
    #[serde(skip)]
    pub udid: String,
    pub latitude: f64,
    pub longitude: f64,
    pub phase: SessionPhase,
    pub effective: bool,
    pub started_at: i64,
    pub updated_at: i64,
    pub last_error: Option<String>,
    /// 连续健康检查失败次数；进程退出由监督器单独处理。
    pub failures: u32,
}

impl SessionSnapshot {
    pub fn new(device_id: &str, udid: &str, latitude: f64, longitude: f64) -> Self {
        let now = chrono::Utc::now().timestamp_millis();
        Self {
            device_id: device_id.to_string(),
            udid: udid.to_string(),
            latitude,
            longitude,
            phase: SessionPhase::Starting,
            effective: false,
            started_at: now,
            updated_at: now,
            last_error: None,
            failures: 0,
        }
    }

    pub fn with_phase(&self, phase: SessionPhase) -> Self {
        let mut next = self.clone();
        next.phase = phase;
        next.effective = phase == SessionPhase::Running || phase == SessionPhase::Updating;
        next.updated_at = chrono::Utc::now().timestamp_millis();
        if next.effective {
            next.last_error = None;
            next.failures = 0;
        }
        next
    }

    pub fn with_error(&self, error: impl Into<String>) -> Self {
        let mut next = self.with_phase(SessionPhase::Error);
        next.effective = false;
        next.last_error = Some(error.into());
        next.failures = self.failures.saturating_add(1);
        next
    }
}
