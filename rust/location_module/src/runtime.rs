use crate::bridge::{
    build_command, tool_paths, CommandKind, ToolAsset, GO_IOS_VERSION, TUNNEL_INFO_PORT,
};
use crate::device::{device_alias, parse_device_list, public_device, ConnectedDevice};
use crate::external_backend::{self, ExternalLocationCommand, MIN_PYMOBILEDEVICE3_VERSION};
use crate::history::{HistoryStore, SavePlaceInput};
use crate::map_search::{
    missing_amap_key_message, normalize_amap_key, parse_amap_pois, parse_amap_reverse,
    wgs84_to_gcj02,
};
use crate::protocol::{coordinate_from_params, optional_string_param, string_param};
use crate::session::{SessionPhase, SessionSnapshot};
use anyhow::{anyhow, Context, Result};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::collections::HashMap;
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::process::{Child, Command, Stdio};
use std::sync::{Arc, Mutex, OnceLock};
use std::time::{Duration, Instant};

mod devices;
mod wireless;

const AMAP_WEB_ROOT: &str = "https://restapi.amap.com";
/// CI Release 通过 AMAP_WEB_KEY 注入默认值；本地开发通常不设置。
/// 运行时环境变量和节点 JSON 配置可覆盖它，便于独立部署使用自己的 Key。
const AMAP_WEB_KEY_COMPILE_TIME: Option<&str> = option_env!("AMAP_WEB_KEY");
static AMAP_WEB_KEY_CONFIGURED: OnceLock<Mutex<Option<String>>> = OnceLock::new();

/// 节点启动时从本地 JSON 配置注入；优先级高于编译期默认值、低于进程环境变量。
pub fn configure_amap_web_key(configured: Option<String>) {
    let slot = AMAP_WEB_KEY_CONFIGURED.get_or_init(|| Mutex::new(None));
    let mut guard = slot.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    *guard = normalize_amap_key(configured.as_deref());
}

fn configured_amap_web_key() -> Option<String> {
    let slot = AMAP_WEB_KEY_CONFIGURED.get()?;
    let guard = slot.lock().unwrap_or_else(|poisoned| poisoned.into_inner());
    guard.clone()
}

pub fn resolve_amap_web_key(
    environment: Option<&str>,
    configured: Option<&str>,
    compile_time: Option<&str>,
) -> Option<String> {
    normalize_amap_key(environment)
        .or_else(|| normalize_amap_key(configured))
        .or_else(|| normalize_amap_key(compile_time))
}

struct ChildSession {
    snapshot: SessionSnapshot,
    child: Option<Child>,
    backend: DeviceBackend,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
enum DeviceBackend {
    GoIos,
    ExternalWireless,
}

struct Inner {
    data_dir: PathBuf,
    history: HistoryStore,
    devices: HashMap<String, ConnectedDevice>,
    aliases: HashMap<String, String>,
    sessions: HashMap<String, ChildSession>,
    tunnel_agent: Option<Child>,
    tunnel_agent_udid: Option<String>,
}

#[derive(Clone)]
pub struct LocationRuntime {
    inner: Arc<Mutex<Inner>>,
    /// 准备、应用、还原等外部命令串行执行；不能放进 Inner，
    /// 因为命令过程中还需要反复获取和释放 inner 状态锁。
    operation_lock: Arc<Mutex<()>>,
}

impl LocationRuntime {
    pub fn initialize(data_dir: impl AsRef<Path>) -> Result<Self> {
        let data_dir = data_dir.as_ref().to_path_buf();
        let location_dir = data_dir.join("location");
        std::fs::create_dir_all(&location_dir)?;
        let history = HistoryStore::open(location_dir.join("location.db"))?;
        Ok(Self {
            inner: Arc::new(Mutex::new(Inner {
                data_dir,
                history,
                devices: HashMap::new(),
                aliases: HashMap::new(),
                sessions: HashMap::new(),
                tunnel_agent: None,
                tunnel_agent_udid: None,
            })),
            operation_lock: Arc::new(Mutex::new(())),
        })
    }

    /// 停止本进程托管的定位会话与隧道；只清理自己启动的子进程。
    pub fn shutdown_all(&self) {
        let _operation_guard = self.operation_lock.lock();
        let (sessions, agent) = {
            let Ok(mut inner) = self.inner.lock() else {
                return;
            };
            let sessions = std::mem::take(&mut inner.sessions)
                .into_values()
                .filter_map(|session| {
                    session
                        .child
                        .map(|child| (session.backend, session.snapshot.udid, child))
                })
                .collect::<Vec<_>>();
            let agent = inner.tunnel_agent.take();
            inner.tunnel_agent_udid = None;
            (sessions, agent)
        };
        for (backend, udid, mut child) in sessions {
            stop_child(&mut child);
            if backend == DeviceBackend::ExternalWireless {
                if let Some(program) = external_backend::resolve_program() {
                    let _ = external_backend::clear_location(&program, &udid);
                }
            }
        }
        if let Some(mut agent) = agent {
            let shutdown = format!("http://127.0.0.1:{TUNNEL_INFO_PORT}/shutdown");
            let _ = self
                .http_request(Duration::from_secs(2))
                .get(shutdown)
                .send();
            std::thread::sleep(Duration::from_millis(300));
            stop_child(&mut agent);
        }
    }

