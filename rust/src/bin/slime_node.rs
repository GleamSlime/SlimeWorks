//! 无头节点进程：只跑 Rust 节点服务，不带 Flutter 壳。
//!
//! 面向 NAS / 服务器这类不需要界面的部署：进程常驻、内存占用只有节点本身，
//! 客户端（桌面端 / 移动端）通过远程节点连过来。
//!
//! 配置来源优先级：命令行参数 > 环境变量 `SLIME_NODE_*` > JSON 配置文件 > 默认值。
//! JSON 文件用 `--config /path/node.json` 指定，键名与下面的结构体字段一致。

use std::path::PathBuf;
use std::process::ExitCode;
use std::time::Duration;

use serde::Deserialize;

// 二进制 crate 的子模块默认在同目录找；这里显式指到子目录，
// 避免 src/bin/*.rs 被 Cargo 当成第二个可执行目标
#[path = "slime_node/self_update.rs"]
mod self_update;

/// JSON 配置文件结构。未知字段直接忽略，方便前后版本混用。
#[derive(Debug, Default, Deserialize)]
struct NodeConfigFile {
    host: Option<String>,
    port: Option<u16>,
    name: Option<String>,
    /// 授权码明文；节点侧只保存它的 sha256 摘要
    auth: Option<String>,
    #[serde(alias = "dataDir")]
    data_dir: Option<String>,
    ffmpeg: Option<String>,
    ffprobe: Option<String>,
    #[serde(alias = "logDir")]
    log_dir: Option<String>,
    /// 是否开启自更新（默认关闭：节点是常驻服务，升级时机应由运维决定）
    #[serde(alias = "autoUpdate")]
    auto_update: Option<bool>,
    /// 自更新检查间隔（小时），默认 6
    #[serde(alias = "updateIntervalHours")]
    update_interval_hours: Option<u64>,
    /// GitHub API 根地址，可换成镜像/代理
    #[serde(alias = "updateApiBase")]
    update_api_base: Option<String>,
    #[serde(alias = "debugLogHttp")]
    debug_log_http: Option<bool>,
    /// 仅在受控 TLS 反向代理之后由管理员显式开启；绝不依据转发头自动设置。
    #[serde(alias = "trustedTlsTermination")]
    trusted_tls_termination: Option<bool>,
    /// 显式配置的媒体库根目录（导入/扫描/压缩/媒体读取仅允许位于这些根下）
    #[serde(alias = "mediaRoots")]
    media_roots: Option<Vec<String>>,
    /// 高德 Web 服务 Key 只保存在节点所在机器，不编译进发行二进制。
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[serde(alias = "amapWebKey")]
    amap_web_key: Option<String>,
}

/// 命令行参数（全部可缺省）。
#[derive(Debug, Default)]
struct CliOptions {
    config: Option<String>,
    host: Option<String>,
    port: Option<u16>,
    name: Option<String>,
    auth: Option<String>,
    data_dir: Option<String>,
    ffmpeg: Option<String>,
    ffprobe: Option<String>,
    log_dir: Option<String>,
    auto_update: Option<bool>,
    update_interval_hours: Option<u64>,
    update_api_base: Option<String>,
    debug_log_http: Option<bool>,
    trusted_tls_termination: Option<bool>,
    media_roots: Vec<String>,
    check_update: bool,
    self_update: bool,
    help: bool,
    version: bool,
}

const HELP: &str = "\
SlimeWorks 无头节点

用法: slime_node [选项]

