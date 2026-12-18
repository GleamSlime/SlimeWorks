//! 无头节点自更新。
//!
//! 数据源与客户端更新一致：GitHub Release。流程是
//! 查最新 tag → 比对构建版本 → 下载对应平台的无头包 → 校验 sha256
//! → 解包暂存 → 新二进制自检（`--version`）→ 交给 `slime_node_updater` 替换并重启。
//!
//! 为什么不在进程内直接替换自己：运行中的可执行文件在 Windows 上被锁死，
//! 只有另一个进程能在它退出后动手。所以节点只负责「发现 + 下载 + 自检」，
//! 替换与重启由同目录的 `slime_node_updater` 完成，节点拉起它之后自行退出。
//! 找不到更新程序时，Unix 退回旧的原地 exec 方案，Windows 则放弃本次更新。
//!
//! 更新链路的信任边界（这条链路等于「让网络上的字节成为可执行文件」）：
//! - 元数据与包都只走 HTTPS（环回除外，方便本机镜像/联调）；
//! - 包的下载主机必须在 GitHub 发布域白名单内，或就是 `--update-api-base` 那台；
//! - **必须有 sha256 digest**，缺失即拒绝安装。旧的「没有 digest 就只打印一下继续装」
//!   等于把校验降级成日志，谁能在链路上替换资产谁就能投递任意二进制。

use std::fs;
use std::io::Write;
use std::path::Path;
use std::process::ExitCode;
use std::time::{Duration, Instant};

use sha2::{Digest, Sha256};

const REPO: &str = "GleamSlime/SlimeWorks";

/// GitHub 发布资产的下载域。`github.com/releases/download` 会 302 到对象存储域，
/// 两者都放行；其余主机一律认为不是这个发布渠道。
const TRUSTED_DOWNLOAD_HOSTS: &[&str] = &[
    "github.com",
    "objects.githubusercontent.com",
    "release-assets.githubusercontent.com",
    "github-releases.githubusercontent.com",
];

/// 自更新参数。
#[derive(Debug, Clone)]
pub struct UpdateOptions {
    /// GitHub API 根地址，可换成镜像/代理（必须是 HTTPS，环回除外）
    pub api_base: String,
    /// 定时检查间隔
    pub interval: Duration,
    /// 节点监听端口：交给更新程序，用来判断退出后是否已被别人拉起
    pub port: u16,
}

/// 一次查询得到的线上版本信息。
#[derive(Debug, Clone)]
pub struct ReleaseInfo {
    pub version: String,
    pub asset_name: String,
    pub download_url: String,
    /// GitHub 资产 digest（`sha256:<hex>`）。**没有它就不装**，所以不是 Option。
    pub digest: String,
}

/// 当前运行的构建版本。
pub fn current_version() -> &'static str {
    rust_lib_slime_works::build_version::BUILD_VERSION
}

/// 当前平台该取哪个无头包（与 CI 的产物命名对应）。
fn asset_suffix() -> &'static str {
    if cfg!(target_os = "macos") {
        "-macos-arm64.tar.gz"
    } else if cfg!(target_os = "windows") {
        "-windows-x86_64.zip"
    } else {
        "-linux-x86_64.tar.gz"
    }
}

/// 把 `v1.0.0+20261117.abcdef` 拆成（语义版本各段，构建号）。
fn split_version(raw: &str) -> (Vec<u64>, Option<String>) {
    let s = raw.trim().trim_start_matches('v');
    let (semver, build) = match s.split_once('+') {
        Some((a, b)) => (a, Some(b.to_string())),
        None => (s, None),
    };
    let parts = semver
        .split('.')
        .map(|p| p.parse::<u64>().unwrap_or(0))
        .collect();
    (parts, build)
}

/// [latest] 是否比 [current] 新。
///
/// 先比语义版本，再比构建号。构建号形如 `20261117.abcdef`（日期.短 hash），
/// 同日内按 hash 字典序，跨日按日期——两者合起来的字典序就是时间序。
pub fn is_newer(latest: &str, current: &str) -> bool {
    let (latest_semver, latest_build) = split_version(latest);
    let (current_semver, current_build) = split_version(current);
    for i in 0..latest_semver.len().max(current_semver.len()) {
        let a = *latest_semver.get(i).unwrap_or(&0);
        let b = *current_semver.get(i).unwrap_or(&0);
        if a != b {
            return a > b;
        }
    }
    match (latest_build, current_build) {
        (Some(a), Some(b)) => a > b,
        // 带构建号的一定比裸版本（本地开发构建）新
        (Some(_), None) => true,
        _ => false,
    }
}