    pub fn invoke(&self, action: &str, params: Value) -> Result<Value, String> {
        // 长设备命令互斥，防止两个远程请求同时启动隧道或定位进程。
        // 锁在整个 prepare/apply/reset 期间持有，包括等待子进程退出。
        let _operation_guard = match action {
            "location_list_devices"
            | "location_install_tool"
            | "location_prepare_device"
            | "location_apply"
            | "location_reset" => Some(
                self.operation_lock
                    .lock()
                    .map_err(|_| "定位操作锁已损坏".to_string())?,
            ),
            _ => None,
        };
        match action {
            "location_get_capabilities" => self.capabilities(),
            "location_list_devices" => self.list_devices(),
            "location_install_tool" => self.install_tool(),
            "location_prepare_device" => self.prepare_device(&params),
            "location_apply" => self.apply(&params),
            "location_apply_favorite" => self.apply_favorite(&params),
            "location_reset" => self.reset(&params),
            "location_get_session" => self.get_session(&params),
            "location_list_sessions" => self.list_sessions(),
            "location_history_list" => self.history_list(&params),
            "location_history_save" => self.history_save(&params),
            "location_history_delete" => self.history_delete(&params),
            "location_history_clear" => self.history_clear(&params),
            "location_favorite_set" => self.favorite_set(&params),
            "location_search_places" => self.search_places(&params),
            "location_reverse_geocode" => self.reverse_geocode(&params),
            // shutdown 只允许桌面 FFI 的独立入口调用，避免远程控制端
            // 中断节点上的其他定位会话。
            "location_shutdown" => Err("FORBIDDEN: location_shutdown 仅限本机退出流程".to_string()),
            _ => Err(format!("未知定位 action: {action}")),
        }
    }

    fn amap_web_key(&self) -> Result<String, String> {
        resolve_amap_web_key(
            std::env::var("AMAP_WEB_KEY").ok().as_deref(),
            configured_amap_web_key().as_deref(),
            AMAP_WEB_KEY_COMPILE_TIME,
        )
        .ok_or_else(|| missing_amap_key_message().to_string())
    }

    fn capabilities(&self) -> Result<Value, String> {
        let inner = self.lock()?;
        #[cfg(target_os = "macos")]
        let pairing_note =
            "macOS 使用应用数据目录内的独立配对记录，不读取受 TCC 限制的系统 lockdown 目录";
        #[cfg(not(target_os = "macos"))]
        let pairing_note = "配对记录仅保存在节点应用数据目录";
        let (_, binary, _) = tool_paths(&inner.data_dir);
        let installed = binary.is_file();
        drop(inner);
        let wireless_program = external_backend::resolve_program();
        let wireless_version = wireless_program
            .as_deref()
            .and_then(|path| external_backend::check_version(path).ok());
        Ok(json!({
            "platform": std::env::consts::OS,
            "tool_version": GO_IOS_VERSION,
            "tool_installed": installed,
            "wireless_tool_installed": wireless_version.is_some(),
            "wireless_tool_version": wireless_version,
            "wireless_min_version": MIN_PYMOBILEDEVICE3_VERSION,
            "map": {
                "provider": "amap",
                "tile_url": "https://webrd0{s}.is.autonavi.com/appmaptile?lang=zh_cn&size=1&scale=1&style=8&x={x}&y={y}&z={z}",
                "subdomains": ["1", "2", "3", "4"],
                "attribution": "© 高德地图",
                "coordinate_system": "WGS84",
                "display_coordinate_system": "GCJ02",
                "search_provider": "amap_web_service",
                "search_configured": self.amap_web_key().is_ok(),
            },
            "supported_target": "iPhone14,3 / iOS 27.2.1（其它机型与版本需真机验证）",
            "notes": [
                "USB 设备使用内置 go-ios；纯 Wi-Fi 设备需要节点管理员自行安装 pymobiledevice3，应用不分发或自动安装该组件",
                "首次准备需要通过 USB 完成配对、开发者模式与开发者镜像安装",
                "定位会话由节点保持；远程控制端退出不会自动还原",
                "重启 iPhone 或执行还原可清除模拟位置",
                pairing_note
            ]
        }))
    }

