use std::collections::HashMap;
use std::sync::{Arc, RwLock};
use std::time::Duration;

use chrono::{Datelike, Local, TimeZone};
use flutter_rust_bridge::frb;
use serde_json::{json, Value};
use slime_logger::{sw_info, sw_warn};
use tokio::sync::Mutex as TokioMutex;
use tokio::task::JoinHandle;

use crate::aggregator;
use crate::client::{self, props_for_model, QrPollOutcome, XiaomiCloudClient};
use crate::storage;
use crate::types::*;

static MANAGER: RwLock<Option<Arc<MijiaManager>>> = RwLock::new(None);

/// 采样保留期：年视图要 365 天，留一个月余量
const RETENTION_SECS: i64 = 400 * 86_400;

/// 设备快照在 KV 表里的键
const DEVICES_KV_KEY: &str = "devices_snapshot";

/// 二维码有效期：小米侧 loginUrl 约 5 分钟失效，超时后必须重新发起
const QR_TTL_SECS: i64 = 300;

/// 扫码登录状态机（loginUrl 本身不是凭据；换到的令牌直接进 session，不落这里）
#[derive(Debug, Clone)]
struct MijiaQrState {
    /// none / pending / scanned / success / expired / error
    status: String,
    login_url: String,
    message: String,
    /// 过期判定用的绝对时间（epoch 秒）
    deadline: i64,
}

impl Default for MijiaQrState {
    fn default() -> Self {
        Self { status: "none".to_string(), login_url: String::new(), message: String::new(), deadline: 0 }
    }
}

/// 将云端原始属性写入采样；功率/电量/电流的型号系数只能在这里应用一次。
fn apply_property_value(sample: &mut MijiaSample, key: &str, value: f64, factor: f64) {
    match key {
        "switch" => sample.switch_on = value != 0.0,
        "power" => sample.power_w = value * factor,
        "cum" => sample.cumulative_kwh = value * factor,
        "today" => sample.today_kwh = value * factor,
        "voltage" => sample.voltage = value,
        "current" => sample.current_a = value * factor,
        "temp" => sample.temperature = value,
        _ => {}
    }
}

fn get_manager() -> Result<Arc<MijiaManager>, String> {
    MANAGER
        .read()
        .map_err(|e| format!("读取米家管理器锁失败: {}", e))?
        .clone()
        .ok_or("米家模块未初始化".to_string())
}

/// 米家核心管理器：登录会话、设备清单、轮询采样、统计出口
struct MijiaManager {
    config: RwLock<MijiaConfig>,
    /// 口令只进内存：绝不写入 SQLite、SharedPreferences 或日志
    password: RwLock<Option<String>>,
    session: RwLock<Option<MijiaSession>>,
    devices: RwLock<Vec<MijiaDevice>>,
    /// did → 最新一次采样（内存缓存，重启后由 DB 回填）
    latest: RwLock<HashMap<String, MijiaSample>>,
    logs: RwLock<Vec<MijiaFetchLog>>,
    status: RwLock<MijiaStatus>,
    scheduler_handle: TokioMutex<Option<JoinHandle<()>>>,
    /// 扫码登录状态与后台轮询任务句柄
    qr: RwLock<MijiaQrState>,
    qr_handle: std::sync::Mutex<Option<JoinHandle<()>>>,
}

impl MijiaManager {
    fn new(config: MijiaConfig) -> Self {
        let status = MijiaStatus {
            enabled: config.enabled,
            username: config.username.clone(),
            interval_secs: config.interval_secs,
            ..Default::default()
        };
        Self {
            config: RwLock::new(config),
            password: RwLock::new(None),
            session: RwLock::new(None),
            devices: RwLock::new(Vec::new()),
            latest: RwLock::new(HashMap::new()),
            logs: RwLock::new(Vec::new()),
            status: RwLock::new(status),
            scheduler_handle: TokioMutex::new(None),
            qr: RwLock::new(MijiaQrState::default()),
            qr_handle: std::sync::Mutex::new(None),
        }
    }

    /// 停掉在途扫码任务并把状态复位（只影响进行中的 pending/scanned）
    fn cancel_qr_task(&self, message: &str) {
        if let Ok(mut h) = self.qr_handle.lock() {
            if let Some(handle) = h.take() {
                handle.abort();
            }
        }
        if let Ok(mut q) = self.qr.write() {
            if q.status == "pending" || q.status == "scanned" {
                *q = MijiaQrState { message: message.to_string(), ..Default::default() };
            }
        }
    }

    fn push_log(&self, success: bool, message: &str) {
        if let Ok(mut logs) = self.logs.write() {
            logs.push(MijiaFetchLog {
                timestamp: Local::now().format("%Y-%m-%d %H:%M:%S").to_string(),
                success,
                message: message.to_string(),
            });
            let split = logs.len().saturating_sub(200);
            if split > 0 {
                logs.drain(0..split);
            }
        }
    }

    fn session_valid(sess: &Option<MijiaSession>) -> bool {
        sess.as_ref()
            .map(|s| !s.service_token.is_empty() && !s.ssecurity.is_empty())
            .unwrap_or(false)
    }