/// 解析 URL 并检查是否可作为更新链路的一环。
///
/// 更新元数据决定下载哪个 URL，若允许明文 HTTP，链路上任何一跳都能把包换成
/// 任意二进制；环回例外，只为本机镜像/联调，不构成远程攻击面。
fn parse_update_url(raw: &str, what: &str) -> Result<url::Url, String> {
    let url = url::Url::parse(raw.trim()).map_err(|e| format!("{what} 不是合法 URL: {e}"))?;
    if url.scheme() == "https" {
        return Ok(url);
    }
    if url.scheme() == "http" {
        let loopback = match url.host() {
            Some(url::Host::Ipv4(ip)) => ip.is_loopback(),
            Some(url::Host::Ipv6(ip)) => ip.is_loopback(),
            Some(url::Host::Domain(host)) => host.eq_ignore_ascii_case("localhost"),
            None => false,
        };
        if loopback {
            return Ok(url);
        }
    }
    Err(format!("{what} 必须走 HTTPS（环回地址除外）: {raw}"))
}

/// 包的下载主机是否可信：GitHub 发布域，或用户显式指定的那台镜像。
fn is_trusted_download_host(url: &url::Url, api_base: &str) -> bool {
    if url.scheme() != "https" {
        return false;
    }
    let Some(host) = url.host_str() else {
        return false;
    };
    let host = host.to_ascii_lowercase();
    if TRUSTED_DOWNLOAD_HOSTS.contains(&host.as_str()) {
        return true;
    }
    // 自建镜像既然被当作版本元数据的来源，也允许它自己发资产（同样只认 HTTPS）
    match url::Url::parse(api_base.trim()) {
        Ok(base) => {
            base.scheme() == "https"
                && base
                    .host_str()
                    .map(|h| h.eq_ignore_ascii_case(&host))
                    .unwrap_or(false)
        }
        Err(_) => false,
    }
}

/// 校验 digest 字段形态：GitHub 给的是 `sha256:<hex>`，接受裸 hex 以便镜像归一化。
fn normalize_digest(raw: &str) -> Option<String> {
    let trimmed = raw.trim().trim_start_matches("sha256:").trim().to_string();
    if trimmed.len() == 64 && trimmed.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(trimmed.to_ascii_lowercase())
    } else {
        None
    }
}

/// 查询线上最新版本与对应平台的资产。
pub fn fetch_latest(opts: &UpdateOptions) -> Result<ReleaseInfo, String> {
    let base = parse_update_url(&opts.api_base, "更新源地址")?;
    let url = format!(
        "{}/repos/{}/releases/latest",
        base.as_str().trim_end_matches('/'),
        REPO
    );
    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(30))
        .user_agent("SlimeWorks-Node-Updater")
        .build()
        .map_err(|e| format!("创建 HTTP 客户端失败: {e}"))?;
    let resp = client
        .get(&url)
        .send()
        .map_err(|e| format!("请求 {url} 失败: {e}"))?;
    if !resp.status().is_success() {
        return Err(format!("查询最新版本失败: HTTP {}", resp.status()));
    }
    let text = resp.text().map_err(|e| format!("读取响应失败: {e}"))?;
    let json: serde_json::Value =
        serde_json::from_str(&text).map_err(|e| format!("解析响应失败: {e}"))?;

    let version = json["tag_name"]
        .as_str()
        .unwrap_or_default()
        .trim_start_matches('v')
        .to_string();
    if version.is_empty() {
        return Err("响应里没有 tag_name".to_string());
    }

    let suffix = asset_suffix();
    let assets = json["assets"]
        .as_array()
        .ok_or_else(|| "响应里没有 assets".to_string())?;
    let asset = assets
        .iter()
        .find(|a| {
            a["name"]
                .as_str()
                .map(|n| n.starts_with("slime_node") && n.ends_with(suffix))
                .unwrap_or(false)
        })
        .ok_or_else(|| format!("{version} 没有适配当前平台的无头包（{suffix}）"))?;

    let download_url = asset["browser_download_url"].as_str().unwrap_or_default();
    let asset_url = parse_update_url(download_url, "无头包下载地址")
        .map_err(|e| format!("{version} 的下载渠道不可信: {e}"))?;
    if !is_trusted_download_host(&asset_url, &opts.api_base) {
        return Err(format!(
            "{version} 的资产托管在非发布域主机（{}），拒绝下载",
            asset_url.host_str().unwrap_or_default()
        ));
    }
    let raw_digest = asset["digest"].as_str().unwrap_or_default();
    let Some(digest) = normalize_digest(raw_digest) else {
        // 「旧版本没有 digest」不是放行理由：装了就没有任何东西能证明包来自 CI
        return Err(format!("{version} 的资产未提供可用的 sha256 digest，拒绝安装"));
    };

    Ok(ReleaseInfo {
        version,
        asset_name: asset["name"].as_str().unwrap_or_default().to_string(),
        download_url: asset_url.to_string(),
        digest,
    })
}

