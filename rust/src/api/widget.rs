use flutter_rust_bridge::frb;
use power_stats::types::{StatBucket, StatsSummary};
use serde_json::{json, Value};
use std::time::{SystemTime, UNIX_EPOCH};

const SCHEMA_VERSION: i32 = 1;

#[doc(hidden)]
#[frb(ignore)]
pub fn encode_widget_snapshot(
    kind: &str,
    state: &str,
    generated_at: i64,
    data: Value,
) -> Result<String, String> {
    serde_json::to_string(&json!({
        "schema_version": SCHEMA_VERSION,
        "kind": kind,
        "generated_at": generated_at,
        "state": state,
        "data": data,
    }))
    .map_err(|error| format!("序列化 Widget 快照失败: {error}"))
}

#[doc(hidden)]
#[frb(ignore)]
pub fn build_power_widget_data(
    summary: &StatsSummary,
    buckets: Vec<StatBucket>,
) -> (&'static str, Value) {
    let state = if summary.meter_id.is_empty() {
        "not_configured"
    } else if summary.sample_count == 0 {
        "no_data"
    } else {
        "ok"
    };
    let has_samples = summary.sample_count > 0;
    // 预计可用按近 7 天日均电费折算，避免单日用电波动（如临时开空调）放大成天数跳变。
    let week_avg_day_cost = summary.week_cost / 7.0;
    let days_left = if has_samples && week_avg_day_cost > 0.0 {
        Some(summary.current_yuan / week_avg_day_cost)
    } else {
        None
    };
    let last_update_epoch = if !has_samples || summary.last_update.is_empty() {
        None
    } else {
        chrono::NaiveDateTime::parse_from_str(
            &summary.last_update,
            "%Y-%m-%d %H:%M:%S",
        )
        .ok()
        .and_then(|naive| naive.and_local_timezone(chrono::Local).single())
        .map(|local| local.timestamp())
    };
    let data = json!({
        "meter_name": summary.meter_name,
        // 从未采样时 summary 的 0 是占位值，不能在 Widget 上伪装成真实余额。
        "current_yuan": if has_samples { json!(summary.current_yuan) } else { Value::Null },
        "current_kwh": if has_samples { json!(summary.current_kwh) } else { Value::Null },
        "day_consumption_kwh": if has_samples { json!(summary.day_consumption) } else { Value::Null },
        "day_cost_yuan": if has_samples { json!(summary.day_cost) } else { Value::Null },
        "days_left": days_left,
        "last_update": summary.last_update,
        "last_update_epoch": last_update_epoch,
        "buckets": buckets,
        "sample_count": summary.sample_count,
    });
    (state, data)
}

fn power_snapshot(generated_at: i64) -> Result<String, String> {
    let summary_text = power_stats::api::power_stats_get_summary()?;
    let aggregated_text = power_stats::api::power_stats_get_aggregated("1day".to_string())?;
    let summary: StatsSummary = serde_json::from_str(&summary_text)
        .map_err(|error| format!("解析电力 Widget 汇总失败: {error}"))?;
    let aggregated: Value = serde_json::from_str(&aggregated_text)
        .map_err(|error| format!("解析电力 Widget 聚合失败: {error}"))?;
    let buckets = serde_json::from_value(
        aggregated
            .get("buckets")
            .cloned()
            .unwrap_or_else(|| json!([])),
    )
    .map_err(|error| format!("解析电力 Widget 桶失败: {error}"))?;
    let (state, data) = build_power_widget_data(&summary, buckets);
    encode_widget_snapshot("power", state, generated_at, data)
}

fn mijia_snapshot(did: &str, generated_at: i64) -> Result<String, String> {
    let (state, data) = mijia_module::api::mijia_get_widget_data(did)?;
    encode_widget_snapshot("mijia", state, generated_at, data)
}

fn library_snapshot(generated_at: i64) -> Result<String, String> {
    let (state, data) = novel_reader::api::build_library_widget_data()?;
    encode_widget_snapshot("library", &state, generated_at, data)
}

