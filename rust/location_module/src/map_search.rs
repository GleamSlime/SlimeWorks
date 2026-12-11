use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct PlaceSuggestion {
    pub id: String,
    pub name: String,
    pub address: String,
    pub latitude: f64,
    pub longitude: f64,
    /// 高德 GCJ-02 结果在解析时已转为 WGS84，iOS 注入同样使用 WGS84。
    pub coordinate_system: &'static str,
}

pub fn normalize_amap_key(value: Option<&str>) -> Option<String> {
    value
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(ToOwned::to_owned)
}

pub fn missing_amap_key_message() -> &'static str {
    "AMAP_WEB_KEY_MISSING: 节点未配置高德 Web 服务 Key（AMAP_WEB_KEY）"
}

/// 高德错误文案可能带回请求参数，只暴露稳定的 infocode，避免泄漏 Key。
pub fn ensure_amap_success(value: &Value) -> Result<(), String> {
    let status = value["status"].as_str().unwrap_or("");
    if status == "1" {
        return Ok(());
    }
    let code = value["infocode"].as_str().unwrap_or("unknown");
    Err(format!("高德地图服务返回错误（infocode={code}）"))
}

fn amap_text(value: &Value, key: &str) -> String {
    match &value[key] {
        Value::String(text) => text.trim().to_string(),
        Value::Array(parts) => parts
            .iter()
            .filter_map(|part| part.as_str())
            .collect::<Vec<_>>()
            .join(""),
        _ => String::new(),
    }
}

fn parse_amap_location(value: &Value) -> Option<(f64, f64)> {
    let location = value["location"].as_str()?;
    let (longitude, latitude) = location.split_once(',')?;
    let longitude = longitude.parse::<f64>().ok()?;
    let latitude = latitude.parse::<f64>().ok()?;
    if !latitude.is_finite()
        || !longitude.is_finite()
        || !(-90.0..=90.0).contains(&latitude)
        || !(-180.0..=180.0).contains(&longitude)
    {
        return None;
    }
    // 高德 location 为 GCJ-02 经度,纬度；业务层统一保存 WGS84。
    let (latitude, longitude) = gcj02_to_wgs84(latitude, longitude);
    Some((latitude, longitude))
}

pub fn parse_amap_pois(value: &Value, limit: usize) -> Result<Vec<PlaceSuggestion>, String> {
    ensure_amap_success(value)?;
    let Some(items) = value["pois"].as_array() else {
        return Err("高德地点搜索响应格式错误".to_string());
    };
    let mut places = Vec::new();
    for item in items {
        if places.len() >= limit {
            break;
        }
        let Some((latitude, longitude)) = parse_amap_location(item) else {
            continue;
        };
        let name = amap_text(item, "name");
        if name.is_empty() {
            continue;
        }
        let mut address = [
            amap_text(item, "pname"),
            amap_text(item, "cityname"),
            amap_text(item, "adname"),
            amap_text(item, "address"),
        ]
        .concat();
        if address.is_empty() {
            address = amap_text(item, "address");
        }
        places.push(PlaceSuggestion {
            id: amap_text(item, "id"),
            name,
            address,
            latitude,
            longitude,
            coordinate_system: "WGS84",
        });
    }
    Ok(places)
}

pub fn parse_amap_reverse(
    value: &Value,
    latitude: f64,
    longitude: f64,
) -> Result<PlaceSuggestion, String> {
    ensure_amap_success(value)?;
    let regeocode = &value["regeocode"];
    let address = amap_text(regeocode, "formatted_address");
    let component = &regeocode["addressComponent"];
    let name = ["township", "neighborhood", "building"]
        .iter()
        .find_map(|key| {
            let text = amap_text(component, key);
            (!text.is_empty()).then_some(text)
        })
        .or_else(|| address.split('，').next().map(str::to_string))
        .filter(|name| !name.is_empty())
        .unwrap_or_else(|| "所选位置".to_string());
    Ok(PlaceSuggestion {
        id: format!("reverse:{latitude:.8}:{longitude:.8}"),
        name,
        address,
        latitude,
        longitude,
        coordinate_system: "WGS84",
    })
}