/// 下载并校验，返回落盘路径。
fn download(info: &ReleaseInfo, opts: &UpdateOptions, dest: &Path) -> Result<(), String> {
    let url = parse_update_url(&info.download_url, "无头包下载地址")?;
    if !is_trusted_download_host(&url, &opts.api_base) {
        return Err(format!(
            "下载主机 {} 不在发布域白名单内，拒绝下载",
            url.host_str().unwrap_or_default()
        ));
    }
    let expected = normalize_digest(&info.digest)
        .ok_or_else(|| "缺少可用的 sha256 digest，拒绝安装".to_string())?;
    let client = reqwest::blocking::Client::builder()
        .timeout(Duration::from_secs(600))
        .user_agent("SlimeWorks-Node-Updater")
        .build()
        .map_err(|e| format!("创建 HTTP 客户端失败: {e}"))?;
    let mut resp = client
        .get(url.as_str())
        .send()
        .map_err(|e| format!("下载 {} 失败: {e}", info.asset_name))?;
    if !resp.status().is_success() {
        return Err(format!("下载失败: HTTP {}", resp.status()));
    }

    let mut file = fs::File::create(dest).map_err(|e| format!("创建 {} 失败: {e}", dest.display()))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    loop {
        let n = std::io::Read::read(&mut resp, &mut buf)
            .map_err(|e| format!("读取下载流失败: {e}"))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
        file.write_all(&buf[..n])
            .map_err(|e| format!("写入 {} 失败: {e}", dest.display()))?;
    }
    file.flush().map_err(|e| format!("落盘失败: {e}"))?;
    let actual = format!("{:x}", hasher.finalize());

    if !expected.eq_ignore_ascii_case(&actual) {
        let _ = fs::remove_file(dest);
        return Err(format!("sha256 校验失败（期望 {expected}，实际 {actual}）"));
    }
    Ok(())
}

/// 从无头包里取出节点与更新程序，分别写到 [dest_node] / [dest_updater]。
///
/// 更新程序是可选的：老版本包里没有它，取不到就沿用磁盘上已有的那份。
#[cfg(any(target_os = "linux", target_os = "macos"))]
fn extract(archive: &Path, dest_node: &Path, dest_updater: &Path) -> Result<(), String> {
    let file = fs::File::open(archive).map_err(|e| format!("打开压缩包失败: {e}"))?;
    let decoder = flate2::read::GzDecoder::new(file);
    let mut tar = tar::Archive::new(decoder);
    let entries = tar.entries().map_err(|e| format!("读取压缩包失败: {e}"))?;
    let mut found_node = false;
    for entry in entries {
        let mut entry = entry.map_err(|e| format!("读取压缩包条目失败: {e}"))?;
        let path = entry
            .path()
            .map_err(|e| format!("解析压缩包条目路径失败: {e}"))?
            .to_path_buf();
        let name = path
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or_default();
        let dest = if name.starts_with("slime_node_updater") {
            dest_updater
        } else if name.starts_with("slime_node") {
            found_node = true;
            dest_node
        } else {
            continue;
        };
        let mut out = fs::File::create(dest)
            .map_err(|e| format!("创建 {} 失败: {e}", dest.display()))?;
        std::io::copy(&mut entry, &mut out).map_err(|e| format!("解包失败: {e}"))?;
    }
    if !found_node {
        return Err("压缩包里没有 slime_node".to_string());
    }
    Ok(())
}

