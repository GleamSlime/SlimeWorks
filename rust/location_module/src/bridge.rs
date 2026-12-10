use serde::Serialize;
use std::path::{Path, PathBuf};

pub const GO_IOS_VERSION: &str = "v1.3.2";
/// SlimeWorks 独立 tunnel agent，避免与用户已有的 go-ios 28100 冲突。
pub const TUNNEL_INFO_PORT: u16 = 28197;
const MAC_SHA256: &str = "100f225bfdd039081bcbdaf45029df3e67032673f3e0ca1fa3c050898c230c57";
const WIN_SHA256: &str = "939c6bcaafed183a92afb9f79cc11b1f935fa6389bfc94d3902e3f52c4dff3fe";
const LINUX_SHA256: &str = "a55fdb4c507391c0548252e01d1deb6ae3c7fd99cfbce842c6f80569cc125604";

#[derive(Debug, Clone)]
pub struct ToolAsset {
    pub file_name: &'static str,
    pub sha256: &'static str,
    pub executable_name: &'static str,
}

impl ToolAsset {
    pub fn current() -> Result<Self, String> {
        #[cfg(target_os = "macos")]
        {
            Ok(Self {
                file_name: "go-ios-mac.zip",
                sha256: MAC_SHA256,
                executable_name: "ios",
            })
        }
        #[cfg(target_os = "windows")]
        {
            Ok(Self {
                file_name: "go-ios-win.zip",
                sha256: WIN_SHA256,
                executable_name: "ios.exe",
            })
        }
        #[cfg(target_os = "linux")]
        {
            Ok(Self {
                file_name: "go-ios-linux.zip",
                sha256: LINUX_SHA256,
                executable_name: "ios",
            })
        }
        #[cfg(not(any(target_os = "macos", target_os = "windows", target_os = "linux")))]
        {
            Err("虚拟定位仅支持 macOS / Windows / Linux 桌面节点".to_string())
        }
    }

    pub fn download_url(&self) -> String {
        format!(
            "https://github.com/danielpaulus/go-ios/releases/download/{GO_IOS_VERSION}/{}",
            self.file_name
        )
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CommandKind {
    ListDetails,
    DeveloperMode,
    MountDeveloperImage,
    StartTunnel,
    StopTunnel,
    SetLocation { latitude: String, longitude: String },
    ResetLocation,
}

/// pair_record_path 不进入 Debug，避免把节点上的设备配对目录带到日志。
#[derive(Clone, Serialize)]
pub struct BridgeCommand {
    pub program: String,
    pub args: Vec<String>,
    #[serde(skip_serializing)]
    pub pair_record_path: Option<String>,
    pub kind: String,
}

impl std::fmt::Debug for BridgeCommand {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("BridgeCommand")
            .field("program", &self.program)
            .field("args", &self.args)
            .field(
                "pair_record_path",
                &self.pair_record_path.as_ref().map(|_| "<redacted>"),
            )
            .field("kind", &self.kind)
            .finish()
    }
}

pub fn validate_udid(udid: &str) -> Result<(), String> {
    let length = udid.len();
    if !(8..=128).contains(&length) {
        return Err("设备标识长度不合法".to_string());
    }
    if udid.starts_with('-')
        || !udid
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '-' || c == '_')
    {
        return Err("设备标识包含非法字符".to_string());
    }
    Ok(())
}

pub fn build_command(
    program: impl Into<String>,
    udid: &str,
    kind: CommandKind,
    pair_record_path: Option<&Path>,
) -> Result<BridgeCommand, String> {
    validate_udid(udid)?;
    let mut args = vec![format!("--tunnel-info-port={TUNNEL_INFO_PORT}")];
    if !matches!(kind, CommandKind::ListDetails) {
        args.push(format!("--udid={udid}"));
    }
    let command_kind = match &kind {
        CommandKind::ListDetails => {
            args.extend(["list".into(), "--details".into(), "--pretty".into()]);
            "list_devices"
        }
        CommandKind::DeveloperMode => {
            args.extend(["devmode".into(), "get".into(), "--nojson".into()]);
            "developer_mode"
        }
        CommandKind::MountDeveloperImage => {
            args.extend(["image".into(), "auto".into(), "--nojson".into()]);
            "mount_image"
        }
        CommandKind::StartTunnel => {
            args.extend(["tunnel".into(), "start".into(), "--userspace".into()]);
            if let Some(path) = pair_record_path {
                args.push(format!("--pair-record-path={}", path.to_string_lossy()));
            }
            "tunnel"
        }
        CommandKind::StopTunnel => {
            args.extend(["tunnel".into(), "stop".into(), "--nojson".into()]);
            "stop_tunnel"
        }
        CommandKind::SetLocation {
            latitude,
            longitude,
        } => {
            args.extend([
                "setlocation".into(),
                format!("--lat={latitude}"),
                format!("--lon={longitude}"),
                "--nojson".into(),
            ]);
            "set_location"
        }
        CommandKind::ResetLocation => {
            args.extend(["resetlocation".into(), "--nojson".into()]);
            "reset_location"
        }
    };
    Ok(BridgeCommand {
        program: program.into(),
        args,
        pair_record_path: pair_record_path.map(|p| p.to_string_lossy().into_owned()),
        kind: command_kind.to_string(),
    })
}

pub fn tool_paths(data_dir: &Path) -> (PathBuf, PathBuf, PathBuf) {
    let root = data_dir.join("location").join("go-ios");
    let archive = root.join(format!("{}.zip", GO_IOS_VERSION));
    let binary = root.join(GO_IOS_VERSION).join(
        ToolAsset::current()
            .map(|a| a.executable_name)
            .unwrap_or("ios"),
    );
    let pairing = root.join("pairing");
    (archive, binary, pairing)
}