/// 系统小组件统一只读快照。`did` 为空表示总览；kind 支持 power/mijia/library。
#[frb(sync)]
pub fn widget_get_snapshot(kind: String, did: String) -> Result<String, String> {
    let generated_at = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map_err(|error| format!("读取当前时间失败: {error}"))?
        .as_secs() as i64;
    match kind.as_str() {
        "power" => power_snapshot(generated_at),
        "mijia" => mijia_snapshot(&did, generated_at),
        "library" => library_snapshot(generated_at),
        other => Err(format!(
            "不支持的 widget kind: {other}（仅支持 power/mijia/library）"
        )),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use power_stats::types::{StatBucket, StatsSummary};
    use serde_json::{json, Value};

    fn summary(day_cost: f64, week_cost: f64) -> StatsSummary {
        StatsSummary {
            meter_id: "meter-1".to_string(),
            meter_name: "客厅电表".to_string(),
            current_kwh: 123.4,
            current_yuan: 88.8,
            price: 0.6,
            last_update: "2026-12-11 10:00:00".to_string(),
            hour_consumption: 0.0,
            day_consumption: 2.5,
            week_consumption: 0.0,
            fifteen_day_consumption: 0.0,
            sixteen_day_consumption: 0.0,
            thirty_day_consumption: 0.0,
            hour_cost: 0.0,
            day_cost,
            week_cost,
            fifteen_day_cost: 0.0,
            thirty_day_cost: 0.0,
            minute_consumption: 0.0,
            sample_count: 12,
        }
    }

    fn bucket(timestamp: i64, consumption_kwh: f64) -> StatBucket {
        StatBucket {
            label: "10:00".to_string(),
            timestamp,
            consumption_kwh,
            cost_yuan: consumption_kwh * 0.6,
            balance_yuan: 88.8,
            balance_kwh: 123.4,
        }
    }

    #[test]
    fn widget_envelope_has_fixed_schema_and_rejects_unknown_kind() {
        let encoded = encode_widget_snapshot("power", "ok", 1_700_000_000, json!({ "x": 1 }))
            .expect("encode");
        let value: Value = serde_json::from_str(&encoded).unwrap();
        assert_eq!(value["schema_version"], 1);
        assert_eq!(value["kind"], "power");
        assert_eq!(value["generated_at"], 1_700_000_000);
        assert_eq!(value["state"], "ok");
        assert_eq!(value["data"]["x"], 1);

        let err = widget_get_snapshot("weather".to_string(), String::new()).unwrap_err();
        assert!(err.contains("不支持的 widget kind"));
    }

    #[test]
    fn power_widget_maps_summary_buckets_and_days_left() {
        let buckets = vec![bucket(1_700_000_000, 1.25)];
        // 近 7 天日均 1.5 元（week_cost 10.5），与今天 1.5 元不同，验证用的是 7 天均值。
        let (state, data) = build_power_widget_data(&summary(9.0, 10.5), buckets);
        assert_eq!(state, "ok");
        assert_eq!(data["meter_name"], "客厅电表");
        assert_eq!(data["current_yuan"], 88.8);
        assert_eq!(data["current_kwh"], 123.4);
        assert_eq!(data["day_consumption_kwh"], 2.5);
        assert_eq!(data["day_cost_yuan"], 9.0);
        assert!((data["days_left"].as_f64().unwrap() - 59.2).abs() < 1e-9);
        assert_eq!(data["last_update"], "2026-12-11 10:00:00");
        assert_eq!(data["sample_count"], 12);
        assert_eq!(data["buckets"][0]["timestamp"], 1_700_000_000);
        assert_eq!(data["buckets"][0]["consumption_kwh"], 1.25);
    }

    #[test]
    fn power_widget_zero_day_cost_and_empty_meter_have_safe_states() {
        let (state, data) = build_power_widget_data(&summary(0.0, 0.0), vec![]);
        assert_eq!(state, "ok");
        assert_eq!(data["days_left"], Value::Null);
        assert!(data["last_update_epoch"].as_i64().is_some());

        // 近 7 天无用电时不再回退到当日 24 小时估算。
        let (_, only_today) = build_power_widget_data(&summary(3.0, 0.0), vec![]);
        assert_eq!(only_today["days_left"], Value::Null);

        let mut unconfigured = summary(0.0, 0.0);
        unconfigured.meter_id.clear();
        unconfigured.sample_count = 0;
        let (state, data) = build_power_widget_data(&unconfigured, vec![]);
        assert_eq!(state, "not_configured");
        assert_eq!(data["days_left"], Value::Null);

        let mut no_samples = summary(1.0, 7.0);
        no_samples.sample_count = 0;
        let (state, data) = build_power_widget_data(&no_samples, vec![]);
        assert_eq!(state, "no_data");
        assert_eq!(data["current_yuan"], Value::Null);
        assert_eq!(data["day_consumption_kwh"], Value::Null);
        assert_eq!(data["last_update_epoch"], Value::Null);
    }
}