#[cfg(windows)]
fn extract(archive: &Path, dest_node: &Path, dest_updater: &Path) -> Result<(), String> {
    let file = fs::File::open(archive).map_err(|e| format!("打开压缩包失败: {e}"))?;
    let mut zip = zip::ZipArchive::new(file).map_err(|e| format!("读取压缩包失败: {e}"))?;
    let mut found_node = false;
    for index in 0..zip.len() {
        let mut entry = zip
            .by_index(index)
            .map_err(|e| format!("读取压缩包条目失败: {e}"))?;
        let entry_name = entry
            .name()
            .map_err(|e| format!("读取压缩包条目名失败: {e}"))?;
        let name = Path::new(entry_name.as_ref())
            .file_name()
            .and_then(|s| s.to_str())
            .unwrap_or_default()
            .to_string();
        let dest = if name.starts_with("slime_node_updater") {
            dest_updater
        } else if name.starts_with("slime_node") {
            found_node = true;
            dest_node
        } else {
            continue;
        };
        let mut out = fs::File::create(dest)
            .map_err(|e| format!("创建 {} 失败: {e}", dest.display()))?;
        std::io::copy(&mut entry, &mut out).map_err(|e| format!("解包失败: {e}"))?;
    }
    if !found_node {
        return Err("压缩包里没有 slime_node".to_string());
    }
    Ok(())
}

#[cfg(not(any(target_os = "linux", target_os = "macos", windows)))]
fn extract(_archive: &Path, _dest_node: &Path, _dest_updater: &Path) -> Result<(), String> {
    Err("当前平台不支持自动更新".to_string())
}

#[cfg(unix)]
fn set_executable(path: &Path) -> Result<(), String> {
    use std::os::unix::fs::PermissionsExt;
    let mut perms = fs::metadata(path)
        .map_err(|e| format!("读取 {} 权限失败: {e}", path.display()))?
        .permissions();
    perms.set_mode(0o755);
    fs::set_permissions(path, perms).map_err(|e| format!("设置可执行权限失败: {e}"))
}

#[cfg(not(unix))]
fn set_executable(_path: &Path) -> Result<(), String> {
    Ok(())
}

/// 用暂存的新文件替换可执行文件并重启进程。
///
/// 这里只有在 Unix 上才会真正替换；Windows 见模块注释。
#[cfg(unix)]
fn swap_and_restart(exe: &Path, staged: &Path) -> Result<(), String> {
    use std::os::unix::process::CommandExt;

    let file_name = exe
        .file_name()
        .and_then(|s| s.to_str())
        .ok_or_else(|| "无法解析可执行文件名".to_string())?;
    let backup = exe.with_file_name(format!("{file_name}.bak"));

    // 旧版本留一份备份：exec 失败时可以原地回滚
    if backup.exists() {
        let _ = fs::remove_file(&backup);
    }
    fs::rename(exe, &backup).map_err(|e| {
        format!(
            "备份旧版本失败（目录需要写权限）: {e}；请确认 {} 所在目录可写",
            exe.display()
        )
    })?;
    if let Err(e) = fs::rename(staged, exe) {
        let _ = fs::rename(&backup, exe);
        return Err(format!("替换可执行文件失败: {e}"));
    }

    println!("[自更新] 已替换可执行文件，正在重启进程");
    let _ = std::io::stdout().flush();
    let args: Vec<std::ffi::OsString> = std::env::args_os().skip(1).collect();
    // exec 成功则不返回；fd 默认带 CLOEXEC，端口会随旧进程一起释放
    let err = std::process::Command::new(exe).args(&args).exec();

    // 走到这里说明 exec 失败：把备份换回去，继续用旧版本服务
    let _ = fs::rename(&backup, exe);
    Err(format!("重启失败: {err}（已回滚到旧版本）"))
}