选项:
  --config <path>     JSON 配置文件路径
  --host <addr>       监听地址（默认 127.0.0.1；回环与对外监听都必须配置授权码）
  --port <port>       监听端口（默认 17888）
  --name <name>       节点显示名称（默认 本机节点）
  --auth <code>       授权码（必填；同机任意进程能看到 argv，
                      常驻服务改用环境变量 SLIME_NODE_AUTH）
  --media-root <dir>  显式媒体库根目录，可重复；媒体导入/扫描/压缩/读取只能落在根内
                      （JSON 配置键 media_roots，环境变量 SLIME_NODE_MEDIA_ROOTS）
  --data-dir <dir>    数据目录（数据库、日志、缩略图都落在这里）
  --ffmpeg <path>     ffmpeg 可执行文件路径，缺省走 PATH
  --ffprobe <path>    ffprobe 可执行文件路径，缺省走 PATH
  --log-dir <dir>     日志目录，缺省与数据目录相同
  --auto-update       开启自更新（默认关闭）
  --no-auto-update    关闭自更新
  --update-interval <小时>  自更新检查间隔（默认 6）
  --update-api-base <url>   GitHub API 地址，可指向镜像（默认 https://api.github.com）
  --allow-debug-log-http    允许通过节点端口访问设备日志（默认读取持久化设置，初始关闭）
  --no-allow-debug-log-http 关闭设备日志 HTTP 访问
  --trusted-tls-termination 显式信任受控 TLS 反代后的远程秘密写入（默认关闭；
                      不要仅因 X-Forwarded-Proto: https 开启）
  --check-update      只检查是否有新版本，不安装
  --self-update       检查并立即安装（交给 slime_node_updater 完成替换与重启）
  -h, --help          显示帮助
  -V, --version       显示版本

环境变量: SLIME_NODE_HOST / PORT / NAME / AUTH / DATA_DIR / FFMPEG / FFPROBE / LOG_DIR / CONFIG
         SLIME_NODE_MEDIA_ROOTS（显式媒体库根目录列表，按平台路径分隔符分隔）
         SLIME_NODE_AUTO_UPDATE / SLIME_NODE_UPDATE_INTERVAL_HOURS / SLIME_NODE_UPDATE_API_BASE
         SLIME_NODE_DEBUG_LOG_HTTP / SLIME_NODE_TRUSTED_TLS_TERMINATION
         AMAP_WEB_KEY（高德搜索与逆地理，勿写入 Flutter .env）

自更新需要同目录的 slime_node_updater：节点只负责查版本、下载与自检，
替换和重启由它在本进程退出后完成。
";

