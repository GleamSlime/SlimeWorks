use super::request_context::{authorize_markdown_secret_write, RequestContext};
use super::types::*;
use super::NodeServerConfig;
use hyper::{Body, Request, Response};
use media_collection::api as media_api;
use music_player as music_api;
use novel_reader::api as novel_api;
use serde_json::{json, Value};
use std::convert::Infallible;
use std::fs;
use std::path::{Path, PathBuf};
#[path = "handlers_path_validation.rs"]
mod path_validation;
use path_validation::*;

pub use super::novel_file::read_novel_file_bytes;
pub use super::novel_image::{read_novel_epub_image_bytes, NovelCoverError};

/// 供节点小说文件下载接口复用的已登记路径校验（拒绝符号链接与未入库路径）。
pub(super) fn validate_registered_novel_file(raw: &str) -> Result<String, String> {
    validate_novel_file_path(raw, "读取小说文件失败", true)
}

// ── 流水账（ledger）动作的公共收口 ────────────────────────────────────────────

fn s_field(params: &Value, key: &str) -> String {
    params[key].as_str().unwrap_or("").to_string()
}

fn i_field(params: &Value, key: &str) -> i64 {
    params[key].as_i64().unwrap_or(0)
}

fn b_field(params: &Value, key: &str) -> bool {
    params[key].as_bool().unwrap_or(false)
}

fn u_field(params: &Value, key: &str) -> u64 {
    params[key].as_u64().unwrap_or(0)
}

/// 收信与连接自检走的是 std::net 的阻塞 TLS，必须挪出 tokio worker 线程
async fn ledger_blocking<T>(
    what: &str,
    f: impl FnOnce() -> Result<T, String> + Send + 'static,
) -> Result<T, String>
where
    T: Send + 'static,
{
    tokio::task::spawn_blocking(f)
        .await
        .map_err(|e| format!("{}后台任务失败: {}", what, e))?
}

/// iOS 虚拟定位运行时。只在桌面/无头节点编译；移动端不会进入此文件。
#[cfg(not(any(target_os = "android", target_os = "ios")))]
fn ensure_location_ready() -> Result<&'static location_module::runtime::LocationRuntime, String> {
    static RUNTIME: std::sync::OnceLock<location_module::runtime::LocationRuntime> =
        std::sync::OnceLock::new();
    if let Some(runtime) = RUNTIME.get() {
        return Ok(runtime);
    }
    let data_dir = crate::node_server::handlers::get_app_data_path("");
    let runtime = location_module::runtime::LocationRuntime::initialize(data_dir)
        .map_err(|error| format!("初始化虚拟定位服务失败: {error}"))?;
    let _ = RUNTIME.set(runtime);
    RUNTIME
        .get()
        .ok_or_else(|| "初始化虚拟定位服务失败".to_string())
}

fn ensure_ledger_ready() -> Result<(), String> {
    if ledger_module::api::ledger_is_ready() {
        return Ok(());
    }
    let path = get_app_data_path("ledger/ledger.db");
    let cfg = json!({ "db_path": path.to_string_lossy().to_string() });
    ledger_module::api::ledger_init(cfg.to_string())?;
    // 节点常驻：账本初始化后由节点侧统一托管邮件与定时记账调度，客户端不重复触发
    let _ = ledger_module::api::ledger_scheduler_start();
    Ok(())
}

/// 自适应压缩模块兜底初始化：无头节点不跑 Flutter，首次调用时用节点数据目录自建，
/// 并在启动时完成调度恢复（数据库/调度器都由 slime_node 自己负责）。
pub fn ensure_compression_ready() -> Result<(), String> {
    if compression_module::api::is_ready() {
        return Ok(());
    }
    let dir = get_app_data_path("compression");
    compression_module::api::init(&dir.to_string_lossy())?;
    slime_logger::sw_info!("[compression] 节点压缩模块初始化: {}", dir.display());
    Ok(())
}

// ── 输入法 / 跨端剪切板的惰性兜底与数据目录 ──────────────────────────────────
// 与 compression 一致：无头节点不跑 Flutter，首次被 action 或下载路由触达时
// 才用节点数据目录初始化，避免为从未使用过的节点白建库。

/// 模块数据目录的唯一出口。
///
/// 生产路径固定为 `get_app_data_path(module)`，绝不接受客户端传入目录；
/// 仅 `cfg(test)` 时切到进程级共享临时根目录，避免用例写到真实用户数据目录，
/// 以及同进程多个模块单例被不同用例分别初始化后互相踩踏。
fn module_data_dir(module: &str) -> PathBuf {
    #[cfg(test)]
    {
        test_data_root().join(module)
    }
    #[cfg(not(test))]
    {
        get_app_data_path(module)
    }
}