#[cfg(not(unix))]
fn swap_and_restart(exe: &Path, staged: &Path) -> Result<(), String> {
    let _ = fs::remove_file(staged);
    Err(format!(
        "找不到同目录的 slime_node_updater，无法自动更新（{}）",
        exe.display()
    ))
}

/// 同目录的独立更新程序。
fn updater_file_name() -> &'static str {
    if cfg!(windows) {
        "slime_node_updater.exe"
    } else {
        "slime_node_updater"
    }
}

fn find_updater(exe: &Path) -> Option<std::path::PathBuf> {
    let candidate = exe.parent()?.join(updater_file_name());
    candidate.exists().then_some(candidate)
}

/// 拉起更新程序后退出本进程：后续的替换与重启都归它管。
fn launch_updater(
    updater: &Path,
    exe: &Path,
    staged: &Path,
    version: &str,
    port: u16,
) -> Result<(), String> {
    let log_path = exe
        .parent()
        .map(|dir| dir.join("slime_node_updater.log"))
        .ok_or_else(|| "无法定位更新程序日志目录".to_string())?;

    let mut cmd = std::process::Command::new(updater);
    cmd.arg("--pid")
        .arg(std::process::id().to_string())
        .arg("--target")
        .arg(exe)
        .arg("--new")
        .arg(staged)
        .arg("--expect")
        .arg(version)
        .arg("--port")
        .arg(port.to_string())
        .arg("--timeout")
        .arg("60")
        .arg("--");
    // 原样带走启动参数，重启后监听地址/数据目录/授权码都不变。
    // 但一次性开关必须剔除：--self-update / --check-update 是「跑完就退出」的，
    // 传回去会让重启后的进程查完就退，服务永远起不来。
    let restart_args: Vec<std::ffi::OsString> = std::env::args_os()
        .skip(1)
        .filter(|arg| {
            let text = arg.to_string_lossy();
            text != "--self-update" && text != "--check-update"
        })
        .collect();
    cmd.args(&restart_args);
    cmd.stdin(std::process::Stdio::null());

    // 更新程序的输出单独落一个日志：节点退出后终端可能已经关了
    match fs::OpenOptions::new()
        .create(true)
        .append(true)
        .open(&log_path)
    {
        Ok(file) => {
            let stderr = file
                .try_clone()
                .map_err(|e| format!("准备更新日志失败: {e}"))?;
            cmd.stdout(std::process::Stdio::from(file));
            cmd.stderr(std::process::Stdio::from(stderr));
        }
        Err(_) => {
            cmd.stdout(std::process::Stdio::null());
            cmd.stderr(std::process::Stdio::null());
        }
    }

    #[cfg(unix)]
    {
        use std::os::unix::process::CommandExt;
        // 脱离当前进程组：前台 Ctrl+C、终端 SIGHUP 都不会带走更新程序
        cmd.process_group(0);
    }

    let child = cmd
        .spawn()
        .map_err(|e| format!("启动更新程序失败: {e}"))?;
    println!(
        "[自更新] 已交给更新程序（pid {}），日志 {}",
        child.id(),
        log_path.display()
    );
    let _ = std::io::stdout().flush();
    std::process::exit(0);
}