fn main() -> ExitCode {
    let cli = match parse_args() {
        Ok(cli) => cli,
        Err(err) => {
            eprintln!("参数错误: {err}\n\n{HELP}");
            return ExitCode::from(2);
        }
    };
    if cli.help {
        print!("{HELP}");
        return ExitCode::SUCCESS;
    }
    if cli.version {
        // 打印构建版本而不是 crate 版本，自更新比对的就是这一串
        println!(
            "slime_node {}",
            rust_lib_slime_works::build_version::BUILD_VERSION
        );
        return ExitCode::SUCCESS;
    }

    let config_path = cli
        .config
        .clone()
        .or_else(|| std::env::var("SLIME_NODE_CONFIG").ok())
        .filter(|v| !v.trim().is_empty());
    let file = match config_path.as_deref().map(load_config_file) {
        Some(Ok(cfg)) => cfg,
        Some(Err(err)) => {
            eprintln!("读取配置文件失败: {err}");
            return ExitCode::FAILURE;
        }
        None => NodeConfigFile::default(),
    };

    // ── 解析最终配置 ─────────────────────────────────────────────────────
    let host = pick_string(cli.host, "SLIME_NODE_HOST", file.host)
        .unwrap_or_else(|| "127.0.0.1".to_string());
    let port = cli
        .port
        .or_else(|| env_parse::<u16>("SLIME_NODE_PORT"))
        .or(file.port)
        .unwrap_or(17888);
    let name = pick_string(cli.name, "SLIME_NODE_NAME", file.name)
        .unwrap_or_else(|| "本机节点".to_string());
    let auth = pick_string(cli.auth, "SLIME_NODE_AUTH", file.auth).unwrap_or_default();
    let data_dir = pick_string(cli.data_dir, "SLIME_NODE_DATA_DIR", file.data_dir);
    let ffmpeg = pick_string(cli.ffmpeg, "SLIME_NODE_FFMPEG", file.ffmpeg);
    let ffprobe = pick_string(cli.ffprobe, "SLIME_NODE_FFPROBE", file.ffprobe);
    let log_dir = pick_string(cli.log_dir, "SLIME_NODE_LOG_DIR", file.log_dir);
    // 媒体库根显式配置优先级：命令行 --media-root > 环境变量 SLIME_NODE_MEDIA_ROOTS
    // > JSON 配置文件 media_roots。环境变量由 path_guard 直接读取，这里只下发
    // 命令行 / 配置文件中的显式列表。
    let configured_media_roots: Option<Vec<String>> = if !cli.media_roots.is_empty() {
        Some(cli.media_roots.clone())
    } else if std::env::var("SLIME_NODE_MEDIA_ROOTS")
        .map(|value| !value.trim().is_empty())
        .unwrap_or(false)
    {
        None
    } else {
        file.media_roots.clone()
    };
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    let amap_web_key = file.amap_web_key;

    // ── 自更新配置（默认关闭，需显式开启）──────────────────────────────
    let auto_update = cli
        .auto_update
        .or_else(|| env_bool("SLIME_NODE_AUTO_UPDATE"))
        .or(file.auto_update)
        .unwrap_or(false);
    let update_interval_hours = cli
        .update_interval_hours
        .or_else(|| env_parse::<u64>("SLIME_NODE_UPDATE_INTERVAL_HOURS"))
        .or(file.update_interval_hours)
        .filter(|hours| *hours > 0)
        .unwrap_or(6);
    let update_api_base = pick_string(
        cli.update_api_base,
        "SLIME_NODE_UPDATE_API_BASE",
        file.update_api_base,
    )
    .unwrap_or_else(|| "https://api.github.com".to_string());
    let update_opts = self_update::UpdateOptions {
        api_base: update_api_base,
        interval: Duration::from_secs(update_interval_hours.saturating_mul(3600)),
        port,
    };

    // 一次性动作：查完/装完就退出，不启动服务，方便 cron 或人工调用
    if cli.check_update {
        return self_update::run_check(&update_opts);
    }
    if cli.self_update {
        return self_update::run_once(&update_opts);
    }

    // 数据目录必须在任何业务模块初始化之前落到环境变量里：
    // 各模块的数据路径都是从 HOME/APPDATA/XDG_DATA_HOME 推导的。
    if let Some(dir) = data_dir.as_deref() {
        let dir = PathBuf::from(dir);
        if let Err(err) = std::fs::create_dir_all(&dir) {
            eprintln!("创建数据目录失败 {}: {err}", dir.display());
            return ExitCode::FAILURE;
        }
        apply_data_dir_env(&dir);
    }

    let base_dir = data_dir
        .clone()
        .map(PathBuf::from)
        .unwrap_or_else(|| PathBuf::from(db_module::paths::app_data_base()));
    let log_dir = log_dir.map(PathBuf::from).unwrap_or_else(|| base_dir.clone());
    if let Err(err) = std::fs::create_dir_all(&log_dir) {
        eprintln!("创建日志目录失败 {}: {err}", log_dir.display());
        return ExitCode::FAILURE;
    }
    if let Err(err) = rust_lib_slime_works::api::logger::init_logger(
        &log_dir.to_string_lossy(),
    ) {
        // 日志初始化失败不致命：节点照样能跑，只是没有文件日志
        eprintln!("初始化日志失败（继续运行）: {err}");
    }
    let trusted_tls_termination = cli
        .trusted_tls_termination
        .or_else(|| env_bool("SLIME_NODE_TRUSTED_TLS_TERMINATION"))
        .or(file.trusted_tls_termination)
        .unwrap_or(false);
    let debug_log_http = cli
        .debug_log_http
        .or_else(|| env_bool("SLIME_NODE_DEBUG_LOG_HTTP"))
        .or(file.debug_log_http);
    rust_lib_slime_works::node_server::debug_logs::apply_startup_override(debug_log_http);
    rust_lib_slime_works::node_server::debug_logs::initialize_http_access();

    if let Some(path) = ffmpeg.as_deref() {
        db_module::ffmpeg::register_ffmpeg_path(path.to_string());
    }
    if let Some(path) = ffprobe.as_deref() {
        db_module::ffmpeg::register_ffprobe_path(path.to_string());
    }
    if let Some(roots) = configured_media_roots.as_deref() {
        match rust_lib_slime_works::node_server::path_guard::set_media_library_roots(roots) {
            Ok(saved) => {
                println!(
                    "[slime_node] 媒体库根 {} 个: {}",
                    saved.len(),
                    saved.join(", ")
                );
            }
            Err(err) => {
                eprintln!("媒体库根配置无效: {err}");
                return ExitCode::FAILURE;
            }
        }
    }
    // 自适应压缩：数据库、调度器与崩溃恢复都由节点自己初始化，
    // 不依赖任何客户端先连上来（失败不致命，action 首次调用还有兜底）。
    match rust_lib_slime_works::node_server::handlers::ensure_compression_ready() {
        Ok(()) => println!("[slime_node] 自适应压缩已初始化"),
        Err(err) => eprintln!("[slime_node] 初始化自适应压缩失败（继续运行）: {err}"),
    }
    // 仅桌面节点编译定位模块；环境变量仍优先，外部 iOS 工具启动时会剔除该变量。
    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    location_module::runtime::configure_amap_web_key(amap_web_key);

    println!("[slime_node] 版本 {}", rust_lib_slime_works::build_version::BUILD_VERSION);
    println!("[slime_node] 监听 {host}:{port}");
    println!("[slime_node] 节点名称 {name}");
    println!("[slime_node] 数据目录 {}", base_dir.display());
    // slime_logger 会在传入目录下再建 logs 子目录
    println!("[slime_node] 日志目录 {}", log_dir.join("logs").display());
    println!(
        "[slime_node] 授权校验 {}",
        if auth.trim().is_empty() { "关闭" } else { "开启" }
    );
    // 无论回环还是对外监听都必须配授权码：回环节点同样可能被浏览器/DNS rebinding 访问。
    if auth.trim().is_empty() {
        eprintln!(
            "拒绝启动：未配置授权码（--auth 或 SLIME_NODE_AUTH）。\
             回环与对外监听都必须启用授权校验。"
        );
        return ExitCode::FAILURE;
    }
    println!(
        "[slime_node] 自更新 {}",
        if auto_update {
            format!(
                "开启（每 {} 小时检查一次）",
                update_opts.interval.as_secs() / 3600
            )
        } else {
            "关闭".to_string()
        }
    );

    if let Err(err) = rust_lib_slime_works::node_server::start_node_server_with_options(
        host,
        port,
        name,
        auth,
        rust_lib_slime_works::node_server::NodeServerOptions {
            trusted_tls_termination,
        },
    ) {
        eprintln!("启动节点服务失败: {err}");
        return ExitCode::FAILURE;
    }

    println!("[slime_node] 节点已启动，按 Ctrl+C 退出");
    if auto_update {
        self_update::start_auto_update(update_opts);
    }
    // start_node_server 内部已经起了 accept 线程，主线程只需要保持进程存活
    loop {
        std::thread::sleep(Duration::from_secs(3600));
    }
}