    fn install_tool(&self) -> Result<Value, String> {
        let asset = ToolAsset::current()?;
        let inner = self.lock()?;
        let (archive, binary, _) = tool_paths(&inner.data_dir);
        if binary.is_file() {
            return Ok(json!({"installed": true, "version": GO_IOS_VERSION, "path": "managed"}));
        }
        let root = archive.parent().unwrap_or_else(|| Path::new("."));
        std::fs::create_dir_all(root).map_err(|e| format!("创建组件目录失败: {e}"))?;
        drop(inner);
        download_and_extract(&asset, &archive, &binary)
            .map_err(|e| format!("安装 iOS 组件失败: {e}"))?;
        Ok(json!({"installed": true, "version": GO_IOS_VERSION, "path": "managed"}))
    }

    fn prepare_device(&self, params: &Value) -> Result<Value, String> {
        let udid = self.resolve_udid(params)?;
        if self.device_backend(&udid)? == DeviceBackend::ExternalWireless {
            self.ensure_wireless_tool()?;
            return Ok(json!({
                "prepared": true,
                "wireless_backend": "pymobiledevice3",
                "message": "外部无线定位组件可用；连接会在应用定位时建立。首次配对和开发者镜像准备仍需先通过 USB 完成"
            }));
        }
        let program = self.ensure_tool()?;
        let pairing = self.pairing_dir()?;
        // 镜像挂载是短任务；成功后启动 SlimeWorks 独立端口的常驻隧道 agent。
        run_managed(
            &program,
            &udid,
            CommandKind::MountDeveloperImage,
            &pairing,
            Duration::from_secs(180),
        )?;
        self.ensure_tunnel_agent(&program, &udid, &pairing)?;
        Ok(json!({
            "prepared": true,
            "image_mounted": true,
            "tunnel_managed_by_node": true,
            "message": "开发者镜像已准备，节点隧道 agent 已启动"
        }))
    }

    fn ensure_tunnel_agent(&self, program: &str, udid: &str, pairing: &Path) -> Result<(), String> {
        let same_device = self
            .lock()?
            .tunnel_agent_udid
            .as_deref()
            .map(|current| current == udid)
            .unwrap_or(false);
        let agent_alive = self
            .lock()?
            .tunnel_agent
            .as_mut()
            .map(|child| matches!(child.try_wait(), Ok(None)))
            .unwrap_or(false);
        if agent_alive && same_device {
            let target_ready = reqwest::blocking::get(tunnel_url(udid))
                .map(|response| response.status().is_success())
                .unwrap_or(false);
            if target_ready {
                return Ok(());
            }
        }
        let mut sessions_to_stop = Vec::new();
        let old_agent;
        {
            let mut inner = self.lock()?;
            if !same_device && inner.tunnel_agent_udid.is_some() {
                // 隧道即将切到新 UDID，先结束旧设备的定位子进程；
                // SIGINT 会让 go-ios 尝试发送停止模拟指令。
                sessions_to_stop = std::mem::take(&mut inner.sessions)
                    .into_values()
                    .filter_map(|session| session.child)
                    .collect();
            }
            old_agent = inner.tunnel_agent.take();
            inner.tunnel_agent_udid = None;
        }
        for child in &mut sessions_to_stop {
            stop_child(child);
        }
        if let Some(mut child) = old_agent {
            // 仍在运行则先 SIGINT；已退出的句柄也要 wait 回收，避免僵尸进程。
            stop_child(&mut child);
        }
        let command = build_command(program, udid, CommandKind::StartTunnel, Some(pairing))
            .map_err(sanitize_error)?;
        let mut child = spawn_command(&command).map_err(sanitize_error)?;
        let tunnel_url = tunnel_url(udid);
        let started = Instant::now();
        let mut healthy = false;
        while started.elapsed() < Duration::from_secs(60) {
            if let Ok(Some(status)) = child.try_wait() {
                return Err(format!(
                    "TUNNEL_FAILED: 隧道 agent 提前退出（{status}）。请确认手机已解锁、信任电脑并开启开发者模式；Windows 还需安装 Apple 设备驱动"
                ));
            }
            // /health 只表示端口上有一个 agent；必须确认当前 UDID 的隧道
            // 已建立，避免把残留 agent 或另一台设备当成此次启动成功。
            if let Ok(response) = reqwest::blocking::get(&tunnel_url) {
                if response.status().is_success() {
                    healthy = true;
                    break;
                }
            }
            std::thread::sleep(Duration::from_millis(500));
        }
        if !healthy {
            stop_child(&mut child);
            return Err(
                "TUNNEL_FAILED: 等待当前设备隧道就绪超时，请检查 28197 端口是否被占用以及设备是否已信任".to_string(),
            );
        }
        // tunnel/<udid> 已返回记录只代表控制通道建立；定位服务是否可用，
        // 仍由后续 setlocation 的真实结果判定，不提前宣称定位生效。
        let mut inner = self.lock()?;
        inner.tunnel_agent = Some(child);
        inner.tunnel_agent_udid = Some(udid.to_string());
        Ok(())
    }

