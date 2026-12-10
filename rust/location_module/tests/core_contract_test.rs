use location_module::device::{device_alias, parse_device_list};
use location_module::history::{HistoryStore, SavePlaceInput};
use location_module::protocol::{validate_coordinate, InvokeRequest};
use location_module::runtime::LocationRuntime;

#[test]
fn coordinate_validation_rejects_invalid_and_normalizes_precision() {
    let valid = validate_coordinate(30.21434834, 120.21842471).unwrap();
    assert!((valid.latitude - 30.21434834).abs() < f64::EPSILON);
    assert_eq!(valid.cli_latitude(), "30.21434834");
    assert_eq!(valid.cli_longitude(), "120.21842471");

    assert!(validate_coordinate(90.000_001, 120.0).is_err());
    assert!(validate_coordinate(30.0, 180.000_001).is_err());
    assert!(validate_coordinate(f64::NAN, 120.0).is_err());
    assert!(validate_coordinate(30.0, f64::INFINITY).is_err());
}

#[test]
fn invoke_request_only_accepts_object_params() {
    let request: InvokeRequest =
        serde_json::from_str(r#"{"action":"location_list_devices","params":{}}"#).unwrap();
    assert_eq!(request.action, "location_list_devices");
    assert!(request.params.is_object());

    assert!(serde_json::from_str::<InvokeRequest>(
        r#"{"action":"location_list_devices","params":[]}"#
    )
    .is_err());
}

#[test]
fn parses_go_ios_detailed_devices_and_deduplicates_connections() {
    let json = r#"{
      "deviceList": [
        {"Udid":"UDID-1","ProductName":"iPhone","ProductType":"iPhone14,3","ProductVersion":"27.2.1","ConnectionType":"Network"},
        {"Udid":"UDID-1","ProductName":"iPhone","ProductType":"iPhone14,3","ProductVersion":"27.2.1","ConnectionType":"USB"},
        "UDID-2"
      ]
    }"#;
    let devices = parse_device_list(json).unwrap();
    assert_eq!(devices.len(), 2);
    assert_eq!(devices[0].udid, "UDID-1");
    assert_eq!(devices[0].product_version, "27.2.1");
    assert_eq!(devices[0].connection_type, "USB");
    assert_eq!(devices[0].model_name.as_deref(), Some("iPhone 13 Pro Max"));
    assert_eq!(devices[1].udid, "UDID-2");
}

#[test]
fn device_alias_is_stable_and_does_not_contain_full_udid() {
    let udid = "00008130-001A2B3C4D5E6F7A";
    let first = device_alias(udid);
    let second = device_alias(udid);
    assert_eq!(first, second);
    assert!(first.starts_with("ios-"));
    assert!(!first.contains(udid));
    assert_ne!(first, device_alias("00008130-001A2B3C4D5E6F7B"));
}

#[test]
fn history_deduplicates_coordinates_and_preserves_favorite() {
    let store = HistoryStore::open_in_memory().unwrap();
    let first = store
        .record_apply(SavePlaceInput {
            name: "滨江区".into(),
            address: "浙江省杭州市".into(),
            latitude: 30.21434834,
            longitude: 120.21842471,
            favorite: false,
        })
        .unwrap();
    let second = store
        .record_apply(SavePlaceInput {
            name: "滨江区".into(),
            address: "浙江省杭州市".into(),
            latitude: 30.21434834,
            longitude: 120.21842471,
            favorite: false,
        })
        .unwrap();
    assert_eq!(first.id, second.id);
    assert_eq!(second.use_count, 2);

    store.set_favorite(second.id, true).unwrap();
    let places = store.list(50, false, None).unwrap();
    assert_eq!(places.len(), 1);
    assert!(places[0].favorite);

    let favorites = store.list(50, true, None).unwrap();
    assert_eq!(favorites.len(), 1);

    store.clear_history().unwrap();
    assert_eq!(store.list(50, false, None).unwrap().len(), 1);
    store.delete(second.id).unwrap();
    assert!(store.delete(second.id).is_err(), "重复删除不能假成功");
    store.clear_all().unwrap();
    assert!(store.list(50, false, None).unwrap().is_empty());
}

