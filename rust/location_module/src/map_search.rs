use serde::{Deserialize, Serialize};
use serde_json::Value;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq)]
pub struct PlaceSuggestion {
    pub id: String,
    pub name: String,
    pub address: String,
    pub latitude: f64,
    pub longitude: f64,
    /// OSM/Nominatim 与 iOS 注入都使用 WGS84。
    pub coordinate_system: &'static str,
}

pub fn parse_nominatim_results(
    value: &Value,
    limit: usize,
) -> Result<Vec<PlaceSuggestion>, String> {
    let Some(items) = value.as_array() else {
        return Err("地图搜索响应格式错误".to_string());
    };
    let mut places = Vec::new();
    for item in items.iter() {
        if places.len() >= limit {
            break;
        }
        let lat = item["lat"].as_str().and_then(|v| v.parse::<f64>().ok());
        let lon = item["lon"].as_str().and_then(|v| v.parse::<f64>().ok());
        let (Some(lat), Some(lon)) = (lat, lon) else {
            continue;
        };
        if !lat.is_finite() || !lon.is_finite() {
            continue;
        }
        let address = item["display_name"].as_str().unwrap_or("").to_string();
        let name = item["name"]
            .as_str()
            .filter(|name| !name.trim().is_empty())
            .or_else(|| address.split(',').next())
            .unwrap_or("未知地点")
            .to_string();
        places.push(PlaceSuggestion {
            id: item["place_id"].to_string(),
            name,
            address,
            latitude: lat,
            longitude: lon,
            coordinate_system: "WGS84",
        });
    }
    Ok(places)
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
    fn parses_nominatim_search_results() {
        let value = serde_json::json!([
            {"place_id": 12, "name": "西湖", "display_name": "西湖, 杭州, 中国", "lat": "30.2426", "lon": "120.1487"},
            {"place_id": 13, "display_name": "滨江, 杭州", "lat": "30.2", "lon": "120.2"}
        ]);
        let places = parse_nominatim_results(&value, 10).unwrap();
        assert_eq!(places.len(), 2);
        assert_eq!(places[0].name, "西湖");
        assert_eq!(places[0].coordinate_system, "WGS84");
        assert_eq!(places[1].name, "滨江");
    }

    #[test]
    fn ignores_invalid_coordinates_and_respects_limit() {
        let value = serde_json::json!([
            {"place_id": 1, "lat": "bad", "lon": "120"},
            {"place_id": 2, "name": "A", "lat": "30", "lon": "120"},
            {"place_id": 3, "name": "B", "lat": "31", "lon": "121"}
        ]);
        assert_eq!(parse_nominatim_results(&value, 1).unwrap().len(), 1);
    }
}