    fn apply(&self, params: &Value) -> Result<Value, String> {
        let coordinate = coordinate_from_params(params)?;
        let udid = self.resolve_udid(params)?;
        let backend = self.device_backend(&udid)?;
        if backend == DeviceBackend::ExternalWireless {
            return self.apply_wireless(params, &udid, coordinate);
        }
        let program = self.ensure_tool()?;
        let pairing = self.pairing_dir()?;
        let alias = self.alias_for_udid(&udid)?;
        // 节点重启或 agent 异常退出后，直接应用也应能恢复隧道；
        // 已就绪且 UDID 相同的 agent 会复用，不会重复启动。
        self.ensure_tunnel_agent(&program, &udid, &pairing)?;
        let now = chrono::Utc::now().timestamp_millis();

        let mut previous_child = {
            let mut inner = self.lock()?;
            inner
                .sessions
                .remove(&udid)
                .and_then(|session| session.child)
        };
        if let Some(child) = previous_child.as_mut() {
            // 当前 CLI 不支持运行中更新坐标。停止旧进程后由同一个
            // 监督入口启动新会话，避免两个 LocationSimulation 相互覆盖。
            stop_child(child);
        }

        let command = build_command(
            &program,
            &udid,
            CommandKind::SetLocation {
                latitude: coordinate.cli_latitude(),
                longitude: coordinate.cli_longitude(),
            },
            Some(&pairing),
        )
        .map_err(sanitize_error)?;
        let mut child = spawn_command(&command).map_err(sanitize_error)?;
        std::thread::sleep(Duration::from_millis(1200));
        if let Ok(Some(status)) = child.try_wait() {
            return Err(classify_tool_error(
                &format!("setlocation 提前退出: {status}"),
                "启动定位会话失败，请先准备设备并确认已信任/开启开发者模式",
                Some(&udid),
            ));
        }

        let mut snapshot =
            SessionSnapshot::new(&alias, &udid, coordinate.latitude, coordinate.longitude)
                .with_phase(SessionPhase::Running);
        snapshot.started_at = now;
        let session = ChildSession {
            snapshot: snapshot.clone(),
            child: Some(child),
            backend: DeviceBackend::GoIos,
        };
        {
            let mut inner = self.lock()?;
            inner.sessions.insert(udid.clone(), session);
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
            "message": "定位模拟会话已启动；请在目标 iPhone 的地图 App 中确认"
        }))
    }

    fn apply_favorite(&self, params: &Value) -> Result<Value, String> {
        let place_id = params["place_id"]
            .as_i64()
            .filter(|id| *id > 0)
            .ok_or("缺少有效的收藏地点 id")?;
        let place = self
            .lock()?
            .history
            .get_favorite(place_id)
            .map_err(|e| format!("读取收藏地点失败: {e}"))?
            .ok_or("FAVORITE_NOT_FOUND: 收藏地点不存在或已取消收藏")?;

        // 快捷菜单可能在 App 启动后直接触发，此时定位页还没枚举过设备。
        // 重新枚举并只选择节点当前看到的第一台设备，不接受客户端 UDID。
        let listed = self.list_devices()?;
        let device_id = listed["devices"][0]["device_id"]
            .as_str()
            .ok_or("TARGET_DEVICE_NOT_FOUND: 未检测到已连接的目标 iPhone")?;
        self.apply(&json!({
            "device_id": device_id,
            "latitude": place.latitude,
            "longitude": place.longitude,
            "name": place.name,
            "address": place.address,
            "favorite": true,
        }))
    }

    fn reset(&self, params: &Value) -> Result<Value, String> {
        let device_id = string_param(params, "device_id")?;
        let existing = self
            .lock()?
            .sessions
            .iter()
            .find(|(_, session)| session.snapshot.device_id == device_id)
            .map(|(udid, session)| (udid.clone(), session.backend));
        let (udid, backend) = if let Some((udid, backend)) = existing {
            (udid, backend)
        } else {
            let udid = self.resolve_udid(params)?;
            let backend = self.device_backend(&udid)?;
            (udid, backend)
        };
        let mut previous_session = self.lock()?.sessions.remove(&udid);
        if let Some(child) = previous_session
            .as_mut()
            .and_then(|session| session.child.as_mut())
        {
            stop_child(child);
        }
        if backend == DeviceBackend::ExternalWireless {
            let program = self.ensure_wireless_tool()?;
            external_backend::clear_location(&program, &udid)?;
            return Ok(json!({"reset": true, "message": "已停止无线会话并发送还原指令"}));
        }
        let program = self.ensure_tool()?;
        let pairing = self.pairing_dir()?;
        self.ensure_tunnel_agent(&program, &udid, &pairing)?;
        run_managed(
            &program,
            &udid,
            CommandKind::ResetLocation,
            &pairing,
            Duration::from_secs(30),
        )?;
        Ok(json!({"reset": true, "message": "已停止模拟会话并发送还原指令"}))
    }

    fn get_session(&self, params: &Value) -> Result<Value, String> {
        let udid = self.resolve_udid(params)?;
        let mut inner = self.lock()?;
        let Some(session) = inner.sessions.get_mut(&udid) else {
            return Ok(json!({"session": Value::Null, "active": false}));
        };
        if let Some(child) = session.child.as_mut() {
            match child.try_wait() {
                Ok(None) => {
                    if session.snapshot.phase == SessionPhase::Starting {
                        session.snapshot = session.snapshot.with_phase(SessionPhase::Running);
                    }
                }
                Ok(Some(status)) => {
                    let message = format!("定位会话已结束（{status}），请重新应用或还原");
                    session.snapshot = session.snapshot.with_error(message);
                    session.child = None;
                }
                Err(error) => {
                    session.snapshot = session
                        .snapshot
                        .with_error(format!("检查会话失败: {error}"));
                }
            }
        }
        Ok(
            json!({"session": public_snapshot(&session.snapshot), "active": session.snapshot.effective}),
        )
    }

    fn list_sessions(&self) -> Result<Value, String> {
        let inner = self.lock()?;
        let sessions = inner
            .sessions
            .values()
            .map(|session| public_snapshot(&session.snapshot))
            .collect::<Vec<_>>();
        Ok(json!({"sessions": sessions}))
    }

    fn history_list(&self, params: &Value) -> Result<Value, String> {
        let inner = self.lock()?;
        let limit = params["limit"].as_u64().unwrap_or(50) as u32;
        let favorites_only = params["favorites_only"].as_bool().unwrap_or(false);
        let query = params["query"].as_str();
        let places = inner
            .history
            .list(limit, favorites_only, query)
            .map_err(|e| format!("读取定位历史失败: {e}"))?;
        Ok(json!({"places": places}))
    }

    fn history_save(&self, params: &Value) -> Result<Value, String> {
        let coordinate = coordinate_from_params(params)?;
        let name = optional_string_param(params, "name");
        let favorite = params["favorite"].as_bool().unwrap_or(false);
        if favorite && name.is_empty() {
            return Err("收藏地点必须填写名称".to_string());
        }
        let inner = self.lock()?;
        let place = inner
            .history
            .record_apply(SavePlaceInput {
                name,
                address: optional_string_param(params, "address"),
                latitude: coordinate.latitude,
                longitude: coordinate.longitude,
                favorite,
            })
            .map_err(|e| format!("保存地点失败: {e}"))?;
        Ok(json!({"place": place}))
    }

    fn history_delete(&self, params: &Value) -> Result<Value, String> {
        let id = params["id"].as_i64().ok_or("缺少历史记录 id")?;
        let inner = self.lock()?;
        inner
            .history
            .delete(id)
            .map_err(|e| format!("删除失败: {e}"))?;
        Ok(json!({"deleted": true}))
    }

    fn history_clear(&self, params: &Value) -> Result<Value, String> {
        let clear_all = params["clear_all"].as_bool().unwrap_or(false);
        let inner = self.lock()?;
        if clear_all {
            inner.history.clear_all()
        } else {
            inner.history.clear_history()
        }
        .map_err(|e| format!("清空失败: {e}"))?;
        Ok(json!({"cleared": true, "clear_all": clear_all}))
    }

    fn favorite_set(&self, params: &Value) -> Result<Value, String> {
        let id = params["id"].as_i64().ok_or("缺少历史记录 id")?;
        let favorite = params["favorite"].as_bool().ok_or("缺少 favorite")?;
        let inner = self.lock()?;
        inner
            .history
            .set_favorite(id, favorite)
            .map_err(|e| format!("更新收藏失败: {e}"))?;
        Ok(json!({"updated": true}))
    }

    fn search_places(&self, params: &Value) -> Result<Value, String> {
        let query = string_param(params, "query")?;
        if query.chars().count() > 120 {
            return Err("搜索词过长".to_string());
        }
        let limit = params["limit"].as_u64().unwrap_or(8).clamp(1, 10) as usize;
        let key = self.amap_web_key()?;
        // 不在持有 inner 锁时等待网络；HTTP client 自身可并发复用。
        let client = self.http_request(Duration::from_secs(12));
        let response = client
            .get(format!("{AMAP_WEB_ROOT}/v3/place/text"))
            .query(&[
                ("key", key.as_str()),
                ("keywords", query.as_str()),
                ("offset", &limit.to_string()),
                ("page", "1"),
                ("extensions", "base"),
                ("output", "JSON"),
            ])
            .send()
            .map_err(|_| "高德地点搜索请求失败，请检查节点网络".to_string())?;
        if !response.status().is_success() {
            return Err(format!(
                "高德地点搜索服务返回 HTTP {}",
                response.status().as_u16()
            ));
        }
        let value: Value = response
            .json()
            .map_err(|_| "解析高德地点搜索响应失败".to_string())?;
        let places = parse_amap_pois(&value, limit)?;
        Ok(json!({"places": places, "coordinate_system": "WGS84"}))
    }

    fn reverse_geocode(&self, params: &Value) -> Result<Value, String> {
        let coordinate = coordinate_from_params(params)?;
        let key = self.amap_web_key()?;
        let (gcj_lat, gcj_lon) = wgs84_to_gcj02(coordinate.latitude, coordinate.longitude);
        let location = format!("{gcj_lon:.8},{gcj_lat:.8}");
        let client = self.http_request(Duration::from_secs(12));
        let response = client
            .get(format!("{AMAP_WEB_ROOT}/v3/geocode/regeo"))
            .query(&[
                ("key", key.as_str()),
                ("location", location.as_str()),
                ("extensions", "base"),
                ("output", "JSON"),
            ])
            .send()
            .map_err(|_| "高德逆地理编码请求失败，请检查节点网络".to_string())?;
        if !response.status().is_success() {
            return Err(format!(
                "高德地址服务返回 HTTP {}",
                response.status().as_u16()
            ));
        }
        let value: Value = response
            .json()
            .map_err(|_| "解析高德逆地理编码响应失败".to_string())?;
        let place = parse_amap_reverse(&value, coordinate.latitude, coordinate.longitude)?;
        Ok(json!({"place": place}))
    }

    fn program_and_pairing(&self) -> Result<(String, PathBuf), String> {
        let inner = self.lock()?;
        let (_, binary, pairing) = tool_paths(&inner.data_dir);
        std::fs::create_dir_all(&pairing).map_err(|e| format!("创建配对目录失败: {e}"))?;
        Ok((binary.to_string_lossy().into_owned(), pairing))
    }

    fn ensure_tool(&self) -> Result<String, String> {
        let (program, _) = self.program_and_pairing()?;
        if !Path::new(&program).is_file() {
            return Err(
                "IOS_TOOL_NOT_INSTALLED: 尚未安装 iOS 设备组件，请先点击“安装组件”".to_string(),
            );
        }
        Ok(program)
    }

    fn pairing_dir(&self) -> Result<PathBuf, String> {
        let inner = self.lock()?;
        let (_, _, pairing) = tool_paths(&inner.data_dir);
        std::fs::create_dir_all(&pairing).map_err(|e| format!("创建配对目录失败: {e}"))?;
        Ok(pairing)
    }

    fn http_request(&self, timeout: Duration) -> reqwest::blocking::Client {
        reqwest::blocking::Client::builder()
            .timeout(timeout)
            .build()
            .unwrap_or_else(|_| reqwest::blocking::Client::new())
    }

    fn lock(&self) -> Result<std::sync::MutexGuard<'_, Inner>, String> {
        self.inner
            .lock()
            .map_err(|_| "定位服务锁已损坏".to_string())
    }
}