/// 下载、校验、暂存，然后把替换与重启交给更新程序。
pub fn apply(info: &ReleaseInfo, opts: &UpdateOptions) -> Result<(), String> {
    let exe = std::env::current_exe().map_err(|e| format!("定位可执行文件失败: {e}"))?;
    let dir = exe
        .parent()
        .ok_or_else(|| "可执行文件没有上级目录".to_string())?;
    let pid = std::process::id();
    let archive = dir.join(format!(".slime_node.update-{pid}.download"));
    let staged = dir.join(format!(".slime_node.update-{pid}.new"));
    let staged_updater = dir.join(format!(".slime_node.update-{pid}.updater"));

    println!(
        "[自更新] 下载 {} → {}",
        info.asset_name,
        info.version
    );
    download(info, opts, &archive)?;
    let extracted = extract(&archive, &staged, &staged_updater);
    let _ = fs::remove_file(&archive);
    extracted?;
    set_executable(&staged)?;

    // 更新程序自身也随包升级。此刻它还没被启动，直接覆盖即可；
    // 覆盖不了就沿用磁盘上那份，不影响本次更新。
    if staged_updater.exists() {
        set_executable(&staged_updater)?;
        let updater_path = dir.join(updater_file_name());
        let _ = fs::remove_file(&updater_path);
        if fs::rename(&staged_updater, &updater_path).is_err() {
            let _ = fs::remove_file(&staged_updater);
        }
    }

    // 自检：新文件至少得能报出版本号，避免把坏包换上去
    let probe = std::process::Command::new(&staged)
        .arg("--version")
        .output()
        .map_err(|e| format!("新版本自检失败: {e}"))?;
    let probe_text = String::from_utf8_lossy(&probe.stdout);
    if !probe.status.success() || !probe_text.contains(&info.version) {
        let _ = fs::remove_file(&staged);
        return Err(format!(
            "新版本自检未通过（输出: {}），已放弃本次更新",
            probe_text.trim()
        ));
    }

    if let Some(updater) = find_updater(&exe) {
        return launch_updater(&updater, &exe, &staged, &info.version, opts.port);
    }
    println!("[自更新] 未找到 slime_node_updater，改用进程内替换");
    swap_and_restart(&exe, &staged)
}

/// 检查一次：有新版本就打印出来，返回是否可更新。
pub fn check_once(opts: &UpdateOptions) -> Result<Option<ReleaseInfo>, String> {
    let latest = fetch_latest(opts)?;
    if is_newer(&latest.version, current_version()) {
        Ok(Some(latest))
    } else {
        println!(
            "[自更新] 已是最新版本 {}（线上 {}）",
            current_version(),
            latest.version
        );
        Ok(None)
    }
}

/// `--check-update`：只查不装。
pub fn run_check(opts: &UpdateOptions) -> ExitCode {
    match check_once(opts) {
        Ok(Some(latest)) => {
            println!(
                "[自更新] 发现新版本 {}（当前 {}），资产 {}",
                latest.version,
                current_version(),
                latest.asset_name
            );
            ExitCode::SUCCESS
        }
        Ok(None) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("[自更新] 检查失败: {err}");
            ExitCode::FAILURE
        }
    }
}

/// `--self-update`：查一次，有就装。
pub fn run_once(opts: &UpdateOptions) -> ExitCode {
    match check_once(opts) {
        Ok(Some(latest)) => match apply(&latest, opts) {
            Ok(()) => ExitCode::SUCCESS,
            Err(err) => {
                eprintln!("[自更新] 更新失败: {err}");
                ExitCode::FAILURE
            }
        },
        Ok(None) => ExitCode::SUCCESS,
        Err(err) => {
            eprintln!("[自更新] 检查失败: {err}");
            ExitCode::FAILURE
        }
    }
}