/// 把数据目录写进各平台推导用的环境变量。
fn apply_data_dir_env(dir: &std::path::Path) {
    let dir = dir.to_string_lossy().to_string();
    #[cfg(target_os = "windows")]
    {
        std::env::set_var("APPDATA", &dir);
    }
    #[cfg(target_os = "macos")]
    {
        std::env::set_var("HOME", &dir);
    }
    #[cfg(not(any(target_os = "windows", target_os = "macos")))]
    {
        // Linux/其它：XDG 决定多数模块的根目录，HOME 兜住自己拼路径的模块
        std::env::set_var("XDG_DATA_HOME", &dir);
        std::env::set_var("HOME", &dir);
    }
}

fn pick_string(
    cli: Option<String>,
    env_key: &str,
    file: Option<String>,
) -> Option<String> {
    cli.or_else(|| std::env::var(env_key).ok())
        .filter(|v| !v.trim().is_empty())
        .or(file)
}

fn env_parse<T: std::str::FromStr>(key: &str) -> Option<T> {
    std::env::var(key).ok()?.trim().parse().ok()
}

/// 布尔型环境变量：接受 1/0、true/false、yes/no、on/off。
fn env_bool(key: &str) -> Option<bool> {
    let raw = std::env::var(key).ok()?;
    match raw.trim().to_ascii_lowercase().as_str() {
        "1" | "true" | "yes" | "on" => Some(true),
        "0" | "false" | "no" | "off" => Some(false),
        _ => None,
    }
}

fn load_config_file(path: &str) -> Result<NodeConfigFile, String> {
    let raw = std::fs::read_to_string(path)
        .map_err(|e| format!("{path}: {e}"))?;
    serde_json::from_str(&raw).map_err(|e| format!("{path}: {e}"))
}

fn parse_args() -> Result<CliOptions, String> {
    parse_args_iter(std::env::args().skip(1))
}

