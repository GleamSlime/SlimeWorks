use location_module::external_backend::{
    build_command, command, find_program_in_dirs, is_ready_output, parse_external_devices,
    uses_external_backend, version_supported, ExternalLocationCommand, INSTALL_GUIDE,
    MIN_PYMOBILEDEVICE3_VERSION,
};
#[cfg(target_os = "macos")]
use location_module::external_backend::python_bin_dirs_in_roots;

const UDID: &str = "00008110-0000000000000000";

#[test]
fn executable_lookup_uses_only_explicit_search_directories() {
    let temp = std::env::temp_dir().join(format!(
        "slime-pmd-lookup-{}-{}",
        std::process::id(),
        line!()
    ));
    std::fs::create_dir_all(&temp).expect("创建测试目录");
    let executable = temp.join(if cfg!(windows) {
        "pymobiledevice3.exe"
    } else {
        "pymobiledevice3"
    });
    std::fs::write(&executable, b"test").expect("写入测试可执行文件");

    let found = find_program_in_dirs(Some(&executable), &[]).expect("找到显式程序文件");
    assert_eq!(found, executable);
    let from_path =
        find_program_in_dirs(None, std::slice::from_ref(&temp)).expect("从搜索目录找到程序");
    assert_eq!(from_path, executable);
    assert!(find_program_in_dirs(Some(&temp.join("missing")), &[]).is_none());

    let _ = std::fs::remove_file(executable);
    let _ = std::fs::remove_dir(temp);
}

#[cfg(target_os = "macos")]
#[test]
fn macos_python_bin_dirs_include_python_org_and_user_site_scripts() {
    let root = std::env::temp_dir().join(format!(
        "slime-python-dirs-{}-{}",
        std::process::id(),
        line!()
    ));
    let versions = root.join("Versions");
    let user_python = root.join("Python");
    let python_org_bin = versions.join("3.13").join("bin");
    let user_bin = user_python.join("3.12").join("bin");
    std::fs::create_dir_all(&python_org_bin).expect("创建 Python.org bin");
    std::fs::create_dir_all(&user_bin).expect("创建用户 Python bin");
    std::fs::create_dir_all(versions.join("Current").join("bin")).expect("创建非版本目录");

    let dirs = python_bin_dirs_in_roots(&[versions, user_python]);

    assert!(dirs.contains(&python_org_bin));
    assert!(dirs.contains(&user_bin));
    assert_eq!(dirs.len(), 2, "Current 等非数字目录不应被搜索");
    let _ = std::fs::remove_dir_all(root);
}

#[test]
fn missing_enumeration_tools_error_explains_both_backends() {
    let error = location_module::missing_enumeration_tools_error();
    assert!(error.starts_with("DEVICE_TOOLS_NOT_INSTALLED: "));
    assert!(error.contains("USB"));
    assert!(error.contains("go-ios"));
    assert!(error.contains("Wi-Fi"));
    assert!(error.contains("pymobiledevice3"));
    assert!(error.contains(INSTALL_GUIDE));
}

#[test]
fn parses_external_usbmux_devices_into_shared_device_shape() {
    let devices = parse_external_devices(
        r#"[{"UniqueDeviceID":"00008110-0000000000000000","DeviceName":"iPhone","ProductType":"iPhone14,3","ProductVersion":"27.2.1","ConnectionType":"Network"}]"#,
    )
    .expect("解析设备 JSON");
    assert_eq!(devices.len(), 1);
    assert_eq!(devices[0].udid, UDID);
    assert_eq!(devices[0].connection_type, "NETWORK");
}

#[test]
fn child_process_disables_python_output_buffering_and_inherits_no_amap_key() {
    let command = command("pymobiledevice3");
    let mut envs = command.get_envs();
    assert!(envs.any(|(key, value)| {
        key.to_string_lossy() == "PYTHONUNBUFFERED"
            && value.map(|v| v.to_string_lossy() == "1").unwrap_or(false)
    }));
    let mut envs = command.get_envs();
    assert!(envs.any(|(key, value)| { key.to_string_lossy() == "AMAP_WEB_KEY" && value.is_none() }));
}

#[test]
fn only_network_devices_require_the_external_wireless_backend() {
    assert!(uses_external_backend("Network"));
    assert!(uses_external_backend("network"));
    assert!(!uses_external_backend("USB"));
    assert!(!uses_external_backend(""));
}

#[test]
fn version_probe_does_not_pass_device_option_to_global_version_command() {
    let command = build_command(
        "pymobiledevice3",
        UDID,
        ExternalLocationCommand::Version,
        None,
        None,
    )
    .expect("构造版本探测命令");
    assert_eq!(command.args, vec!["version"]);
}

#[test]
fn wireless_set_uses_explicit_device_and_userspace_without_bundling_runtime() {
    let command = build_command(
        "pymobiledevice3",
        UDID,
        ExternalLocationCommand::Set,
        Some("30.21434834"),
        Some("120.21842471"),
    )
    .expect("构造无线定位命令");

    assert_eq!(command.program, "pymobiledevice3");
    assert_eq!(
        command.args,
        vec![
            "developer",
            "dvt",
            "simulate-location",
            "set",
            "--userspace",
            "--udid",
            UDID,
            "--",
            "30.21434834",
            "120.21842471",
        ]
    );
    assert!(!command.args.iter().any(|arg| arg.contains("/tmp/")));
}

#[test]
fn device_list_uses_documented_usbmux_json_command() {
    let command = build_command(
        "pymobiledevice3",
        UDID,
        ExternalLocationCommand::ListDevices,
        None,
        None,
    )
    .expect("构造设备枚举命令");
    assert_eq!(command.args, vec!["usbmux", "list"]);
}

#[test]
fn wireless_clear_targets_same_device_and_requires_no_coordinates() {
    let command = build_command(
        "pymobiledevice3",
        UDID,
        ExternalLocationCommand::Clear,
        None,
        None,
    )
    .expect("构造还原命令");
    assert_eq!(
        command.args,
        vec![
            "developer",
            "dvt",
            "simulate-location",
            "clear",
            "--userspace",
            "--udid",
            UDID,
        ]
    );
}

#[test]
fn rejects_invalid_udid_and_missing_coordinates() {
    assert!(build_command(
        "pymobiledevice3",
        "--help",
        ExternalLocationCommand::Clear,
        None,
        None,
    )
    .is_err());
    assert!(build_command(
        "pymobiledevice3",
        UDID,
        ExternalLocationCommand::Set,
        Some("30.2"),
        None,
    )
    .is_err());
}

#[test]
fn accepts_only_tested_or_newer_cli_versions() {
    assert!(version_supported(MIN_PYMOBILEDEVICE3_VERSION));
    assert!(version_supported("11.76.0\n"));
    assert!(version_supported("v11.77.2"));
    assert!(version_supported("12.0.0"));
    assert!(!version_supported("11.75.9"));
    assert!(!version_supported("pymobiledevice3 11.76.0"));
    assert!(!version_supported("not-a-version"));
}

#[test]
fn recognizes_only_the_actual_session_ready_marker() {
    assert!(is_ready_output(
        "2026-12-14 userspace RSD established\nPress Ctrl+C to send a SIGINT or use 'kill' command"
    ));
    assert!(!is_ready_output("userspace tunnel up"));
    assert!(!is_ready_output("Traceback: connection failed"));
}