fn tunnel_url(udid: &str) -> String {
    format!("http://127.0.0.1:{TUNNEL_INFO_PORT}/tunnel/{udid}")
}

pub(super) fn public_snapshot(snapshot: &SessionSnapshot) -> Value {
    serde_json::to_value(snapshot).unwrap_or_else(|_| json!({"phase": "error", "effective": false}))
}

fn location_command(program: &str) -> Command {
    let mut command = Command::new(program);
    // Web Key 只允许节点自身发起搜索时读取，不能传给 go-ios 等外部程序。
    command.env_remove("AMAP_WEB_KEY");
    command
}

fn spawn_command(command: &crate::bridge::BridgeCommand) -> Result<Child> {
    let mut child = location_command(&command.program)
        .args(&command.args)
        .stdin(Stdio::null())
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()
        .map_err(|e| anyhow!("启动 iOS 组件失败: {e}"))?;
    // 子进程输出必须被消费，否则管道写满后会阻塞定位会话。
    if let Some(stdout) = child.stdout.take() {
        std::thread::spawn(move || {
            let mut reader = std::io::BufReader::new(stdout);
            let mut buffer = [0u8; 8192];
            while let Ok(count) = reader.read(&mut buffer) {
                if count == 0 {
                    break;
                }
            }
        });
    }
    if let Some(stderr) = child.stderr.take() {
        std::thread::spawn(move || {
            let mut reader = std::io::BufReader::new(stderr);
            let mut buffer = [0u8; 8192];
            while let Ok(count) = reader.read(&mut buffer) {
                if count == 0 {
                    break;
                }
            }
        });
    }
    Ok(child)
}

