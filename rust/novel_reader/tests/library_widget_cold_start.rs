use novel_reader::api::build_library_widget_data;

/// 冷启动首次读取书库小组件时，不应因阅读统计表尚未绑定而失败。
#[test]
fn cold_start_builds_library_widget_without_prior_novel_call() {
    let home = std::env::temp_dir().join("novel_widget_cold_start_home");
    let _ = std::fs::remove_dir_all(&home);
    std::fs::create_dir_all(&home).expect("创建隔离 HOME 失败");
    std::env::set_var("HOME", &home);
    #[cfg(target_os = "windows")]
    {
        std::env::set_var("LOCALAPPDATA", &home);
        std::env::set_var("APPDATA", &home);
    }

    let result = build_library_widget_data();

    let _ = std::fs::remove_dir_all(&home);
    let (state, data) = result.expect("冷启动首次聚合书库小组件不应失败");
    assert_eq!(state, "no_data");
    assert_eq!(data["library"]["count"], 0);
}