#[test]
fn history_search_is_case_insensitive_and_limited() {
    let store = HistoryStore::open_in_memory().unwrap();
    for (name, lat) in [("杭州滨江", 30.2), ("上海浦东", 31.2)] {
        store
            .record_apply(SavePlaceInput {
                name: name.into(),
                address: String::new(),
                latitude: lat,
                longitude: 120.2,
                favorite: false,
            })
            .unwrap();
    }
    let result = store.list(1, false, Some("滨江")).unwrap();
    assert_eq!(result.len(), 1);
    assert_eq!(result[0].name, "杭州滨江");
    assert!(store.list(500, false, None).unwrap().len() <= 200);
}

#[test]
fn favorite_requires_a_stable_existing_place_id_and_name() {
    let temp = std::env::temp_dir().join(format!(
        "slime-location-favorite-test-{}-{}",
        std::process::id(),
        chrono::Utc::now().timestamp_nanos_opt().unwrap_or_default()
    ));
    let runtime = LocationRuntime::initialize(&temp).unwrap();

    let missing_name = runtime.invoke(
        "location_history_save",
        serde_json::json!({
            "name": "   ",
            "latitude": 30.2,
            "longitude": 120.2,
            "favorite": true
        }),
    );
    assert!(missing_name.is_err(), "快捷收藏必须有可辨识名称");

    let missing = runtime.invoke(
        "location_apply_favorite",
        serde_json::json!({"place_id": 999999}),
    );
    assert!(missing.is_err());

    let invalid = runtime.invoke(
        "location_apply_favorite",
        serde_json::json!({"place_id": "42"}),
    );
    assert!(invalid.is_err(), "place_id 只接受整数");

    let _ = std::fs::remove_dir_all(temp);
}

#[test]
fn runtime_rejects_invalid_coordinates_and_unknown_devices_before_process_spawn() {
    let temp = std::env::temp_dir().join(format!(
        "slime-location-runtime-test-{}-{}",
        std::process::id(),
        chrono::Utc::now().timestamp_nanos_opt().unwrap_or_default()
    ));
    let runtime = LocationRuntime::initialize(&temp).unwrap();
    let capabilities = runtime
        .invoke("location_get_capabilities", serde_json::json!({}))
        .unwrap();
    assert_eq!(capabilities["coordinate_system"], serde_json::Value::Null);
    assert_eq!(capabilities["map"]["coordinate_system"], "WGS84");

    let invalid = runtime.invoke(
        "location_apply",
        serde_json::json!({"device_id": "ios-1", "latitude": 100, "longitude": 120}),
    );
    // 先解析设备可避免为非法坐标启动任何外部进程；两种错误都必须明确失败。
    assert!(invalid.is_err());

    let unknown = runtime.invoke(
        "location_reset",
        serde_json::json!({"device_id": "forged-device"}),
    );
    assert!(unknown.unwrap_err().contains("重新检测"));

    let shutdown = runtime.invoke("location_shutdown", serde_json::json!({}));
    assert!(shutdown.unwrap_err().contains("FORBIDDEN"));

    runtime
        .invoke(
            "location_history_save",
            serde_json::json!({
                "name": "测试地点",
                "address": "杭州",
                "latitude": 30.2,
                "longitude": 120.2,
                "favorite": true
            }),
        )
        .unwrap();
    let history = runtime
        .invoke(
            "location_history_list",
            serde_json::json!({"favorites_only": true}),
        )
        .unwrap();
    assert_eq!(history["places"].as_array().unwrap().len(), 1);
    let _ = std::fs::remove_dir_all(temp);
}
