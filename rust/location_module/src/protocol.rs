use serde::de::Error as _;
use serde::{Deserialize, Deserializer, Serialize};
use serde_json::Value;

/// 节点与 FFI 共用的调用信封。action 必须带 `location_` 前缀，
/// params 必须是 JSON 对象，避免把数组或标量误当成命令参数。
#[derive(Debug, Clone, Serialize)]
pub struct InvokeRequest {
    pub action: String,
    pub params: Value,
}

impl<'de> Deserialize<'de> for InvokeRequest {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        #[derive(Deserialize)]
        struct Raw {
            action: String,
            #[serde(default)]
            params: Value,
        }
        let raw = Raw::deserialize(deserializer)?;
        if !raw.params.is_object() {
            return Err(D::Error::custom("params 必须是 JSON 对象"));
        }
        Ok(Self {
            action: raw.action,
            params: raw.params,
        })
    }
}

/// 传给设备的唯一坐标口径：WGS84。国内地图的 GCJ-02/BD-09
/// 必须在进入此类型之前完成转换，不能把地图坐标直接注入 iOS。
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct Coordinate {
    pub latitude: f64,
    pub longitude: f64,
}

impl Coordinate {
    pub fn cli_latitude(&self) -> String {
        format!("{:.8}", self.latitude)
    }

    pub fn cli_longitude(&self) -> String {
        format!("{:.8}", self.longitude)
    }
}

pub fn validate_coordinate(latitude: f64, longitude: f64) -> Result<Coordinate, String> {
    if !latitude.is_finite() || !longitude.is_finite() {
        return Err("经纬度必须是有限数值".to_string());
    }
    if !(-90.0..=90.0).contains(&latitude) {
        return Err("纬度必须在 -90 到 90 之间".to_string());
    }
    if !(-180.0..=180.0).contains(&longitude) {
        return Err("经度必须在 -180 到 180 之间".to_string());
    }
    // 统一到 8 位小数（约毫米级），避免同一地点因输入精度不同产生多条历史。
    let latitude = if latitude == 0.0 {
        0.0
    } else {
        format!("{latitude:.8}")
            .parse()
            .map_err(|e| format!("纬度格式化失败: {e}"))?
    };
    let longitude = if longitude == 0.0 {
        0.0
    } else {
        format!("{longitude:.8}")
            .parse()
            .map_err(|e| format!("经度格式化失败: {e}"))?
    };
    Ok(Coordinate {
        latitude,
        longitude,
    })
}

pub fn string_param(params: &Value, key: &str) -> Result<String, String> {
    params[key]
        .as_str()
        .map(str::trim)
        .filter(|value| !value.is_empty())
        .map(ToOwned::to_owned)
        .ok_or_else(|| format!("缺少参数 {key}"))
}

pub fn optional_string_param(params: &Value, key: &str) -> String {
    params[key].as_str().unwrap_or("").trim().to_string()
}

pub fn coordinate_from_params(params: &Value) -> Result<Coordinate, String> {
    let latitude = params["latitude"]
        .as_f64()
        .ok_or_else(|| "latitude 必须是数字".to_string())?;
    let longitude = params["longitude"]
        .as_f64()
        .ok_or_else(|| "longitude 必须是数字".to_string())?;
    validate_coordinate(latitude, longitude)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn coordinate_rejects_non_numbers() {
        assert!(
            coordinate_from_params(&serde_json::json!({"latitude": "30", "longitude": 120}))
                .is_err()
        );
    }
}
