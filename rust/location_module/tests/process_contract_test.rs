use location_module::bridge::{build_command, BridgeCommand, CommandKind, ToolAsset};
use location_module::session::{SessionPhase, SessionSnapshot};
use std::path::Path;

#[test]
fn builds_safe_go_ios_arguments_for_target_device() {
    let command = build_command(
        "/app-data/location/bin/ios",
        "UDID-TEST-0001",
        CommandKind::ListDetails,
        None,
    )
    .unwrap();
    assert_eq!(command.program, "/app-data/location/bin/ios");
    assert!(command
        .args
        .contains(&"--tunnel-info-port=28197".to_string()));
    assert!(!command.args.iter().any(|arg| arg.starts_with("--udid=")));
    assert!(command.args.contains(&"list".to_string()));
    assert!(command.args.contains(&"--details".to_string()));

    let apply = build_command(
        "/app-data/location/bin/ios",
        "UDID-TEST-0001",
        CommandKind::SetLocation {
            latitude: "30.21434834".into(),
            longitude: "120.21842471".into(),
        },
        Some(Path::new("/app-data/location/pairing")),
    )
    .unwrap();
    assert!(apply.args.contains(&"setlocation".to_string()));
    assert!(apply.args.contains(&"--lat=30.21434834".to_string()));
    assert!(apply.args.contains(&"--lon=120.21842471".to_string()));
    // v1.3.2 只有 tunnel start 支持 --pair-record-path，其它子命令不能带。
    assert!(!apply
        .args
        .iter()
        .any(|arg| arg.starts_with("--pair-record-path")));
    assert!(!apply.args.iter().any(|arg| arg.contains(";")));

    let reset = build_command(
        "/app-data/location/bin/ios",
        "UDID-TEST-0001",
        CommandKind::ResetLocation,
        None,
    )
    .unwrap();
    assert!(reset.args.contains(&"resetlocation".to_string()));

    let tunnel = build_command(
        "/app-data/location/bin/ios",
        "UDID-TEST-0001",
        CommandKind::StartTunnel,
        Some(Path::new("/app-data/location/pairing")),
    )
    .unwrap();
    assert!(tunnel.args.contains(&"--userspace".to_string()));
    assert!(tunnel
        .args
        .contains(&"--pair-record-path=/app-data/location/pairing".to_string()));
}

#[test]
fn rejects_udid_that_could_inject_arguments() {
    assert!(build_command("/tmp/ios", "../../etc", CommandKind::ListDetails, None).is_err());
    assert!(build_command("/tmp/ios", "", CommandKind::ListDetails, None).is_err());
    assert!(build_command("/tmp/ios", "-bad", CommandKind::ListDetails, None).is_err());
}

#[test]
fn pinned_asset_matches_supported_desktop_targets() {
    #[cfg(target_os = "macos")]
    {
        let asset = ToolAsset::current().unwrap();
        assert_eq!(asset.file_name, "go-ios-mac.zip");
        assert_eq!(
            asset.sha256,
            "100f225bfdd039081bcbdaf45029df3e67032673f3e0ca1fa3c050898c230c57"
        );
    }
    #[cfg(target_os = "windows")]
    {
        let asset = ToolAsset::current().unwrap();
        assert_eq!(asset.file_name, "go-ios-win.zip");
    }
}

#[test]
fn session_status_distinguishes_starting_running_and_error() {
    let snapshot = SessionSnapshot::new("alias", "UDID-TEST-0001", 30.0, 120.0);
    assert_eq!(snapshot.phase, SessionPhase::Starting);
    assert!(!snapshot.effective);
    let running = snapshot.with_phase(SessionPhase::Running);
    assert!(running.effective);
    let failed = running.with_error("device disconnected");
    assert_eq!(failed.phase, SessionPhase::Error);
    assert!(!failed.effective);
    assert_eq!(failed.last_error.as_deref(), Some("device disconnected"));
}

#[test]
fn bridge_command_does_not_expose_pairing_records_in_debug() {
    let command = BridgeCommand {
        program: "ios".into(),
        args: vec!["tunnel".into()],
        pair_record_path: Some("/secret/pairing".into()),
        kind: "tunnel".into(),
    };
    let debug = format!("{command:?}");
    assert!(!debug.contains("/secret/pairing"));
}
