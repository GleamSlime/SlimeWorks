//! 小米账号认证：账密登录、扫码登录与 passToken 静默续期。
//!
//! 把登录流程从业务 API 客户端拆出，既避免账号 Cookie/凭据处理散落，
//! 也保证账密、扫码、续期共用同一套 Cookie 合并与 passToken 提取口径。

use std::time::Duration;

use rand::Rng as _;
use serde_json::Value;
use slime_logger::sw_info;

use crate::client::{password_hash, percent_decode, query_param, strip_jsonp, XiaomiCloudClient};
use crate::types::MijiaSession;

/// 扫码登录票据：loginUrl 是二维码内容，lp 是服务端长挂轮询地址
pub struct MijiaQrTicket {
    pub device_id: String,
    pub login_url: String,
    pub lp: String,
}

/// 一次长挂轮询的结果
pub enum QrPollOutcome {
    /// 没人扫（lp 空挂到期），继续下一轮
    Pending,
    /// 已扫码，等手机端点确认
    Scanned,
    /// 确认完成，拿到可用会话
    Success(MijiaSession),
}

/// 生成与官方 App 风格的账号设备 ID；不要带前导 0，避免触发账号风控。
fn random_account_device_id() -> String {
    let mut rng = rand::thread_rng();
    (0..6)
        .map(|_| (b'a' + rng.gen_range(0..26) as u8) as char)
        .collect()
}

fn payload_token(payload: &Value, key: &str) -> Option<String> {
    payload
        .get(key)
        .and_then(|v| match v {
            Value::String(s) => Some(s.clone()),
            Value::Number(n) => Some(n.to_string()),
            _ => None,
        })
        .filter(|s| !s.is_empty() && !s.eq_ignore_ascii_case("EXPIRED"))
}

fn set_cookie(jar: &mut Vec<(String, String)>, name: &str, value: &str) {
    let name = name.trim();
    if name.is_empty() {
        return;
    }
    if value.is_empty() || value.eq_ignore_ascii_case("EXPIRED") {
        jar.retain(|(k, _)| k != name);
        return;
    }
    if let Some(pair) = jar.iter_mut().find(|(k, _)| k == name) {
        pair.1 = value.to_string();
    } else {
        jar.push((name.to_string(), value.to_string()));
    }
}

fn collect_response_cookies(headers: &reqwest::header::HeaderMap, jar: &mut Vec<(String, String)>) {
    for hv in headers.get_all("set-cookie") {
        let raw = hv.to_str().unwrap_or("");
        let Some(first) = raw.split(';').next() else {
            continue;
        };
        let Some((name, value)) = first.split_once('=') else {
            continue;
        };
        let name = name.trim();
        let value = value.trim();
        let lower = raw.to_ascii_lowercase();
        let expired = value.eq_ignore_ascii_case("EXPIRED")
            || lower.contains("max-age=0")
            || lower.contains("expires=thu, 01 jan 1970");
        if expired {
            jar.retain(|(k, _)| k != name);
        } else {
            set_cookie(jar, name, value);
        }
    }
}

fn cookie_value(jar: &[(String, String)], name: &str) -> Option<String> {
    jar.iter()
        .find(|(k, _)| k == name)
        .map(|(_, v)| v.clone())
        .filter(|v| !v.is_empty() && !v.eq_ignore_ascii_case("EXPIRED"))
}

fn cookie_header(jar: &[(String, String)]) -> String {
    jar.iter()
        .map(|(k, v)| format!("{}={}", k, v))
        .collect::<Vec<_>>()
        .join("; ")
}

fn resolve_location(current: &str, next: &str) -> String {
    if next.starts_with("http://") || next.starts_with("https://") {
        return next.to_string();
    }
    if next.starts_with('/') {
        if let Some(pos) = current.find("://") {
            let after = &current[pos + 3..];
            let host = after.split('/').next().unwrap_or("");
            return format!("{}://{}{}", &current[..pos], host, next);
        }
    }
    next.to_string()
}