pub(super) fn stop_child(child: &mut Child) {
    #[cfg(unix)]
    {
        // go-ios 在 SIGINT 时会主动调用 stopLocationSimulation；直接 SIGKILL
        // 可能把模拟位置留在设备上。先 SIGINT，等待后再终止。
        let _ = Command::new("kill")
            .arg("-INT")
            .arg(child.id().to_string())
            .status();
        for _ in 0..30 {
            if let Ok(Some(_)) = child.try_wait() {
                return;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    }
    let _ = child.kill();
    let _ = child.wait();
}

fn run_managed(
    program: &str,
    udid: &str,
    kind: CommandKind,
    pairing: &Path,
    timeout: Duration,
) -> Result<(), String> {
    let command = build_command(program, udid, kind, Some(pairing)).map_err(sanitize_error)?;
    let output = run_command(&command.program, &command.args, Some(pairing), timeout)
        .map_err(sanitize_error)?;
    if output.status.success() {
        Ok(())
    } else {
        Err(classify_tool_error(
            &output.stderr,
            "iOS 设备操作失败",
            Some(udid),
        ))
    }
}

struct CommandOutput {
    status: std::process::ExitStatus,
    stdout: String,
    stderr: String,
}

fn run_command(
    program: &str,
    args: &[String],
    _pairing: Option<&Path>,
    timeout: Duration,
) -> Result<CommandOutput> {
    let mut child = location_command(program)
        .args(args)
        .stdout(Stdio::piped())
        .stderr(Stdio::piped())
        .spawn()?;
    let start = Instant::now();
    loop {
        if let Some(status) = child.try_wait()? {
            let mut stdout = String::new();
            let mut stderr = String::new();
            if let Some(mut out) = child.stdout.take() {
                let _ = out.read_to_string(&mut stdout);
            }
            if let Some(mut err) = child.stderr.take() {
                let _ = err.read_to_string(&mut stderr);
            }
            return Ok(CommandOutput {
                status,
                stdout,
                stderr,
            });
        }
        if start.elapsed() > timeout {
            stop_child(&mut child);
            return Err(anyhow!("iOS 组件执行超时（{} 秒）", timeout.as_secs()));
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

fn classify_tool_error(stderr: &str, fallback: &str, udid: Option<&str>) -> String {
    let lower = stderr.to_lowercase();
    let code =
        if lower.contains("no device") || lower.contains("not found") && lower.contains("device") {
            "DEVICE_NOT_FOUND"
        } else if lower.contains("developer mode") {
            "DEVELOPER_MODE_REQUIRED"
        } else if lower.contains("pair") || lower.contains("trust") || lower.contains("lockdown") {
            "DEVICE_NOT_PAIRED"
        } else if lower.contains("tunnel") || lower.contains("remoted") || lower.contains("rsd") {
            "TUNNEL_FAILED"
        } else if lower.contains("image") || lower.contains("developer disk") {
            "DEVELOPER_IMAGE_REQUIRED"
        } else {
            "IOS_BRIDGE_FAILED"
        };
    if !stderr.trim().is_empty() {
        // 外部工具可能在错误中回显 UDID、HOME 或配对路径。详细信息只进入
        // 节点日志，控制端仅收到稳定错误码和固定操作指引。
        let detail = redact_diagnostic(stderr, 2000, udid);
        slime_logger::sw_warn!("[location] iOS 命令失败，分类={code}，原始输出={detail}");
    }
    format!("{code}: {fallback}")
}

fn sanitize_error(error: impl std::fmt::Display) -> String {
    // 初始化/IO 错误也可能包含节点绝对路径；远程只保留通用原因。
    let text = error.to_string();
    if text.contains("/Users/") || text.contains("/home/") || text.contains("/private/var/") {
        "节点本地文件或组件路径不可访问，请检查节点数据目录权限".to_string()
    } else {
        text.chars().take(300).collect()
    }
}

fn redact_diagnostic(text: &str, max_chars: usize, udid: Option<&str>) -> String {
    let mut redacted = text.chars().take(max_chars).collect::<String>();
    if let Some(udid) = udid.filter(|value| !value.is_empty()) {
        redacted = redacted.replace(udid, "<UDID>");
    }
    if let Ok(home) = std::env::var("HOME") {
        if !home.is_empty() {
            redacted = redacted.replace(&home, "<HOME>");
        }
    }
    // 对命令行常见的 --udid=... 与配对路径做兜底脱敏。
    if let Some(start) = redacted.find("--udid=") {
        let value_start = start + "--udid=".len();
        let value_end = redacted[value_start..]
            .find(|c: char| c.is_whitespace())
            .map(|offset| value_start + offset)
            .unwrap_or(redacted.len());
        redacted.replace_range(value_start..value_end, "<UDID>");
    }
    if let Some(start) = redacted.find("--pair-record-path=") {
        let value_start = start + "--pair-record-path=".len();
        let value_end = redacted[value_start..]
            .find(|c: char| c.is_whitespace())
            .map(|offset| value_start + offset)
            .unwrap_or(redacted.len());
        redacted.replace_range(value_start..value_end, "<redacted>");
    }
    redacted
}

fn download_and_extract(asset: &ToolAsset, archive: &Path, binary: &Path) -> Result<()> {
    let response = reqwest::blocking::get(&asset.download_url())
        .with_context(|| format!("下载 {} 失败", asset.file_name))?;
    if !response.status().is_success() {
        return Err(anyhow!("下载组件失败: HTTP {}", response.status()));
    }
    let bytes = response.bytes()?;
    let digest = Sha256::digest(&bytes);
    let actual = format!("{digest:x}");
    if actual != asset.sha256 {
        return Err(anyhow!("组件 SHA-256 校验失败，已拒绝安装"));
    }
    let temp_archive = archive.with_extension("download");
    let mut file = std::fs::File::create(&temp_archive)?;
    file.write_all(&bytes)?;
    file.sync_all()?;
    std::fs::rename(&temp_archive, archive)?;

    let file = std::fs::File::open(archive)?;
    let mut zip = zip::ZipArchive::new(file)?;
    if zip.len() != 1 {
        return Err(anyhow!("组件压缩包内容不符合预期"));
    }
    let mut entry = zip.by_index(0)?;
    let expected_name = if cfg!(windows) { "ios.exe" } else { "ios" };
    let actual_name = entry
        .name()
        .map_err(|e| anyhow!("读取组件条目名失败: {}", e))?;
    if actual_name.as_ref() != expected_name {
        return Err(anyhow!("组件文件名不符合预期: {}", actual_name));
    }
    if let Some(parent) = binary.parent() {
        std::fs::create_dir_all(parent)?;
    }
    let temp_binary = binary.with_extension("tmp");
    let mut output = std::fs::File::create(&temp_binary)?;
    std::io::copy(&mut entry, &mut output)?;
    output.sync_all()?;
    drop(output);
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(&temp_binary, std::fs::Permissions::from_mode(0o755))?;
    }
    std::fs::rename(&temp_binary, binary)?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::{classify_tool_error, location_command, redact_diagnostic, resolve_amap_web_key};

    #[test]
    fn remote_tool_error_does_not_include_raw_stderr() {
        let udid = "00008130-001A2B3C4D5E6F7A";
        let stderr = format!(
            "failed for {udid} at /Users/test/Library/Application Support/com.slime.works/location"
        );
        let remote = classify_tool_error(&stderr, "设备操作失败", Some(udid));
        assert!(remote.starts_with("IOS_BRIDGE_FAILED: 设备操作失败"));
        assert!(!remote.contains(udid));
        assert!(!remote.contains("/Users/test"));
        assert!(!remote.contains("failed for"));
    }

    #[test]
    fn amap_runtime_key_prefers_environment_node_config_then_build_default() {
        assert_eq!(
            resolve_amap_web_key(Some(" env-key "), Some("file-key"), Some("build-key")).as_deref(),
            Some("env-key")
        );
        assert_eq!(
            resolve_amap_web_key(Some("  "), Some(" file-key "), Some("build-key")).as_deref(),
            Some("file-key")
        );
        assert_eq!(
            resolve_amap_web_key(None, None, Some(" build-key ")).as_deref(),
            Some("build-key")
        );
        assert_eq!(resolve_amap_web_key(None, None, Some("  ")), None);
        assert_eq!(resolve_amap_web_key(None, None, None), None);
    }

    #[test]
    fn external_location_commands_remove_amap_web_key_environment() {
        let command = location_command("go-ios");
        let removal = command
            .get_envs()
            .find(|(key, _)| key.to_string_lossy() == "AMAP_WEB_KEY");
        assert_eq!(removal.map(|(_, value)| value), Some(None));
    }

    #[test]
    fn diagnostic_redaction_hides_udid_and_pairing_argument() {
        let udid = "00008130-001A2B3C4D5E6F7A";
        let text = format!("--udid={udid} --pair-record-path=/secret/pairing");
        let redacted = redact_diagnostic(&text, 1000, Some(udid));
        assert!(!redacted.contains(udid));
        assert!(!redacted.contains("/secret/pairing"));
    }
}
