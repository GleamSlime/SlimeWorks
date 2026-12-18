use regex::Regex;
use slime_logger::{sw_error, sw_info};

use crate::types::MeterReading;

const USER_AGENT: &str = "Mozilla/5.0 (Linux; Android 15; Pixel 9) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/150.0.0.0 Mobile Safari/537.36";

/// 请求 cnyiot 接口并解析电表读数
pub async fn fetch_meter_reading(meter_id: &str) -> Result<MeterReading, String> {
    let meter_id = meter_id.trim();
    if !is_valid_meter_id(meter_id) {
        return Err("电表号格式不正确（只允许数字/字母/-/_，长度 1-32）".to_string());
    }

    let url = format!("http://www.wap.cnyiot.com/nat/pay.aspx?mid={}", meter_id);
    sw_info!("[power_stats] 请求电表数据: {}", url);

    // 这里刻意不开 danger_accept_invalid_certs：接口地址是写死的 http，
    // 关掉校验对当前请求毫无作用，却会让将来的 https 重定向静默接受任意证书。
    let client = reqwest::Client::builder()
        .redirect(reqwest::redirect::Policy::limited(5))
        .timeout(std::time::Duration::from_secs(12))
        .build()
        .map_err(|e| format!("创建HTTP客户端失败: {}", e))?;

    let resp = client
        .get(&url)
        .header("User-Agent", USER_AGENT)
        .header("Accept", "text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8")
        .header("Accept-Language", "zh-CN,zh;q=0.9")
        .header("Cache-Control", "no-cache")
        .header("Referer", &url)
        .send()
        .await
        .map_err(|e| format!("请求电表数据失败: {}", e))?;

    if !resp.status().is_success() {
        return Err(format!("接口返回异常状态码: {}", resp.status()));
    }

    let html = resp.text().await.map_err(|e| format!("读取响应体失败: {}", e))?;
    parse_html(&html, meter_id)
}

/// 表号直接拼进查询串，不做字符白名单就等于让配置里多一个 `&`/`#` 就能
/// 往这个第三方接口追加参数（或截断请求路径）。
fn is_valid_meter_id(raw: &str) -> bool {
    !raw.is_empty()
        && raw.len() <= 32
        && raw
            .chars()
            .all(|c| c.is_ascii_digit() || c.is_ascii_alphabetic() || c == '-' || c == '_')
}