const GCJ_A: f64 = 6_378_245.0;
const GCJ_EE: f64 = 0.006_693_421_622_965_943;

pub fn wgs84_to_gcj02(latitude: f64, longitude: f64) -> (f64, f64) {
    if !is_in_china(latitude, longitude) {
        return (latitude, longitude);
    }
    let (d_lat, d_lon) = gcj_delta(latitude, longitude);
    (latitude + d_lat, longitude + d_lon)
}

pub fn gcj02_to_wgs84(latitude: f64, longitude: f64) -> (f64, f64) {
    if !is_in_china(latitude, longitude) {
        return (latitude, longitude);
    }
    let (d_lat, d_lon) = gcj_delta(latitude, longitude);
    (
        latitude * 2.0 - (latitude + d_lat),
        longitude * 2.0 - (longitude + d_lon),
    )
}

fn is_in_china(latitude: f64, longitude: f64) -> bool {
    (0.8293..=55.8271).contains(&latitude) && (72.004..=137.8347).contains(&longitude)
}

fn gcj_delta(latitude: f64, longitude: f64) -> (f64, f64) {
    let mut d_lat = transform_lat(longitude - 105.0, latitude - 35.0);
    let mut d_lon = transform_lon(longitude - 105.0, latitude - 35.0);
    let rad_lat = latitude / 180.0 * std::f64::consts::PI;
    let mut magic = rad_lat.sin();
    magic = 1.0 - GCJ_EE * magic * magic;
    let sqrt_magic = magic.sqrt();
    d_lat =
        (d_lat * 180.0) / ((GCJ_A * (1.0 - GCJ_EE)) / (magic * sqrt_magic) * std::f64::consts::PI);
    d_lon = (d_lon * 180.0) / (GCJ_A / sqrt_magic * rad_lat.cos() * std::f64::consts::PI);
    (d_lat, d_lon)
}

fn transform_lat(x: f64, y: f64) -> f64 {
    let mut result = -100.0 + 2.0 * x + 3.0 * y + 0.2 * y * y + 0.1 * x * y + 0.2 * x.abs().sqrt();
    result += (20.0 * (6.0 * x * std::f64::consts::PI).sin()
        + 20.0 * (2.0 * x * std::f64::consts::PI).sin())
        * 2.0
        / 3.0;
    result += (20.0 * (y * std::f64::consts::PI).sin()
        + 40.0 * (y / 3.0 * std::f64::consts::PI).sin())
        * 2.0
        / 3.0;
    result += (160.0 * (y / 12.0 * std::f64::consts::PI).sin()
        + 320.0 * (y * std::f64::consts::PI / 30.0).sin())
        * 2.0
        / 3.0;
    result
}

fn transform_lon(x: f64, y: f64) -> f64 {
    let mut result = 300.0 + x + 2.0 * y + 0.1 * x * x + 0.1 * x * y + 0.1 * x.abs().sqrt();
    result += (20.0 * (6.0 * x * std::f64::consts::PI).sin()
        + 20.0 * (2.0 * x * std::f64::consts::PI).sin())
        * 2.0
        / 3.0;
    result += (20.0 * (x * std::f64::consts::PI).sin()
        + 40.0 * (x / 3.0 * std::f64::consts::PI).sin())
        * 2.0
        / 3.0;
    result += (150.0 * (x / 12.0 * std::f64::consts::PI).sin()
        + 300.0 * (x / 30.0 * std::f64::consts::PI).sin())
        * 2.0
        / 3.0;
    result
}