fn parse_args_iter(
    input: impl IntoIterator<Item = String>,
) -> Result<CliOptions, String> {
    let mut cli = CliOptions::default();
    let mut args = input.into_iter();
    while let Some(arg) = args.next() {
        // 同时支持 `--key value` 与 `--key=value`
        let (key, inline_value) = match arg.split_once('=') {
            Some((k, v)) => (k.to_string(), Some(v.to_string())),
            None => (arg.clone(), None),
        };
        let mut value = |what: &str| -> Result<String, String> {
            if let Some(v) = inline_value.clone() {
                return Ok(v);
            }
            args.next()
                .ok_or_else(|| format!("{what} 缺少取值"))
        };
        match key.as_str() {
            "--config" => cli.config = Some(value("--config")?),
            "--host" => cli.host = Some(value("--host")?),
            "--port" => {
                cli.port = Some(value("--port")?.parse().map_err(|_| "端口必须是数字".to_string())?)
            }
            "--name" => cli.name = Some(value("--name")?),
            "--auth" => cli.auth = Some(value("--auth")?),
            "--media-root" => cli.media_roots.push(value("--media-root")?),
            "--data-dir" => cli.data_dir = Some(value("--data-dir")?),
            "--ffmpeg" => cli.ffmpeg = Some(value("--ffmpeg")?),
            "--ffprobe" => cli.ffprobe = Some(value("--ffprobe")?),
            "--log-dir" => cli.log_dir = Some(value("--log-dir")?),
            "--auto-update" => cli.auto_update = Some(true),
            "--no-auto-update" => cli.auto_update = Some(false),
            "--update-interval" => {
                cli.update_interval_hours = Some(
                    value("--update-interval")?
                        .parse()
                        .map_err(|_| "更新间隔必须是小时数".to_string())?,
                )
            }
            "--update-api-base" => cli.update_api_base = Some(value("--update-api-base")?),
            "--allow-debug-log-http" => cli.debug_log_http = Some(true),
            "--no-allow-debug-log-http" => cli.debug_log_http = Some(false),
            "--trusted-tls-termination" => cli.trusted_tls_termination = Some(true),
            "--no-trusted-tls-termination" => cli.trusted_tls_termination = Some(false),
            "--check-update" => cli.check_update = true,
            "--self-update" => cli.self_update = true,
            "-h" | "--help" => cli.help = true,
            "-V" | "--version" => cli.version = true,
            other => return Err(format!("未知参数 {other}")),
        }
    }
    Ok(cli)
}

#[cfg(test)]
mod tests {
    use super::{parse_args_iter, NodeConfigFile};

    #[cfg(not(any(target_os = "android", target_os = "ios")))]
    #[test]
    fn node_config_accepts_both_amap_web_key_field_names() {
        let snake: NodeConfigFile =
            serde_json::from_str(r#"{"amap_web_key":"test-key"}"#).unwrap();
        assert_eq!(snake.amap_web_key.as_deref(), Some("test-key"));
        let camel: NodeConfigFile =
            serde_json::from_str(r#"{"amapWebKey":"test-key-2"}"#).unwrap();
        assert_eq!(camel.amap_web_key.as_deref(), Some("test-key-2"));
    }

    #[test]
    fn trusted_tls_termination_reads_snake_and_camel_json_keys() {
        let snake: NodeConfigFile =
            serde_json::from_str(r#"{"trusted_tls_termination":true}"#).unwrap();
        assert_eq!(snake.trusted_tls_termination, Some(true));
        let camel: NodeConfigFile =
            serde_json::from_str(r#"{"trustedTlsTermination":true}"#).unwrap();
        assert_eq!(camel.trusted_tls_termination, Some(true));
        let empty: NodeConfigFile = serde_json::from_str("{}").unwrap();
        assert_eq!(empty.trusted_tls_termination, None);
    }

    #[test]
    fn trusted_tls_termination_cli_flag_is_explicit_opt_in() {
        let cli = parse_args_from(&["slime_node", "--trusted-tls-termination"]);
        assert_eq!(cli.trusted_tls_termination, Some(true));
        let cli = parse_args_from(&["slime_node", "--no-trusted-tls-termination"]);
        assert_eq!(cli.trusted_tls_termination, Some(false));
    }

    fn parse_args_from(args: &[&str]) -> super::CliOptions {
        // parse_args 读取进程 argv；通过单独的纯解析函数避免测试改全局环境。
        parse_args_iter(args.iter().skip(1).map(|value| value.to_string())).unwrap()
    }
}