/// 从HTML中提取剩余电量、剩余金额、表名称、综合费用
fn parse_html(html: &str, meter_id: &str) -> Result<MeterReading, String> {
    // 正则在模块生命周期内只编译一次：本函数随电表轮询反复调用，
    // 每次重新 `Regex::new` 4 个模式纯属重复开销。
    static KWH_RE: std::sync::OnceLock<Regex> = std::sync::OnceLock::new();
    static YUAN_RE: std::sync::OnceLock<Regex> = std::sync::OnceLock::new();
    static NAME_RE: std::sync::OnceLock<Regex> = std::sync::OnceLock::new();
    static PRICE_RE: std::sync::OnceLock<Regex> = std::sync::OnceLock::new();
    let kwh_re = KWH_RE.get_or_init(|| {
        Regex::new(r"剩余电量[:：]\s*</span>\s*<label[^>]*>\s*([\d.]+)\s*</label>").unwrap()
    });
    let yuan_re = YUAN_RE.get_or_init(|| {
        Regex::new(r"剩余金额[:：]\s*</span>\s*<label[^>]*>\s*([\d.]+)\s*</label>").unwrap()
    });
    let name_re = NAME_RE.get_or_init(|| {
        Regex::new(r"表.*?名.*?称[:：]\s*</span>\s*<label[^>]*>\s*([^<]+?)\s*</label>").unwrap()
    });
    let price_re = PRICE_RE.get_or_init(|| {
        Regex::new(r"综合费用[:：]\s*</span>\s*<label[^>]*>\s*([\d.]+)\s*</label>").unwrap()
    });

    let remaining_kwh = kwh_re
        .captures(html)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().trim().parse::<f64>().ok())
        .ok_or_else(|| {
            sw_error!("[power_stats] 未匹配到剩余电量");
            "未找到剩余电量".to_string()
        })?;

    let remaining_yuan = yuan_re
        .captures(html)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().trim().parse::<f64>().ok())
        .ok_or_else(|| {
            sw_error!("[power_stats] 未匹配到剩余金额");
            "未找到剩余金额".to_string()
        })?;

    let meter_name = name_re
        .captures(html)
        .and_then(|c| c.get(1))
        .map(|m| m.as_str().trim().to_string())
        .unwrap_or_default();

    let price = price_re
        .captures(html)
        .and_then(|c| c.get(1))
        .and_then(|m| m.as_str().trim().parse::<f64>().ok())
        .filter(|p| *p > 0.0)
        .unwrap_or(1.0);

    sw_info!(
        "[power_stats] 解析成功: 表号={} 名称={} 电量={} 金额={} 单价={}",
        meter_id, meter_name, remaining_kwh, remaining_yuan, price
    );

    Ok(MeterReading {
        meter_id: meter_id.to_string(),
        meter_name,
        remaining_kwh,
        remaining_yuan,
        price,
        fetched_at: chrono::Local::now().timestamp(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    const SAMPLE_HTML: &str = r#"
    <div style="margin:5px 0">
        <span>表&ensp;名&ensp;称:</span>
        <label style="margin-left:5px;font-weight:bold;color: #0063F7;">示例小区1-1-101</label>
    </div>
    <div style="margin:5px 0">
        <span>表&ensp;&ensp;&ensp;&ensp;号:</span>
        <label id="metid" style="margin-left:5px;">00000000000</label>
    </div>
    <div style="margin:5px 0">
        <span>剩余电量:</span>
        <label style="min-width:75px;margin-left:5px;display:inline-block;">213.15</label>  <span>kWh</span>
    </div>
    <div style="margin:5px 0">
        <span>剩余金额:</span>
        <label style="min-width:75px;margin-left:5px;display:inline-block;color: #3293C6;font-weight:bold;">213.15</label>  <span>元 </span>
    </div>
    <div>
        <span>综合费用:</span>
        <label style="min-width:75px;margin-left:5px;display:inline-block;">1</label>  <span>元/kWh</span>
    </div>
    "#;

    #[test]
    fn test_parse_html() {
        let reading = parse_html(SAMPLE_HTML, "00000000000").unwrap();
        assert_eq!(reading.meter_id, "00000000000");
        assert_eq!(reading.meter_name, "示例小区1-1-101");
        assert!((reading.remaining_kwh - 213.15).abs() < 0.001);
        assert!((reading.remaining_yuan - 213.15).abs() < 0.001);
        assert!((reading.price - 1.0).abs() < 0.001);
    }

    /// 表号会直接拼进查询串，多余字符就是往第三方接口追加参数
    #[test]
    fn meter_id_allows_only_safe_ascii_chars() {
        assert!(is_valid_meter_id("00000000000"));
        assert!(is_valid_meter_id("AB-12_3"));
        for bad in [
            "",
            "1234567890123456789012345678901234567890",
            "12&mid=999",
            "1#room",
            "127.0.0.1:80",
            "a/b",
            "表 号",
            "1\r\nX-Evil: 1",
        ] {
            assert!(!is_valid_meter_id(bad), "{bad} 应被拒绝");
        }
    }

    /// 空表号/非法表号在发请求之前就被挡掉
    #[tokio::test]
    async fn invalid_meter_id_does_not_send_request() {
        let err = fetch_meter_reading("12&mid=9").await.unwrap_err();
        assert!(err.contains("电表号"), "错误要说明格式要求: {err}");
    }
}