pub fn parse_reverse_geocode(value: &Value, latitude: f64, longitude: f64) -> PlaceSuggestion {
    let address = value["display_name"].as_str().unwrap_or("").to_string();
    let name = value["name"]
        .as_str()
        .filter(|name| !name.trim().is_empty())
        .or_else(|| address.split(',').next())
        .unwrap_or("所选位置")
        .to_string();
    PlaceSuggestion {
        id: format!("reverse:{latitude:.8}:{longitude:.8}"),
        name,
        address,
        latitude,
        longitude,
        coordinate_system: "WGS84",
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_amap_pois_as_wgs84_and_limits_results() {
        let value = serde_json::json!({
            "status": "1",
            "info": "OK",
            "infocode": "10000",
            "pois": [
                {
                    "id": "B0FFFABC",
                    "name": "西湖",
                    "address": "龙井路1号",
                    "location": "120.148700,30.242600",
                    "pname": "浙江省",
                    "cityname": "杭州市",
                    "adname": "西湖区"
                },
                {
                    "id": "B0FFFDEF",
                    "name": "滨江",
                    "address": [],
                    "location": "120.200000,30.200000",
                    "pname": "浙江省",
                    "cityname": "杭州市",
                    "adname": "滨江区"
                }
            ]
        });
        let places = parse_amap_pois(&value, 2).unwrap();
        assert_eq!(places.len(), 2);
        assert_eq!(places[0].id, "B0FFFABC");
        assert_eq!(places[0].name, "西湖");
        assert_eq!(places[0].address, "浙江省杭州市西湖区龙井路1号");
        assert!(places[0].longitude < 120.1487);
        assert!(places[0].latitude > 30.2426);
        assert_eq!(places[0].coordinate_system, "WGS84");
        assert!(places[1].address.contains("滨江区"));

        assert_eq!(parse_amap_pois(&value, 1).unwrap().len(), 1);
    }

    #[test]
    fn amap_errors_and_missing_key_do_not_echo_request_or_secret() {
        let error = serde_json::json!({
            "status": "0",
            "info": "INVALID_USER_KEY",
            "infocode": "10001"
        });
        let message = ensure_amap_success(&error).unwrap_err();
        assert!(message.contains("10001"));
        assert!(!message.contains("INVALID_USER_KEY"));
        assert!(!message.contains("key="));

        assert!(normalize_amap_key(Some("  ")).is_none());
        assert_eq!(
            normalize_amap_key(Some(" test-key ")),
            Some("test-key".to_string())
        );
        assert_eq!(
            missing_amap_key_message(),
            "AMAP_WEB_KEY_MISSING: 节点未配置高德 Web 服务 Key（AMAP_WEB_KEY）"
        );
    }

    #[test]
    fn amap_reverse_geocode_uses_input_wgs_coordinates() {
        let value = serde_json::json!({
            "status": "1",
            "regeocode": {
                "formatted_address": "浙江省杭州市滨江区江南大道100号",
                "addressComponent": {"township": "长河街道"}
            }
        });
        let place = parse_amap_reverse(&value, 30.21434834, 120.21842471).unwrap();
        assert_eq!(place.name, "长河街道");
        assert!(place.address.contains("江南大道100号"));
        assert_eq!(place.latitude, 30.21434834);
        assert_eq!(place.longitude, 120.21842471);
        assert_eq!(place.coordinate_system, "WGS84");
    }

    #[test]
    fn amap_reverse_query_uses_gcj02_longitude_latitude() {
        let (latitude, longitude) = wgs84_to_gcj02(30.21434834, 120.21842471);
        assert!(latitude < 30.21434834);
        assert!(longitude > 120.21842471);
        let (restored_lat, restored_lon) = gcj02_to_wgs84(latitude, longitude);
        assert!((restored_lat - 30.21434834).abs() < 0.00001);
        assert!((restored_lon - 120.21842471).abs() < 0.00001);
    }

    #[test]
    fn ignores_invalid_amap_coordinates_and_respects_limit() {
        let value = serde_json::json!({
            "status": "1",
            "pois": [
                {"id": "bad", "name": "bad", "location": "not-a-coordinate"},
                {"id": "valid", "name": "A", "location": "120.200000,30.200000"},
                {"id": "valid2", "name": "B", "location": "121.000000,31.000000"}
            ]
        });
        let places = parse_amap_pois(&value, 1).unwrap();
        assert_eq!(places.len(), 1);
        assert_eq!(places[0].id, "valid");
    }
}