    /// 抓取全部已支持设备的属性并落一条采样
    async fn fetch_all_inner(&self) -> Result<String, String> {
        let session = self.session.read().map_err(|e| format!("{}", e))?.clone();
        if !Self::session_valid(&session) {
            return Err("米家未登录，请先在设置中登录小米账号".to_string());
        }
        let session = session.unwrap();
        let devices = self.devices.read().map_err(|e| format!("{}", e))?.clone();
        let supported: Vec<&MijiaDevice> = devices.iter().filter(|d| d.supported).collect();
        if supported.is_empty() {
            return Err("没有已支持的插座设备，请先刷新设备列表".to_string());
        }

        let client = XiaomiCloudClient::new();
        let mut props: Vec<(String, u8, u8)> = Vec::new();
        let mut meta: Vec<(&MijiaDevice, Vec<(u8, u8, &'static str, f64)>)> = Vec::new();
        for d in &supported {
            let Some(p) = props_for_model(&d.model) else {
                continue;
            };
            let mut fields: Vec<(u8, u8, &'static str, f64)> = Vec::new();
            let mut add = |coord: Option<(u8, u8)>, key: &'static str, factor: f64| {
                if let Some((siid, piid)) = coord {
                    props.push((d.did.clone(), siid, piid));
                    fields.push((siid, piid, key, factor));
                }
            };
            add(p.switch, "switch", 1.0);
            add(p.power, "power", p.power_factor);
            add(p.energy_cum, "cum", p.energy_cum_factor);
            add(p.energy_today, "today", p.energy_today_factor);
            add(p.voltage, "voltage", 1.0);
            add(p.current, "current", p.current_factor);
            add(p.temperature, "temp", 1.0);
            meta.push((d, fields));
        }

        let results = match client.prop_get(&props, &session).await {
            Ok(r) => r,
            Err(e) => {
                if client::is_session_expired_error(&e) {
                    self.mark_session_expired();
                }
                self.push_log(false, &e);
                return Err(e);
            }
        };

        // (did, siid, piid) → value 索引
        let mut value_map: HashMap<(String, u8, u8), f64> = HashMap::new();
        for item in &results {
            let code = item.get("code").and_then(|v| v.as_i64()).unwrap_or(0);
            if code != 0 {
                continue;
            }
            let did = item.get("did").and_then(|v| v.as_str()).unwrap_or_default().to_string();
            let siid = item.get("siid").and_then(|v| v.as_u64()).unwrap_or(0) as u8;
            let piid = item.get("piid").and_then(|v| v.as_u64()).unwrap_or(0) as u8;
            let value = match item.get("value") {
                Some(serde_json::Value::Bool(b)) => *b as i64 as f64,
                Some(serde_json::Value::Number(n)) => n.as_f64().unwrap_or(0.0),
                Some(serde_json::Value::String(s)) => s.parse::<f64>().unwrap_or(0.0),
                _ => continue,
            };
            value_map.insert((did, siid, piid), value);
        }

        let now = Local::now().timestamp();
        let ts = now - (now % 60);
        let persist = self.config.read().map(|c| c.persist).unwrap_or(false);
        let mut ok_count = 0usize;
        let mut summary_parts = Vec::new();

        for (d, fields) in meta {
            let mut sample = MijiaSample {
                timestamp: ts,
                power_w: -1.0,
                cumulative_kwh: -1.0,
                today_kwh: -1.0,
                voltage: -1.0,
                current_a: -1.0,
                temperature: -1.0,
                switch_on: false,
            };
            for (siid, piid, key, factor) in fields {
                if let Some(v) = value_map.get(&(d.did.clone(), siid, piid)) {
                    apply_property_value(&mut sample, key, *v, factor);
                }
            }
            // 一个有效读数都没有就当失败，避免写一条全 -1 的污染采样
            if sample.power_w < 0.0 && sample.cumulative_kwh < 0.0 && sample.today_kwh < 0.0 {
                sw_warn!("[mijia] 设备 {} 无有效读数", d.did);
                continue;
            }
            ok_count += 1;
            summary_parts.push(format!("{} {:.0}W", d.name, sample.power_w.max(0.0)));
            if let Ok(mut latest) = self.latest.write() {
                latest.insert(d.did.clone(), sample.clone());
            }
            if persist && storage::is_ready() {
                if let Err(e) = storage::insert_sample(&d.did, &sample) {
                    // 持久化失败必须可见，否则 UI 显示已采样、重启后数据消失
                    sw_warn!("[mijia] 持久化采样失败 {}: {}", d.did, e);
                } else if let Err(e) = storage::purge_samples_before(&d.did, ts - RETENTION_SECS) {
                    sw_warn!("[mijia] 清理过期采样失败: {}", e);
                }
            }
        }

        if ok_count == 0 {
            let msg = "所有设备均无有效读数".to_string();
            self.push_log(false, &msg);
            if let Ok(mut s) = self.status.write() {
                s.last_fetch = Local::now().format("%Y-%m-%d %H:%M:%S").to_string();
                s.last_result = msg.clone();
            }
            return Err(msg);
        }

        let msg = format!("抓取成功: {}", summary_parts.join(", "));
        self.push_log(true, &msg);
        if let Ok(mut s) = self.status.write() {
            s.last_fetch = Local::now().format("%Y-%m-%d %H:%M:%S").to_string();
            s.last_result = msg.clone();
            s.logged_in = true;
        }
        Ok(msg)
    }

    fn mark_session_expired(&self) {
        sw_warn!("[mijia] 会话过期，停止本轮轮询并等待重新登录");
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
            s.last_result = "会话过期，请重新登录小米账号".to_string();
        }
    }

    /// 从库里回填某设备最新采样（进程重启后内存缓存是空的）
    fn hydrate_latest(&self, did: &str) -> Option<MijiaSample> {
        if !storage::is_ready() {
            return None;
        }
        let samples = storage::get_samples_window(did, 3 * 86_400).ok()?;
        samples.last().cloned()
    }
}

// ── 对外 FFI 接口 ─────────────────────────────────────────────────────────────

/// 初始化模块（可从持久化会话/设备快照恢复）
pub fn mijia_init(config_json: String) -> Result<String, String> {
    let config: MijiaConfig =
        serde_json::from_str(&config_json).map_err(|e| format!("解析米家配置失败: {}", e))?;
    let persist = config.persist;
    let db_path = config.db_path.clone();

    if persist && !db_path.is_empty() {
        storage::init_db(&db_path).map_err(|e| format!("初始化米家数据库失败: {}", e))?;
    }

    let manager = Arc::new(MijiaManager::new(config));
    if persist && storage::is_ready() {
        if let Ok(Some(sess)) = storage::load_session() {
            if let Ok(mut s) = manager.session.write() {
                *s = Some(sess);
            }
            if let Ok(mut st) = manager.status.write() {
                st.logged_in = true;
                st.session_saved = true;
            }
        }
        if let Ok(Some(devices_json)) = storage::kv_get(DEVICES_KV_KEY) {
            if let Ok(devices) = serde_json::from_str::<Vec<MijiaDevice>>(&devices_json) {
                let supported = devices.iter().filter(|d| d.supported).count();
                if let Ok(mut d) = manager.devices.write() {
                    *d = devices;
                }
                if let Ok(mut st) = manager.status.write() {
                    st.device_count = manager.devices.read().map(|v| v.len()).unwrap_or(0);
                    st.supported_count = supported;
                }
            }
        }
    }

    *MANAGER.write().map_err(|e| format!("{}", e))? = Some(manager);
    sw_info!("[mijia] 模块初始化完成 (persist={})", persist);
    Ok("米家模块初始化完成".to_string())
}

/// 账密登录（口令仅存内存；成功后会话令牌落库）
pub async fn mijia_login(username: String, password: String) -> Result<String, String> {
    let manager = get_manager()?;
    if username.trim().is_empty() {
        return Err("小米账号不能为空".to_string());
    }
    let client = XiaomiCloudClient::new();
    let session = match client.login(username.trim(), &password).await {
        Ok(s) => s,
        Err(e) => {
            manager.push_log(false, &e);
            return Err(e);
        }
    };

    let user_id = session.user_id.clone();
    if let Ok(mut s) = manager.session.write() {
        *s = Some(session.clone());
    }
    // 口令只留在内存字段，供会话过期后自动/手动重登，绝不落库或写日志
    if let Ok(mut p) = manager.password.write() {
        *p = Some(password);
    }
    if manager.config.read().map(|c| c.persist).unwrap_or(false) && storage::is_ready() {
        storage::save_session(&session).map_err(|e| format!("保存米家会话失败: {}", e))?;
    }
    if let Ok(mut st) = manager.status.write() {
        st.logged_in = true;
        st.session_saved = true;
        st.username = username.trim().to_string();
        st.last_result = "登录成功".to_string();
    }
    manager.push_log(true, "小米云登录成功");
    if manager.config.read().map(|cfg| cfg.enabled).unwrap_or(false) {
        if let Err(error) = mijia_start_polling().await {
            sw_warn!("[mijia] 登录后恢复轮询失败: {}", error);
        }
    }
    Ok(user_id)
}

/// 退出登录：清内存会话与库中令牌
pub fn mijia_logout() -> Result<(), String> {
    let manager = get_manager()?;
    // 退出时若还有在途扫码，必须停掉，否则后台任务会在退出后把会话写回来
    manager.cancel_qr_task("已取消扫码登录");
    if let Ok(mut s) = manager.session.write() {
        *s = None;
    }
    if let Ok(mut p) = manager.password.write() {
        *p = None;
    }
    if storage::is_ready() {
        let _ = storage::clear_session();
    }
    if let Ok(mut st) = manager.status.write() {
        st.logged_in = false;
        st.session_saved = false;
        st.last_result = "已退出登录".to_string();
    }
    Ok(())
}

/// 拉取设备列表（家庭顺序 = 米家 App 排序），并缓存快照
pub async fn mijia_refresh_devices() -> Result<String, String> {
    let manager = get_manager()?;
    let session = manager.session.read().map_err(|e| format!("{}", e))?.clone();
    if !MijiaManager::session_valid(&session) {
        return Err("米家未登录".to_string());
    }
    let client = XiaomiCloudClient::new();
    let devices = match client.get_all_devices(&session.unwrap()).await {
        Ok(d) => d,
        Err(e) => {
            if e == "SESSION_EXPIRED" {
                manager.mark_session_expired();
            }
            return Err(e);
        }
    };
    let supported = devices.iter().filter(|d| d.supported).count();
    let json = serde_json::to_string(&devices).map_err(|e| format!("序列化设备列表失败: {}", e))?;
    if let Ok(mut d) = manager.devices.write() {
        *d = devices.clone();
    }
    if manager.config.read().map(|c| c.persist).unwrap_or(false) && storage::is_ready() {
        storage::kv_set(DEVICES_KV_KEY, &json).map_err(|e| format!("保存设备快照失败: {}", e))?;
    }
    if let Ok(mut st) = manager.status.write() {
        st.device_count = devices.len();
        st.supported_count = supported;
    }
    sw_info!("[mijia] 设备列表刷新: 共{}台, 支持{}台", devices.len(), supported);
    Ok(json)
}

/// 设备列表 + 每台最新采样（UI 卡片用，未登录/无缓存时返回快照）
pub fn mijia_get_overviews() -> Result<String, String> {
    let manager = get_manager()?;
    let devices = manager.devices.read().map_err(|e| format!("{}", e))?.clone();
    let latest = manager.latest.read().map_err(|e| format!("{}", e))?.clone();
    let overviews: Vec<MijiaDeviceOverview> = devices
        .into_iter()
        .map(|d| {
            let sample = latest
                .get(&d.did)
                .cloned()
                .or_else(|| manager.hydrate_latest(&d.did));
            MijiaDeviceOverview {
                device: d,
                latest: sample,
            }
        })
        .collect();
    serde_json::to_string(&overviews).map_err(|e| format!("序列化设备概览失败: {}", e))
}

/// 手动抓取一轮全部支持的插座
pub async fn mijia_fetch_once() -> Result<String, String> {
    let manager = get_manager()?;
    manager.fetch_all_inner().await
}

/// 启动轮询（默认 5 分钟，最少 60 秒）
pub async fn mijia_start_polling() -> Result<(), String> {
    let manager = get_manager()?;
    if manager.status.read().map(|s| s.polling).unwrap_or(false) {
        return Ok(());
    }
    let session = manager.session.read().map_err(|e| format!("{}", e))?.clone();
    if !MijiaManager::session_valid(&session) {
        if let Ok(mut status) = manager.status.write() {
            status.polling = false;
            if !status.logged_in {
                status.last_result = "尚未登录，登录成功后按采集开关自动恢复".to_string();
            }
        }
        return Ok(());
    }
    mijia_stop_polling().await?;
    let interval_secs = manager.config.read().map_err(|e| format!("{}", e))?.interval_secs;

    let mgr = manager.clone();
    // 任务建立即视为在轮询，避免首抓未完成时 UI 闪「未轮询」
    if let Ok(mut s) = manager.status.write() {
        s.polling = true;
    }
    let handle = tokio::spawn(async move {
        sw_info!("[mijia] 轮询已启动，间隔{}秒", interval_secs);
        loop {
            if let Ok(cfg) = mgr.config.read() {
                if !cfg.enabled {
                    sw_info!("[mijia] 配置已关闭，停止轮询");
                    break;
                }
            }
            if let Err(e) = mgr.fetch_all_inner().await {
                if client::is_session_expired_error(&e) {
                    sw_warn!("[mijia] 会话已失效，轮询停止；重新登录后自动恢复");
                    break;
                }
                sw_warn!("[mijia] 轮询抓取失败: {}", e);
            }
            let next_interval = mgr
                .config
                .read()
                .map(|cfg| Duration::from_secs(cfg.interval_secs.max(60)))
                .unwrap_or_else(|_| Duration::from_secs(300));
            tokio::time::sleep(next_interval).await;
        }
        if let Ok(mut s) = mgr.status.write() {
            s.polling = false;
        }
    });
    *manager.scheduler_handle.lock().await = Some(handle);
    Ok(())
}

/// 停止轮询
pub async fn mijia_stop_polling() -> Result<(), String> {
    let manager = get_manager()?;
    let mut h = manager.scheduler_handle.lock().await;
    if let Some(handle) = h.take() {
        handle.abort();
        sw_info!("[mijia] 轮询已停止");
    }
    if let Ok(mut s) = manager.status.write() {
        s.polling = false;
    }
    Ok(())
}

/// 开关控制（走 miotspec/prop/set）
pub async fn mijia_set_switch(did: String, on: bool) -> Result<(), String> {
    let manager = get_manager()?;
    let session = manager.session.read().map_err(|e| format!("{}", e))?.clone();
    if !MijiaManager::session_valid(&session) {
        return Err("米家未登录".to_string());
    }
    let device = manager
        .devices
        .read()
        .map_err(|e| format!("{}", e))?
        .iter()
        .find(|d| d.did == did)
        .cloned()
        .ok_or_else(|| format!("设备 {} 不在列表中", did))?;
    let props = props_for_model(&device.model).ok_or("该型号不支持开关控制")?;
    let (siid, piid) = props.switch.ok_or("该型号无开关属性")?;
    let client = XiaomiCloudClient::new();
    client.prop_set(&did, siid, piid, json!(on), &session.unwrap()).await?;
    // 成功后同步内存里的开关态，UI 立刻反馈，不用等下轮轮询
    if let Ok(mut latest) = manager.latest.write() {
        if let Some(s) = latest.get_mut(&did) {
            s.switch_on = on;
        }
    }
    sw_info!("[mijia] 开关控制: {} -> {}", device.name, on);
    Ok(())
}

/// 功率趋势图数据
pub fn mijia_get_trend(did: String, range: String) -> Result<String, String> {
    let manager = get_manager()?;
    let (range_secs, _, _) = aggregator::trend_range_config(&range);
    let samples = load_window(&manager, &did, range_secs);
    let buckets = aggregator::aggregate_trend(&samples, &range);
    serde_json::to_string(&buckets).map_err(|e| format!("序列化趋势数据失败: {}", e))
}

/// 用电量统计（preset: day/week/month/year，anchor 可空）
pub fn mijia_get_energy_stats(did: String, preset: String, anchor: String) -> Result<String, String> {
    let manager = get_manager()?;
    let (from, to) = preset_bounds(&preset, &anchor)?;
    let samples = if storage::is_ready() && manager.config.read().map(|c| c.persist).unwrap_or(false) {
        // get_samples_range 自带 from 之前的基准行，供首段差值/积分兜底
        storage::get_samples_range(&did, from, to).map_err(|e| format!("读取采样失败: {}", e))?
    } else {
        let cache = manager.latest.read().map_err(|e| format!("{}", e))?;
        cache.get(&did).into_iter().cloned().collect()
    };
    let mut stats = aggregator::energy_stats(&samples, &preset, if anchor.is_empty() { None } else { Some(&anchor) });
    stats.did = did;
    serde_json::to_string(&stats).map_err(|e| format!("序列化统计失败: {}", e))
}

fn preset_bounds(preset: &str, anchor: &str) -> Result<(i64, i64), String> {
    let now = Local::now();
    let a = if anchor.is_empty() {
        now.format("%Y-%m-%d").to_string()
    } else {
        anchor.to_string()
    };
    let midnight = |date_str: &str| -> i64 {
        let mut it = date_str.split('-');
        let y: i32 = it.next().and_then(|s| s.parse().ok()).unwrap_or(now.year());
        let m: u32 = it.next().and_then(|s| s.parse().ok()).unwrap_or(now.month());
        let d: u32 = it.next().and_then(|s| s.parse().ok()).unwrap_or(1);
        Local
            .with_ymd_and_hms(y, m, d, 0, 0, 0)
            .single()
            .map(|dt| dt.timestamp())
            .unwrap_or(now.timestamp())
    };
    Ok(match preset {
        "week" => {
            let start = midnight(&a);
            let wd = Local
                .timestamp_opt(start, 0)
                .single()
                .map(|dt| dt.weekday().num_days_from_monday() as i64)
                .unwrap_or(0);
            (start - wd * 86_400, start - wd * 86_400 + 7 * 86_400)
        }
        "month" => {
            let y: i32 = a.get(..4).and_then(|s| s.parse().ok()).unwrap_or(now.year());
            let m: u32 = a.get(5..7).and_then(|s| s.parse().ok()).unwrap_or(now.month());
            let start = midnight(&format!("{:04}-{:02}-01", y, m));
            let days = if m == 12 {
                midnight(&format!("{:04}-01-01", y + 1)) - start
            } else {
                midnight(&format!("{:04}-{:02}-01", y, m + 1)) - start
            } / 86_400;
            (start, start + days * 86_400)
        }
        "year" => {
            let y: i32 = a.get(..4).and_then(|s| s.parse().ok()).unwrap_or(now.year());
            let start = midnight(&format!("{:04}-01-01", y));
            (start, midnight(&format!("{:04}-01-01", y + 1)))
        }
        _ => (midnight(&a), midnight(&a) + 86_400),
    })
}

/// 统计卡片（近 7/30/365 天 + 今日/昨日）
pub fn mijia_get_summary(did: String) -> Result<String, String> {
    let manager = get_manager()?;
    let samples = load_window(&manager, &did, 365 * 86_400 + RETENTION_SECS);
    let mut summary = aggregator::compute_summary(&samples);
    summary.did = did;
    serde_json::to_string(&summary).map_err(|e| format!("序列化汇总失败: {}", e))
}

/// 取窗口采样：持久化走库，否则退回内存最新一条
fn load_window(manager: &Arc<MijiaManager>, did: &str, range_secs: i64) -> Vec<MijiaSample> {
    let persist = manager.config.read().map(|c| c.persist).unwrap_or(false);
    if persist && storage::is_ready() {
        match storage::get_samples_window(did, range_secs) {
            Ok(s) => s,
            Err(e) => {
                sw_warn!("[mijia] 读取采样窗口失败: {}", e);
                fallback_latest(manager, did)
            }
        }
    } else {
        fallback_latest(manager, did)
    }
}

fn fallback_latest(manager: &Arc<MijiaManager>, did: &str) -> Vec<MijiaSample> {
    let cache = manager.latest.read();
    match cache.as_ref().ok().and_then(|m| m.get(did)).cloned() {
        Some(s) => vec![s],
        None => Vec::new(),
    }
}

/// 更新配置（不含口令）
pub fn mijia_update_config(config_json: String) -> Result<(), String> {
    let manager = get_manager()?;
    let config: MijiaConfig =
        serde_json::from_str(&config_json).map_err(|e| format!("解析配置失败: {}", e))?;
    if config.persist && !config.db_path.is_empty() && !storage::is_ready() {
        storage::init_db(&config.db_path).map_err(|e| format!("初始化数据库失败: {}", e))?;
    }
    let enabled = config.enabled;
    let username = config.username.clone();
    let interval = config.interval_secs;
    *manager.config.write().map_err(|e| format!("{}", e))? = config;
    if let Ok(mut st) = manager.status.write() {
        st.enabled = enabled;
        st.username = username;
        st.interval_secs = interval;
    }
    Ok(())
}

pub fn mijia_get_config() -> Result<String, String> {
    let manager = get_manager()?;
    let config = manager.config.read().map_err(|e| format!("{}", e))?.clone();
    serde_json::to_string(&config).map_err(|e| format!("序列化配置失败: {}", e))
}

pub fn mijia_set_enabled(enabled: bool) -> Result<(), String> {
    let manager = get_manager()?;
    manager.config.write().map_err(|e| format!("{}", e))?.enabled = enabled;
    manager.status.write().map_err(|e| format!("{}", e))?.enabled = enabled;
    sw_info!("[mijia] 开关: {}", enabled);
    Ok(())
}

pub fn mijia_get_status() -> Result<String, String> {
    let manager = get_manager()?;
    let mut status = manager.status.read().map_err(|e| format!("{}", e))?.clone();
    status.logged_in = MijiaManager::session_valid(
        &manager.session.read().map(|g| g.clone()).ok().flatten(),
    );
    status.session_saved = storage::is_ready() && matches!(storage::load_session(), Ok(Some(_)));
    serde_json::to_string(&status).map_err(|e| format!("序列化状态失败: {}", e))
}

/// Widget 只读快照的数据部分。设备目录保留云端顺序；Top 图只取今日电量为正的前 5 台。
/// 返回值第一项是顶层 state，第二项是 data。
#[doc(hidden)]
#[frb(ignore)]
pub fn build_mijia_widget_data(
    devices: &[MijiaDevice],
    logged_in: bool,
    did: &str,
    samples_by_did: &HashMap<String, Vec<MijiaSample>>,
    trend: Value,
) -> (&'static str, Value) {
    build_mijia_widget_data_at(
        devices,
        logged_in,
        did,
        samples_by_did,
        trend,
        chrono::Local::now().timestamp(),
    )
}

/// 当前功率只接受 30 分钟内的采样；历史电量/趋势仍使用完整样本窗口。
const CURRENT_POWER_MAX_AGE_SECS: i64 = 30 * 60;

#[doc(hidden)]
#[frb(ignore)]
pub fn build_mijia_widget_data_at(
    devices: &[MijiaDevice],
    logged_in: bool,
    did: &str,
    samples_by_did: &HashMap<String, Vec<MijiaSample>>,
    trend: Value,
    now_ts: i64,
) -> (&'static str, Value) {
    let selected_index = if did.is_empty() {
        None
    } else {
        match devices.iter().position(|d| d.did == did && d.supported) {
            Some(index) => Some(index),
            None => {
                return (
                    "device_unavailable",
                    json!({
                        "scope": "device",
                        "logged_in": logged_in,
                        "supported_device_count": 0,
                        "sampled_device_count": 0,
                        "no_data_device_count": 0,
                        "current_power_w": Value::Null,
                        "current_power_complete": Value::Null,
                        "stale_power_device_count": 0,
                        "today_kwh": Value::Null,
                        "today_on_seconds": Value::Null,
                        "last_sample_at": Value::Null,
                        "devices": [],
                        "top_devices": [],
                        "trend": [],
                        "selected_device": Value::Null,
                    }),
                );
            }
        }
    };

    struct Row {
        did: String,
        supports_power: bool,
        today_kwh: f64,
        today_on_seconds: i64,
        current_power_w: Option<f64>,
        last_power_w: Option<f64>,
        power_stale: bool,
        last_sample_at: Option<i64>,
        has_sample: bool,
        value: Value,
    }

    let supported: Vec<&MijiaDevice> = devices.iter().filter(|d| d.supported).collect();
    let mut rows = Vec::with_capacity(supported.len());
    for device in supported {
        let samples = samples_by_did
            .get(&device.did)
            .map(Vec::as_slice)
            .unwrap_or(&[]);
        let latest = samples.last();
        let supports_power = props_for_model(&device.model)
            .and_then(|props| props.power)
            .is_some();
        let last_power_w = latest
            .map(|sample| sample.power_w)
            .filter(|power| *power >= 0.0);
        let last_sample_at = latest.map(|sample| sample.timestamp);
        // 没有有效功率字段不等于“过期”；只有确实读到过功率但采样超时才计数。
        let power_stale = supports_power
            && last_power_w.is_some_and(|_| {
                last_sample_at.is_none_or(|timestamp| {
                    now_ts.saturating_sub(timestamp) > CURRENT_POWER_MAX_AGE_SECS
                })
            });
        let current_power_w = if power_stale { None } else { last_power_w };
        let stats = aggregator::energy_stats(samples, "day", None);
        let value = json!({
            "did": device.did,
            "name": device.name,
            "model": device.model,
            "supports_power": supports_power,
            "current_power_w": current_power_w,
            "last_power_w": last_power_w,
            "power_stale": power_stale,
            "today_kwh": stats.total_kwh,
            "today_on_seconds": stats.on_seconds,
            "has_sample": latest.is_some(),
            "last_sample_at": last_sample_at,
        });
        rows.push(Row {
            did: device.did.clone(),
            supports_power,
            today_kwh: stats.total_kwh,
            today_on_seconds: stats.on_seconds,
            current_power_w,
            last_power_w,
            power_stale,
            last_sample_at,
            has_sample: latest.is_some(),
            value,
        });
    }

    // 顶层指标在单设备范围只汇总所选设备；目录计数始终对应完整 supported 目录。
    let aggregate_rows: Vec<&Row> = match selected_index {
        Some(index) => rows
            .iter()
            .filter(|row| row.did == devices[index].did)
            .collect(),
        None => rows.iter().collect(),
    };
    // 只有新鲜功率才计入“当前功率”；全部过期/未知时返回 null，而不是 0。
    // 今日电量仍按各自完整样本窗口计算，不受这个实时阈值影响。
    let scope_has_energy_sample = aggregate_rows.iter().any(|row| row.has_sample);
    let power_rows: Vec<&Row> = aggregate_rows
        .iter()
        .copied()
        .filter(|row| row.supports_power || row.last_power_w.is_some())
        .collect();
    let fresh_power_count = power_rows
        .iter()
        .filter(|row| row.current_power_w.is_some())
        .count();
    let current_power_w = if fresh_power_count > 0 {
        Some(
            aggregate_rows
                .iter()
                .filter_map(|row| row.current_power_w)
                .sum::<f64>(),
        )
    } else {
        None
    };
    let current_power_complete = if power_rows.is_empty() {
        None
    } else {
        Some(fresh_power_count == power_rows.len())
    };
    let stale_power_device_count = aggregate_rows
        .iter()
        .filter(|row| row.power_stale)
        .count();
    let today_kwh = if scope_has_energy_sample {
        Some(aggregate_rows.iter().map(|row| row.today_kwh).sum::<f64>())
    } else {
        None
    };
    let today_on_seconds = if scope_has_energy_sample {
        Some(
            aggregate_rows
                .iter()
                .map(|row| row.today_on_seconds)
                .sum::<i64>(),
        )
    } else {
        None
    };
    let last_sample_at = aggregate_rows
        .iter()
        .filter_map(|row| row.last_sample_at)
        .max();
    let scope_has_sample = aggregate_rows.iter().any(|row| row.has_sample);
    let sampled_device_count = rows.iter().filter(|row| row.has_sample).count();

    let mut top_rows: Vec<&Row> = rows.iter().filter(|row| row.today_kwh > 0.0).collect();
    top_rows.sort_by(|a, b| {
        b.today_kwh
            .partial_cmp(&a.today_kwh)
            .unwrap_or(std::cmp::Ordering::Equal)
    });
    let top_devices: Vec<Value> = if selected_index.is_none() {
        top_rows
            .into_iter()
            .take(5)
            .map(|row| row.value.clone())
            .collect()
    } else {
        Vec::new()
    };

    let selected_device = selected_index.map(|index| {
        let device = &devices[index];
        json!({
            "did": device.did,
            "name": device.name,
            "model": device.model,
        })
    });
    let state = if rows.is_empty() {
        if logged_in {
            "no_devices"
        } else {
            "logged_out"
        }
    } else if !scope_has_sample {
        "no_data"
    } else {
        "ok"
    };
    let data = json!({
        "scope": if selected_index.is_some() { "device" } else { "overview" },
        "logged_in": logged_in,
        "supported_device_count": rows.len(),
        "sampled_device_count": sampled_device_count,
        "no_data_device_count": rows.len().saturating_sub(sampled_device_count),
        "current_power_w": current_power_w,
        "current_power_complete": current_power_complete,
        "stale_power_device_count": stale_power_device_count,
        "today_kwh": today_kwh,
        "today_on_seconds": today_on_seconds,
        "last_sample_at": last_sample_at,
        "devices": rows.iter().map(|row| row.value.clone()).collect::<Vec<_>>(),
        "top_devices": top_devices,
        "trend": if selected_index.is_some() { trend } else { json!([]) },
        "selected_device": selected_device,
    });
    (state, data)
}

/// 读取 Widget 所需的全部米家数据；不登录云端、不抓取、不写采样或配置。
#[frb(ignore)]
pub fn mijia_get_widget_data(did: &str) -> Result<(&'static str, Value), String> {
    let manager = get_manager()?;
    let devices = manager
        .devices
        .read()
        .map_err(|e| format!("{}", e))?
        .clone();
    let logged_in = MijiaManager::session_valid(
        &manager
            .session
            .read()
            .map(|session| session.clone())
            .ok()
            .flatten(),
    );
    let valid_selection = did.is_empty()
        || devices
            .iter()
            .any(|device| device.did == did && device.supported);
    if !valid_selection {
        return Ok(build_mijia_widget_data(
            &devices,
            logged_in,
            did,
            &HashMap::new(),
            json!([]),
        ));
    }

    let persist = manager
        .config
        .read()
        .map(|config| config.persist)
        .unwrap_or(false);
    let mut samples_by_did = HashMap::new();
    for device in devices.iter().filter(|device| device.supported) {
        // 窗口以该设备最新采样为锚点，既保留最新值，也覆盖今日自然日及首个差值基准。
        let samples = if persist && storage::is_ready() {
            storage::get_samples_window(&device.did, 3 * 86_400)
                .map_err(|e| format!("读取设备 {} 采样失败: {}", device.did, e))?
        } else {
            fallback_latest(&manager, &device.did)
        };
        samples_by_did.insert(device.did.clone(), samples);
    }

    let trend = if did.is_empty() {
        json!([])
    } else {
        let text = mijia_get_trend(did.to_string(), "1day".to_string())?;
        serde_json::from_str(&text).map_err(|e| format!("解析设备趋势失败: {}", e))?
    };
    Ok(build_mijia_widget_data(
        &devices,
        logged_in,
        did,
        &samples_by_did,
        trend,
    ))
}

pub fn mijia_get_logs() -> Result<String, String> {
    let manager = get_manager()?;
    let logs = manager.logs.read().map_err(|e| format!("{}", e))?.clone();
    serde_json::to_string(&logs).map_err(|e| format!("序列化日志失败: {}", e))
}

pub fn mijia_clear_logs() -> Result<(), String> {
    let manager = get_manager()?;
    manager.logs.write().map_err(|e| format!("{}", e))?.clear();
    Ok(())
}

// ── 扫码登录 ──────────────────────────────────────────────────────────────────

/// 发起扫码登录：拿到二维码内容后由后台任务持续轮询确认，
/// 成功后与账密登录同一套口径切会话（口令路径不经过这里，互不影响）
pub async fn mijia_qr_start() -> Result<String, String> {
    let manager = get_manager()?;
    // 已有在途扫码时先停旧任务，避免两个任务竞相对话
    manager.cancel_qr_task("重新发起扫码登录");
    let client = XiaomiCloudClient::new();
    let ticket = match client.qr_start().await {
        Ok(t) => t,
        Err(e) => {
            manager.push_log(false, &e);
            if let Ok(mut q) = manager.qr.write() {
                q.status = "error".to_string();
                q.message = e.clone();
            }
            return Err(e);
        }
    };
    let deadline = Local::now().timestamp() + QR_TTL_SECS;
    if let Ok(mut q) = manager.qr.write() {
        *q = MijiaQrState {
            status: "pending".to_string(),
            login_url: ticket.login_url.clone(),
            message: "请用米家 App 扫码".to_string(),
            deadline,
        };
    }

    let mgr = manager.clone();
    let login_url = ticket.login_url.clone();
    let handle = tokio::spawn(async move {
        loop {
            if Local::now().timestamp() >= deadline {
                if let Ok(mut q) = mgr.qr.write() {
                    if q.status == "pending" || q.status == "scanned" {
                        q.status = "expired".to_string();
                        q.message = "二维码已超时，请重新发起扫码".to_string();
                    }
                }
                break;
            }
            match client.qr_poll(&ticket).await {
                Ok(QrPollOutcome::Success(session)) => {
                    apply_qr_session(&mgr, session);
                    if mgr.config.read().map(|cfg| cfg.enabled).unwrap_or(false) {
                        if let Err(error) = mijia_start_polling().await {
                            sw_warn!("[mijia] 扫码登录后恢复轮询失败: {}", error);
                        }
                    }
                    break;
                }
                Ok(QrPollOutcome::Scanned) => {
                    if let Ok(mut q) = mgr.qr.write() {
                        if q.status == "pending" {
                            q.status = "scanned".to_string();
                            q.message = "已扫码，请在手机上确认".to_string();
                        }
                    }
                }
                Ok(QrPollOutcome::Pending) => {}
                Err(e) => {
                    sw_warn!("[mijia] 扫码登录中断: {}", e);
                    mgr.push_log(false, &e);
                    if let Ok(mut q) = mgr.qr.write() {
                        q.status = "error".to_string();
                        q.message = e;
                    }
                    break;
                }
            }
        }
    });
    if let Ok(mut h) = manager.qr_handle.lock() {
        *h = Some(handle);
    }
    sw_info!("[mijia] 扫码登录已发起");
    Ok(json!({
        "login_url": login_url,
        "expires_in": (deadline - Local::now().timestamp()).max(0),
    })
    .to_string())
}

/// 扫码确认成功后的会话落地，与 mijia_login 保持同一口径
fn apply_qr_session(manager: &Arc<MijiaManager>, session: MijiaSession) {
    let user_id = session.user_id.clone();
    let persist = manager.config.read().map(|c| c.persist).unwrap_or(false);
    // 扫码拿不到账号名，用 userId 顶上，否则状态页永远显示空账号
    if let Ok(mut cfg) = manager.config.write() {
        if cfg.username.is_empty() {
            cfg.username = user_id.clone();
        }
    }
    let mut session_saved = false;
    if let Ok(mut s) = manager.session.write() {
        *s = Some(session.clone());
    }
    if persist && storage::is_ready() {
        match storage::save_session(&session) {
            Ok(()) => session_saved = true,
            Err(e) => sw_warn!("[mijia] 扫码会话落库失败: {}", e),
        }
    }
    if let Ok(mut st) = manager.status.write() {
        st.logged_in = true;
        st.session_saved = session_saved;
        if st.username.is_empty() {
            st.username = user_id.clone();
        }
        st.last_result = "小米云扫码登录成功".to_string();
    }
    if let Ok(mut q) = manager.qr.write() {
        *q = MijiaQrState {
            status: "success".to_string(),
            login_url: q.login_url.clone(),
            message: "登录成功".to_string(),
            deadline: q.deadline,
        };
    }
    manager.push_log(true, "小米云扫码登录成功");
    sw_info!("[mijia] 扫码登录成功 userId={}", user_id);
}

/// 查询扫码状态（Dart 侧 2 秒轮询用）
pub fn mijia_qr_status() -> Result<String, String> {
    let manager = get_manager()?;
    let mut q = manager.qr.write().map_err(|e| format!("{}", e))?;
    let now = Local::now().timestamp();
    if (q.status == "pending" || q.status == "scanned") && now >= q.deadline {
        q.status = "expired".to_string();
        q.message = "二维码已超时，请重新发起扫码".to_string();
    }
    Ok(json!({
        "status": q.status,
        "message": q.message,
        "login_url": q.login_url,
        "expires_in": (q.deadline - now).max(0),
    })
    .to_string())
}

/// 主动取消在途扫码（页面离开、用户换登录方式时调用）
pub fn mijia_qr_cancel() -> Result<(), String> {
    let manager = get_manager()?;
    manager.cancel_qr_task("已取消扫码登录");
    sw_info!("[mijia] 扫码登录已取消");
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn manager_absent_returns_error() {
        // 未初始化时所有入口统一报「未初始化」，不得 panic
        let err = mijia_get_status().unwrap_err();
        assert!(err.contains("未初始化") || MANAGER.read().unwrap().is_some());
    }

    #[test]
    fn preset_bounds_week_starts_monday() {
        // 2026-12-03 是周四 → 周一起点 2026-11-30
        let (from, to) = preset_bounds("week", "2026-12-03").unwrap();
        assert_eq!(to - from, 7 * 86_400);
        let from_dt = Local.timestamp_opt(from, 0).single().unwrap();
        assert_eq!(from_dt.weekday().to_string(), "Mon");
    }

    #[test]
    fn preset_bounds_month_leap() {
        let (from, to) = preset_bounds("month", "2024-02").unwrap();
        assert_eq!((to - from) / 86_400, 29);
        let (from, to) = preset_bounds("month", "2025-02").unwrap();
        assert_eq!((to - from) / 86_400, 28);
    }

    #[test]
    fn preset_bounds_year() {
        let (from, to) = preset_bounds("year", "2026").unwrap();
        assert!(to - from == 365 * 86_400 || to - from == 366 * 86_400);
    }

    fn widget_device(did: &str, name: &str, supported: bool) -> MijiaDevice {
        widget_device_model(did, name, supported, "chuangmi.plug.212a01")
    }

    fn widget_device_model(
        did: &str,
        name: &str,
        supported: bool,
        model: &str,
    ) -> MijiaDevice {
        MijiaDevice {
            did: did.to_string(),
            name: name.to_string(),
            model: model.to_string(),
            localip: String::new(),
            home_id: String::new(),
            position: 0,
            supported,
        }
    }

    fn widget_sample(ts: i64, power_w: f64, cumulative_kwh: f64, switch_on: bool) -> MijiaSample {
        MijiaSample {
            timestamp: ts,
            power_w,
            cumulative_kwh,
            today_kwh: -1.0,
            voltage: 220.0,
            current_a: -1.0,
            temperature: -1.0,
            switch_on,
        }
    }

    #[test]
    fn fetched_power_uses_model_factor_exactly_once() {
        let mut sample = widget_sample(1_000, -1.0, -1.0, false);
        apply_property_value(&mut sample, "power", 6_000.0, 0.01);
        assert_eq!(sample.power_w, 60.0);

        apply_property_value(&mut sample, "power", 60.0, 1.0);
        assert_eq!(sample.power_w, 60.0);
    }

    #[test]
    fn widget_overview_sums_devices_and_sorts_positive_today_energy() {
        let (day_start, _) = preset_bounds("day", "").unwrap();
        let devices = vec![
            widget_device("a", "A", true),
            widget_device("b", "B", true),
            widget_device("empty", "Empty", true),
            widget_device("unsupported", "Hidden", false),
        ];
        let mut samples = HashMap::new();
        samples.insert(
            "a".to_string(),
            vec![
                widget_sample(day_start + 3_600, 100.0, 10.0, true),
                widget_sample(day_start + 7_200, 200.0, 11.0, true),
            ],
        );
        samples.insert(
            "b".to_string(),
            vec![
                widget_sample(day_start + 3_600, 300.0, 20.0, true),
                widget_sample(day_start + 5_400, 300.0, 23.0, true),
            ],
        );

        let (state, data) =
            build_mijia_widget_data_at(&devices, true, "", &samples, json!([]), day_start + 7_200);

        assert_eq!(state, "ok");
        assert_eq!(data["scope"], "overview");
        assert_eq!(data["supported_device_count"], 3);
        assert_eq!(data["sampled_device_count"], 2);
        assert_eq!(data["no_data_device_count"], 1);
        assert_eq!(data["current_power_w"], 500.0);
        assert_eq!(data["today_kwh"], 4.0);
        assert_eq!(data["today_on_seconds"], 5_400);
        assert_eq!(data["last_sample_at"], day_start + 7_200);
        assert_eq!(data["devices"].as_array().unwrap().len(), 3);
        assert!(data["devices"]
            .as_array()
            .unwrap()
            .iter()
            .all(|d| d["did"] != "unsupported"));
        let empty = data["devices"]
            .as_array()
            .unwrap()
            .iter()
            .find(|d| d["did"] == "empty")
            .unwrap();
        assert_eq!(empty["current_power_w"], Value::Null);
        assert_eq!(empty["has_sample"], false);
        let top = data["top_devices"].as_array().unwrap();
        assert_eq!(top.len(), 2);
        assert_eq!(top[0]["did"], "b");
        assert_eq!(top[0]["today_kwh"], 3.0);
        assert_eq!(top[1]["did"], "a");
        assert_eq!(top[1]["today_kwh"], 1.0);
    }

    #[test]
    fn widget_current_power_excludes_stale_device_samples() {
        let now = chrono::Local::now().timestamp();
        let devices = vec![
            widget_device("fresh", "Fresh", true),
            widget_device("stale", "Stale", true),
        ];
        let mut samples = HashMap::new();
        samples.insert(
            "fresh".to_string(),
            vec![widget_sample(now - 60, 60.0, 10.0, true)],
        );
        samples.insert(
            "stale".to_string(),
            vec![widget_sample(now - 10 * 3_600, 440.0, 20.0, true)],
        );

        let (_, data) =
            build_mijia_widget_data_at(&devices, true, "", &samples, json!([]), now);

        assert_eq!(data["current_power_w"], 60.0);
        assert_eq!(data["current_power_complete"], false);
        assert_eq!(data["stale_power_device_count"], 1);
        let stale = data["devices"]
            .as_array()
            .unwrap()
            .iter()
            .find(|device| device["did"] == "stale")
            .unwrap();
        assert_eq!(stale["current_power_w"], Value::Null);
        assert_eq!(stale["last_power_w"], 440.0);
        assert_eq!(stale["power_stale"], true);
        assert_eq!(stale["has_sample"], true);
    }

    #[test]
    fn widget_empty_states_distinguish_no_devices_logged_out_and_no_samples() {
        let (state, logged_out) =
            build_mijia_widget_data(&[], false, "", &HashMap::new(), json!([]));
        assert_eq!(state, "logged_out");
        assert_eq!(logged_out["devices"], json!([]));

        let (state, _logged_in_empty) =
            build_mijia_widget_data(&[], true, "", &HashMap::new(), json!([]));
        assert_eq!(state, "no_devices");

        let devices = vec![widget_device("a", "A", true)];
        let (state, no_samples) =
            build_mijia_widget_data(&devices, true, "", &HashMap::new(), json!([]));
        assert_eq!(state, "no_data");
        assert_eq!(no_samples["current_power_w"], Value::Null);
        assert_eq!(no_samples["today_kwh"], Value::Null);
        assert_eq!(no_samples["last_sample_at"], Value::Null);
        assert_eq!(no_samples["no_data_device_count"], 1);
    }

    #[test]
    fn widget_invalid_or_unsupported_did_never_falls_back_to_first_device() {
        let devices = vec![
            widget_device("a", "A", true),
            widget_device("old", "Old", false),
        ];
        let mut samples = HashMap::new();
        samples.insert("a".to_string(), vec![widget_sample(1_000, 88.0, 1.0, true)]);

        for did in ["missing", "old"] {
            let (state, data) =
                build_mijia_widget_data(&devices, true, did, &samples, json!([{"timestamp": 1}]));
            assert_eq!(state, "device_unavailable");
            assert_eq!(data["scope"], "device");
            assert_eq!(data["selected_device"], Value::Null);
            assert_eq!(data["devices"], json!([]));
            assert_eq!(data["trend"], json!([]));
            assert_eq!(data["current_power_w"], Value::Null);
            assert_eq!(data["today_kwh"], Value::Null);
            assert_eq!(data["today_on_seconds"], Value::Null);
        }
    }

    #[test]
    fn widget_single_device_keeps_selection_and_existing_trend() {
        let devices = vec![widget_device("a", "A", true), widget_device("b", "B", true)];
        let trend = json!([{"timestamp": 123, "avg_power": 12.0}]);
        let (state, data) =
            build_mijia_widget_data(&devices, true, "b", &HashMap::new(), trend.clone());
        assert_eq!(state, "no_data");
        assert_eq!(data["scope"], "device");
        assert_eq!(data["selected_device"]["did"], "b");
        assert_eq!(data["selected_device"]["name"], "B");
        assert_eq!(data["devices"].as_array().unwrap().len(), 2);
        assert_eq!(data["sampled_device_count"], 0);
        assert_eq!(data["trend"], trend);
    }

    #[test]
    fn widget_single_device_without_samples_is_no_data_even_if_other_device_has_samples() {
        let devices = vec![widget_device("a", "A", true), widget_device("b", "B", true)];
        let mut samples = HashMap::new();
        samples.insert("a".to_string(), vec![widget_sample(1_000, 88.0, 1.0, true)]);

        let (state, data) = build_mijia_widget_data(&devices, true, "b", &samples, json!([]));
        assert_eq!(state, "no_data");
        assert_eq!(data["current_power_w"], Value::Null);
        assert_eq!(data["last_sample_at"], Value::Null);
        assert_eq!(data["selected_device"]["did"], "b");
    }

    #[test]
    fn qr_cancel_only_resets_inflight_states() {
        let mgr = MijiaManager::new(MijiaConfig::default());
        *mgr.qr.write().unwrap() = MijiaQrState {
            status: "scanned".to_string(),
            login_url: "https://x".to_string(),
            message: "已扫码".to_string(),
            deadline: 9_999_999,
        };
        mgr.cancel_qr_task("已取消扫码登录");
        let q = mgr.qr.read().unwrap();
        assert_eq!(q.status, "none");
        assert!(q.login_url.is_empty());
        assert_eq!(q.message, "已取消扫码登录");
        drop(q);
        // 终态（success/expired/error）不能被取消动作抹掉
        *mgr.qr.write().unwrap() = MijiaQrState {
            status: "success".to_string(),
            login_url: "https://x".to_string(),
            message: "登录成功".to_string(),
            deadline: 1,
        };
        mgr.cancel_qr_task("退出登录");
        assert_eq!(mgr.qr.read().unwrap().status, "success");
    }
}
