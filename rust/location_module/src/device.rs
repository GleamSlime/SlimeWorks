use serde::{Deserialize, Serialize};
use serde_json::Value;
use sha2::Digest;
use std::collections::BTreeMap;

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ConnectedDevice {
    /// 仅作为节点内部标识；返回给控制端时由 API 层决定是否脱敏。
    pub udid: String,
    pub product_name: String,
    pub product_type: String,
    pub product_version: String,
    pub connection_type: String,
    pub model_name: Option<String>,
    pub supported: bool,
}

fn model_name(product_type: &str) -> Option<String> {
    // 首版只承诺截图设备；其它型号仍允许尝试，但明确标记未做真机适配。
    match product_type {
        "iPhone15,3" => Some("iPhone 14 Pro Max".to_string()),
        "iPhone15,2" => Some("iPhone 14 Pro".to_string()),
        "iPhone14,3" => Some("iPhone 13 Pro Max".to_string()),
        "iPhone14,2" => Some("iPhone 13 Pro".to_string()),
        "iPhone14,5" => Some("iPhone 13".to_string()),
        "iPhone14,4" => Some("iPhone 13 mini".to_string()),
        _ => None,
    }
}

fn parse_device(value: &Value) -> Option<ConnectedDevice> {
    let udid = value
        .get("Udid")
        .or_else(|| value.get("UniqueDeviceID"))
        .or_else(|| value.get("udid"))
        .and_then(Value::as_str)
        .or_else(|| value.as_str())?
        .trim()
        .to_string();
    if udid.is_empty() {
        return None;
    }
    let product_name = value
        .get("ProductName")
        .or_else(|| value.get("DeviceName"))
        .and_then(Value::as_str)
        .unwrap_or("iPhone")
        .to_string();
    let product_type = value
        .get("ProductType")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    let product_version = value
        .get("ProductVersion")
        .and_then(Value::as_str)
        .unwrap_or_default()
        .to_string();
    let connection_type = value
        .get("ConnectionType")
        .and_then(Value::as_str)
        .unwrap_or("USB")
        .to_uppercase();
    Some(ConnectedDevice {
        udid,
        product_name,
        model_name: model_name(&product_type),
        product_type,
        product_version,
        connection_type,
        // 不用版本号硬拦截：开源工具可能已更新，真正的门槛是准备和注入结果。
        supported: true,
    })
}

/// go-ios 同一台手机可能同时出现 USB 和 Network 两条记录；
/// 合并成一台设备并优先展示 USB，避免控制端重复选择。
pub fn merge_devices(list: &[Value]) -> Vec<ConnectedDevice> {
    let mut merged: BTreeMap<String, ConnectedDevice> = BTreeMap::new();
    for item in list {
        let Some(device) = parse_device(item) else {
            continue;
        };
        match merged.get_mut(&device.udid) {
            Some(existing) => {
                if device.connection_type == "USB" {
                    existing.connection_type = "USB".to_string();
                }
                if existing.product_version.is_empty() {
                    existing.product_version = device.product_version;
                }
                if existing.product_type.is_empty() {
                    existing.product_type = device.product_type;
                    existing.model_name = device.model_name;
                }
            }
            None => {
                merged.insert(device.udid.clone(), device);
            }
        }
    }
    merged.into_values().collect()
}

pub fn parse_device_list(stdout: &str) -> Result<Vec<ConnectedDevice>, String> {
    let root: Value =
        serde_json::from_str(stdout.trim()).map_err(|e| format!("解析设备列表失败: {e}"))?;
    let list = root
        .get("deviceList")
        .and_then(Value::as_array)
        .ok_or_else(|| "设备列表缺少 deviceList 数组".to_string())?;
    Ok(merge_devices(list))
}

/// 稳定且不暴露完整 UDID 的节点内别名；节点维护 alias -> UDID 映射。
pub fn device_alias(udid: &str) -> String {
    let digest = sha2::Sha256::digest(udid.as_bytes());
    let prefix: String = digest
        .iter()
        .take(6)
        .map(|byte| format!("{byte:02x}"))
        .collect();
    format!("ios-{prefix}")
}

pub fn public_device(device: &ConnectedDevice, alias: &str) -> Value {
    serde_json::json!({
        "device_id": alias,
        "name": device.model_name.clone().unwrap_or_else(|| device.product_name.clone()),
        "product_name": device.product_name,
        "product_type": device.product_type,
        "product_version": device.product_version,
        "connection_type": device.connection_type,
        "supported": device.supported,
        // 仅表示符合本次优先真机验收的截图机型，不代表已通过兼容性验证。
        "validation_profile": if device.product_type == "iPhone14,3"
            && device.product_version.starts_with("27.")
        {
            "iphone13promax-ios27"
        } else {
            "general-ios"
        },
    })
}