/// 启动后台定时检查。首轮延后 30 秒，避开节点启动时的初始化高峰。
pub fn start_auto_update(opts: UpdateOptions) {
    println!(
        "[自更新] 已开启：每 {} 小时检查一次，当前版本 {}",
        opts.interval.as_secs() / 3600,
        current_version()
    );
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs(30));
        loop {
            let started = Instant::now();
            println!("[自更新] 开始检查新版本");
            match check_once(&opts) {
                Ok(Some(latest)) => {
                    if let Err(err) = apply(&latest, &opts) {
                        // 更新失败不影响节点继续服务，下一轮再试
                        eprintln!("[自更新] 更新到 {} 失败: {err}", latest.version);
                    }
                }
                Ok(None) => {}
                Err(err) => eprintln!("[自更新] 检查失败: {err}"),
            }
            let elapsed = started.elapsed();
            let wait = opts.interval.saturating_sub(elapsed);
            std::thread::sleep(wait);
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn newer_build_number_is_newer() {
        assert!(is_newer("1.0.0+20261117.abcdef", "1.0.0+20261116.abcdef"));
        assert!(is_newer("1.0.0+20261117.abcdef", "1.0.0+20261117.abcdee"));
    }

    #[test]
    fn same_or_older_version_is_not_newer() {
        assert!(!is_newer("1.0.0+20261117.abcdef", "1.0.0+20261117.abcdef"));
        assert!(!is_newer("1.0.0+20261116.abcdef", "1.0.0+20261117.abcdef"));
        assert!(!is_newer("0.9.0+20261117.abcdef", "1.0.0+20261116.abcdef"));
    }

    #[test]
    fn tag_v_prefix_is_ignored() {
        assert!(is_newer("v1.0.0+20261117.abcdef", "1.0.0+20261116.abcdef"));
    }

    #[test]
    fn build_number_version_is_newer_than_bare_version() {
        // 本地开发的 0.1.0 与线上同语义版本时，带构建号的一方才算更新
        assert!(is_newer("0.1.0+20261117.abcdef", "0.1.0"));
        assert!(!is_newer("0.1.0", "0.1.0+20261117.abcdef"));
    }

    #[test]
    fn asset_suffix_matches_platform() {
        let suffix = asset_suffix();
        assert!(suffix.starts_with("-"));
        assert!(suffix.ends_with(".tar.gz") || suffix.ends_with(".zip"));
        assert!(
            suffix.contains("macos") || suffix.contains("linux") || suffix.contains("windows"),
            "后缀应带平台标识: {suffix}"
        );
    }

    #[test]
    fn update_source_requires_https_except_loopback() {
        // 明文 HTTP 上「下载哪个二进制」由链路人决定
        assert!(parse_update_url("http://mirror.example.com/api", "更新源").is_err());
        assert!(parse_update_url("ftp://127.0.0.1/api", "更新源").is_err());
        assert!(parse_update_url("not a url", "更新源").is_err());
        assert!(parse_update_url("https://api.github.com", "更新源").is_ok());
        assert!(parse_update_url("http://127.0.0.1:8080/api", "更新源").is_ok());
        assert!(parse_update_url("http://localhost:8080/api", "更新源").is_ok());
        assert!(parse_update_url("http://[::1]:8080/api", "更新源").is_ok());
    }

    #[test]
    fn download_host_allows_release_domains_and_explicit_mirrors() {
        let api = "https://api.github.com";
        let trusted = |u: &str| {
            is_trusted_download_host(&url::Url::parse(u).unwrap(), api)
        };
        assert!(trusted("https://github.com/o/r/releases/download/v1/a.tar.gz"));
        assert!(trusted("https://objects.githubusercontent.com/x"));
        assert!(trusted("https://release-assets.githubusercontent.com/x"));

        // 镜像自报的 URL 指向第三方主机 → 拒
        assert!(!trusted("https://evil.example.com/a.tar.gz"));
        // 大小写与子域都不算命中
        assert!(!trusted("https://GITHUB.COM.evil.example/a"));
        // 明文一律拒（含环回：包体下载没有"本机联调"这条必要路径）
        assert!(!trusted("http://127.0.0.1:8000/a.tar.gz"));
    }

    #[test]
    fn custom_mirror_can_be_asset_host() {
        let url = url::Url::parse("https://mirror.internal.example/pkg/slime_node.tar.gz").unwrap();
        assert!(is_trusted_download_host(&url, "https://mirror.internal.example/api/v3"));
        // 镜像地址本身不是 HTTPS 时不放行
        assert!(!is_trusted_download_host(&url, "http://mirror.internal.example/api/v3"));
    }

    #[test]
    fn digest_accepts_only_valid_sha256() {
        let hex = "a".repeat(64);
        assert_eq!(normalize_digest(&format!("sha256:{hex}")).as_deref(), Some(hex.as_str()));
        assert_eq!(normalize_digest(&hex.to_uppercase()).as_deref(), Some(hex.as_str()));
        assert_eq!(
            normalize_digest(&format!("  sha256:  {hex} ")).as_deref(),
            Some(hex.as_str())
        );

        // 缺失/截断/非 hex 都不能当成"有校验"
        assert!(normalize_digest("").is_none());
        assert!(normalize_digest("sha256:").is_none());
        assert!(normalize_digest(&"a".repeat(63)).is_none());
        assert!(normalize_digest(&"z".repeat(64)).is_none());
        assert!(normalize_digest("md5:0123456789abcdef0123456789abcdef").is_none());
    }
}