/// 账密登录失败文案：70016 是小米风控直接拒绝（密码正确也会失败），不能误导成口令错误。
fn login_failure_message(code: i64, payload: &Value) -> String {
    let desc = payload
        .get("desc")
        .or_else(|| payload.get("description"))
        .and_then(|v| v.as_str())
        .unwrap_or("未知错误");
    match code {
        70016 => "小米云风控拦截了账密登录（code=70016，密码正确也可能被拒绝）；请改用扫码登录，或先在官方米家 App 登录并完成验证后再试".to_string(),
        70017 => format!(
            "小米云账号已冻结或受限（code=70017）：{}；请改用扫码登录或在官方 App 处理",
            desc
        ),
        _ => format!("小米云登录失败（code={}）：{}；可改用扫码登录", code, desc),
    }
}

impl XiaomiCloudClient {
    /// 账密登录三步，返回会话。风控/验证码/2FA 场景直接报中文错误并提示扫码，不静默死循环。
    pub async fn login(&self, username: &str, password: &str) -> Result<MijiaSession, String> {
        let device_id = random_account_device_id();
        let mut jar: Vec<(String, String)> = Vec::new();
        set_cookie(&mut jar, "sdkVersion", "accountsdk-18.8.15");
        set_cookie(&mut jar, "deviceId", &device_id);
        set_cookie(&mut jar, "userId", username);

        // step1: 拿 _sign（或 passToken 已登录时直接给全套）
        let url1 = "https://account.xiaomi.com/pass/serviceLogin?sid=xiaomiio&_json=true";
        let r1 = self
            .http
            .get(url1)
            .header("User-Agent", &self.agent)
            .header("Cookie", cookie_header(&jar))
            .send()
            .await
            .map_err(|e| format!("小米云登录第一步失败: {}", e))?;
        let status1 = r1.status();
        let headers1 = r1.headers().clone();
        let body1 = r1.text().await.unwrap_or_default();
        collect_response_cookies(&headers1, &mut jar);
        if !status1.is_success() {
            return Err(format!("小米云登录第一步异常: HTTP {}", status1));
        }
        let j1: Value = serde_json::from_str(&strip_jsonp(&body1))
            .map_err(|e| format!("小米云登录第一步响应解析失败: {}", e))?;

        let mut session = if let (Some(ssecurity), Some(location)) = (
            j1.get("ssecurity")
                .and_then(|v| v.as_str())
                .filter(|s| s.len() > 4),
            j1.get("location")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty()),
        ) {
            // step1 已带 passToken 登录态：与续期共用同一条 location 换 token 路径。
            let user_id = payload_token(&j1, "userId")
                .or_else(|| cookie_value(&jar, "userId"))
                .unwrap_or_default();
            let pass_token = payload_token(&j1, "passToken")
                .or_else(|| cookie_value(&jar, "passToken"))
                .unwrap_or_default();
            let c_user_id = payload_token(&j1, "cUserId")
                .or_else(|| cookie_value(&jar, "cUserId"))
                .unwrap_or_default();
            if !pass_token.is_empty() {
                set_cookie(&mut jar, "passToken", &pass_token);
            }
            if !c_user_id.is_empty() {
                set_cookie(&mut jar, "cUserId", &c_user_id);
            }
            let location = location.to_string();
            let service_token = self.fetch_service_token(&location, &mut jar).await?;
            MijiaSession {
                user_id,
                service_token,
                ssecurity: ssecurity.to_string(),
                saved_at: 0,
                pass_token,
                c_user_id,
                device_id: device_id.clone(),
            }
        } else {
            let sign = j1
                .get("_sign")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "小米云登录：未返回 _sign（账号可能不存在）".to_string())?
                .to_string();
            let url2 = "https://account.xiaomi.com/pass/serviceLoginAuth2";
            let params_vec: Vec<(&str, String)> = vec![
                ("sid", "xiaomiio".to_string()),
                ("hash", password_hash(password)),
                ("callback", "https://sts.api.io.mi.com/sts".to_string()),
                ("qs", "%3Fsid%3Dxiaomiio%26_json%3Dtrue".to_string()),
                ("user", username.to_string()),
                ("_sign", sign),
                ("_json", "true".to_string()),
            ];
            let r2 = self
                .http
                .post(url2)
                .header("User-Agent", &self.agent)
                .header("Cookie", cookie_header(&jar))
                .header("Content-Type", "application/x-www-form-urlencoded")
                .query(&params_vec)
                .send()
                .await
                .map_err(|e| format!("小米云登录第二步失败: {}", e))?;
            let status2 = r2.status();
            let headers2 = r2.headers().clone();
            let body2 = r2.text().await.unwrap_or_default();
            collect_response_cookies(&headers2, &mut jar);
            if !status2.is_success() {
                return Err(format!("小米云登录第二步异常: HTTP {}", status2));
            }
            let j2: Value = serde_json::from_str(&strip_jsonp(&body2))
                .map_err(|e| format!("小米云登录第二步响应解析失败: {}", e))?;
            if j2
                .get("captchaUrl")
                .and_then(|v| v.as_str())
                .is_some_and(|s| !s.is_empty())
            {
                return Err(
                    "小米云要求图形验证码，请在官方 App 完成一次验证后重试，或改用扫码登录"
                        .to_string(),
                );
            }
            if j2
                .get("notificationUrl")
                .and_then(|v| v.as_str())
                .is_some_and(|s| !s.is_empty())
            {
                return Err(
                    "小米云要求二次验证（2FA），本模块暂不支持，请改用扫码登录或在米家 App 关闭设备锁后重试"
                        .to_string(),
                );
            }
            let code = j2.get("code").and_then(|c| c.as_i64()).unwrap_or(-1);
            let ssecurity = j2
                .get("ssecurity")
                .and_then(|v| v.as_str())
                .filter(|s| s.len() > 4)
                .ok_or_else(|| login_failure_message(code, &j2))?;
            let location = j2
                .get("location")
                .and_then(|v| v.as_str())
                .filter(|s| !s.is_empty())
                .ok_or_else(|| "小米云登录第三步缺少 location".to_string())?
                .to_string();
            let pass_token = payload_token(&j2, "passToken")
                .or_else(|| cookie_value(&jar, "passToken"))
                .unwrap_or_default();
            let c_user_id = payload_token(&j2, "cUserId")
                .or_else(|| cookie_value(&jar, "cUserId"))
                .unwrap_or_default();
            if !pass_token.is_empty() {
                set_cookie(&mut jar, "passToken", &pass_token);
            }
            if !c_user_id.is_empty() {
                set_cookie(&mut jar, "cUserId", &c_user_id);
            }
            let service_token = self.fetch_service_token(&location, &mut jar).await?;
            MijiaSession {
                user_id: payload_token(&j2, "userId").unwrap_or_default(),
                service_token,
                ssecurity: ssecurity.to_string(),
                saved_at: 0,
                pass_token,
                c_user_id,
                device_id: device_id.clone(),
            }
        };

        if session.service_token.is_empty() {
            return Err("小米云登录未取到 serviceToken".to_string());
        }
        session.saved_at = chrono::Local::now().timestamp();
        sw_info!("[mijia] 小米云登录成功 userId={}", session.user_id);
        Ok(session)
    }

    /// 用 passToken 静默换新 serviceToken/ssecurity；passToken 失效返回 SESSION_EXPIRED。
    pub async fn refresh_session(&self, session: &MijiaSession) -> Result<MijiaSession, String> {
        if session.pass_token.is_empty() || session.user_id.is_empty() {
            return Err("SESSION_EXPIRED".to_string());
        }
        let device_id = if session.device_id.is_empty() {
            random_account_device_id()
        } else {
            session.device_id.clone()
        };
        let mut jar: Vec<(String, String)> = Vec::new();
        set_cookie(&mut jar, "sdkVersion", "accountsdk-18.8.15");
        set_cookie(&mut jar, "deviceId", &device_id);
        set_cookie(&mut jar, "userId", &session.user_id);
        set_cookie(&mut jar, "passToken", &session.pass_token);
        if !session.c_user_id.is_empty() {
            set_cookie(&mut jar, "cUserId", &session.c_user_id);
        }

        let url = "https://account.xiaomi.com/pass/serviceLogin?sid=xiaomiio&_json=true";
        let resp = self
            .http
            .get(url)
            .header("User-Agent", &self.agent)
            .header("Cookie", cookie_header(&jar))
            .send()
            .await
            .map_err(|e| format!("小米云会话续期请求失败: {}", e))?;
        let status = resp.status();
        let headers = resp.headers().clone();
        let body = resp.text().await.unwrap_or_default();
        collect_response_cookies(&headers, &mut jar);
        if status == reqwest::StatusCode::UNAUTHORIZED || status == reqwest::StatusCode::FORBIDDEN {
            return Err("SESSION_EXPIRED".to_string());
        }
        if !status.is_success() {
            return Err(format!("小米云会话续期失败: HTTP {}", status));
        }
        let j: Value = serde_json::from_str(&strip_jsonp(&body))
            .map_err(|e| format!("小米云会话续期响应解析失败: {}", e))?;
        let Some(ssecurity) = j
            .get("ssecurity")
            .and_then(|v| v.as_str())
            .filter(|s| s.len() > 4)
        else {
            // passToken 过期/被踢时返回 _sign 而不是 ssecurity+location，需要重新扫码。
            return Err("SESSION_EXPIRED".to_string());
        };
        let Some(location) = j
            .get("location")
            .and_then(|v| v.as_str())
            .filter(|s| !s.is_empty())
        else {
            return Err("SESSION_EXPIRED".to_string());
        };

        let pass_token = payload_token(&j, "passToken")
            .or_else(|| cookie_value(&jar, "passToken"))
            .unwrap_or_else(|| session.pass_token.clone());
        let c_user_id = payload_token(&j, "cUserId")
            .or_else(|| cookie_value(&jar, "cUserId"))
            .unwrap_or_else(|| session.c_user_id.clone());
        if !pass_token.is_empty() {
            set_cookie(&mut jar, "passToken", &pass_token);
        }
        if !c_user_id.is_empty() {
            set_cookie(&mut jar, "cUserId", &c_user_id);
        }
        let service_token = self
            .fetch_service_token(location, &mut jar)
            .await
            .map_err(|e| format!("小米云会话续期换取 serviceToken 失败: {}", e))?;

        let mut next = session.clone();
        next.user_id = payload_token(&j, "userId").unwrap_or_else(|| session.user_id.clone());
        next.service_token = service_token;
        next.ssecurity = ssecurity.to_string();
        next.pass_token = pass_token;
        next.c_user_id = c_user_id;
        next.device_id = device_id;
        next.saved_at = chrono::Local::now().timestamp();
        Ok(next)
    }

    /// 跟随 location 重定向链，从 Cookie 里取 serviceToken；同时合并服务端下发的 Cookie。
    async fn fetch_service_token(
        &self,
        location: &str,
        jar: &mut Vec<(String, String)>,
    ) -> Result<String, String> {
        let mut location = location.to_string();
        for _ in 0..5 {
            let resp = self
                .http
                .get(&location)
                .header("User-Agent", &self.agent)
                .header("Cookie", cookie_header(jar))
                .send()
                .await
                .map_err(|e| format!("小米云登录第三步失败: {}", e))?;
            let headers = resp.headers().clone();
            collect_response_cookies(&headers, jar);
            if let Some(token) = cookie_value(jar, "serviceToken") {
                return Ok(token);
            }
            let next = headers
                .get("location")
                .and_then(|v| v.to_str().ok())
                .map(|s| resolve_location(&location, s));
            match next {
                Some(n) => location = n,
                None => break,
            }
        }
        Err("小米云登录第三步未能取到 serviceToken".to_string())
    }

    /// 扫码第一步：serviceLogin 拿 qs/_sign/callback/location，
    /// 再换 longPolling/loginUrl 得到二维码内容与长挂轮询地址
    pub async fn qr_start(&self) -> Result<MijiaQrTicket, String> {
        let device_id: String = {
            const ALPHABET: &[u8] =
                b"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
            let mut rng = rand::thread_rng();
            (0..16)
                .map(|_| ALPHABET[rng.gen_range(0..ALPHABET.len()) as usize] as char)
                .collect()
        };
        let mut jar: Vec<(String, String)> = Vec::new();
        set_cookie(&mut jar, "sdkVersion", "3.4.1");
        set_cookie(&mut jar, "deviceId", &device_id);
        let url1 = "https://account.xiaomi.com/pass/serviceLogin?sid=xiaomiio&_json=true";
        let r1 = self
            .http
            .get(url1)
            .header("User-Agent", &self.agent)
            .header("Cookie", cookie_header(&jar))
            .send()
            .await
            .map_err(|e| format!("米家扫码登录第一步失败: {}", e))?;
        let headers1 = r1.headers().clone();
        let body1 = r1.text().await.unwrap_or_default();
        collect_response_cookies(&headers1, &mut jar);
        let j1: Value = serde_json::from_str(&strip_jsonp(&body1))
            .map_err(|e| format!("米家扫码登录第一步解析失败: {}", e))?;
        let pick = |key: &str| -> Result<String, String> {
            j1.get(key)
                .and_then(|v| v.as_str())
                .map(|s| s.to_string())
                .ok_or_else(|| format!("米家扫码登录第一步缺少 {}（账号或网络异常）", key))
        };
        let (qs, sign, callback, location) = (
            pick("qs")?,
            pick("_sign")?,
            pick("callback")?,
            pick("location")?,
        );
        // location 里带的 serviceParam 是 URL 编码值：解码后交给 query 重新编码，与参考实现一致
        let service_param = percent_decode(&query_param(&location, "serviceParam"));
        let dc = std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_millis()
            .to_string();
        let params: Vec<(&str, String)> = vec![
            ("_qrsize", "240".to_string()),
            ("qs", qs),
            ("bizDeviceType", String::new()),
            ("callback", callback),
            ("_json", "true".to_string()),
            ("theme", String::new()),
            ("sid", "xiaomiio".to_string()),
            ("needTheme", "false".to_string()),
            ("showActiveX", "false".to_string()),
            ("serviceParam", service_param),
            ("_local", "zh_CN".to_string()),
            ("_sign", sign),
            ("_dc", dc),
        ];
        let r2 = self
            .http
            .get("https://account.xiaomi.com/longPolling/loginUrl")
            .header("User-Agent", &self.agent)
            .header("Cookie", cookie_header(&jar))
            .header("Referer", url1)
            .query(&params)
            .send()
            .await
            .map_err(|e| format!("米家扫码登录取二维码失败: {}", e))?;
        let j2: Value = serde_json::from_str(&strip_jsonp(&r2.text().await.unwrap_or_default()))
            .map_err(|e| format!("米家扫码登录二维码响应解析失败: {}", e))?;
        let code = j2.get("code").and_then(|v| v.as_i64()).unwrap_or(-1);
        if code != 0 {
            return Err(format!(
                "米家扫码登录接口异常: {}",
                j2.get("desc")
                    .and_then(|v| v.as_str())
                    .unwrap_or("未知错误")
            ));
        }
        let login_url = j2
            .get("loginUrl")
            .and_then(|v| v.as_str())
            .ok_or("米家扫码登录未返回 loginUrl")?
            .to_string();
        let lp = j2
            .get("lp")
            .and_then(|v| v.as_str())
            .ok_or("米家扫码登录未返回轮询地址")?
            .to_string();
        Ok(MijiaQrTicket {
            device_id,
            login_url,
            lp,
        })
    }

    /// 扫码第二步：对 lp 做一次长挂轮询（服务端挂到扫码/确认或空挂到期）。
    /// 本地 15 秒默认超时会掐断长挂，这里按请求覆写成 70 秒
    pub async fn qr_poll(&self, ticket: &MijiaQrTicket) -> Result<QrPollOutcome, String> {
        let resp = match self
            .http
            .get(&ticket.lp)
            .header("User-Agent", &self.agent)
            .timeout(Duration::from_secs(70))
            .send()
            .await
        {
            Ok(r) => r,
            Err(e) if e.is_timeout() => return Ok(QrPollOutcome::Pending),
            Err(e) => return Err(format!("米家扫码轮询失败: {}", e)),
        };
        let headers = resp.headers().clone();
        let body = resp.text().await.unwrap_or_default();
        let j: Value = serde_json::from_str(&strip_jsonp(&body))
            .map_err(|e| format!("米家扫码轮询解析失败: {}", e))?;
        let code = j.get("code").and_then(|v| v.as_i64()).unwrap_or(-1);
        match code {
            0 => {
                let user_id = payload_token(&j, "userId").unwrap_or_default();
                let ssecurity = j
                    .get("ssecurity")
                    .and_then(|v| v.as_str())
                    .filter(|s| s.len() > 4)
                    .ok_or("米家扫码登录未返回 ssecurity")?
                    .to_string();
                let location = j
                    .get("location")
                    .and_then(|v| v.as_str())
                    .filter(|s| !s.is_empty())
                    .ok_or("米家扫码登录未返回 location")?
                    .to_string();
                let mut jar: Vec<(String, String)> = Vec::new();
                collect_response_cookies(&headers, &mut jar);
                set_cookie(&mut jar, "sdkVersion", "3.4.1");
                set_cookie(&mut jar, "deviceId", &ticket.device_id);
                if let Some(pt) = payload_token(&j, "passToken") {
                    set_cookie(&mut jar, "passToken", &pt);
                }
                if let Some(cu) = payload_token(&j, "cUserId") {
                    set_cookie(&mut jar, "cUserId", &cu);
                }
                let service_token = self.fetch_service_token(&location, &mut jar).await?;
                let pass_token = cookie_value(&jar, "passToken")
                    .or_else(|| payload_token(&j, "passToken"))
                    .unwrap_or_default();
                let c_user_id = cookie_value(&jar, "cUserId")
                    .or_else(|| payload_token(&j, "cUserId"))
                    .unwrap_or_default();
                Ok(QrPollOutcome::Success(MijiaSession {
                    user_id,
                    service_token,
                    ssecurity,
                    saved_at: chrono::Local::now().timestamp(),
                    pass_token,
                    c_user_id,
                    device_id: ticket.device_id.clone(),
                }))
            }
            // 7700002=长挂到期没人扫；7700005=已扫码待确认，都继续下一轮
            7700002 => Ok(QrPollOutcome::Pending),
            7700005 => Ok(QrPollOutcome::Scanned),
            _ => Err(format!(
                "米家扫码登录中断（code={}）: {}",
                code,
                j.get("desc").and_then(|v| v.as_str()).unwrap_or("未知错误")
            )),
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use reqwest::header::{HeaderMap, HeaderValue};

    #[test]
    fn cookies_merge_rotate_and_skip_expired() {
        let mut jar = vec![("passToken".to_string(), "old".to_string())];
        let mut headers = HeaderMap::new();
        headers.append(
            "set-cookie",
            HeaderValue::from_static("passToken=NEW=VALUE; Path=/; HttpOnly"),
        );
        headers.append(
            "set-cookie",
            HeaderValue::from_static("serviceToken=EXPIRED; Max-Age=0; Path=/"),
        );
        headers.append(
            "set-cookie",
            HeaderValue::from_static("sdkVersion=accountsdk-18.8.15; Path=/"),
        );
        collect_response_cookies(&headers, &mut jar);
        assert_eq!(
            cookie_value(&jar, "passToken").as_deref(),
            Some("NEW=VALUE")
        );
        assert_eq!(cookie_value(&jar, "serviceToken"), None);
        assert_eq!(
            cookie_header(&jar),
            "passToken=NEW=VALUE; sdkVersion=accountsdk-18.8.15"
        );
    }

    #[test]
    fn risk_control_login_error_tells_user_to_scan_qr() {
        let payload = serde_json::json!({"code": 70016, "desc": "登录验证失败"});
        let message = login_failure_message(70016, &payload);
        assert!(message.contains("风控"));
        assert!(message.contains("扫码登录"));
        assert!(!message.contains("口令错误"));
        assert!(login_failure_message(12345, &payload).contains("12345"));
    }

    #[test]
    fn resolve_location_handles_absolute_and_relative() {
        assert_eq!(
            resolve_location(
                "https://account.xiaomi.com/a",
                "https://sts.api.io.mi.com/sts"
            ),
            "https://sts.api.io.mi.com/sts"
        );
        assert_eq!(
            resolve_location("https://account.xiaomi.com/pass/x", "/pass/y"),
            "https://account.xiaomi.com/pass/y"
        );
    }

    #[test]
    fn payload_token_reads_string_number_and_ignores_expired() {
        let payload =
            serde_json::json!({"userId": 123, "passToken": "V1:abc", "cUserId": "EXPIRED"});
        assert_eq!(payload_token(&payload, "userId").as_deref(), Some("123"));
        assert_eq!(
            payload_token(&payload, "passToken").as_deref(),
            Some("V1:abc")
        );
        assert_eq!(payload_token(&payload, "cUserId"), None);
    }
}