/// 测试专用的共享数据根目录（每进程仅创建一次）。
///
/// 输入法 / 剪切板的初始化状态是进程级静态单例，同一测试二进制里的所有用例
/// 必须共用同一个临时根目录，否则先跑的用例会把单例固定到自己的目录上。
#[cfg(test)]
pub(crate) fn test_data_root() -> &'static Path {
    static ROOT: std::sync::OnceLock<PathBuf> = std::sync::OnceLock::new();
    ROOT.get_or_init(|| {
        let dir = std::env::temp_dir().join(format!(
            "slime_node_ime_clipboard_test_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&dir);
        fs::create_dir_all(&dir).expect("创建输入法/剪切板测试数据根目录失败");
        dir
    })
    .as_path()
}

/// 输入法模块的数据目录（`<data_root>/ime`），下载路由与初始化共用同一口径。
pub(crate) fn ime_module_dir() -> PathBuf {
    module_data_dir("ime")
}

/// 剪切板模块的数据目录（`<data_root>/clipboard`），下载路由与初始化共用同一口径。
pub(crate) fn clipboard_module_dir() -> PathBuf {
    module_data_dir("clipboard")
}

/// 输入法模块惰性初始化兜底（节点动作与 `/node/ime/dict` 路由共用）。
///
/// 模块内部虽有初始化锁，这里再加一层互斥做双重检查：并发首次调用时只会有
/// 一个线程真正执行 init，其余线程等锁后看到 `is_ready()` 直接返回。
pub(crate) fn ensure_ime_ready() -> Result<(), String> {
    if ime_module::api::is_ready() {
        return Ok(());
    }
    static INIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    if ime_module::api::is_ready() {
        return Ok(());
    }
    let dir = ime_module_dir();
    ime_module::api::init_with_ime_dir(&dir.to_string_lossy())
        .map_err(|e| format!("初始化输入法模块失败: {e}"))?;
    slime_logger::sw_info!("[ime] 节点输入法模块初始化: {}", dir.display());
    Ok(())
}

/// 剪切板模块惰性初始化兜底（节点动作与 `/node/clipboard/blob` 路由共用）。
pub(crate) fn ensure_clipboard_ready() -> Result<(), String> {
    if clipboard_module::api::is_ready() {
        return Ok(());
    }
    static INIT_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = INIT_LOCK.lock().unwrap_or_else(|e| e.into_inner());
    if clipboard_module::api::is_ready() {
        return Ok(());
    }
    let dir = clipboard_module_dir();
    clipboard_module::api::init_with_clipboard_dir(&dir.to_string_lossy())
        .map_err(|e| format!("初始化剪切板模块失败: {e}"))?;
    slime_logger::sw_info!("[clipboard] 节点剪切板模块初始化: {}", dir.display());
    Ok(())
}

// ── 其它全局模块的惰性兜底 ───────────────────────────────────────────────────
// 这几家的单例都由「桌面端页面打开时」初始化，而无头节点从来不跑 Flutter，
// 于是全新 `--data-dir` 起一个节点后它们的 action 全部回「模块未初始化」：
// 客户端 `checkNodeXxxAvailable` 探测失败 → 页面显示「该节点不支持此功能」，
// 功能在远程模式下彻底不可用，且没有任何操作能让它跑起来。
//
// 这里一律仿 `ensure_ledger_ready`：第一次被调用时用本节点数据目录自己开一份。
// 惰性而不是启动时全量 init 的理由：节点可能只用来存媒体，没必要为三个从没被
// 用过的模块各建一套库；真要用时再付这一次开销。
//
// ★ 验收必须用**全新空 data-dir** 起的节点跑，否则模块单例是热的，症状会被
//   完全掩盖 —— 这正是这条缺陷长期没被发现的原因。

/// 阿里云 DDNS 兜底：无配置时用一份关闭态的空配置初始化。
/// 用户未配置 DDNS 时也应当能「打开页面看到空状态」，而不是看到「不支持」。
fn ensure_aliyun_ready() -> Result<(), String> {
    // 没有 is_ready 探针，用 get_status 的返回判断：未初始化会直接 Err。
    match aliyun_module::api::aliyun_ddns_get_status() {
        Ok(_) => return Ok(()),
        // 只有「未初始化」才兜底；其它错误（配置损坏等）要原样透出，
        // 不要在兜底里把它盖成一句成功。
        Err(e) if !e.contains("未初始化") => return Ok(()),
        Err(_) => {}
    }
    let cfg = json!({
        // 必填字段必须给全：DdnsConfig 的 access_key_id/secret 没有 serde default，
        // 少给一个就变成「解析DDNS配置失败」，等于又一次「功能不可用」。
        "access_key_id": "",
        "access_key_secret": "",
        "watch_domains": [],
        "interval_secs": 300,
        "enabled": false,
    });
    aliyun_module::api::aliyun_ddns_init(cfg.to_string())?;
    Ok(())
}

/// 节点自动化配置单独保存：采样库只存读数，客户端 SharedPreferences 也不会
/// 随节点迁移。只落非敏感配置；米家口令和令牌都不写这里。
fn node_automation_config_path(module: &str) -> PathBuf {
    get_app_data_path(module).join("node_config.json")
}

fn read_node_json(path: &Path) -> Result<Option<Value>, String> {
    if !path.exists() {
        return Ok(None);
    }
    let text = fs::read_to_string(path)
        .map_err(|e| format!("读取节点配置 {} 失败: {}", path.display(), e))?;
    let value = serde_json::from_str::<Value>(&text)
        .map_err(|e| format!("解析节点配置 {} 失败: {}", path.display(), e))?;
    if !value.is_object() {
        return Err(format!("节点配置 {} 必须是 JSON 对象", path.display()));
    }
    Ok(Some(value))
}

fn write_node_json(path: &Path, value: &Value) -> Result<(), String> {
    let text = serde_json::to_vec_pretty(value)
        .map_err(|e| format!("序列化节点配置失败: {}", e))?;
    super::atomic_file::write_bytes(path, &text)
}

fn load_saved_node_config(module: &str) -> Option<Value> {
    let path = node_automation_config_path(module);
    match read_node_json(&path) {
        Ok(value) => value,
        Err(err) => {
            // 损坏配置不能阻止节点启动；保留原文件，等用户下次显式保存时再替换。
            crate::api::logger::log_warn(&err);
            None
        }
    }
}

fn normalize_node_config(
    module: &str,
    raw: &Value,
    current: Option<String>,
) -> Result<Value, String> {
    let mut config = match raw.as_str() {
        Some(text) => serde_json::from_str::<Value>(text)
            .map_err(|e| format!("解析 {module} 配置失败: {e}"))?,
        None => raw.clone(),
    };
    if let Some(current) = current {
        let current = serde_json::from_str::<Value>(&current)
            .map_err(|e| format!("读取 {module} 当前配置失败: {e}"))?;
        let patch = config
            .as_object()
            .ok_or_else(|| format!("{module} 配置必须是 JSON 对象"))?;
        let mut merged = current
            .as_object()
            .ok_or_else(|| format!("{module} 当前配置格式错误"))?
            .clone();
        // 客户端现在可以只提交 interval_secs 等改动；未提供的账号/表号保留节点值。
        merged.extend(patch.clone());
        config = Value::Object(merged);
    }
    let object = config
        .as_object_mut()
        .ok_or_else(|| format!("{module} 配置必须是 JSON 对象"))?;
    object.insert("persist".to_string(), json!(true));
    // 数据库位置是节点部署事实，不能由远程客户端指定到任意路径。
    object.insert(
        "db_path".to_string(),
        json!(get_app_data_path(&format!("{module}/{module}.db")).to_string_lossy().to_string()),
    );
    Ok(config)
}

fn save_current_node_config(module: &str, config: &Value) -> Result<(), String> {
    write_node_json(&node_automation_config_path(module), config)
}

fn saved_node_enabled(module: &str) -> bool {
    load_saved_node_config(module)
        .and_then(|config| config.get("enabled").and_then(Value::as_bool))
        .unwrap_or(false)
}

/// 节点进程重启后恢复用户明确开启的采集。没有保存过配置的模块保持惰性初始化。
pub async fn restore_automation_on_startup() {
    if load_saved_node_config("power_stats").is_some() && saved_node_enabled("power_stats") {
        if let Err(error) = ensure_power_stats_ready()
            .map_err(|e| e.to_string())
            .and_then(|_| {
                power_stats::api::power_stats_get_config()
                    .map_err(|e| format!("读取电力配置失败: {e}"))
            })
            .and_then(|text| {
                serde_json::from_str::<Value>(&text)
                    .map_err(|e| format!("解析电力配置失败: {e}"))
            })
            .and_then(|config| {
                if config
                    .get("meter_id")
                    .and_then(Value::as_str)
                    .unwrap_or("")
                    .is_empty()
                {
                    Err("尚未配置电表号".to_string())
                } else {
                    Ok(())
                }
            })
        {
            crate::api::logger::log_warn(&format!("[node-startup] 电力轮询未恢复: {error}"));
        } else if let Err(error) = power_stats::api::power_stats_start_polling().await {
            crate::api::logger::log_warn(&format!("[node-startup] 启动电力轮询失败: {error}"));
        }
    }

    if load_saved_node_config("mijia").is_some() && saved_node_enabled("mijia") {
        if let Err(error) = ensure_mijia_ready() {
            crate::api::logger::log_warn(&format!("[node-startup] 米家模块恢复失败: {error}"));
            return;
        }
        // 设备快照通常已随库恢复；老版本或空快照则先刷新一次，避免调度器
        // 因“没有已支持设备”连续空转，直到用户手动打开页面。
        let needs_devices = mijia_module::api::mijia_get_status()
            .ok()
            .and_then(|text| serde_json::from_str::<Value>(&text).ok())
            .map(|status| {
                status.get("logged_in").and_then(Value::as_bool).unwrap_or(false)
                    && status
                        .get("supported_count")
                        .and_then(Value::as_u64)
                        .unwrap_or(0)
                        == 0
            })
            .unwrap_or(false);
        if needs_devices {
            if let Err(error) = mijia_module::api::mijia_refresh_devices().await {
                crate::api::logger::log_warn(&format!(
                    "[node-startup] 恢复米家设备列表失败，轮询仍会按间隔重试: {error}"
                ));
            }
        }
        if let Err(error) = mijia_module::api::mijia_start_polling().await {
            crate::api::logger::log_warn(&format!("[node-startup] 启动米家轮询失败: {error}"));
        }
    }
}

/// 电力统计兜底：节点是无头常驻的，理应持久化（persist=true + 独立 db_path），
/// 否则每次重启节点历史读数全丢。
fn ensure_power_stats_ready() -> Result<(), String> {
    match power_stats::api::power_stats_get_status() {
        Ok(_) => return Ok(()),
        Err(e) if !e.contains("未初始化") => return Ok(()),
        Err(_) => {}
    }
    let saved = load_saved_node_config("power_stats").unwrap_or_else(|| json!({
        // meter_id 是必填（无 serde default），给空串表示「还没配置电表」，
        // 页面据此显示空状态，而不是报「解析配置失败」。
        "meter_id": "",
        "enabled": false,
        "interval_secs": 60,
    }));
    let cfg = normalize_node_config("power_stats", &saved, None)?;
    power_stats::api::power_stats_init(cfg.to_string())?;
    Ok(())
}

/// 米家模块兜底：节点侧自建持久化库。
/// 插座采集是纯 HTTP，节点和客户端本机跑的是同一套代码，
/// 移动端不依赖节点也能统计，远程节点模式下则由节点代抓代存。
fn ensure_mijia_ready() -> Result<(), String> {
    match mijia_module::api::mijia_get_status() {
        Ok(_) => return Ok(()),
        Err(e) if !e.contains("未初始化") => return Ok(()),
        Err(_) => {}
    }
    let saved = load_saved_node_config("mijia").unwrap_or_else(|| json!({
        // 必填字段给全：username 空串表示「还没登录」，页面据此显示空状态
        "username": "",
        "enabled": false,
        "interval_secs": 300,
    }));
    let cfg = normalize_node_config("mijia", &saved, None)?;
    mijia_module::api::mijia_init(cfg.to_string())?;
    Ok(())
}

/// 米家的 FFI 面统一是 JSON 文本，集中解码并包好错误文案
fn mijia_json(raw: Result<String, String>, what: &str) -> Result<Value, String> {
    let text = raw.map_err(|e| format!("{}: {}", what, e))?;
    serde_json::from_str(&text).map_err(|e| format!("解析{}结果失败: {}", what, e))
}

fn mijia_void(raw: Result<(), String>, what: &str) -> Result<Value, String> {
    raw.map_err(|e| format!("{}: {}", what, e))?;
    Ok(json!({ "ok": true }))
}

/// Sentry 日志存储兜底：节点侧自建一份，供客户端远程查看。
///
/// **pub 是必要的**：Sentry 走的是独立 HTTP 路由（`/sentry/*`、`/api/*/store/`），
/// 那些分支在 `mod.rs` 里直接调 `sentry_log::api::*`，根本不经过
/// `dispatch_action`，所以只在 action 前缀里兜底是漏的 —— 实测全新节点的
/// `/sentry/stats` 会回 `{"error":"Sentry日志存储未初始化"}`，
/// 客户端看到的就是「日志中心一片空白」。
pub(crate) fn ensure_sentry_ready() -> Result<(), String> {
    if sentry_log::api::sentry_log_is_ready() {
        return Ok(());
    }
    let db_path = get_app_data_path("sentry_log/sentry_log.redb");
    sentry_log::api::sentry_log_init(db_path.to_string_lossy().to_string())?;
    Ok(())
}

/// ledger 的 FFI 面统一是 JSON 文本，这里集中解码并把错误文案包好
fn ledger_json(raw: Result<String, String>, what: &str) -> Result<Value, String> {
    let text = raw.map_err(|e| format!("{}失败: {}", what, e))?;
    serde_json::from_str(&text).map_err(|e| format!("解析{}结果失败: {}", what, e))
}

fn ledger_text(raw: Result<String, String>, what: &str) -> Result<Value, String> {
    let text = raw.map_err(|e| format!("{}失败: {}", what, e))?;
    Ok(json!({ "text": text }))
}

fn ledger_scalar(raw: Result<i64, String>, key: &str, what: &str) -> Result<Value, String> {
    let v = raw.map_err(|e| format!("{}失败: {}", what, e))?;
    Ok(json!({ key: v }))
}

fn ledger_flag(raw: Result<bool, String>, what: &str) -> Result<Value, String> {
    let v = raw.map_err(|e| format!("{}失败: {}", what, e))?;
    Ok(json!({ "value": v }))
}

fn ledger_void(raw: Result<(), String>, what: &str) -> Result<Value, String> {
    raw.map_err(|e| format!("{}失败: {}", what, e))?;
    Ok(json!({ "ok": true }))
}

// ── mutation 动作的结果收口 ──────────────────────────────────────────────────
// media_collection / novel_reader 的一批写接口统一返回 `Result<bool, String>`：
// 只有真正改到了数据才回 true，false 表示「目标不存在、什么都没动」。
// 早期 handler 用 `.map_err(...)?` 把 bool 直接丢掉，再无条件回 `{"ok": true}`，
// 于是对不存在的 id 做重命名/删除/移动时节点回 success:true，而数据毫无变化
// —— 正是用户报的「提示操作成功、实际数据没变」。下面几个小函数统一把 false
// 翻成带具体 id 的中文错误，避免再逐个漏掉。

/// 必填 ID 参数校验：空 id 直接报错，别让错误文案里留一个空 id
pub(crate) fn require_id(id: &str, subject: &str) -> Result<(), String> {
    if id.trim().is_empty() {
        return Err(format!("{} ID 不能为空", subject));
    }
    Ok(())
}

/// 把 `Result<bool, String>` 的 false 翻成「<对象>不存在 <id>」错误。
/// `what` 沿用各分支原有的错误前缀（如「删除文件夹失败」），`missing` 由调用方
/// 拼好带 id 的赘述（如「文件夹不存在 media_folder_x」）。
fn require_changed(raw: Result<bool, String>, what: &str, missing: String) -> Result<(), String> {
    let changed = raw.map_err(|e| format!("{}失败: {}", what, e))?;
    if !changed {
        return Err(format!("{}失败: {}", what, missing));
    }
    Ok(())
}

/// 媒体文件夹存在性校验（media_collection 没有单个查询接口，只能查全表：
/// 文件夹是小表，全量取一次比让调用方拼出幽灵父子关系便宜）。
fn ensure_media_folder_exists(folder_id: &str, what: &str) -> Result<(), String> {
    require_id(folder_id, "文件夹")?;
    let exists = media_api::get_all_media_folders()
        .map_err(|e| format!("{}失败: {}", what, e))?
        .iter()
        .any(|folder| folder.id == folder_id);
    if !exists {
        return Err(format!("{}失败: 文件夹不存在 {}", what, folder_id));
    }
    Ok(())
}

/// 小说文件夹存在性校验。
///
/// novel_reader 没有单查文件夹的接口，只能 `get_all_folders()` 全量取一次比对
/// ——文件夹是小表，全量取一次比让调用方拼出「parent_id 指向幽灵夹」或者把
/// 不存在的夹当「删成功」便宜。给这几类底层接口用：
/// `delete_folder_with_novels` 回 `Result<()>`（不存在也是静默 no-op）、
/// `create_child_folder` 不校验父夹、`move_novel_to_folder` 不校验目标夹。
fn ensure_novel_folder_exists(folder_id: &str, what: &str) -> Result<(), String> {
    require_id(folder_id, "小说文件夹")?;
    let exists = novel_api::get_all_folders()
        .map_err(|e| format!("{}失败: {}", what, e))?
        .iter()
        .any(|folder| folder.id == folder_id);
    if !exists {
        return Err(format!("{}失败: 小说文件夹不存在 {}", what, folder_id));
    }
    Ok(())
}

/// 小说文件夹 → 节点 JSON。
/// 字段风格与 `list_media_folders` 对齐：created_at 用 Unix 秒（本地 FFI 也是秒）。
pub(super) fn novel_folder_json(folder: novel_reader::types::NovelFolder) -> Value {
    json!({
        "id": folder.id,
        "name": folder.name,
        "created_at": folder.created_at.timestamp(),
        "order": folder.order,
        "parent_id": folder.parent_id,
        // 合成封面缓存版本（mtime 纳秒）；缺缓存为 null，客户端回退按需拼图
        "cover_version": novel_reader::folder_cover::folder_cover_cache_version(&folder.id),
    })
}

/// 媒体集合存在性校验：给「底层不报缺失」的接口用
/// （`delete_collection_local_files` 对不存在的集合只会回 deleted:0）。
fn ensure_media_collection_exists(collection_id: &str, what: &str) -> Result<(), String> {
    require_id(collection_id, "集合")?;
    let exists = media_api::get_all_media_collections()
        .map_err(|e| format!("{}失败: {}", what, e))?
        .iter()
        .any(|collection| collection.id == collection_id);
    if !exists {
        return Err(format!("{}失败: 集合不存在 {}", what, collection_id));
    }
    Ok(())
}

/// 分发动作到对应的处理函数。
///
/// 这里是节点动作的统一 panic 边界：单个 action 内部的 panic 只回错误，不能让
/// 常驻节点进程/连接任务跟着一起垮（客户端那边表现为连接被重置，比错误码难查）。
/// 真正的分发逻辑在 [`dispatch_action_inner`]。
pub async fn dispatch_action(
    action: &str,
    params: Value,
    config: &NodeServerConfig,
    context: RequestContext,
) -> Result<Value, String> {
    // 动作名先落成 String：panic 文案里要带上它，客户端日志才能直接定位。
    let label = format!("节点动作 {}", action);
    let guarded = crate::panic_boundary::guard_future(
        &label,
        dispatch_action_inner(action, params, config, context),
    )
    .await;
    // panic 已转成错误文案（含动作名与原因），这里只把两层 Result 摊平。
    match guarded {
        Ok(result) => result,
        Err(message) => Err(message),
    }
}

/// 带写操作幂等保护的分发入口：`operation_id` 存在时由节点缓存成功结果并串行去重。
pub async fn dispatch_action_with_idempotency(
    action: &str,
    params: Value,
    config: &NodeServerConfig,
    context: RequestContext,
    operation_id: Option<&str>,
) -> Result<Value, String> {
    let future = dispatch_action(action, params, config, context);
    match operation_id {
        Some(id) => super::idempotency::run(action, Some(id), future).await,
        None => future.await,
    }
}

async fn dispatch_action_inner(
    action: &str,
    params: Value,
    config: &NodeServerConfig,
    context: RequestContext,
) -> Result<Value, String> {
    authorize_markdown_secret_write(action, context, config.trusted_tls_termination)?;
    // 账本动作统一先确保库已打开：移动端不会替节点做初始化，兜底见 ensure_ledger_ready
    if action.starts_with("ledger_") {
        ensure_ledger_ready()?;
    }
    // 其它全局模块同理：无头节点不跑 Flutter，这些单例没人初始化。
    // 不兜底的话，全新 data-dir 起的节点上这些功能一律「模块未初始化」，
    // 客户端探测后会把整块功能判成「该节点不支持」（见各 ensure_* 的注释）。
    if action.starts_with("aliyun_") {
        ensure_aliyun_ready()?;
    }
    if action.starts_with("power_stats_") {
        ensure_power_stats_ready()?;
    }
    if action.starts_with("mijia_") {
        ensure_mijia_ready()?;
    }
    if action.starts_with("sentry_") {
        ensure_sentry_ready()?;
    }
    // 自适应压缩：调度器/数据库都由节点自己初始化，不接收 Flutter 运行时状态。
    // shutdown 不应该先把模块初始化起来再关。
    if action.starts_with("compression_") && action != "compression_shutdown" {
        ensure_compression_ready()?;
    }
    // 输入法与剪切板：同样由节点在本机数据目录下惰性自建（见 ensure_ime_ready /
    // ensure_clipboard_ready）；未知 ime_* / clipboard_* 动作由模块返回可识别的
    // `ime_unknown_action` / `clipboard_unknown_action`，供旧节点能力探测区分。
    if action.starts_with("ime_") {
        ensure_ime_ready()?;
    }
    if action.starts_with("clipboard_") {
        ensure_clipboard_ready()?;
    }
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    if action.starts_with("location_") {
        // 初始化也放进阻塞线程：reqwest blocking Client 与 SQLite 都不应在
        // async worker 上首次创建。静态 OnceLock 保证全新节点只初始化一次。
        let action = action.to_string();
        let params = params.clone();
        return tokio::task::spawn_blocking(move || {
            let runtime = ensure_location_ready()?;
            runtime.invoke(&action, params)
        })
        .await
        .map_err(|error| format!("虚拟定位后台任务失败: {error}"))?;
    }
    // 小说 AI 任务在节点进程内恢复并执行；无头模式不依赖 Flutter 初始化。
    if matches!(
        action,
        "create_novel_ai_task"
            | "list_novel_ai_tasks"
            | "get_novel_ai_task"
            | "pause_novel_ai_task"
            | "resume_novel_ai_task"
    ) {
        novel_reader::resume_novel_ai_tasks()
            .map_err(|error| format!("恢复小说 AI 检测任务失败: {}", error))?;
    }
    if let Some(result) = super::novel_details::try_handle(action, &params).await {
        return result;
    }
    // 动作分发完成后统一收尾：会改变库目录的动作必须让路径白名单立刻重算。
    // 不失效的话，刚导入的集合在 TTL 内会被判成「越界」，客户端封面一片空白。
    let result = match action {
        // ── 状态查询 ─────────────────────────────────────────────────────────
        "ping" => Ok(json!({"pong": true})),

        "get_status" => Ok(json!({
            "name": config.name,
            "port": config.port,
            // 协议版本，客户端据此判断接口兼容性
            "version": "1.0",
            // 节点构建版本（形如 1.0.0+20261117.abcdef），用于对比是否该更新
            "build_version": crate::build_version::BUILD_VERSION,
        })),

        // ── 系统指标 ─────────────────────────────────────────────────────────
        // 客户端处于全局远程节点模式时，概览面板显示的必须是节点机器的指标，
        // 不能是本机进程的。字段与 FRB 的 SystemResourceSnapshot 一一对应。
        "get_system_metrics" => {
            let snapshot = crate::api::system_metrics::get_system_resource_snapshot()
                .map_err(|e| format!("采集系统指标失败: {}", e))?;
            let node_stats = super::node_stats::snapshot();
            Ok(json!({
                "cpu_usage_percent": snapshot.cpu_usage_percent,
                "memory_used_mb": snapshot.memory_used_mb,
                "memory_total_mb": snapshot.memory_total_mb,
                "rx_kbps": snapshot.rx_kbps,
                "tx_kbps": snapshot.tx_kbps,
                "node_requests_total": node_stats.requests_total,
                "node_uplink_bytes": node_stats.uplink_bytes,
                "node_downlink_bytes": node_stats.downlink_bytes,
            }))
        }

        // ── 概览布局 ─────────────────────────────────────────────────────────
        // 布局属于节点自身数据，不依赖 Flutter SharedPreferences；revision 由
        // 节点磁盘文档权威递增，避免多个客户端用过期 revision 相互覆盖。
        "get_dashboard_layout" => {
            let document = super::dashboard_layout::get_layout()?;
            Ok(json!({ "document": document }))
        }
        "save_dashboard_layout" => {
            // 兼容 {"document": {...}} 与直接提交文档两种请求形态。
            let document = params.get("document").unwrap_or(&params);
            let saved = super::dashboard_layout::save_layout(document)?;
            Ok(json!({ "document": saved }))
        }

        // ── 自适应压缩（扫描/调度/FFmpeg/源文件策略）──────────────────────
        // 本机 FFI 与节点共用 compression_module::api::dispatch，
        // 这里只负责把阻塞的数据库/进程操作挪出 async worker。
        action if action.starts_with("compression_") => {
            let action = action.to_string();
            let mut params = params.clone();
            // 节点侧数据目录由服务启动时初始化，不能让远程 action 改写到任意目录
            if action == "compression_init" {
                return Err(
                    "压缩模块已由节点初始化，不允许远程修改压缩数据目录".to_string()
                );
            }
            // 新增/修改压缩目录必须落在显式配置的媒体库根下，拒绝任意目录
            if matches!(action.as_str(), "compression_add_directory" | "compression_update_directory")
            {
                let raw_path = params
                    .get("path")
                    .or_else(|| params.get("directory"))
                    .or_else(|| params.get("rootPath"))
                    .and_then(|value| value.as_str())
                    .map(str::to_string);
                if let Some(raw_path) = raw_path.filter(|path| !path.trim().is_empty()) {
                    let real_path =
                        validate_node_media_folder(&raw_path, "压缩目录校验失败")?;
                    let target = params
                        .as_object_mut()
                        .ok_or_else(|| "压缩参数必须是 JSON 对象".to_string())?;
                    for key in ["path", "directory", "rootPath"] {
                        if target.contains_key(key) {
                            target.insert(key.to_string(), json!(real_path));
                        }
                    }
                } else if action == "compression_add_directory" {
                    return Err("压缩目录校验失败: 缺少目录路径".to_string());
                }
            }
            tokio::task::spawn_blocking(move || {
                compression_module::api::dispatch(&action, params)
            })
            .await
            .map_err(|e| format!("压缩后台任务失败: {}", e))?
        }

        // ── 输入法 / 跨端剪切板（节点与客户端共用纯 Rust 模块）──────────────
        // 两者都直接用 SQLite 与文件 IO，必须挪出 async worker；初始化已在
        // match 之前完成兜底，这里只做纯分发。
        action if action.starts_with("ime_") => {
            let action = action.to_string();
            let params = params.clone();
            tokio::task::spawn_blocking(move || ime_module::api::dispatch(&action, params))
                .await
                .map_err(|e| format!("输入法后台任务失败: {}", e))?
        }
        action if action.starts_with("clipboard_") => {
            let action = action.to_string();
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                clipboard_module::api::dispatch(&action, params)
            })
            .await
            .map_err(|e| format!("剪切板后台任务失败: {}", e))?
        }

        // ── 远程字幕后端任务 ────────────────────────────────────────────────
        // 本地识别/翻译依赖桌面端 asr_module，移动端不编译该模块。
        #[cfg(not(any(target_os = "android", target_os = "ios")))]
        action if action.starts_with("subtitle_task_") => {
            let action = action.to_string();
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::subtitle_tasks::handle(&action, &params)
            })
            .await
            .map_err(|e| format!("字幕任务执行失败: {}", e))?
        }

        // ── Markdown 文档库 ──────────────────────────────────────────────────
        action if action.starts_with("markdown_") => {
            let action = action.to_string();
            let params = params.clone();
            ledger_blocking("文档库", move || {
                crate::api::markdown::dispatch(&action, params)
            })
            .await
        }

        // ── 设备唤醒 ─────────────────────────────────────────────────────────
        // 魔术包必须从目标主机所在局域网发出，外网客户端经此动作中继
        "wake_host" => {
            let mac = s_field(&params, "mac");
            let target = s_field(&params, "target");
            let port = params["port"].as_u64().unwrap_or(9) as u16;
            let count = params["count"].as_u64().unwrap_or(3) as u8;
            let result = tokio::task::spawn_blocking(move || {
                super::wake::send_magic_packet(&mac, &target, port, count)
            })
            .await
            .map_err(|e| format!("唤醒任务失败: {}", e))?;
            let (target, sent) = result?;
            Ok(json!({ "target": target, "sent": sent }))
        }

        // ── 媒体集合操作 ─────────────────────────────────────────────────────
        // 节点端缩略图生成进度（客户端轮询展示状态，移动端经节点取数时同样可见）
        "get_thumb_progress" => {
            let (total, completed) = super::media_handler::thumb_generation_progress();
            Ok(json!({
                "total": total.to_string(),
                "completed": completed.to_string(),
            }))
        }

        // ── 视频/音频振幅（波形）─────────────────────────────────────────
        // 客户端只要几 KB 的 JSON：解码在本节点做，绝不让客户端（尤其移动端）
        // 把整段视频拉过去自己跑 ffmpeg。
        // read=只读缓存（没有就回 null，不触发计算）；ensure=没有则生成并落盘。
        "read_media_waveform" | "ensure_media_waveform" => {
            let raw_path = params["file_path"].as_str().unwrap_or("");
            if raw_path.is_empty() {
                return Err("missing file_path".to_string());
            }
            let roots = super::path_guard::read_roots();
            let real = super::path_guard::resolve_file_within(raw_path, &roots, true)
                .map_err(|_| "生成振幅失败: 文件不存在、为符号链接或不在已配置的媒体库根目录内".to_string())?;
            let is_av = real
                .extension()
                .and_then(|value| value.to_str())
                .and_then(media_collection::MediaKind::from_extension)
                .map(|kind| matches!(kind, media_collection::MediaKind::Video | media_collection::MediaKind::Audio))
                .unwrap_or(false);
            if !is_av {
                return Err("生成振幅失败: 仅支持音视频媒体文件".to_string());
            }
            let file_path = real.to_string_lossy().to_string();
            let bins = (params["bins"].as_u64().unwrap_or(1200) as u32).clamp(64, 4096);
            let data = if action == "read_media_waveform" {
                crate::api::media_collection::read_video_waveform(file_path, bins)
            } else {
                crate::api::media_collection::ensure_video_waveform(file_path, bins)
                    .map_err(|e| format!("生成振幅失败: {}", e))?
                    .into()
            };
            Ok(json!({ "data": data, "bins": bins }))
        }

        // 重新扫描封面：客户端指定范围（集合 id 列表 / 文件夹子树 / 不传=全部），
        // 后台按客户端封面宽度补生成缺失的封面，进度由 get_thumb_progress 上报。
        // force=true 为覆盖模式：先清掉这些集合已有的节点缩略图缓存再重生成。
        "rescan_media_covers" => {
            let width = params["width"].as_u64().unwrap_or(240) as u32;
            let force = params["force"].as_bool().unwrap_or(false);
            let collections = media_api::get_all_media_collections()
                .map_err(|e| format!("获取媒体集合失败: {}", e))?;
            let wanted_ids: Option<std::collections::HashSet<String>> =
                params["collection_ids"].as_array().map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str())
                        .map(|s| s.to_string())
                        .collect()
                });
            let targets: Vec<_> = if let Some(wanted) = wanted_ids {
                collections
                    .into_iter()
                    .filter(|c| wanted.contains(&c.id))
                    .collect()
            } else if let Some(folder_id) = params["folder_id"].as_str().filter(|s| !s.is_empty()) {
                let subtree = collect_descendant_folder_ids(folder_id);
                collections
                    .into_iter()
                    .filter(|c| c.folder_id.as_ref().is_some_and(|f| subtree.contains(f)))
                    .collect()
            } else {
                collections
            };
            let count = targets.len();
            if force {
                // 覆盖模式：集合封面与集合内资源的节点缓存都要先作废，
                // 否则 generate_thumbnail_bytes 三级缓存命中会原样吐回旧图
                for collection in &targets {
                    if let Some(cover) = collection.cover_path.as_ref() {
                        if !cover.is_empty() {
                            media_api::invalidate_node_thumbnail(cover.clone(), width);
                        }
                    }
                    // 读取失败不能当成「集合没有资源」静默跳过：否则覆盖重扫会
                    // 报成功，但实际上一半集合的旧缩略图根本没作废。
                    let items = media_api::get_media_collection_items(collection.id.clone())
                        .map_err(|e| {
                            format!("读取集合 {} 的资源失败: {}", collection.id, e)
                        })?;
                    for item in items {
                        media_api::invalidate_node_thumbnail(item.file_path, width);
                    }
                }
            }
            spawn_import_thumbnail_generation(&targets, width);
            Ok(json!({ "count": count.to_string() }))
        }

        "list_media_collections" => {
            let collections = media_api::get_all_media_collections()
                .map_err(|e| format!("获取媒体集合失败: {}", e))?;
            // 体积/条数直接查聚合表（写入路径维护），不再为了填一个 total_size
            // 把整张 media_items 冷加载进内存 —— 那是闲置后首次取数的主要耗时。
            let aggregates: std::collections::HashMap<_, _> =
                media_api::get_all_collection_aggregates()
                    .map_err(|e| format!("获取集合聚合失败: {}", e))?
                    .into_iter()
                    .map(|a| (a.collection_id.clone(), a))
                    .collect();

            let result: Vec<Value> = collections
                .into_iter()
                .map(|c| {
                    let aggregate = aggregates.get(&c.id);
                    // 口径与本地一致：stat 过就用现存值（失效资源不计），没 stat 过退回条目记录值
                    let total_size = aggregate.map(|a| a.display_size()).unwrap_or(0);
                    let item_count = aggregate
                        .and_then(|a| a.live_count)
                        .unwrap_or(c.item_count as u32);
                    // 时间戳与本地 FFI 保持一致（Unix 秒），避免客户端解析失败导致排序错乱
                    json!({
                        "id": c.id,
                        "title": c.title,
                        "folder_path": c.folder_path,
                        "folder_id": c.folder_id,
                        "cover_path": c.cover_path,
                        "item_count": item_count.to_string(),
                        "created_at": c.created_at.timestamp(),
                        "updated_at": c.updated_at.timestamp(),
                        "total_size": total_size.to_string(),
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "list_media_folders" => {
            let folders = media_api::get_all_media_folders()
                .map_err(|e| format!("获取媒体文件夹失败: {}", e))?;
            let result: Vec<Value> = folders
                .into_iter()
                .map(|f| {
                    // 时间戳与本地 FFI 保持一致（Unix 秒）
                    json!({
                        "id": f.id,
                        "name": f.name,
                        "created_at": f.created_at.timestamp(),
                        "order": f.order,
                        "parent_id": f.parent_id,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "get_media_collection_items" => {
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            let items = media_api::get_media_collection_items(collection_id)
                .map_err(|e| format!("获取媒体项失败: {}", e))?;
            let result: Vec<Value> = items
                .into_iter()
                .map(|item| {
                    json!({
                        "id": item.id,
                        "collection_id": item.collection_id,
                        "title": item.title,
                        "file_path": item.file_path,
                        "kind": item.kind.as_str(),
                        "file_size": item.file_size.to_string(),
                        "modified_at": item.modified_at,
                        "width": item.width,
                        "height": item.height,
                        "duration_ms": item.duration_ms.map(|d| d.to_string()),
                        "order": item.order,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        // 批量判断节点侧源文件是否还在：远程卡片据此显示「丢失」角标。
        // 必须走读取白名单，不能把它变成「拿授权码探测任意绝对路径」的接口；
        // 路径不存在或越界一律回 false，与 /node/media 的 404/403 语义对应。
        "check_media_paths_exist" => {
            let paths: Vec<String> = params["paths"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(str::to_string))
                        .collect()
                })
                .unwrap_or_default();
            if paths.len() > 2000 {
                return Err("单批路径数量超过上限 2000".to_string());
            }
            // canonicalize/stat 在外置或网络卷上可能阻塞数秒，必须离开
            // tokio worker；否则 SMB 失联时一个存在性请求会拖住整个节点服务。
            let result = tokio::task::spawn_blocking(move || {
                let roots = super::path_guard::read_roots();
                paths
                    .iter()
                    .map(|raw| super::path_guard::resolve_within(raw, &roots).is_ok())
                    .collect::<Vec<bool>>()
            })
            .await
            .map_err(|e| format!("存在性检查后台任务失败: {}", e))?;
            Ok(json!(result))
        }

        "create_media_folder" => {
            let name = params["name"].as_str().unwrap_or("").to_string();
            let folder = media_api::create_media_folder(name)
                .map_err(|e| format!("创建文件夹失败: {}", e))?;
            Ok(json!({
                "id": folder.id,
                "name": folder.name,
                "created_at": folder.created_at.timestamp(),
                "order": folder.order,
                "parent_id": folder.parent_id,
            }))
        }

        "create_child_media_folder" => {
            let name = params["name"].as_str().unwrap_or("").to_string();
            let parent_id = params["parent_id"].as_str().unwrap_or("").to_string();
            // 父夹必须先存在：create_child_media_folder 底层不校验 parent_id，
            // 对幽灵 id 会「成功」建出一个 parent_id 指向不存在文件夹的孤儿夹
            // （客户端拿到 success 后刷新列表看不到它，表现为新建子文件夹没生效）。
            ensure_media_folder_exists(&parent_id, "创建子文件夹")?;
            let folder = media_api::create_child_media_folder(name, parent_id)
                .map_err(|e| format!("创建子文件夹失败: {}", e))?;
            Ok(json!({
                "id": folder.id,
                "name": folder.name,
                "created_at": folder.created_at.timestamp(),
                "order": folder.order,
                "parent_id": folder.parent_id,
            }))
        }

        "rename_media_folder" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            let name = params["name"].as_str().unwrap_or("").to_string();
            // false = 没有这个文件夹：必须报错，不能回 ok:true 骗客户端
            require_changed(
                media_api::rename_media_folder(folder_id.clone(), name),
                "重命名文件夹",
                format!("文件夹不存在 {}", folder_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "delete_media_folder" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            require_changed(
                media_api::delete_media_folder(folder_id.clone()),
                "删除文件夹",
                format!("文件夹不存在 {}", folder_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "scan_media_folders" => {
            let raw_path = params["folder_path"].as_str().unwrap_or("").to_string();
            let folder_path = validate_node_media_folder(&raw_path, "扫描媒体文件夹失败")?;
            let collections = media_api::scan_media_folders(folder_path)
                .map_err(|e| format!("扫描媒体文件夹失败: {}", e))?;
            let result: Vec<Value> = collections
                .into_iter()
                .map(|c| {
                    // 时间戳与本地 FFI 保持一致（Unix 秒）
                    json!({
                        "id": c.id,
                        "title": c.title,
                        "folder_path": c.folder_path,
                        "folder_id": c.folder_id,
                        "cover_path": c.cover_path,
                        "item_count": c.item_count.to_string(),
                        "created_at": c.created_at.timestamp(),
                        "updated_at": c.updated_at.timestamp(),
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "import_media_folder" => {
            let raw_folder_path = params["folder_path"].as_str().unwrap_or("").to_string();
            let folder_path = validate_node_media_folder(&raw_folder_path, "导入媒体文件夹失败")?;
            let generate_thumbnails = params["generate_thumbnails"].as_bool().unwrap_or(false);
            let preserve_structure = params["preserve_structure"].as_bool().unwrap_or(false);
            // 缩略图预生成宽度：客户端按自己的封面请求宽度传入，
            // 保证节点内存缓存 key 命中；缺省 240 与封面请求的默认宽度一致。
            let cover_width = params["cover_width"].as_u64().unwrap_or(240) as u32;
            // 归档目标文件夹（库内 ID）：客户端在某个远程文件夹内导入时带上，
            // 集合就落在该文件夹下，而不是节点库根目录。
            let base_folder_id = params["base_folder_id"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            // 库内显示名：客户端上传时为防磁盘覆盖可能把落盘目录唯一化
            // （照片 → 照片 (2)），库内仍按原目录名显示（同名允许共存）；
            // 旧客户端不传则维持原行为（以磁盘目录名为准）。
            let display_name = params["display_name"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            // 归档目标夹必须在导入**之前**校验：扁平导入路径下，import_media_folder
            // 已经落库了才去移动集合，父夹不存在时就会留下一条「已导入」却没挂到
            // 目标夹的集合，用户重试还会撞「该文件夹已导入」。先失败，不留副作用。
            if let Some(pid) = &base_folder_id {
                ensure_media_folder_exists(pid, "导入媒体文件夹")?;
            }
            // 按原始目录导入：扫描子目录集合，并按目录层级创建文件夹归档
            if preserve_structure {
                let collections = media_api::scan_media_folders(folder_path.clone())
                    .map_err(|e| format!("导入媒体文件夹失败: {}", e))?;
                let imported = import_collections_with_structure(
                    &folder_path,
                    collections,
                    &base_folder_id,
                    display_name.as_deref(),
                )?;
                if generate_thumbnails {
                    spawn_import_thumbnail_generation(&imported, cover_width);
                }
                return Ok(json!({
                    "id": "",
                    "title": "",
                    "folder_path": folder_path,
                    "folder_id": base_folder_id,
                    "cover_path": Value::Null,
                    "item_count": imported.len().to_string(),
                    "created_at": chrono::Utc::now().timestamp(),
                    "updated_at": chrono::Utc::now().timestamp(),
                }));
            }
            let mut collection = media_api::import_media_folder(folder_path)
                .map_err(|e| format!("导入媒体文件夹失败: {}", e))?;
            // 客户端指定显示名：磁盘目录被唯一化过，库内标题仍用原名（同名共存）
            if let Some(name) = &display_name {
                if &collection.title != name {
                    // 集合刚由 import_media_folder 建出来，false 只可能是并发被删，
                    // 这一步失败就不该继续往下假装导入成功
                    require_changed(
                        media_api::rename_media_collection(collection.id.clone(), name.clone()),
                        "重命名媒体集合",
                        format!("集合不存在 {}", collection.id),
                    )?;
                    collection.title = name.clone();
                }
            }
            let mut folder_id = collection.folder_id.clone();
            if let Some(pid) = &base_folder_id {
                // 父夹存在性已在导入前校验过（见上），这里只需确认集合本身还在
                require_changed(
                    media_api::move_media_collection_to_folder(
                        collection.id.clone(),
                        Some(pid.clone()),
                    ),
                    "移动集合",
                    format!("集合不存在 {}", collection.id),
                )?;
                folder_id = Some(pid.clone());
            }
            if generate_thumbnails {
                spawn_import_thumbnail_generation(std::slice::from_ref(&collection), cover_width);
            }
            Ok(json!({
                "id": collection.id,
                "title": collection.title,
                "folder_path": collection.folder_path,
                "folder_id": folder_id,
                "cover_path": collection.cover_path,
                "item_count": collection.item_count.to_string(),
                "created_at": collection.created_at.timestamp(),
                "updated_at": collection.updated_at.timestamp(),
            }))
        }

        // 重新扫描**已导入过**的媒体目录：绕开 import 的「该文件夹已导入」拦截，
        // 对同一 folder_path 做 upsert 覆盖。用途是「用户在节点磁盘上直接增删
        // 文件后让库同步」——这是远程/无头模式下唯一能达成该目的的入口。
        //
        // 用 `rescan_media_folder_allow_empty` 而不是裸的 `rescan_media_folder`：
        // 后者在「目录里一条媒体都不剩」时提前 Err（upsert 的 early return），
        // 而把节点上的文件全删掉恰恰是用户会主动做的事，此时必须回「集合还在、
        // item_count=0」并让聚合值/条目写实归零，既不能报成失败（那会让人以为
        // 重扫没生效），也不能假成功（留着旧条目和旧体积）。
        "rescan_media_folder" => {
            let raw_folder_path = params["folder_path"].as_str().unwrap_or("").to_string();
            require_id(&raw_folder_path, "媒体文件夹路径")?;
            let folder_path = validate_node_media_folder(&raw_folder_path, "重新扫描媒体文件夹失败")?;
            // 缩略图预生成：盘上新增的文件必然没有旁路缓存，不预热的话客户端
            // 点进去才开始出图。宽度必须与客户端封面请求一致（缓存 key 含宽度）。
            let generate_thumbnails = params["generate_thumbnails"].as_bool().unwrap_or(false);
            let cover_width = params["cover_width"].as_u64().unwrap_or(240) as u32;
            let collection = media_api::rescan_media_folder_allow_empty(folder_path.clone())
                .map_err(|e| format!("重新扫描媒体文件夹失败: {}", e))?;
            if generate_thumbnails {
                spawn_import_thumbnail_generation(std::slice::from_ref(&collection), cover_width);
            }
            Ok(json!({
                "id": collection.id,
                "title": collection.title,
                "folder_path": collection.folder_path,
                "folder_id": collection.folder_id,
                "cover_path": collection.cover_path,
                "item_count": collection.item_count.to_string(),
                "created_at": collection.created_at.timestamp(),
                "updated_at": collection.updated_at.timestamp(),
            }))
        }

        "rename_media_collection" => {
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            let title = params["title"].as_str().unwrap_or("").to_string();
            require_changed(
                media_api::rename_media_collection(collection_id.clone(), title),
                "重命名媒体集合",
                format!("集合不存在 {}", collection_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "delete_media_collection" => {
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            require_changed(
                media_api::delete_media_collection(collection_id.clone()),
                "删除媒体集合",
                format!("集合不存在 {}", collection_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "move_media_collection_to_folder" => {
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            // 空串等同于「移到根目录」，不能当成一个要校验的 folder_id
            let folder_id = params["folder_id"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            // 目标文件夹不存在时底层照样回 true（它只改 collection.folder_id），
            // 集合会挂到一个看不见的父 id 上：必须自己先校验。
            if let Some(pid) = &folder_id {
                ensure_media_folder_exists(pid, "移动媒体集合")?;
            }
            require_changed(
                media_api::move_media_collection_to_folder(collection_id.clone(), folder_id),
                "移动媒体集合",
                format!("集合不存在 {}", collection_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "delete_collection_local_files" => {
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            // delete_collection_local_files 对不存在的集合回 Ok(0)，与「集合在但文件早被
            // 外部清空」同形（都是 deleted:0）。先查存在性，否则客户端会收到一个
            // 看起来正常的 deleted:0 而不知道目标根本没删。
            ensure_media_collection_exists(&collection_id, "删除集合本地文件")?;
            // 复用本机 FFI 那套实现：除了删物理文件，它还会收掉目录树内的 .SlimeWorks
            // 缓存目录、清空后的集合目录，并把聚合表里这条集合的现存体积/条数改写掉。
            // 少了最后一步，客户端删完文件返回上一级看到的仍是删除前的旧体积。
            let deleted = media_api::delete_collection_local_files(collection_id)
                .map_err(|e| format!("删除集合本地文件失败: {}", e))?;
            Ok(json!({"deleted": deleted}))
        }

        // 删除单个条目的物理文件，但**保留集合记录**（客户端 media_library_vm_actions
        // 的 deleteRemoteItemLocalFile 走这里）。
        "delete_media_item_local_file" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            require_id(&item_id, "媒体条目")?;
            require_id(&collection_id, "集合")?;
            // 先判集合存在：集合被删/传错时 get_media_collection_items 只会回空列表，
            // 若不先判就会把「集合不存在」错报成「条目不存在」，排查时指向错误的对象。
            ensure_media_collection_exists(&collection_id, "删除条目本地文件")?;
            // 通过集合条目表定位 file_path：客户端只给条目 id，节点不能凭 id 猜路径。
            // 条目已不在库里（重复点删除、或文件早被别的流程清掉）必须报错，
            // 不能静默成功——否则用户看到「已删除」但列表里那一条还在。
            let items = media_api::get_media_collection_items(collection_id.clone())
                .map_err(|e| format!("删除条目本地文件失败: {}", e))?;
            let Some(item) = items.iter().find(|item| item.id == item_id) else {
                return Err(format!("删除条目本地文件失败: 媒体条目不存在 {}", item_id));
            };
            let file_path = item.file_path.clone();
            // 与 FFI 版 deleteMediaItemFile 用同一个底层函数：它负责删物理文件、
            // 清缩略图任务记录、重扫「拥有该条目的集合根目录」（不是文件父目录，
            // 否则会在中间层新建幽灵集合），最后把该路径从所有集合里摘掉。
            //
            // 与 delete_collection_local_files 的差别（后者刻意保留条目记录、
            // 只重算聚合表的 live 值）：这里是单条目删除，客户端删完会立刻
            // 重新拉列表，条目随重扫/purge 自然消失才符合「删掉了」的预期；
            // 若强留条目记录，点开集合仍能看到一个指向已删路径的幽灵项。
            // 返回的 bool 是「物理文件是否真被删掉」：文件早已不在时它回 false，
            // 但条目记录同样已被清理，所以这里不当错误处理，只如实回给客户端。
            let removed_file = media_api::delete_media_item_file(file_path.clone())
                .map_err(|e| format!("删除条目本地文件失败: {}", e))?;
            Ok(json!({
                "ok": true,
                "deleted_file": removed_file,
                "file_path": file_path,
            }))
        }

        // ── 资源标签 ─────────────────────────────────────────────────────────
        // 标签按资源文件路径持久化在节点自己的 redb 里：远程浏览时客户端只拿
        // 当前集合的标签即可，不依赖某台客户端的内存状态。
        "get_media_item_tags" => {
            let entries = media_api::get_all_media_item_tags()
                .map_err(|e| format!("读取资源标签失败: {}", e))?;
            Ok(json!({ "entries": entries }))
        }

        "set_media_item_tags" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            require_id(&item_id, "媒体条目")?;
            require_id(&collection_id, "集合")?;
            ensure_media_collection_exists(&collection_id, "保存资源标签")?;
            let items = media_api::get_media_collection_items(collection_id.clone())
                .map_err(|e| format!("保存资源标签失败: {}", e))?;
            let Some(item) = items.iter().find(|item| item.id == item_id) else {
                return Err(format!("保存资源标签失败: 媒体条目不存在 {}", item_id));
            };
            let tags: Vec<String> = params["tags"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str())
                        .map(|s| s.to_string())
                        .collect()
                })
                .unwrap_or_default();
            media_api::set_media_item_tags(item.file_path.clone(), tags)
                .map_err(|e| format!("保存资源标签失败: {}", e))?;
            Ok(json!({ "ok": true }))
        }

        // 截取视频当前画面作为封面：节点侧 ffmpeg 出图并写入相邻缓存，
        // 之后客户端对同一资源的封面请求会直接命中新图。
        "capture_media_item_cover" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            let collection_id = params["collection_id"].as_str().unwrap_or("").to_string();
            require_id(&item_id, "媒体条目")?;
            require_id(&collection_id, "集合")?;
            ensure_media_collection_exists(&collection_id, "截取画面作为封面")?;
            let items = media_api::get_media_collection_items(collection_id.clone())
                .map_err(|e| format!("截取画面作为封面失败: {}", e))?;
            let Some(item) = items.iter().find(|item| item.id == item_id) else {
                return Err(format!("截取画面作为封面失败: 媒体条目不存在 {}", item_id));
            };
            let position_ms = params["position_ms"].as_u64().unwrap_or(0);
            let width = params["width"].as_u64().unwrap_or(240).clamp(64, 4096) as u32;
            let path = media_api::capture_video_cover_at(
                item.file_path.clone(),
                position_ms,
                width,
            )
            .map_err(|e| format!("截取画面作为封面失败: {}", e))?;
            Ok(json!({ "path": path }))
        }

        // ── 目录扫描 ─────────────────────────────────────────────────────────
        // 反推「把本地目录拖进远程文件夹」时的落点：MediaFolder 只有库内 ID，没有磁盘路径，
        // 因此从该文件夹下已有集合的磁盘位置反推（集合目录的父目录 = 文件夹目录）。
        // 空 folder_id 表示「媒体库根目录」：所有集合的父目录即库根候选。
        "resolve_folder_upload_target" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            let (target_dir, candidates) =
                filter_upload_target_candidates(resolve_folder_target_dir(&folder_id)?);
            Ok(json!({
                "target_dir": target_dir,
                // 候选父目录：target_dir 为空时（空文件夹/歧义）供客户端走目录浏览器兜底
                "candidates": candidates,
            }))
        }

        // 显式配置媒体库根：导入/扫描/压缩/媒体读取只允许落在这些根之下。
        // 只能由已授权管理端显式设置，且逐条拒绝根目录/家目录/系统目录。
        "get_media_library_roots" => {
            let roots: Vec<String> = super::path_guard::media_library_roots()
                .iter()
                .map(|path| path.to_string_lossy().to_string())
                .collect();
            Ok(json!({ "roots": roots }))
        }

        "set_media_library_roots" => {
            let raw_roots = params
                .get("roots")
                .or_else(|| params.get("paths"))
                .and_then(|value| value.as_array())
                .ok_or_else(|| "设置媒体库根目录失败: roots 必须是字符串数组".to_string())?;
            if raw_roots.len() > 64 {
                return Err("设置媒体库根目录失败: 根目录数量超过上限 64".to_string());
            }
            let roots: Vec<String> = raw_roots
                .iter()
                .map(|value| {
                    value
                        .as_str()
                        .map(str::to_string)
                        .ok_or_else(|| "设置媒体库根目录失败: roots 只能包含字符串".to_string())
                })
                .collect::<Result<Vec<_>, _>>()?;
            let saved = super::path_guard::save_media_library_roots(&roots)?;
            Ok(json!({ "roots": saved }))
        }

        "list_directories" => {
            let path = params["path"].as_str().unwrap_or("/");
            let dir_path = Path::new(path);
            if !dir_path.exists() {
                return Err(format!("目录不存在: {}", path));
            }
            if !dir_path.is_dir() {
                return Err(format!("不是目录: {}", path));
            }
            let rd = fs::read_dir(dir_path)
                .map_err(|e| format!("读取目录失败 {}: {}", path, e))?;
            let mut entries: Vec<String> = rd
                .filter_map(|e| e.ok())
                .filter(|e| {
                    e.file_type()
                        .map(|file_type| file_type.is_dir())
                        .unwrap_or(false)
                })
                .map(|e| e.path().to_string_lossy().to_string())
                .collect();
            entries.sort();
            Ok(json!(entries))
        }

        "create_directory" => {
            let path = params["path"].as_str().unwrap_or("");
            if path.is_empty() {
                return Ok(json!(false));
            }
            let target = validate_new_directory_under_upload_roots(path, "创建目录失败")?;
            fs::create_dir_all(&target).map_err(|e| format!("创建目录失败: {}", e))?;
            Ok(json!(true))
        }

        "rename_directory" => {
            let old_path = params["old_path"].as_str().unwrap_or("");
            let new_path = params["new_path"].as_str().unwrap_or("");
            if old_path.is_empty() || new_path.is_empty() {
                return Ok(json!(false));
            }
            let old_target = super::path_guard::validate_upload_dest_dir(old_path)
                .map_err(|_| "重命名目录失败: 源目录不在已配置的媒体库根目录内".to_string())?;
            let new_target = validate_new_directory_under_upload_roots(new_path, "重命名目录失败")?;
            // 目标若已存在必须是普通目录（不能借 rename 覆盖/替换软链）
            if let Ok(meta) = fs::symlink_metadata(&new_target) {
                if meta.file_type().is_symlink() || !meta.is_dir() {
                    return Err("重命名目录失败: 目标已存在且不是普通目录".to_string());
                }
            }
            fs::rename(&old_target, &new_target)
                .map_err(|e| format!("重命名目录失败: {}", e))?;
            Ok(json!(true))
        }

        // ── 小说操作 ─────────────────────────────────────────────────────────
        "list_novels" => {
            // with_cover 默认 true：旧客户端不带该参数时行为完全不变（列表内嵌封面 base64）。
            // 新客户端传 false 时跳过逐本封面读盘 + base64 编码；另支持可选 limit/offset 分页
            // （不传 limit 仍返回全量，保持旧契约）。读库/组装 JSON 全部在阻塞线程池执行。
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::list_novels_blocking(params)
            })
            .await
            .map_err(|e| format!("获取小说列表任务失败: {}", e))?
        }

        // 最近阅读独立加载：只返回 last_read_at 非空的少量书，不读章节数/封面。
        "list_recent_novels" => {
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::list_recent_novels_blocking(&params)
            })
            .await
            .map_err(|e| format!("获取最近阅读任务失败: {}", e))?
        }

        // 章节数补齐：节点侧解析书籍并落盘 chapter_counts.json。
        // 客户端在远程模式下按批调用（每批 limit 本），逐批回填卡片上的「章节 N」。
        // 只补没有记录的 id；解析失败的也不写伪值，让卡片继续显示「--」留待下次重试。
        "compute_chapter_counts" => {
            // 逐本解析属于 CPU/IO 重活：放进阻塞线程池，且只统计章节数不产生正文内容。
            // 全量已命中时只扫一遍 id 并立即返回，不再每批克隆 10 万条元数据/读盘解析 JSON。
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::compute_chapter_counts_blocking(&params)
            })
            .await
            .map_err(|e| format!("章节数补齐任务失败: {}", e))?
        }

        "search_all_novels" => {
            let keyword = params["keyword"].as_str().unwrap_or("").to_string();
            if keyword.is_empty() {
                return Ok(json!([]));
            }
            // 全库扫描本身是重 CPU/IO，且旧实现直接跑在 async 分发线程上；
            // 这里统一进阻塞线程池，并支持 folder_id 与 with_cover=false 跳过命中书封面读盘/编码。
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::search_all_novels_blocking(keyword, &params)
            })
            .await
            .map_err(|e| format!("搜索小说任务失败: {}", e))?
        }

        "search_all_novels_page" => {
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::search_all_novels_page_blocking(&params)
            })
            .await
            .map_err(|e| format!("分页搜索小说任务失败: {}", e))?
        }

        "search_novels_by_title" => {
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::search_novels_by_title_blocking(&params)
            })
            .await
            .map_err(|e| format!("书名搜索任务失败: {}", e))?
        }

        "get_novel_search_index_status" => {
            tokio::task::spawn_blocking(super::novel_read::get_novel_search_index_status_blocking)
                .await
                .map_err(|e| format!("读取搜索索引状态任务失败: {}", e))?
        }

        "ensure_novel_search_index" => {
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::ensure_novel_search_index_blocking(&params)
            })
            .await
            .map_err(|e| format!("启动搜索索引构建任务失败: {}", e))?
        }

        "search_in_novel" => {
            let raw_path = params["file_path"].as_str().unwrap_or("");
            let file_path = validate_novel_file_path(raw_path, "搜索小说内容失败", true)?;
            let keyword = params["keyword"].as_str().unwrap_or("").to_string();
            let matches = tokio::task::spawn_blocking(move || {
                novel_api::search_in_novel(file_path, keyword)
            })
            .await
            .map_err(|e| format!("搜索小说内容后台任务失败: {}", e))?
            .map_err(|e| format!("搜索小说内容失败: {}", e))?;
            let result: Vec<Value> = matches
                .into_iter()
                .map(|m| {
                    json!({
                        "chapter_index": m.chapter_index,
                        "chapter_title": m.chapter_title,
                        "position": m.position,
                        "snippet": m.snippet,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        // ── 客户端日志上报 ─────────────────────────────────────────────────
        // 客户端（尤其移动端）出问题时，界面上往往只剩"没数据"，而排查需要的
        // 上下文全在客户端本地日志里。让客户端把本地日志批次推到节点，
        // 节点落盘到 logs/client_YYYY-MM-DD.log，之后可以直接在节点机器上
        // grep / tail，不用远程连客户端。
        //
        // params: { client: "android", app_version: "1.0.0", lines: ["..."] }
        "report_client_log" => {
            let client = s_field(&params, "client");
            let app_version = s_field(&params, "app_version");
            let lines: Vec<String> = params["lines"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str())
                        .map(|s| s.to_string())
                        .collect()
                })
                .unwrap_or_default();
            if lines.is_empty() {
                return Err("lines 不能为空".to_string());
            }
            // 单批上限：防止异常客户端把整库日志一次灌进来撑爆磁盘
            let accepted = lines.len().min(2000);
            let header = format!(
                "[客户端 {} / v{}] 上报 {} 行",
                if client.is_empty() { "未知" } else { &client },
                if app_version.is_empty() {
                    "?"
                } else {
                    &app_version
                },
                accepted
            );
            match crate::api::logger::append_client_log(&header, &lines[..accepted]) {
                Ok(path) => Ok(json!({
                    "accepted": accepted,
                    "path": path,
                    "message": format!("已接收 {} 行", accepted),
                })),
                Err(e) => Err(format!("写入客户端日志失败: {}", e)),
            }
        }

        // ── 结构化设备调试日志 ─────────────────────────────────────────────
        "report_debug_logs" => {
            let result = tokio::task::spawn_blocking(move || {
                super::debug_logs::append_from_params(params)
            })
            .await
            .map_err(|e| format!("设备日志写入后台任务失败: {e}"))?;
            if let Err(error) = &result {
                // 错误可能包含非法 level 等客户端原文，先脱敏再写节点自身日志。
                slime_logger::log_warn(&format!(
                    "设备调试日志写入失败: {}",
                    super::debug_logs::sanitize_for_node_log(error)
                ));
            }
            result
        }
        "get_debug_log_settings" => Ok(super::debug_logs::get_settings(config)),
        "create_debug_log_read_token" => {
            super::debug_logs::create_read_token(config)
        }
        "set_debug_log_access" => {
            let enabled = params["enabled"]
                .as_bool()
                .ok_or_else(|| "enabled 必须是布尔值".to_string())?;
            super::debug_logs::set_http_enabled(config, enabled)
        }
        "list_debug_log_devices" => {
            // /node/call 已通过节点授权；App 内查看不依赖浏览器 HTTP 公开开关。
            tokio::task::spawn_blocking(super::debug_logs::list_devices)
                .await
                .map_err(|e| format!("读取设备列表后台任务失败: {e}"))?
        }
        "query_debug_log_events" => {
            // 仅 GET /logs/api/* 受 http_enabled 限制；授权 action 不受影响。
            tokio::task::spawn_blocking(move || {
                super::debug_logs::query_events(params)
            })
            .await
            .map_err(|e| format!("查询设备日志后台任务失败: {e}"))?
        }
        "export_debug_log_events" => {
            // 导出同样只通过授权 action；网页下载另受 HTTP 开关控制。
            tokio::task::spawn_blocking(move || {
                super::debug_logs::export_events_action(params)
            })
            .await
            .map_err(|e| format!("导出设备日志后台任务失败: {e}"))?
        }

        "get_novel_content" => {
            let raw_path = params["file_path"].as_str().unwrap_or("");
            let file_path = validate_novel_file_path(raw_path, "获取小说内容失败", true)?;
            let content = tokio::task::spawn_blocking(move || {
                novel_api::get_novel_content(file_path)
            })
            .await
            .map_err(|e| format!("获取小说内容后台任务失败: {}", e))?
            .map_err(|e| format!("获取小说内容失败: {}", e))?;
            // ★ 默认**不下发正文**，只给章节骨架（id/title/index）。
            // 正文一律由 `get_chapter_content` 按章取。
            //
            // 之前把每章 content 一并塞进响应：TXT 解析器给每章都填了
            // `Some(全文片段)`，一本 5MB 的 txt 就是 5MB 全量下载后才渲染第一屏，
            // 移动端/弱网下表现为"打开书一直转圈、很久才出字"。
            // 客户端现在按章懒加载，这里就不该再背着全书体积。
            //
            // `with_content=true` 保留全量语义（调试/离线导出用），
            // 但默认路径必须是轻的。
            let with_content = params["with_content"].as_bool().unwrap_or(false);
            Ok(json!({
                "novel_id": content.novel_id,
                "chapters": content.chapters.into_iter().map(|c| json!({
                    "id": c.id,
                    "title": c.title,
                    "content": if with_content { c.content } else { None },
                    "index": c.index.to_string(),
                })).collect::<Vec<_>>(),
            }))
        }

        "get_chapter_content" => {
            let raw_path = params["file_path"].as_str().unwrap_or("");
            let file_path = validate_novel_file_path(raw_path, "获取章节内容失败", true)?;
            let chapter_index = params["chapter_index"].as_u64().unwrap_or(0) as usize;
            // 默认保持内嵌图片（兼容旧客户端）；远程阅读新客户端传 false，
            // EPUB 只返回图片资源路径，由 /node/novel_epub_image 按需取图。
            let inline_images = params["inline_images"].as_bool().unwrap_or(true);
            let content = tokio::task::spawn_blocking(move || {
                novel_api::get_chapter_content_with_options(
                    file_path,
                    chapter_index,
                    inline_images,
                )
            })
            .await
            .map_err(|e| format!("获取章节内容后台任务失败: {}", e))?
            .map_err(|e| format!("获取章节内容失败: {}", e))?;
            Ok(json!(content))
        }

        "sample_novel_for_detection" => {
            let raw_path = params["file_path"].as_str().unwrap_or("");
            let file_path =
                validate_novel_file_path(raw_path, "提取小说检测样本失败", true)?;
            let title = params["title"].as_str().unwrap_or("").to_string();
            let author = params["author"].as_str().map(|value| value.to_string());
            let max_sample_chars = params["max_sample_chars"].as_u64().unwrap_or(1200) as usize;
            let max_samples = params["max_samples"].as_u64().unwrap_or(24) as usize;
            let document = novel_api::sample_novel_for_detection(
                file_path,
                title,
                author,
                max_sample_chars,
                max_samples,
            )
            .await
            .map_err(|error| format!("提取小说检测样本失败: {}", error))?;
            Ok(json!(document))
        }

        "create_novel_ai_task" => {
            let novel_ids = params["novel_ids"]
                .as_array()
                .ok_or_else(|| "创建小说 AI 检测任务失败: novel_ids 必须是数组".to_string())?
                .iter()
                .map(|value| {
                    value.as_str().map(str::to_string).ok_or_else(|| {
                        "创建小说 AI 检测任务失败: novel_ids 只能包含字符串".to_string()
                    })
                })
                .collect::<Result<Vec<_>, _>>()?;
            let model = serde_json::from_value(params["model"].clone())
                .map_err(|error| format!("创建小说 AI 检测任务失败: model 参数错误: {}", error))?;
            let ignore_cache = params["ignore_cache"].as_bool().unwrap_or(false);
            let include_items = params["include_items"].as_bool().unwrap_or(false);
            let snapshot =
                novel_reader::create_novel_ai_task_with_options(
                    novel_ids,
                    model,
                    ignore_cache,
                    include_items,
                )
                .map_err(|error| format!("创建小说 AI 检测任务失败: {}", error))?;
            Ok(json!(snapshot))
        }

        "list_novel_ai_tasks" => {
            let limit = params["limit"]
                .as_u64()
                .unwrap_or(novel_reader::DEFAULT_LIST_LIMIT as u64)
                as usize;
            let include_items = params["include_items"].as_bool().unwrap_or(false);
            let snapshots =
                novel_reader::list_novel_ai_tasks_with_options(limit, include_items)
                    .map_err(|error| format!("列出小说 AI 检测任务失败: {}", error))?;
            Ok(json!(snapshots))
        }

        "get_novel_ai_task" => {
            let task_id = params["task_id"].as_str().unwrap_or("").trim().to_string();
            if task_id.is_empty() {
                return Err("获取小说 AI 检测任务失败: task_id 不能为空".to_string());
            }
            let include_items = params["include_items"].as_bool().unwrap_or(false);
            let snapshot = novel_reader::get_novel_ai_task_with_options(task_id, include_items)
                .map_err(|error| format!("获取小说 AI 检测任务失败: {}", error))?;
            Ok(json!(snapshot))
        }

        "pause_novel_ai_task" => {
            let task_id = params["task_id"].as_str().unwrap_or("").trim().to_string();
            if task_id.is_empty() {
                return Err("暂停小说 AI 检测任务失败: task_id 不能为空".to_string());
            }
            let include_items = params["include_items"].as_bool().unwrap_or(false);
            let snapshot = novel_reader::pause_novel_ai_task_with_options(task_id, include_items)
                .map_err(|error| format!("暂停小说 AI 检测任务失败: {}", error))?;
            Ok(json!(snapshot))
        }

        "resume_novel_ai_task" => {
            let task_id = params["task_id"].as_str().unwrap_or("").trim().to_string();
            if task_id.is_empty() {
                return Err("继续小说 AI 检测任务失败: task_id 不能为空".to_string());
            }
            let include_items = params["include_items"].as_bool().unwrap_or(false);
            let snapshot = novel_reader::resume_novel_ai_task_with_options(task_id, include_items)
                .map_err(|error| format!("继续小说 AI 检测任务失败: {}", error))?;
            Ok(json!(snapshot))
        }

        // ── 小说正文批注（与本机 FFI 共用持久化实现）────────────────────────
        "list_novel_annotations" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            require_id(&novel_id, "小说")?;
            let raw = novel_api::list_novel_annotations(novel_id)
                .map_err(|error| format!("列出小说批注失败: {}", error))?;
            let annotations = serde_json::from_str::<Value>(&raw)
                .map_err(|error| format!("解析小说批注结果失败: {}", error))?;
            // 节点 data 直接是数组，不能把 FFI 的 JSON 字符串再包一层。
            Ok(json!(annotations))
        }

        "upsert_novel_annotation" => {
            let annotation_json = params["annotation_json"]
                .as_str()
                .ok_or_else(|| "保存小说批注失败: annotation_json 必须是字符串".to_string())?;
            let raw = novel_api::upsert_novel_annotation(annotation_json.to_string())
                .map_err(|error| format!("保存小说批注失败: {}", error))?;
            let annotation = serde_json::from_str::<Value>(&raw)
                .map_err(|error| format!("解析小说批注结果失败: {}", error))?;
            Ok(json!(annotation))
        }

        "delete_novel_annotation" => {
            let annotation_id = params["annotation_id"].as_str().unwrap_or("").to_string();
            require_id(&annotation_id, "批注")?;
            require_changed(
                novel_api::delete_novel_annotation(annotation_id.clone()),
                "删除小说批注",
                format!("批注不存在 {}", annotation_id),
            )?;
            Ok(json!({"ok": true}))
        }

        // ── 小说文件夹（本机 FFI 的小说库文件夹能力在无头模式下的镜像）──────
        // 客户端在远程模式下把文件夹操作分流到这里；合成 id
        // `remote-folder:<nodeId>:<rawFolderId>` 的 rawId 就是这里的 folder_id。
        "list_novel_folders" => {
            tokio::task::spawn_blocking(super::novel_read::list_novel_folders_blocking)
                .await
                .map_err(|e| format!("获取小说文件夹任务失败: {}", e))?
        }

        // 缓存缺失时客户端按需触发补生成（批量一次请求，不按书逐本发）。
        // 只刷新请求的文件夹自身，祖先链失效重生成仍由内容变更写路径负责。
        "ensure_novel_folder_covers" => {
            // 旧实现逐个文件夹重新克隆 10 万条元数据且在 async 线程同步生成；
            // 现在整批只取一次快照并移入阻塞线程池。
            let params = params.clone();
            tokio::task::spawn_blocking(move || {
                super::novel_read::ensure_folder_covers_blocking(&params)
            })
            .await
            .map_err(|e| format!("生成小说文件夹封面任务失败: {}", e))?
        }

        "create_novel_folder" => {
            let name = params["name"].as_str().unwrap_or("").trim().to_string();
            if name.is_empty() {
                return Err("创建小说文件夹失败: 文件夹名称不能为空".to_string());
            }
            // 底层 create_folder 是顶级文件夹（parent_id = None）；子夹走 create_child_folder。
            // 客户端若传了 parent_id 就按父子语义建，避免建出来却挂不到期望位置。
            let parent_id = params["parent_id"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            let folder = match parent_id {
                Some(parent_id) => {
                    // ★ create_child_folder 不校验父夹：不先判会建出 parent_id
                    //   指向幽灵夹的孤儿文件夹（UI 上永远看不见、也进不去）
                    ensure_novel_folder_exists(&parent_id, "创建子小说文件夹")?;
                    novel_api::create_child_folder(name, parent_id)
                        .map_err(|e| format!("创建小说文件夹失败: {}", e))?
                }
                None => novel_api::create_folder(name)
                    .map_err(|e| format!("创建小说文件夹失败: {}", e))?,
            };
            Ok(novel_folder_json(folder))
        }

        "rename_novel_folder" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            let name = params["name"].as_str().unwrap_or("").trim().to_string();
            require_id(&folder_id, "小说文件夹")?;
            if name.is_empty() {
                return Err("重命名小说文件夹失败: 文件夹名称不能为空".to_string());
            }
            // rename_folder 回 Result<bool>：false = 夹不存在（底层已有正确语义）
            require_changed(
                novel_api::rename_folder(folder_id.clone(), name),
                "重命名小说文件夹",
                format!("小说文件夹不存在 {}", folder_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "delete_novel_folder" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            require_id(&folder_id, "小说文件夹")?;
            // 底层语义：删除文件夹本身，其中的书籍移回根目录（不是删书）
            require_changed(
                novel_api::delete_folder(folder_id.clone()),
                "删除小说文件夹",
                format!("小说文件夹不存在 {}", folder_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "delete_novel_folder_with_novels" => {
            let folder_id = params["folder_id"].as_str().unwrap_or("").to_string();
            // 底层 delete_folder_with_novels 回 Result<()>：夹不存在时是静默 no-op
            //（"没删掉任何东西"和"删成功了"同形），必须自己先判存在性
            ensure_novel_folder_exists(&folder_id, "删除小说文件夹及书籍")?;
            novel_api::delete_folder_with_novels(folder_id)
                .map_err(|e| format!("删除小说文件夹及书籍失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "reorder_novel_folders" => {
            // 客户端拖拽排序：folder_ids 是按新顺序排好的完整 id 列表。
            // batch_update_folder_orders 回 Result<()>，对不存在的 id 静默跳过，
            // 所以这里先校验——列表里出现不存在的夹说明客户端状态过期，
            // 静默跳过会让「排序保存成功」与「顺序其实没变」同形。
            let folder_ids: Vec<String> = params["folder_ids"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(|s| s.to_string()))
                        .collect()
                })
                .unwrap_or_default();
            if folder_ids.is_empty() {
                return Err("排序小说文件夹失败: folder_ids 不能为空".to_string());
            }
            // 一次性建存在性集合，避免逐个全表扫
            let existing: std::collections::HashSet<String> = novel_api::get_all_folders()
                .map_err(|e| format!("排序小说文件夹失败: {}", e))?
                .into_iter()
                .map(|f| f.id)
                .collect();
            for folder_id in &folder_ids {
                if !existing.contains(folder_id) {
                    return Err(format!(
                        "排序小说文件夹失败: 小说文件夹不存在 {}",
                        folder_id
                    ));
                }
            }
            novel_api::batch_update_folder_orders(folder_ids)
                .map_err(|e| format!("排序小说文件夹失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "clear_all_novels" => {
            let clear_ai_cache = params["clear_ai_cache"]
                .as_bool()
                .unwrap_or(false);
            let cleared = novel_api::get_all_novels()
                .map_err(|e| format!("清空小说库失败: {}", e))?
                .len();
            novel_api::clear_all_novels(clear_ai_cache)
                .map_err(|e| format!("清空小说库失败: {}", e))?;
            Ok(json!({
                "cleared": cleared.to_string(),
                "ai_cache_cleared": clear_ai_cache,
            }))
        }

        "delete_novel" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            // remove_novel 对不存在的 id 回 Ok(false)：那是「没这本书」，
            // 不是「删成功了」，必须翻成错误否则书架一直报删除成功。
            require_changed(
                novel_api::remove_novel(novel_id.clone()),
                "删除小说",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "update_novel_tags" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            let tags: Vec<String> = params["tags"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(|s| s.to_string()))
                        .collect()
                })
                .unwrap_or_default();
            require_changed(
                novel_api::update_novel_tags(novel_id.clone(), tags),
                "更新小说标签",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true}))
        }

        // ── 小说导入（远程/无头模式）────────────────────────────────────────
        // 之前节点侧**没有任何导入 action**，客户端 `scanFolder()` 也是纯本机
        // FFI：远程模式下点「扫描」会把书导进**本机库**（远程模式不可见），
        // 提示「已导入 N 本」但书库里没有——典型的假成功。
        "scan_novel_folder" => {
            let raw_folder_path = params["folder_path"].as_str().unwrap_or("");
            let folder_path =
                validate_novel_folder_path(raw_folder_path, "扫描小说文件夹失败")?;
            let target_folder_id = params["target_folder_id"]
                .as_str()
                .map(|value| value.to_string())
                .filter(|value| !value.is_empty());
            if folder_path.trim().is_empty() {
                return Err("扫描小说文件夹失败: folder_path 不能为空".to_string());
            }
            if !std::path::Path::new(&folder_path).is_dir() {
                return Err(format!("扫描小说文件夹失败: 目录不存在 {}", folder_path));
            }
            if let Some(folder_id) = target_folder_id.as_deref() {
                ensure_novel_folder_exists(folder_id, "扫描小说文件夹")?;
            }
            // 先记下「扫之前库里有什么」：batched 接口会在扫描过程中就入库，
            // 所以必须在调用**之前**取快照，否则拿返回的 novels 去和入库后的
            // 库比对，会把本次新增的全算成「已存在」（实测首扫就报「未新增」）。
            let existing: std::collections::HashSet<String> = novel_api::get_all_novels()
                .map_err(|e| format!("扫描小说文件夹失败: {}", e))?
                .into_iter()
                .map(|n| n.file_path)
                .collect();

            // batched 接口是给桌面端做进度用的；节点一次调完即可
            // （batch_size 给大值，让它一趟返回全部）。
            let batches = novel_api::scan_novels_folder_batched(folder_path.clone(), 100_000)
                .map_err(|e| format!("扫描小说文件夹失败: {}", e))?;
            if batches.is_empty() {
                return Err(format!(
                    "扫描小说文件夹失败: 目录下没有可导入的书 {}",
                    folder_path
                ));
            }
            let mut total = 0usize;
            let mut seen = std::collections::HashSet::new();
            for batch in &batches {
                for n in &batch.novels {
                    // 同一文件在一趟扫描里可能出现在多个 batch，先按 return 去重
                    if !seen.insert(n.file_path.clone()) {
                        continue;
                    }
                    total += 1;
                }
            }
            let fresh_novels: Vec<_> = novel_api::get_all_novels()
                .map_err(|e| format!("扫描小说文件夹失败: {}", e))?
                .into_iter()
                .filter(|novel| !existing.contains(&novel.file_path))
                .collect();
            let preserve_structure = params["preserve_directory_structure"]
                .as_bool()
                .unwrap_or(false);
            if preserve_structure {
                let scanned_paths: Vec<String> = batches
                    .iter()
                    .flat_map(|batch| batch.novels.iter().map(|novel| novel.file_path.clone()))
                    .collect();
                novel_api::organize_novels_by_source_path(
                    scanned_paths,
                    folder_path.clone(),
                    target_folder_id.clone(),
                )
                .map_err(|error| format!("按原目录整理小说失败: {}", error))?;
            }
            let fresh_ids: Vec<String> = fresh_novels.iter().map(|n| n.id.clone()).collect();
            if let Some(folder_id) = target_folder_id.as_deref().filter(|_| !preserve_structure) {
                let results = novel_api::move_novels_to_folder_batch(
                    fresh_ids.clone(),
                    Some(folder_id.to_string()),
                )
                .map_err(|e| format!("移动小说到文件夹失败: {}", e))?;
                if results.iter().any(|moved| !moved) {
                    return Err("移动小说到文件夹失败: 小说不存在".to_string());
                }
            }
            let fresh = fresh_ids.len();
            Ok(json!({
                "imported": fresh.to_string(),
                "found": total.to_string(),
                "ids": fresh_ids,
                // 重复扫描时不报错、但如实说清「一本都没新增」
                "message": if fresh == 0 {
                    format!("{} 本已在库中，未新增", total)
                } else {
                    format!("新增 {} 本", fresh)
                },
            }))
        }

        // 节点自报小说上传落点：客户端不再自带绝对路径（旧值 `/` 会往根目录写文件）。
        // 目录由节点创建，路径不出节点机器，也才谈得上被上传白名单放行。
        "novel_upload_dir" => {
            let dir = novel_upload_dir();
            std::fs::create_dir_all(&dir)
                .map_err(|e| format!("创建小说上传目录失败: {}", e))?;
            Ok(json!({ "dir": dir.to_string_lossy().to_string() }))
        }

        // 按文件路径导入（客户端「导入文件」那条路）
        "import_novels" => {
            let paths: Vec<String> = params["file_paths"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(|s| s.to_string()))
                        .collect()
                })
                .unwrap_or_default();
            if paths.is_empty() {
                return Err("导入小说失败: file_paths 不能为空".to_string());
            }
            let paths: Vec<String> = paths
                .iter()
                .map(|path| validate_novel_file_path(path, "导入小说失败", false))
                .collect::<Result<Vec<_>, _>>()?;
            let target_folder_id = params["target_folder_id"]
                .as_str()
                .map(|value| value.to_string())
                .filter(|value| !value.is_empty());
            if let Some(folder_id) = target_folder_id.as_deref() {
                ensure_novel_folder_exists(folder_id, "导入小说")?;
            }
            let novels = match target_folder_id.as_deref() {
                Some(folder_id) => {
                    novel_api::add_novel_to_folder(paths, folder_id.to_string())
                        .map_err(|e| format!("导入小说失败: {}", e))?
                }
                None => novel_api::add_novel(paths)
                    .map_err(|e| format!("导入小说失败: {}", e))?,
            };
            Ok(json!({
                "imported": novels.len().to_string(),
                "ids": novels.iter().map(|n| n.id.clone()).collect::<Vec<_>>(),
            }))
        }

        // 远程书阅读进度。
        //
        // 之前节点侧**没有**这个 action，客户端远程阅读路径也从不保存进度：
        // 用户读到第 20 章、关掉、再打开还是第 1 章，且没有任何提示。
        // 底层 `novel_reader::api::update_reading_progress` 一直是有的。
        "update_reading_progress" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            // 0.0~1.0 的归一化进度；越界钳一下而不是报错（前端偶尔算不准）
            let raw = params["progress"].as_f64().unwrap_or(0.0);
            let progress = if raw.is_finite() {
                raw.clamp(0.0, 1.0)
            } else {
                0.0
            } as f32;
            require_changed(
                novel_api::update_reading_progress(novel_id.clone(), progress),
                "更新阅读进度",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true, "progress": progress}))
        }

        // 远程书库拖拽排序：把新的 custom_order 写回节点。
        "update_novel_order" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            let order = params["order"].as_i64().unwrap_or(0) as i32;
            require_changed(
                novel_api::update_novel_order(novel_id.clone(), order),
                "更新书籍排序",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true, "order": order}))
        }

        "set_novel_favorite" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            let is_favorite = params["is_favorite"].as_bool().unwrap_or(false);
            require_changed(
                novel_api::set_novel_favorite(novel_id.clone(), is_favorite),
                "设置收藏状态",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "update_novel_info" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            let title = params["title"].as_str().map(|s| s.to_string());
            let author = params["author"].as_str().map(|s| s.to_string());
            let notes = params["notes"].as_str().map(|s| s.to_string());
            let tags: Option<Vec<String>> = params.get("tags").map(|v| {
                v.as_array()
                    .map(|arr| {
                        arr.iter()
                            .filter_map(|v| v.as_str().map(|s| s.to_string()))
                            .collect()
                    })
                    .unwrap_or_default()
            });

            // 先查存在性：update_novel_info 本身返回 Result<()>，对不存在的 id
            // 是静默 no-op，不先判就会把「书不存在」当成功回给客户端。
            // 同时记录原收藏状态，用于第二步失败时回滚。
            let previous_favorite = novel_api::get_all_novels()
                .map_err(|e| format!("更新小说信息失败: {}", e))?
                .iter()
                .find(|novel| novel.id == novel_id)
                .map(|novel| novel.is_favorite);
            let Some(previous_favorite) = previous_favorite else {
                return Err(format!("更新小说信息失败: 小说不存在 {}", novel_id));
            };

            // 如果有 is_favorite 字段则先更新收藏状态
            if let Some(is_favorite) = params.get("is_favorite").and_then(|v| v.as_bool()) {
                // 不再 `let _ =` 吞错：写失败要让调用方知道这次更新没全成
                require_changed(
                    novel_api::set_novel_favorite(novel_id.clone(), is_favorite),
                    "设置收藏状态",
                    format!("小说不存在 {}", novel_id),
                )?;
            }

            if let Err(e) =
                novel_api::update_novel_info(novel_id.clone(), title, author, notes, tags)
            {
                // 收藏已写入但元数据失败：回滚收藏，避免「收藏变了、标题没变」的半提交状态。
                if params.get("is_favorite").and_then(|v| v.as_bool()).is_some() {
                    let _ = novel_api::set_novel_favorite(novel_id.clone(), previous_favorite);
                }
                return Err(format!("更新小说信息失败: {}", e));
            }
            Ok(json!({"ok": true}))
        }

        "move_novel_to_folder" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            // 空串等同于「移到未分组的根」，不当作一个要校验的 folder_id
            let folder_id = params["folder_id"]
                .as_str()
                .map(|s| s.trim().to_string())
                .filter(|s| !s.is_empty());
            // 目标夹不存在时 move_novel_to_folder 只把 folder_id 写进书里就回 true：
            // 书会挂到一个再也不会有卡片的幽灵夹上（正文还在，但用户在 UI 里"丢了"书）。
            // 所以移入非根目录前先判目标夹存在。
            if let Some(target) = folder_id.as_deref() {
                ensure_novel_folder_exists(target, "移动小说到文件夹")?;
            }
            require_changed(
                novel_api::move_novel_to_folder(novel_id.clone(), folder_id),
                "移动小说到文件夹",
                format!("小说不存在 {}", novel_id),
            )?;
            Ok(json!({"ok": true}))
        }

        "update_novel_cover_base64" => {
            let novel_id = params["novel_id"].as_str().unwrap_or("").to_string();
            let image_base64 = params["image_base64"].as_str().unwrap_or("");
            let ext = params["image_ext"].as_str().unwrap_or("png");

            if novel_id.is_empty() || image_base64.is_empty() {
                return Err("novel_id or image_base64 is empty".to_string());
            }

            // 解码并保存到临时文件
            let bytes =
                base64::Engine::decode(&base64::engine::general_purpose::STANDARD, image_base64)
                    .map_err(|e| format!("Base64 解码失败: {}", e))?;

            let temp_path = write_temp_image(&bytes, ext)?;
            let copy_path = temp_path.clone();
            let result = novel_api::update_novel_cover(novel_id, temp_path)
                .map_err(|e| format!("更新小说封面失败: {}", e));
            // 临时文件用完即删：不清理会随每次封面上传无限堆积在系统临时目录
            let _ = fs::remove_file(&copy_path);
            result?;
            Ok(json!({"ok": true}))
        }

        // ── 智能文件夹（通过 media_collection redb 存储） ────────────────────
        "list_smart_folders" => {
            let smart_folders = media_api::get_all_smart_folders()
                .map_err(|e| format!("获取智能文件夹失败: {}", e))?;
            let result: Vec<Value> = smart_folders
                .iter()
                .map(|sf| {
                    json!({
                        "id": sf.id,
                        "name": sf.name,
                        "regexPattern": sf.regex_pattern,
                        "keywords": sf.keywords,
                        "targetFolderIds": sf.target_folder_ids,
                        "regexTarget": sf.regex_target.as_str(),
                        "fileTypeFilter": sf.file_type_filter.as_str(),
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "create_smart_folder" => {
            let name = params["name"].as_str().unwrap_or("").to_string();
            let regex_pattern = params["regex_pattern"].as_str().unwrap_or("").to_string();
            let keywords: Vec<String> = params["keywords"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let regex_target = params["regex_target"]
                .as_str()
                .unwrap_or("collectionName")
                .to_string();
            let file_type_filter = params["file_type_filter"]
                .as_str()
                .unwrap_or("all")
                .to_string();
            let target_folder_ids: Vec<String> = params["target_folder_ids"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let sf = media_api::create_smart_folder(
                name,
                regex_pattern,
                keywords,
                regex_target,
                file_type_filter,
                target_folder_ids,
            )
            .map_err(|e| format!("创建智能文件夹失败: {}", e))?;
            Ok(json!({
                "id": sf.id,
                "name": sf.name,
                "regexPattern": sf.regex_pattern,
                "keywords": sf.keywords,
                "targetFolderIds": sf.target_folder_ids,
                "regexTarget": sf.regex_target.as_str(),
                "fileTypeFilter": sf.file_type_filter.as_str(),
            }))
        }

        "update_smart_folder" => {
            let id = params["id"].as_str().unwrap_or("").to_string();
            let name = params["name"].as_str().unwrap_or("").to_string();
            let regex_pattern = params["regex_pattern"].as_str().unwrap_or("").to_string();
            let keywords: Vec<String> = params["keywords"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let regex_target = params["regex_target"]
                .as_str()
                .unwrap_or("collectionName")
                .to_string();
            let file_type_filter = params["file_type_filter"]
                .as_str()
                .unwrap_or("all")
                .to_string();
            let target_folder_ids: Vec<String> = params["target_folder_ids"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let sf = media_api::update_smart_folder(
                id,
                name,
                regex_pattern,
                keywords,
                regex_target,
                file_type_filter,
                target_folder_ids,
            )
            .map_err(|e| format!("更新智能文件夹失败: {}", e))?;
            Ok(json!({
                "id": sf.id,
                "name": sf.name,
                "regexPattern": sf.regex_pattern,
                "keywords": sf.keywords,
                "targetFolderIds": sf.target_folder_ids,
                "regexTarget": sf.regex_target.as_str(),
                "fileTypeFilter": sf.file_type_filter.as_str(),
            }))
        }

        "delete_smart_folder" => {
            let target_id = params["id"].as_str().unwrap_or("").to_string();
            // 与 A 组同一类缺陷：delete_smart_folder 回 Result<bool>，
            // false = 没有这个智能文件夹，以前被 map_err 丢掉后照样回 ok:true。
            require_changed(
                media_api::delete_smart_folder(target_id.clone()),
                "删除智能文件夹",
                format!("智能文件夹不存在 {}", target_id),
            )?;
            Ok(json!({"ok": true}))
        }

        // ── 阿里云 DDNS 操作 ─────────────────────────────────────────────────
        "aliyun_get_status" => {
            let status = aliyun_module::api::aliyun_ddns_get_status()
                .map_err(|e| format!("获取阿里云状态失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&status).map_err(|e| format!("解析阿里云状态失败: {}", e))?;
            Ok(parsed)
        }

        "aliyun_get_logs" => {
            let logs = aliyun_module::api::aliyun_ddns_get_logs()
                .map_err(|e| format!("获取阿里云日志失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&logs).map_err(|e| format!("解析阿里云日志失败: {}", e))?;
            Ok(parsed)
        }

        "aliyun_get_watch_domains" => {
            let config = aliyun_module::api::aliyun_ddns_get_config()
                .map_err(|e| format!("获取阿里云配置失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&config).map_err(|e| format!("解析阿里云配置失败: {}", e))?;
            Ok(parsed.get("watch_domains").cloned().unwrap_or(json!([])))
        }

        "aliyun_check_and_update" => {
            let result = aliyun_module::api::aliyun_ddns_check_and_update()
                .await
                .map_err(|e| format!("阿里云检查更新失败: {}", e))?;
            Ok(json!({"result": result}))
        }

        // ── 系统小组件统一只读快照 ───────────────────────────────────────────
        // 与现有查询 action 一样允许从节点持久化配置恢复模块；初始化只恢复
        // 既有配置，不主动抓取或启动轮询。其它真实错误仍保持 Err。
        "widget_get_snapshot" => {
            let kind = s_field(&params, "kind");
            let did = s_field(&params, "did");
            match kind.as_str() {
                "power" => ensure_power_stats_ready()?,
                "mijia" => ensure_mijia_ready()?,
                // 书库首次读取会自行懒加载数据库，无需额外初始化。
                "library" => {}
                _ => {}
            }
            // 书库聚合需遍历元数据与阅读统计，放入阻塞线程池避免占用 async worker。
            let snapshot = if kind == "library" {
                tokio::task::spawn_blocking(move || {
                    crate::api::widget::widget_get_snapshot(kind, String::new())
                })
                .await
                .map_err(|error| format!("书库 Widget 快照任务失败: {error}"))??
            } else {
                crate::api::widget::widget_get_snapshot(kind, did)?
            };
            serde_json::from_str(&snapshot)
                .map_err(|error| format!("解析 Widget 快照失败: {error}"))
        }

        // ── 电力定时统计操作 ───────────────────────────────────────────────────
        "power_stats_get_config" => {
            ensure_power_stats_ready()?;
            let config = power_stats::api::power_stats_get_config()
                .map_err(|e| format!("读取电力统计配置失败: {}", e))?;
            let parsed: Value = serde_json::from_str(&config)
                .map_err(|e| format!("解析电力统计配置失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_get_status" => {
            ensure_power_stats_ready()?;
            let status = power_stats::api::power_stats_get_status()
                .map_err(|e| format!("获取电力统计状态失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&status).map_err(|e| format!("解析状态失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_get_summary" => {
            let summary = power_stats::api::power_stats_get_summary()
                .map_err(|e| format!("获取电力统计汇总失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&summary).map_err(|e| format!("解析汇总失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_get_aggregated" => {
            let range = params["range"].as_str().unwrap_or("1day").to_string();
            let aggregated = power_stats::api::power_stats_get_aggregated(range)
                .map_err(|e| format!("获取电力聚合数据失败: {}", e))?;
            let parsed: Value = serde_json::from_str(&aggregated)
                .map_err(|e| format!("解析聚合数据失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_get_logs" => {
            let logs = power_stats::api::power_stats_get_logs()
                .map_err(|e| format!("获取电力抓取日志失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&logs).map_err(|e| format!("解析日志失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_update_config" => {
            ensure_power_stats_ready()?;
            let current = power_stats::api::power_stats_get_config().ok();
            let normalized = normalize_node_config(
                "power_stats",
                &params["config_json"],
                current,
            )?;
            power_stats::api::power_stats_update_config(normalized.to_string())
                .map_err(|e| format!("更新电力统计配置失败: {}", e))?;
            save_current_node_config("power_stats", &normalized)?;
            Ok(json!({"ok": true}))
        }

        "power_stats_fetch_once" => {
            let result = power_stats::api::power_stats_fetch_once()
                .await
                .map_err(|e| format!("电力抓取失败: {}", e))?;
            let parsed: Value =
                serde_json::from_str(&result).map_err(|e| format!("解析读数失败: {}", e))?;
            Ok(parsed)
        }

        "power_stats_start_polling" => {
            power_stats::api::power_stats_start_polling()
                .await
                .map_err(|e| format!("启动电力轮询失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "power_stats_stop_polling" => {
            power_stats::api::power_stats_stop_polling()
                .await
                .map_err(|e| format!("停止电力轮询失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "power_stats_set_enabled" => {
            let enabled = params["enabled"].as_bool().unwrap_or(false);
            power_stats::api::power_stats_set_enabled(enabled)
                .map_err(|e| format!("设置电力统计开关失败: {}", e))?;
            let config = power_stats::api::power_stats_get_config()
                .map_err(|e| format!("读取电力统计配置失败: {}", e))?;
            let config = normalize_node_config("power_stats", &Value::String(config), None)?;
            save_current_node_config("power_stats", &config)?;
            Ok(json!({"ok": true}))
        }

        // ── 米家设备操作（与本机 FFI 同一套 Rust 模块）─────────────────────────
        "mijia_get_status" => mijia_json(mijia_module::api::mijia_get_status(), "获取米家状态"),

        "mijia_get_config" => mijia_json(mijia_module::api::mijia_get_config(), "获取米家配置"),

        "mijia_update_config" => {
            // 口令不在 config 里：节点只透传非敏感字段，并自己决定持久化路径。
            ensure_mijia_ready()?;
            let current = mijia_module::api::mijia_get_config().ok();
            let config = normalize_node_config("mijia", &params["config_json"], current)?;
            mijia_void(mijia_module::api::mijia_update_config(config.to_string()), "更新米家配置")?;
            save_current_node_config("mijia", &config)?;
            Ok(json!({"ok": true, "polling": mijia_module::api::mijia_is_polling()}))
        }

        "mijia_set_enabled" => {
            let enabled = params["enabled"].as_bool().unwrap_or(false);
            mijia_void(mijia_module::api::mijia_set_enabled(enabled), "设置米家开关")?;
            let config = mijia_module::api::mijia_get_config()
                .map_err(|e| format!("读取米家配置失败: {}", e))?;
            let config = normalize_node_config("mijia", &Value::String(config), None)?;
            save_current_node_config("mijia", &config)?;
            if enabled {
                // 未登录时保留“已启用”配置，登录成功/进程重启后再恢复采集。
                mijia_module::api::mijia_start_polling().await.map_err(|e| format!("启动米家轮询失败: {e}"))?;
            } else {
                mijia_module::api::mijia_stop_polling().await.map_err(|e| format!("停止米家轮询失败: {e}"))?;
            }
            Ok(json!({"ok": true, "polling": mijia_module::api::mijia_is_polling()}))
        }

        "mijia_login" => {
            let username = params["username"].as_str().unwrap_or_default().to_string();
            let password = params["password"].as_str().unwrap_or_default().to_string();
            // 口令仅进节点内存（模块内不落盘、不进日志），此处也不回显
            let user_id = mijia_module::api::mijia_login(username, password)
                .await
                .map_err(|e| format!("小米云登录失败: {}", e))?;
            Ok(json!({"user_id": user_id}))
        }

        "mijia_logout" => mijia_void(mijia_module::api::mijia_logout(), "退出小米云登录"),

        "mijia_qr_start" => {
            // 扫码状态机在本模块后台任务里，节点与本机跑同一套代码
            mijia_json(mijia_module::api::mijia_qr_start().await, "发起米家扫码登录")
        }

        "mijia_qr_status" => mijia_json(mijia_module::api::mijia_qr_status(), "查询米家扫码状态"),

        "mijia_qr_cancel" => mijia_void(mijia_module::api::mijia_qr_cancel(), "取消米家扫码登录"),

        "mijia_refresh_devices" => {
            mijia_json(mijia_module::api::mijia_refresh_devices().await, "刷新米家设备列表")
        }

        "mijia_get_overviews" => mijia_json(mijia_module::api::mijia_get_overviews(), "获取米家设备概览"),

        "mijia_fetch_once" => {
            let msg = mijia_module::api::mijia_fetch_once()
                .await
                .map_err(|e| format!("米家抓取失败: {}", e))?;
            Ok(json!({"result": msg}))
        }

        "mijia_start_polling" => {
            mijia_module::api::mijia_start_polling()
                .await
                .map_err(|e| format!("启动米家轮询失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "mijia_stop_polling" => {
            mijia_module::api::mijia_stop_polling()
                .await
                .map_err(|e| format!("停止米家轮询失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "mijia_set_switch" => {
            let did = params["did"].as_str().unwrap_or_default().to_string();
            require_id(&did, "设备")?;
            let on = params["on"].as_bool().unwrap_or(false);
            mijia_void(mijia_module::api::mijia_set_switch(did, on).await, "米家开关控制")
        }

        "mijia_get_trend" => {
            let did = params["did"].as_str().unwrap_or_default().to_string();
            require_id(&did, "设备")?;
            let range = params["range"].as_str().unwrap_or("1day").to_string();
            mijia_json(mijia_module::api::mijia_get_trend(did, range), "获取米家趋势")
        }

        "mijia_get_energy_stats" => {
            let did = params["did"].as_str().unwrap_or_default().to_string();
            require_id(&did, "设备")?;
            let preset = params["preset"].as_str().unwrap_or("day").to_string();
            let anchor = params["anchor"].as_str().unwrap_or_default().to_string();
            mijia_json(
                mijia_module::api::mijia_get_energy_stats(did, preset, anchor),
                "获取米家用电统计",
            )
        }

        "mijia_get_summary" => {
            let did = params["did"].as_str().unwrap_or_default().to_string();
            require_id(&did, "设备")?;
            mijia_json(mijia_module::api::mijia_get_summary(did), "获取米家统计卡片")
        }

        "mijia_get_logs" => mijia_json(mijia_module::api::mijia_get_logs(), "获取米家抓取日志"),

        "mijia_clear_logs" => mijia_void(mijia_module::api::mijia_clear_logs(), "清空米家抓取日志"),

        // ── 音乐播放器操作 ─────────────────────────────────────────────────────
        "music_list_playlists" => {
            let playlists =
                music_api::get_all_playlists().map_err(|e| format!("获取播放列表失败: {}", e))?;
            let result: Vec<Value> = playlists
                .into_iter()
                .map(|p| {
                    json!({
                        "id": p.id,
                        "name": p.name,
                        "cover_path": p.cover_path,
                        "item_count": p.item_count.to_string(),
                        "created_at": p.created_at.timestamp(),
                        "updated_at": p.updated_at.timestamp(),
                        "is_default": p.is_default,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_create_playlist" => {
            let name = params["name"].as_str().unwrap_or("").to_string();
            let playlist =
                music_api::create_playlist(name).map_err(|e| format!("创建播放列表失败: {}", e))?;
            Ok(json!({
                "id": playlist.id,
                "name": playlist.name,
                "cover_path": playlist.cover_path,
                "item_count": playlist.item_count.to_string(),
                "created_at": playlist.created_at.timestamp(),
                "updated_at": playlist.updated_at.timestamp(),
                "is_default": playlist.is_default,
            }))
        }

        "music_delete_playlist" => {
            let playlist_id = params["playlist_id"].as_str().unwrap_or("").to_string();
            music_api::delete_playlist(playlist_id)
                .map_err(|e| format!("删除播放列表失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "music_rename_playlist" => {
            let playlist_id = params["playlist_id"].as_str().unwrap_or("").to_string();
            let name = params["name"].as_str().unwrap_or("").to_string();
            music_api::rename_playlist(playlist_id, name)
                .map_err(|e| format!("重命名播放列表失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "music_get_playlist_items" => {
            let playlist_id = params["playlist_id"].as_str().unwrap_or("").to_string();
            let items = music_api::get_playlist_items(playlist_id)
                .map_err(|e| format!("获取音乐列表失败: {}", e))?;
            let result: Vec<Value> = items
                .into_iter()
                .map(|i| {
                    json!({
                        "id": i.id,
                        "playlist_id": i.playlist_id,
                        "title": i.title,
                        "artist": i.artist,
                        "album": i.album,
                        "file_path": i.file_path,
                        "duration_ms": i.duration_ms.map(|d| d.to_string()),
                        "track_number": i.track_number,
                        "disc_number": i.disc_number,
                        "year": i.year,
                        "genre": i.genre,
                        "cover_path": i.cover_path,
                        "file_size": i.file_size.to_string(),
                        "modified_at": i.modified_at.timestamp(),
                        "order": i.order,
                        "is_favorite": i.is_favorite,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_import_folder" => {
            let playlist_id = params["playlist_id"].as_str().unwrap_or("").to_string();
            let raw_folder_path = params["folder_path"].as_str().unwrap_or("");
            let folder_path = validate_node_media_folder(raw_folder_path, "导入音乐文件夹失败")?;
            let items = music_api::import_music_folder(playlist_id, folder_path)
                .map_err(|e| format!("导入音乐文件夹失败: {}", e))?;
            let result: Vec<Value> = items
                .into_iter()
                .map(|i| {
                    json!({
                        "id": i.id,
                        "playlist_id": i.playlist_id,
                        "title": i.title,
                        "artist": i.artist,
                        "album": i.album,
                        "file_path": i.file_path,
                        "duration_ms": i.duration_ms.map(|d| d.to_string()),
                        "cover_path": i.cover_path,
                        "file_size": i.file_size.to_string(),
                        "order": i.order,
                        "is_favorite": i.is_favorite,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_import_paths" => {
            let playlist_id = params["playlist_id"].as_str().unwrap_or("").to_string();
            let paths: Vec<String> = params["paths"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_str().map(String::from))
                        .collect()
                })
                .unwrap_or_default();
            let items = music_api::import_music_paths(playlist_id, paths)
                .map_err(|e| format!("导入音乐文件失败: {}", e))?;
            let result: Vec<Value> = items
                .into_iter()
                .map(|i| {
                    json!({
                        "id": i.id,
                        "playlist_id": i.playlist_id,
                        "title": i.title,
                        "artist": i.artist,
                        "album": i.album,
                        "file_path": i.file_path,
                        "duration_ms": i.duration_ms.map(|d| d.to_string()),
                        "cover_path": i.cover_path,
                        "file_size": i.file_size.to_string(),
                        "order": i.order,
                        "is_favorite": i.is_favorite,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_delete_item" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            music_api::delete_music_item(item_id)
                .map_err(|e| format!("删除音乐条目失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "music_update_item" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            let title = params["title"].as_str().map(String::from);
            let artist = params["artist"].as_str().map(String::from);
            let album = params["album"].as_str().map(String::from);
            let is_favorite = params["is_favorite"].as_bool();
            music_api::update_music_item(item_id, title, artist, album, is_favorite)
                .map_err(|e| format!("更新音乐信息失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        "music_toggle_favorite" => {
            let item_id = params["item_id"].as_str().unwrap_or("").to_string();
            let is_favorite = music_api::toggle_favorite(item_id)
                .map_err(|e| format!("切换收藏状态失败: {}", e))?;
            Ok(json!({"is_favorite": is_favorite}))
        }

        "music_get_favorites" => {
            let items =
                music_api::get_favorite_items().map_err(|e| format!("获取收藏音乐失败: {}", e))?;
            let result: Vec<Value> = items
                .into_iter()
                .map(|i| {
                    json!({
                        "id": i.id,
                        "playlist_id": i.playlist_id,
                        "title": i.title,
                        "artist": i.artist,
                        "album": i.album,
                        "file_path": i.file_path,
                        "duration_ms": i.duration_ms.map(|d| d.to_string()),
                        "cover_path": i.cover_path,
                        "file_size": i.file_size.to_string(),
                        "is_favorite": i.is_favorite,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_get_recent_played" => {
            let limit = params["limit"].as_u64().unwrap_or(50) as u32;
            let records = music_api::get_recent_played(limit)
                .map_err(|e| format!("获取最近播放失败: {}", e))?;
            let result: Vec<Value> = records
                .into_iter()
                .map(|r| {
                    json!({
                        "id": r.id,
                        "music_id": r.music_id,
                        "played_at": r.played_at.timestamp(),
                        "play_count": r.play_count,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_record_play" => {
            let music_id = params["music_id"].as_str().unwrap_or("").to_string();
            let record =
                music_api::record_play(music_id).map_err(|e| format!("记录播放失败: {}", e))?;
            Ok(json!({
                "id": record.id,
                "music_id": record.music_id,
                "played_at": record.played_at.timestamp(),
                "play_count": record.play_count,
            }))
        }

        "music_parse_cue" => {
            let cue_path = params["cue_path"].as_str().unwrap_or("").to_string();
            let sheet =
                music_api::parse_cue(cue_path).map_err(|e| format!("解析 CUE 文件失败: {}", e))?;
            Ok(json!({
                "title": sheet.title,
                "performer": sheet.performer,
                "audio_file": sheet.audio_file,
                "tracks": sheet.tracks.into_iter().map(|t| json!({
                    "title": t.title,
                    "performer": t.performer,
                    "start_ms": t.start_ms,
                    "end_ms": t.end_ms,
                    "track_number": t.track_number,
                })).collect::<Vec<_>>(),
            }))
        }

        "music_get_eq_presets" => {
            let presets =
                music_api::get_eq_presets().map_err(|e| format!("获取均衡器预设失败: {}", e))?;
            let result: Vec<Value> = presets
                .into_iter()
                .map(|p| {
                    json!({
                        "id": p.id,
                        "name": p.name,
                        "bands": p.bands,
                        "is_builtin": p.is_builtin,
                    })
                })
                .collect();
            Ok(json!(result))
        }

        "music_save_eq_preset" => {
            let name = params["name"].as_str().unwrap_or("").to_string();
            let bands: Vec<f32> = params["bands"]
                .as_array()
                .map(|arr| {
                    arr.iter()
                        .filter_map(|v| v.as_f64().map(|f| f as f32))
                        .collect()
                })
                .unwrap_or_default();
            let preset = music_api::save_eq_preset(name, bands)
                .map_err(|e| format!("保存均衡器预设失败: {}", e))?;
            Ok(json!({
                "id": preset.id,
                "name": preset.name,
                "bands": preset.bands,
                "is_builtin": preset.is_builtin,
            }))
        }

        "music_delete_eq_preset" => {
            let preset_id = params["preset_id"].as_str().unwrap_or("").to_string();
            music_api::delete_eq_preset(preset_id)
                .map_err(|e| format!("删除均衡器预设失败: {}", e))?;
            Ok(json!({"ok": true}))
        }

        // ── 流水账（记账 + 邮件账单自动入账）───────────────────────────────────
        "ledger_list_accounts" => {
            ledger_json(ledger_module::api::ledger_list_accounts(), "获取账户列表")
        }
        "ledger_upsert_account" => ledger_scalar(
            ledger_module::api::ledger_upsert_account(s_field(&params, "account_json")),
            "id",
            "保存账户",
        ),
        "ledger_delete_account" => ledger_text(
            ledger_module::api::ledger_delete_account(i_field(&params, "id")),
            "删除账户",
        ),

        "ledger_list_categories" => ledger_json(
            ledger_module::api::ledger_list_categories(s_field(&params, "direction")),
            "获取类别列表",
        ),
        "ledger_upsert_category" => ledger_scalar(
            ledger_module::api::ledger_upsert_category(s_field(&params, "category_json")),
            "id",
            "保存类别",
        ),
        "ledger_delete_category" => ledger_text(
            ledger_module::api::ledger_delete_category(i_field(&params, "id")),
            "删除类别",
        ),
        "ledger_list_tag_groups" => ledger_json(ledger_module::api_extras::ledger_list_tag_groups(), "获取标签分组"),
        "ledger_list_tags" => ledger_json(ledger_module::api_extras::ledger_list_tags(i_field(&params, "group_id")), "获取标签"),
        "ledger_upsert_tag_group" => ledger_scalar(ledger_module::api_extras::ledger_upsert_tag_group(s_field(&params, "group_json")), "id", "保存标签分组"),
        "ledger_delete_tag_group" => ledger_text(ledger_module::api_extras::ledger_delete_tag_group(i_field(&params, "id")), "删除标签分组"),
        "ledger_upsert_tag" => ledger_scalar(ledger_module::api_extras::ledger_upsert_tag(s_field(&params, "tag_json")), "id", "保存标签"),
        "ledger_upsert_tag_by_name" => ledger_json(ledger_module::api_extras::ledger_upsert_tag_by_name(s_field(&params, "name"), i_field(&params, "group_id")), "按名称保存标签"),
        "ledger_delete_tag" => ledger_text(ledger_module::api_extras::ledger_delete_tag(i_field(&params, "id")), "删除标签"),
        "ledger_merge_tag" => ledger_text(ledger_module::api_extras::ledger_merge_tag(i_field(&params, "from_id"), i_field(&params, "to_id")), "合并标签"),
        "ledger_list_tx_templates" => ledger_json(ledger_module::api_extras::ledger_list_tx_templates(), "获取记账模板"),
        "ledger_upsert_tx_template" => ledger_scalar(ledger_module::api_extras::ledger_upsert_tx_template(s_field(&params, "template_json")), "id", "保存记账模板"),
        "ledger_delete_tx_template" => ledger_text(ledger_module::api_extras::ledger_delete_tx_template(i_field(&params, "id")), "删除记账模板"),
        "ledger_mark_template_used" => ledger_void(ledger_module::api_extras::ledger_mark_template_used(i_field(&params, "id")), "标记模板使用"),
        "ledger_list_schedules" => ledger_json(ledger_module::api_extras::ledger_list_schedules(), "获取定时规则"),
        "ledger_upsert_schedule" => ledger_scalar(ledger_module::api_extras::ledger_upsert_schedule(s_field(&params, "schedule_json")), "id", "保存定时规则"),
        "ledger_set_schedule_enabled" => ledger_void(ledger_module::api_extras::ledger_set_schedule_enabled(i_field(&params, "id"), b_field(&params, "enabled")), "切换定时规则"),
        "ledger_delete_schedule" => ledger_void(ledger_module::api_extras::ledger_delete_schedule(i_field(&params, "id")), "删除定时规则"),
        "ledger_run_due_schedules" => ledger_json(ledger_module::api_extras::ledger_run_due_schedules(), "执行到点定时规则"),
        "ledger_list_attachments" => ledger_json(ledger_module::api_extras::ledger_list_attachments(s_field(&params, "tx_ids_json")), "获取流水附件"),
        "ledger_add_attachment" => ledger_json(ledger_module::api_extras::ledger_add_attachment(i_field(&params, "tx_id"), s_field(&params, "file_name"), s_field(&params, "mime_type"), s_field(&params, "data_base64")), "保存流水附件"),
        "ledger_get_attachment" => ledger_json(ledger_module::api_extras::ledger_get_attachment(i_field(&params, "id")), "读取流水附件"),
        "ledger_delete_attachment" => ledger_void(ledger_module::api_extras::ledger_delete_attachment(i_field(&params, "id")), "删除流水附件"),
        "ledger_list_backups" => ledger_json(ledger_module::api_extras::ledger_list_backups(), "获取备份记录"),
        "ledger_add_backup" => ledger_scalar(ledger_module::api_extras::ledger_add_backup(s_field(&params, "backup_json")), "id", "保存备份记录"),
        "ledger_delete_backup" => ledger_void(ledger_module::api_extras::ledger_delete_backup(i_field(&params, "id")), "删除备份记录"),
        "ledger_import_legacy" => ledger_json(ledger_module::api_extras::ledger_import_legacy(s_field(&params, "legacy_json")), "迁移旧账本数据"),
        "ledger_list_merchant_memory" => ledger_json(
            ledger_module::api::ledger_list_merchant_memory(),
            "获取商户记忆",
        ),
        "ledger_forget_merchant" => ledger_void(
            ledger_module::api::ledger_forget_merchant(s_field(&params, "merchant_key")),
            "清除商户记忆",
        ),

        "ledger_list_transactions" => ledger_json(
            ledger_module::api::ledger_list_transactions(s_field(&params, "filter_json")),
            "获取流水",
        ),
        "ledger_count_transactions" => ledger_scalar(
            ledger_module::api::ledger_count_transactions(s_field(&params, "filter_json")),
            "count",
            "统计流水条数",
        ),
        "ledger_add_transaction" => ledger_scalar(
            ledger_module::api::ledger_add_transaction(s_field(&params, "tx_json")),
            "id",
            "新增流水",
        ),
        "ledger_update_transaction" => ledger_void(
            ledger_module::api::ledger_update_transaction(s_field(&params, "tx_json")),
            "修改流水",
        ),
        "ledger_delete_transaction" => ledger_flag(
            ledger_module::api::ledger_delete_transaction(i_field(&params, "id")),
            "删除流水",
        ),
        "ledger_check_duplicate" => ledger_json(
            ledger_module::api::ledger_check_duplicate(s_field(&params, "dup_json")),
            "流水查重",
        ),

        "ledger_stats_by_day" => ledger_json(
            ledger_module::api::ledger_stats_by_day(s_field(&params, "filter_json")),
            "按天统计",
        ),
        "ledger_stats_by_category" => ledger_json(
            ledger_module::api::ledger_stats_by_category(s_field(&params, "filter_json")),
            "按类别统计",
        ),
        "ledger_stats_by_merchant" => ledger_json(
            ledger_module::api::ledger_stats_by_merchant(
                s_field(&params, "filter_json"),
                i_field(&params, "top"),
            ),
            "按商户统计",
        ),
        "ledger_stats_summary" => ledger_json(
            ledger_module::api::ledger_stats_summary(s_field(&params, "filter_json")),
            "区间汇总",
        ),
        "ledger_stats_by_month" => ledger_json(
            ledger_module::api::ledger_stats_by_month(i_field(&params, "months")),
            "按月统计",
        ),

        "ledger_list_rules" => ledger_json(ledger_module::api::ledger_list_rules(), "获取邮箱规则"),
        "ledger_upsert_rule" => ledger_scalar(
            ledger_module::api::ledger_upsert_rule(
                s_field(&params, "rule_json"),
                s_field(&params, "password"),
            ),
            "id",
            "保存邮箱规则",
        ),
        "ledger_delete_rule" => ledger_void(
            ledger_module::api::ledger_delete_rule(i_field(&params, "id")),
            "删除邮箱规则",
        ),
        "ledger_set_rule_enabled" => ledger_void(
            ledger_module::api::ledger_set_rule_enabled(
                i_field(&params, "id"),
                b_field(&params, "enabled"),
            ),
            "切换邮箱规则开关",
        ),
        "ledger_has_rule_password" => ledger_flag(
            ledger_module::api::ledger_has_rule_password(i_field(&params, "rule_id")),
            "查询邮箱口令状态",
        ),
        // 单独改/清口令。
        //
        // 「新建规则时顺手填口令」那条路是通的（upsert_rule 自带 password 参数），
        // 但「规则编辑页里专门改口令」走的是客户端 setRulePassword，它此前只在
        // `isLocal` 时调 FFI —— 远程模式下清口令会提示「已清除」，而节点上的
        // 旧口令原封不动。补上这个 action 才能让那条链路真正落到节点。
        "ledger_set_rule_password" => {
            let rule_id = i_field(&params, "rule_id");
            if rule_id <= 0 {
                return Err("设置邮箱口令失败: 规则 ID 不能为空".to_string());
            }
            // 口令允许为空串 = 清除；但规则本身必须存在，否则是假成功
            let exists = ledger_json(ledger_module::api::ledger_list_rules(), "获取邮箱规则")?
                .as_array()
                .map(|rules| {
                    rules
                        .iter()
                        .any(|r| r.get("id").and_then(|v| v.as_i64()) == Some(rule_id))
                })
                .unwrap_or(false);
            if !exists {
                return Err(format!("设置邮箱口令失败: 邮箱规则不存在 {}", rule_id));
            }
            ledger_void(
                ledger_module::api::ledger_set_rule_password(rule_id, s_field(&params, "password")),
                "设置邮箱口令",
            )
        }
        "ledger_templates" => ledger_json(ledger_module::api::ledger_templates(), "获取解析模板"),
        "ledger_parse_preview" => ledger_text(
            ledger_module::api::ledger_parse_preview(
                s_field(&params, "html"),
                s_field(&params, "template_id"),
                s_field(&params, "template_config"),
            ),
            "解析预览",
        ),

        // 联网的三个动作：阻塞 TLS 必须离开 worker 线程，口令只在这一跳短暂出现
        "ledger_check_rule" => {
            let rule_id = i_field(&params, "rule_id");
            let password = s_field(&params, "password");
            let text = ledger_blocking("邮件收信", move || {
                ledger_module::api::ledger_check_rule(rule_id, password)
            })
            .await?;
            Ok(json!({ "text": text }))
        }
        "ledger_backfill_rule" => {
            let rule_id = i_field(&params, "rule_id");
            let password = s_field(&params, "password");
            let limit = u_field(&params, "limit");
            let text = ledger_blocking("邮件历史回补", move || {
                ledger_module::api::ledger_backfill_rule(rule_id, password, limit)
            })
            .await?;
            Ok(json!({ "text": text }))
        }
        "ledger_fetch_emails" => {
            let config_json = s_field(&params, "config_json");
            let password = s_field(&params, "password");
            let limit = u_field(&params, "limit");
            let text = ledger_blocking("邮件试收取", move || {
                ledger_module::api::ledger_fetch_emails(config_json, password, limit)
            })
            .await?;
            ledger_json(Ok(text), "邮件试收取")
        }
        "ledger_test_connection" => {
            let config_json = s_field(&params, "config_json");
            let password = s_field(&params, "password");
            let want_folders = b_field(&params, "want_folders");
            let text = ledger_blocking("邮箱连接自检", move || {
                ledger_module::api::ledger_test_connection(config_json, password, want_folders)
            })
            .await?;
            ledger_json(Ok(text), "邮箱连接自检")
        }

        "ledger_list_pending" => ledger_json(
            ledger_module::api::ledger_list_pending(i_field(&params, "limit")),
            "获取待确认账单",
        ),
        "ledger_list_received_emails" => ledger_json(
            ledger_module::api::ledger_list_received_emails(i_field(&params, "limit")),
            "获取已收邮件",
        ),
        "ledger_email_transactions" => ledger_json(
            ledger_module::api::ledger_email_transactions(i_field(&params, "email_id")),
            "获取邮件对应流水",
        ),
        "ledger_pending_count" => ledger_scalar(
            ledger_module::api::ledger_pending_count(),
            "count",
            "统计待确认数",
        ),
        "ledger_confirm_tx" => ledger_void(
            ledger_module::api::ledger_confirm_tx(
                i_field(&params, "tx_id"),
                s_field(&params, "patch_json"),
            ),
            "确认入账",
        ),
        "ledger_confirm_all" => ledger_scalar(
            ledger_module::api::ledger_confirm_all(
                i_field(&params, "email_id"),
                s_field(&params, "patch_json"),
            ),
            "count",
            "整封确认入账",
        ),
        "ledger_ignore_tx" => ledger_void(
            ledger_module::api::ledger_ignore_tx(i_field(&params, "tx_id")),
            "忽略流水",
        ),
        "ledger_ignore_email" => ledger_scalar(
            ledger_module::api::ledger_ignore_email(i_field(&params, "email_id")),
            "count",
            "忽略整封邮件",
        ),
        "ledger_purge_email" => ledger_scalar(
            ledger_module::api::ledger_purge_email(i_field(&params, "email_id")),
            "count",
            "清除邮件流水",
        ),

        "ledger_scheduler_start" => {
            ledger_void(ledger_module::api::ledger_scheduler_start(), "启动自动收信")
        }
        "ledger_scheduler_stop" => {
            ledger_void(ledger_module::api::ledger_scheduler_stop(), "停止自动收信")
        }
        "ledger_scheduler_status" => ledger_json(
            ledger_module::api::ledger_scheduler_status(),
            "获取调度状态",
        ),
        "ledger_get_logs" => ledger_json(
            ledger_module::api::ledger_get_logs(i_field(&params, "limit")),
            "获取收信日志",
        ),
        "ledger_clear_logs" => ledger_void(ledger_module::api::ledger_clear_logs(), "清空收信日志"),

        // ── 未知动作 ─────────────────────────────────────────────────────────
        _ => Err(format!("不支持的动作: {}", action)),
    };
    if result.is_ok() && mutates_library_roots(action) {
        super::path_guard::invalidate_roots();
    }
    result
}

/// 会改变「节点上有哪些目录」的动作。
///
/// 允许根带 3 秒 TTL 缓存，这些动作之后必须显式失效：客户端导入完立刻请求
/// 新集合的封面，拿旧快照判会把合法路径误报成越界。
/// 宁可多列（只是重算一次 canonicalize），不可漏列（会真的读不到）。
fn mutates_library_roots(action: &str) -> bool {
    matches!(
        action,
        "scan_media_folders"
            | "import_media_folder"
            | "rescan_media_folder"
            | "delete_media_collection"
            | "delete_collection_local_files"
            | "create_directory"
            | "rename_directory"
    )
}

/// 按原始目录结构导入：以导入根目录名在 [base_folder_id] 下**新建**同名包裹
/// 文件夹（同名允许共存，不与既有文件夹合并），再按相对层级建树并移入集合；
/// 集合目录不在根目录之下时直接挂到包裹文件夹下；返回归档后的集合列表。
fn import_collections_with_structure(
    root: &str,
    collections: Vec<media_collection::MediaCollection>,
    base_folder_id: &Option<String>,
    display_name: Option<&str>,
) -> Result<Vec<media_collection::MediaCollection>, String> {
    let root_norm = root.trim_end_matches(['/', '\\']);
    // 每次导入独立成树：根层新建同名夹（与客户端本地导入语义一致），
    // 树内层级只复用本次新建的节点，绝不落进用户既有的同名旧夹。
    // 显示名优先用客户端传入的原目录名（磁盘目录可能被唯一化过）。
    let root_name = display_name
        .map(str::to_string)
        .filter(|s| !s.is_empty())
        .unwrap_or_else(|| {
            root_norm
                .rsplit(['/', '\\'])
                .find(|s| !s.is_empty())
                .unwrap_or("")
                .to_string()
        });
    let effective_base: Option<String> = if root_name.is_empty() {
        base_folder_id.clone()
    } else {
        Some(create_folder(&root_name, base_folder_id)?)
    };
    let mut folder_cache: std::collections::HashMap<String, String> =
        std::collections::HashMap::new();
    let mut imported = Vec::new();
    for collection in collections {
        // 集合目录相对导入根目录的路径（非后代目录时跳过层级创建）
        let rel = collection
            .folder_path
            .trim_end_matches(['/', '\\'])
            .strip_prefix(root_norm)
            .map(|r| r.trim_start_matches(['/', '\\']).to_string());
        let mut parent_id: Option<String> = effective_base.clone();
        if let Some(rel) = rel {
            let mut acc = String::new();
            for segment in rel.split(['/', '\\']).filter(|s| !s.is_empty()) {
                if !acc.is_empty() {
                    acc.push('/');
                }
                acc.push_str(segment);
                let folder_id = match folder_cache.get(&acc) {
                    Some(id) => id.clone(),
                    None => {
                        let folder = find_or_create_folder(segment, &parent_id)?;
                        folder_cache.insert(acc.clone(), folder.clone());
                        folder
                    }
                };
                parent_id = Some(folder_id);
            }
        }
        if let Some(pid) = parent_id {
            require_changed(
                media_api::move_media_collection_to_folder(collection.id.clone(), Some(pid)),
                "移动集合",
                format!("集合不存在 {}", collection.id),
            )?;
        }
        imported.push(collection);
    }
    Ok(imported)
}

/// 在指定父文件夹下无条件新建文件夹（同名允许共存）；返回文件夹 ID。
fn create_folder(name: &str, parent_id: &Option<String>) -> Result<String, String> {
    let folder = match parent_id {
        Some(pid) => {
            // 导入树挂在 base_folder_id 之下：那个夹必须真存在，
            // 否则整棵新树会挂到一个看不见的父 id 上（列表刷新后消失）
            ensure_media_folder_exists(pid, "创建文件夹")?;
            media_api::create_child_media_folder(name.to_string(), pid.clone())
                .map_err(|e| format!("创建文件夹失败: {}", e))?
        }
        None => media_api::create_media_folder(name.to_string())
            .map_err(|e| format!("创建文件夹失败: {}", e))?,
    };
    Ok(folder.id)
}

/// 在指定父文件夹下查找同名子文件夹，不存在时创建；返回文件夹 ID。
/// 仅供「同一棵导入树内部」的层级复用（父节点是本次新建的夹）；
/// 跨次导入的根层一律走 [create_folder]，避免把新内容混进旧夹。
fn find_or_create_folder(name: &str, parent_id: &Option<String>) -> Result<String, String> {
    let existing = match parent_id {
        Some(pid) => media_api::get_child_media_folders(pid.clone())
            .map_err(|e| format!("获取子文件夹失败: {}", e))?
            .into_iter()
            .find(|f| f.name == name),
        None => media_api::get_all_media_folders()
            .map_err(|e| format!("获取文件夹失败: {}", e))?
            .into_iter()
            .find(|f| f.parent_id.is_none() && f.name == name),
    };
    if let Some(folder) = existing {
        return Ok(folder.id);
    }
    create_folder(name, parent_id)
}

/// 由文件夹下已有集合的磁盘位置反推「上传落点」。
///
/// `MediaFolder` 只有库内 ID，没有磁盘路径，所以唯一的线索是：
/// 该文件夹下每个集合的 `folder_path` 的**父目录**就是这个文件夹在磁盘上的目录。
///
/// 返回 `(落点, 候选目录)`：
/// - 落点非空 = 该文件夹的集合都在同一个父目录，可以直接用；
/// - 落点为空 = 文件夹还没有集合、或集合散落在多个父目录（歧义），
///   此时把候选目录交给客户端，由它走节点目录浏览器让用户手选。
fn resolve_folder_target_dir(folder_id: &str) -> Result<(String, Vec<String>), String> {
    let collections =
        media_api::get_all_media_collections().map_err(|e| format!("获取媒体集合失败: {}", e))?;
    Ok(pick_folder_target_dir(folder_id, &collections))
}

/// `resolve_folder_target_dir` 的纯函数部分（不碰数据库，便于测试）。
fn pick_folder_target_dir(
    folder_id: &str,
    collections: &[media_collection::MediaCollection],
) -> (String, Vec<String>) {
    /// 收集去重后的父目录，保持出现顺序
    fn push_unique(list: &mut Vec<String>, value: String) {
        if !value.is_empty() && !list.contains(&value) {
            list.push(value);
        }
    }

    let mut own_parents: Vec<String> = Vec::new();
    let mut all_parents: Vec<String> = Vec::new();
    for collection in collections {
        let Some(parent) = Path::new(&collection.folder_path).parent() else {
            continue;
        };
        let parent = parent.to_string_lossy().to_string();
        push_unique(&mut all_parents, parent.clone());
        if collection.folder_id.as_deref() == Some(folder_id) {
            push_unique(&mut own_parents, parent);
        }
    }

    // 只有一个父目录才算无歧义；多个父目录时宁可让用户确认，也不猜一个写进去
    if own_parents.len() == 1 {
        let target = own_parents.remove(0);
        return (target, Vec::new());
    }
    if own_parents.len() > 1 {
        return (String::new(), own_parents);
    }
    (String::new(), all_parents)
}

/// 收集某文件夹及其全部子孙文件夹的库内 ID（用于按子树重扫封面）。
fn collect_descendant_folder_ids(root_id: &str) -> std::collections::HashSet<String> {
    let mut ids = std::collections::HashSet::new();
    let mut stack = vec![root_id.to_string()];
    while let Some(cur) = stack.pop() {
        if !ids.insert(cur.clone()) {
            continue;
        }
        if let Ok(children) = media_api::get_child_media_folders(cur) {
            stack.extend(children.into_iter().map(|f| f.id));
        }
    }
    ids
}

/// 导入后全量生成缩略图：收集集合内全部媒体文件与集合封面，
/// 后台线程按客户端封面请求宽度逐个生成并计入进度统计。
fn spawn_import_thumbnail_generation(
    collections: &[media_collection::MediaCollection],
    cover_width: u32,
) {
    let mut files = Vec::new();
    let mut seen = std::collections::HashSet::new();
    for collection in collections {
        // 集合封面（视频首帧/音频内嵌封面）也一并预生成：
        // 否则客户端打开文件夹时仍要现场生成，表现为「点进去才开始出图」。
        if let Some(cover) = collection.cover_path.as_ref() {
            if !cover.is_empty() && seen.insert(cover.clone()) {
                files.push(cover.clone());
            }
        }
        // 预生成是后台任务，单个集合读取失败不应中断其它集合；
        // 但必须留下日志，不能当作「该集合没有资源」静默当作成功。
        match media_api::get_media_collection_items(collection.id.clone()) {
            Ok(items) => {
                for item in items {
                    if seen.insert(item.file_path.clone()) {
                        files.push(item.file_path);
                    }
                }
            }
            Err(e) => {
                crate::api::logger::log_warn(&format!(
                    "[缩略图] 读取集合 {} 的资源失败: {}",
                    collection.id, e
                ));
            }
        }
    }
    super::media_handler::spawn_bulk_thumbnail_generation(files, cover_width);
}

/// 处理文件上传请求（待完善 multipart 解析）
pub async fn handle_upload(_req: Request<Body>) -> Result<Response<Body>, Infallible> {
    let response = NodeResponse::error("上传功能暂未实现（Rust 端）".to_string());
    Ok(Response::builder()
        .header("Content-Type", "application/json")
        .body(Body::from(serde_json::to_string(&response).unwrap()))
        .unwrap())
}

// ── 工具函数 ─────────────────────────────────────────────────────────────────

/// 读取章节计数缓存（进程内按路径+长度+mtime 缓存，避免每次列表都重读 10 万条 JSON）
pub fn load_chapter_count_map() -> std::sync::Arc<std::collections::HashMap<String, i32>> {
    super::novel_read::load_chapter_count_map_shared()
}

/// 写回章节计数缓存（与客户端本机 chapter_counts.json 同一口径：id → 章节数）
pub fn save_chapter_count_map(
    map: &std::collections::HashMap<String, i32>,
) -> Result<(), String> {
    let path = get_app_data_path("chapter_counts.json");
    let content = serde_json::to_string(map).map_err(|e| format!("序列化章节数失败: {}", e))?;
    super::atomic_file::write_bytes(&path, content.as_bytes())?;
    // 写入后立刻失效缓存，下一次读取必须看到新内容。
    super::novel_read::invalidate_chapter_count_cache();
    Ok(())
}

/// 获取应用数据路径
pub fn get_app_data_path(filename: &str) -> PathBuf {
    #[cfg(target_os = "macos")]
    {
        let home = std::env::var("HOME").unwrap_or_default();
        PathBuf::from(home)
            .join("Library/Application Support/com.slime.works")
            .join(filename)
    }
    #[cfg(target_os = "windows")]
    {
        let appdata = std::env::var("APPDATA").unwrap_or_default();
        PathBuf::from(appdata).join("slimeworks").join(filename)
    }
    #[cfg(not(any(target_os = "macos", target_os = "windows")))]
    {
        let home = std::env::var("HOME").unwrap_or_default();
        PathBuf::from(home)
            .join(".local/share/slimeworks")
            .join(filename)
    }
}

/// 远程小说上传在节点上的落点目录（只算路径，不建目录）。
///
/// 小说是「按路径登记」的（`add_novel` 不拷文件），所以上传落点必须持久。
/// 客户端过去直接传 `dest=/`，等于把文件写进节点机器的根目录：
/// 非 root 起的节点上传必然失败，root 起的节点则留下一地孤儿文件。
/// 现在落点由节点自己指定，路径不出节点机器，也才谈得上被路径白名单放行。
pub fn novel_upload_dir() -> PathBuf {
    get_app_data_path("node_uploads")
}

/// 校验小说封面文件：图片扩展名、非符号链接、canonical 后位于允许的库根
/// （媒体库根 / 应用数据封面缓存 / 已入库小说所在目录），并限制体积上限。
fn validate_novel_cover_path(raw: &str, max_bytes: u64) -> Option<PathBuf> {
    if raw.trim().is_empty() {
        return None;
    }
    if fs::symlink_metadata(Path::new(raw))
        .map(|meta| meta.file_type().is_symlink())
        .unwrap_or(false)
    {
        return None;
    }
    let real = super::path_guard::canonical_existing_file(raw).ok()?;
    let ext = real
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if !matches!(
        ext.as_str(),
        "jpg" | "jpeg" | "png" | "webp" | "gif" | "bmp" | "avif"
    ) {
        return None;
    }
    let metadata = fs::metadata(&real).ok()?;
    if metadata.len() > max_bytes {
        return None;
    }
    let read_roots = super::path_guard::read_roots();
    if is_under_any_root(&real, &read_roots) {
        return Some(real);
    }
    // 旧数据兼容：封面与已入库小说同目录（如书籍旁同名图片）
    let registered_parent = novel_api::get_all_novels()
        .map(|novels| {
            novels.iter().any(|novel| {
                Path::new(&novel.file_path)
                    .parent()
                    .and_then(|parent| parent.canonicalize().ok())
                    .map(|parent| real.starts_with(&parent))
                    .unwrap_or(false)
            })
        })
        .unwrap_or(false);
    if registered_parent {
        Some(real)
    } else {
        None
    }
}

/// 编码封面图片到 Base64（仅限小于 256KB 的图片）
pub fn encode_cover_base64(cover_path: &Option<String>) -> Option<String> {
    let raw = cover_path.as_ref()?;
    let file_path = validate_novel_cover_path(raw, 256 * 1024)?;
    let bytes = fs::read(&file_path).ok()?;
    Some(base64::Engine::encode(
        &base64::engine::general_purpose::STANDARD,
        &bytes,
    ))
}

/// 提取图片扩展名
pub fn extract_image_ext(path: &str) -> &'static str {
    let lower = path.to_lowercase();
    if lower.ends_with(".jpg") || lower.ends_with(".jpeg") {
        "jpg"
    } else if lower.ends_with(".webp") {
        "webp"
    } else {
        "png"
    }
}

/// 解析 list_novels 的 with_cover 参数。
///
/// 缺省（旧客户端不带参数）必须是 true——列表继续内嵌封面 base64，行为逐字节不变；
/// 只有显式传 false（布尔或字符串 "false"，兼容不同客户端的 JSON 习惯）才跳过封面。
pub fn novels_with_cover(params: &Value) -> bool {
    match params.get("with_cover") {
        None | Some(Value::Null) => true,
        Some(Value::Bool(b)) => *b,
        Some(Value::String(s)) => !s.eq_ignore_ascii_case("false"),
        // 其它类型按「未显式关闭」处理，保持旧口径
        Some(_) => true,
    }
}

/// 组装小说列表 JSON（list_novels 专用，独立成函数便于用纯内存数据做兼容测试）。
///
/// with_cover=false 时 cover_base64 恒为 null 且不读盘；其余字段
/// （含 cover_path/cover_ext，供客户端拼按需封面 URL 或判有无封面）两种模式完全一致。
pub fn build_novel_list_json(
    novels: Vec<novel_reader::types::NovelMetadata>,
    folder_map: &std::collections::HashMap<String, String>,
    chapter_counts: &std::collections::HashMap<String, i32>,
    params: &Value,
) -> Vec<Value> {
    let with_cover = novels_with_cover(params);
    novels
        .into_iter()
        .map(|n| {
            let cover_base64 = if with_cover {
                encode_cover_base64(&n.cover_path)
            } else {
                None
            };
            let cover_ext = extract_image_ext(n.cover_path.as_deref().unwrap_or("")).to_string();
            // 封面文件版本：mtime_ns + size；无封面为 null。客户端拼 URL 的 v 与
            // 远程缩略图磁盘缓存 key 都用它，旧节点缺该字段时客户端回退 modified_at。
            let cover_version = novel_reader::cover_cache::cover_version(n.cover_path.as_deref());
            json!({
                "id": n.id,
                "title": n.title,
                "author": n.author,
                "file_path": n.file_path,
                "format": n.format.as_str(),
                "file_size": n.file_size.to_string(),
                "modified_at": n.modified_at.to_string(),
                "added_at": n.added_at.to_string(),
                "progress": n.progress,
                // 与 FRB 本机口径一致：epoch 秒。早期直接 to_string()
                // 的 RFC 文本客户端解析不了，远程「上次阅读」永远为空。
                "last_read_at": n.last_read_at.map(|t| t.timestamp()),
                "cover_path": n.cover_path,
                "cover_base64": cover_base64,
                "cover_version": cover_version,
                "cover_ext": cover_ext,
                "folder_id": n.folder_id,
                "folder_name": n.folder_id.as_ref().and_then(|fid| folder_map.get(fid).cloned()),
                "chapter_count": chapter_counts.get(n.id.as_str()).copied(),
                "custom_order": n.custom_order,
                "is_favorite": n.is_favorite,
                "tags": n.tags,
                "notes": n.notes,
            })
        })
        .collect()
}

/// 按需读取小说封面字节（GET /node/novel_cover 的实现体）。
///
/// 路径只从书库元数据反查，绝不接受客户端直接传文件路径——授权语义与 /node/media
/// 一致（mod.rs 连接层统一校验 X-SW-Auth / ?sw_auth），但攻击面更小：
/// 拿到授权也只能取「已入库书籍的封面」，不能借道读任意文件。
/// width>0 时复用媒体线的缩略图链路（内存缓存 + JPEG），失败回退读原图。
pub fn read_novel_cover_bytes(
    novel_id: &str,
    width: u32,
) -> Result<(Vec<u8>, String), NovelCoverError> {
    if novel_id.is_empty() {
        return Err(NovelCoverError::MissingId);
    }
    let novel = novel_api::get_novel_by_id(novel_id)
        .map_err(|_| NovelCoverError::NotFound)?
        .ok_or(NovelCoverError::NotFound)?;
    let cover_path = novel
        .cover_path
        .filter(|p| !p.is_empty())
        .ok_or(NovelCoverError::NoCover)?;
    // 封面文件可能已被外部删除或路径越界：与「无封面」同一语义，客户端显示占位即可
    let Some(validated_path) = validate_novel_cover_path(&cover_path, 20 * 1024 * 1024) else {
        return Err(NovelCoverError::NoCover);
    };
    let canonical_cover = validated_path.to_string_lossy().to_string();
    // 宽度封顶：防止客户端传超大 width 让节点生成巨图耗尽内存/带宽
    let width = novel_reader::cover_cache::clamp_cover_width(width);
    if width > 0 {
        if let Some(bytes) =
            media_api::generate_thumbnail_bytes(canonical_cover.clone(), width)
        {
            return Ok((bytes, "image/jpeg".to_string()));
        }
    }
    let bytes = fs::read(&validated_path).map_err(|_| NovelCoverError::NoCover)?;
    let content_type = super::media_handler::guess_media_content_type(&canonical_cover);
    Ok((bytes, content_type))
}

/// 读取文件夹合成封面缓存（GET /node/novel_folder_cover 的实现体）。
///
/// 只接受 folder_id 并经 `folder_cover_cache_path` 的 ID 白名单映射到缓存文件，
/// 不接受任意路径；缓存缺失返回 404，由客户端退回原有六宫格按需拼图。
pub fn read_novel_folder_cover_bytes(
    folder_id: &str,
) -> Result<(Vec<u8>, String), NovelCoverError> {
    if folder_id.is_empty() {
        return Err(NovelCoverError::MissingId);
    }
    let path = novel_reader::folder_cover::folder_cover_cache_path(folder_id)
        .ok_or(NovelCoverError::NotFound)?;
    if !path.is_file() {
        return Err(NovelCoverError::NoCover);
    }
    let bytes = fs::read(&path).map_err(|_| NovelCoverError::NoCover)?;
    if bytes.is_empty() {
        return Err(NovelCoverError::NoCover);
    }
    Ok((bytes, "image/jpeg".to_string()))
}

/// 写入临时图片文件
fn write_temp_image(bytes: &[u8], ext: &str) -> Result<String, String> {
    // 扩展名白名单：ext 来自请求参数，直接拼进文件名可被塞进路径片段
    let safe_ext = match ext.trim().trim_start_matches('.').to_lowercase().as_str() {
        "jpg" | "jpeg" => "jpg",
        "png" => "png",
        "webp" => "webp",
        "gif" => "gif",
        "bmp" => "bmp",
        _ => "png",
    };
    // 使用节点应用数据目录而不是世界可写的系统临时目录，避免被预置软链劫持
    let temp_dir = get_app_data_path("node_cover_tmp");
    fs::create_dir_all(&temp_dir).map_err(|e| format!("创建临时目录失败: {}", e))?;
    // 文件名必须唯一：固定 cover.ext 会让并发封面上传互相覆盖，
    // 结果是小说 A 配上小说 B 的封面
    let unique = format!(
        "cover_{}_{}.{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0),
        safe_ext
    );
    let file_path = temp_dir.join(unique);
    let mut file = fs::OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(&file_path)
        .map_err(|e| format!("写入临时文件失败: {}", e))?;
    std::io::Write::write_all(&mut file, bytes)
        .map_err(|e| format!("写入临时文件失败: {}", e))?;
    Ok(file_path.to_string_lossy().to_string())
}

#[cfg(test)]
mod folder_target_tests {
    use super::*;
    use chrono::TimeZone;
    use media_collection::MediaCollection;

    fn collection(id: &str, folder_path: &str, folder_id: Option<&str>) -> MediaCollection {
        let ts = chrono::Utc.with_ymd_and_hms(2026, 1, 1, 0, 0, 0).unwrap();
        MediaCollection {
            id: id.to_string(),
            title: id.to_string(),
            folder_path: folder_path.to_string(),
            folder_id: folder_id.map(|s| s.to_string()),
            cover_path: None,
            item_count: 0,
            created_at: ts,
            updated_at: ts,
        }
    }

    #[test]
    fn single_parent_dir_is_the_target() {
        let collections = vec![
            collection("c1", "/library/Lori/AlbumA", Some("f1")),
            collection("c2", "/library/Lori/AlbumB", Some("f1")),
            collection("c3", "/library/Other/AlbumC", Some("f2")),
        ];
        let (target, candidates) = pick_folder_target_dir("f1", &collections);
        assert_eq!(target, "/library/Lori");
        assert!(candidates.is_empty());
    }

    #[test]
    fn ambiguous_folder_returns_candidates_and_no_target() {
        let collections = vec![
            collection("c1", "/diskA/Lori/AlbumA", Some("f1")),
            collection("c2", "/diskB/Lori/AlbumB", Some("f1")),
        ];
        let (target, candidates) = pick_folder_target_dir("f1", &collections);
        assert_eq!(target, "");
        assert_eq!(
            candidates,
            vec!["/diskA/Lori".to_string(), "/diskB/Lori".to_string()]
        );
    }

    #[test]
    fn empty_folder_falls_back_to_all_library_roots() {
        let collections = vec![
            collection("c1", "/library/A/x", Some("f1")),
            collection("c2", "/media/B/y", Some("f2")),
        ];
        let (target, candidates) = pick_folder_target_dir("f-empty", &collections);
        assert_eq!(target, "");
        // 没有该文件夹的集合时，给出所有集合的父目录供用户手选
        assert_eq!(
            candidates,
            vec!["/library/A".to_string(), "/media/B".to_string()]
        );
    }

    #[test]
    fn empty_folder_id_means_library_root() {
        // 空 folder_id 表示「媒体库根目录」：无匹配集合 → 空 target + 全部库根候选
        let collections = vec![
            collection("c1", "/library/A/x", Some("f1")),
            collection("c2", "/media/B/y", Some("f2")),
        ];
        let (target, candidates) = pick_folder_target_dir("", &collections);
        assert_eq!(target, "");
        assert_eq!(
            candidates,
            vec!["/library/A".to_string(), "/media/B".to_string()]
        );
    }

    #[test]
    fn collection_without_parent_is_skipped() {
        let collections = vec![collection("c1", "orphan", Some("f1"))];
        let (target, candidates) = pick_folder_target_dir("f1", &collections);
        assert_eq!(target, "");
        assert!(candidates.is_empty());
    }
}

#[cfg(test)]
#[path = "handlers_dispatch_tests.rs"]
mod dispatch_action_tests;
