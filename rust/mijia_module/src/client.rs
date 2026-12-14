use base64::{engine::general_purpose::STANDARD as B64, Engine as _};
use rand::{Rng as _, RngCore};
use sha1::{Digest as _, Sha1};
use sha2::Sha256;
use slime_logger::{sw_info, sw_warn};
use std::collections::HashSet;
use std::time::Duration;

use crate::types::{MijiaDevice, MijiaSession, PlugProps};

/// 请求用的伪 UA：与 token_extractor 同格式，小米云按 APP 协议放行
fn user_agent() -> String {
    let mut rng = rand::thread_rng();
    let agent_id: String = (0..13)
        .map(|_| (b'A' + rng.gen_range(0..5) as u8) as char)
        .collect();
    let random_text: String = (0..18)
        .map(|_| (b'a' + rng.gen_range(0..26) as u8) as char)
        .collect();
    format!(
        "{}-{} APP/com.xiaomi.mihome APPV/10.5.201",
        random_text, agent_id
    )
}

/// 口令 hash：serviceLoginAuth2 要求 MD5(明文) 的大写十六进制
pub fn password_hash(password: &str) -> String {
    hex::encode_upper(&md5::compute(password.as_bytes())[..])
}

/// nonce = b64(8 字节随机 ‖ 当前分钟数大端 4 字节)
pub fn generate_nonce() -> String {
    let mut rng = rand::thread_rng();
    let mut bytes = [0u8; 8];
    rng.fill_bytes(&mut bytes);
    let millis = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap()
        .as_millis() as u64;
    let minutes = (millis / 60_000) as u32;
    let mut out = bytes.to_vec();
    out.extend_from_slice(&minutes.to_be_bytes());
    B64.encode(out)
}

/// signed_nonce = b64( sha256( b64decode(ssecurity) ‖ b64decode(nonce) ) )
pub fn signed_nonce(ssecurity: &str, nonce: &str) -> String {
    let mut h = Sha256::new();
    h.update(B64.decode(ssecurity).unwrap_or_default());
    h.update(B64.decode(nonce).unwrap_or_default());
    B64.encode(h.finalize())
}

/// RC4 原语（KSA+PRGA，密钥先 discard 1024 字节，与 micloud 各实现一致）。
/// rc4 crate 的密钥长度是编译期泛型，这里密钥为 32 字节但取 b64 解码结果，
/// 手写 12 行更稳且不引入额外依赖
fn rc4_crypt(key: &[u8], data: &mut [u8]) {
    let mut s = [0u8; 256];
    for i in 0..256 {
        s[i] = i as u8;
    }
    let mut j = 0u16;
    for i in 0..256 {
        j = (j + s[i] as u16 + key[i % key.len()] as u16) & 0xFF;
        s.swap(i, j as usize);
    }
    let (mut i, mut j) = (0u16, 0u16);
    let mut discard = [0u8; 1024];
    rc4_keystream(&mut s, &mut i, &mut j, &mut discard);
    for byte in data.iter_mut() {
        i = (i + 1) & 0xFF;
        j = (j + s[i as usize] as u16) & 0xFF;
        s.swap(i as usize, j as usize);
        let k = s[((s[i as usize] as u16 + s[j as usize] as u16) & 0xFF) as usize];
        *byte ^= k;
    }
}

fn rc4_keystream(s: &mut [u8; 256], i: &mut u16, j: &mut u16, out: &mut [u8]) {
    for byte in out.iter_mut() {
        *i = (*i + 1) & 0xFF;
        *j = (*j + s[*i as usize] as u16) & 0xFF;
        s.swap(*i as usize, *j as usize);
        *byte = s[((s[*i as usize] as u16 + s[*j as usize] as u16) & 0xFF) as usize];
    }
}

/// RC4 加密：输出 base64
pub fn rc4_encrypt(key_b64: &str, payload: &str) -> String {
    let key = B64.decode(key_b64).unwrap_or_default();
    if key.is_empty() {
        return String::new();
    }
    let mut buf = payload.as_bytes().to_vec();
    rc4_crypt(&key, &mut buf);
    B64.encode(buf)
}

/// RC4 解密：输入 base64
pub fn rc4_decrypt(key_b64: &str, payload_b64: &str) -> Vec<u8> {
    let key = B64.decode(key_b64).unwrap_or_default();
    let mut buf = B64.decode(payload_b64).unwrap_or_default();
    if key.is_empty() {
        return Vec::new();
    }
    rc4_crypt(&key, &mut buf);
    buf
}

/// 加密域签名：b64( sha1( "POST&<path 去 /app 前缀>&k=v...&<signed_nonce>" ) )，键序即插入序
pub fn enc_signature(path: &str, ordered_params: &[(String, String)], signed_nonce: &str) -> String {
    let mut joined = format!("POST&{}&", path);
    for (k, v) in ordered_params {
        joined.push_str(&format!("{}={}&", k, v));
    }
    joined.push_str(signed_nonce);
    let mut h = Sha1::new();
    h.update(joined.as_bytes());
    B64.encode(h.finalize())
}

/// 组装 RC4 加密请求字段：[(键, 值)]，顺序与 Python 参考实现严格一致
/// （data → rc4_hash__ → signature → ssecurity → _nonce，
///   其中 data 与 rc4_hash__ 两个值最终都是密文，ssecurity/_nonce 是明文）
pub fn enc_fields(url_path: &str, data_json: &str, ssecurity: &str) -> (Vec<(String, String)>, String) {
    let nonce = generate_nonce();
    let sn = signed_nonce(ssecurity, &nonce);
    let plain = vec![("data".to_string(), data_json.to_string())];
    let rc4_hash = enc_signature(url_path, &plain, &sn);
    let mut encrypted: Vec<(String, String)> = vec![
        ("data".to_string(), rc4_encrypt(&sn, data_json)),
        ("rc4_hash__".to_string(), rc4_encrypt(&sn, &rc4_hash)),
    ];
    let signature = enc_signature(url_path, &encrypted, &sn);
    encrypted.push(("signature".to_string(), signature));
    encrypted.push(("ssecurity".to_string(), ssecurity.to_string()));
    encrypted.push(("_nonce".to_string(), nonce.clone()));
    (encrypted, sn)
}

/// 剥离小米 JSONP 前缀
pub fn strip_jsonp(text: &str) -> String {
    text.strip_prefix("&&&START&&&").unwrap_or(text).to_string()
}

/// 型号 → 属性坐标与单位系数。-1 系数表示无此属性。
/// 坐标来自 2026-12 实测（MIOT-ENERGY-API.md），单位系数经用户与 App 对数确认
pub fn props_for_model(model: &str) -> Option<PlugProps> {
    match model {
        "cuco.plug.v3" => Some(PlugProps {
            switch: Some((2, 1)),
            power: Some((11, 2)),
            power_factor: 1.0,
            // cuco 的 (11,1) 是设备自报的「当日电量」，零点清零，系数 0.1kWh（待长期对照校准）
            energy_cum: None,
            energy_cum_factor: -1.0,
            energy_today: Some((11, 1)),
            energy_today_factor: 0.1,
            voltage: None,
            current: None,
            current_factor: -1.0,
            temperature: Some((12, 2)),
        }),
        "chuangmi.plug.212a01" => Some(PlugProps {
            switch: Some((2, 1)),
            power: Some((5, 6)),
            // MIOT 规格标明 0.01W；openHAB 同型号数据库也使用 /100。
            power_factor: 0.01,
            // 累计电量 0.01kWh：实测 raw 6793 对应 App 约 67 度
            energy_cum: Some((5, 1)),
            energy_cum_factor: 0.01,
            energy_today: None,
            energy_today_factor: -1.0,
            voltage: Some((5, 3)),
            current: Some((5, 2)),
            current_factor: 0.01,
            temperature: Some((2, 6)),
        }),
        _ => None,
    }
}

/// 小米云客户端：登录、设备列表、属性读写
pub struct XiaomiCloudClient {
    http: reqwest::Client,
    agent: String,
}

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

impl XiaomiCloudClient {
    pub fn new() -> Self {
        Self {
            http: reqwest::Client::builder()
                .timeout(Duration::from_secs(15))
                .redirect(reqwest::redirect::Policy::none())
                .build()
                .unwrap_or_else(|_| reqwest::Client::new()),
            agent: user_agent(),
        }
    }

    fn account_cookies(&self, username: &str, device_id: &str) -> String {
        format!(
            "sdkVersion=accountsdk-18.8.15; deviceId={}; userId={}",
            device_id, username
        )
    }

    /// 账密登录三步，返回会话。验证码/2FA 场景直接报中文错误，不静默死循环。
    pub async fn login(
        &self,
        username: &str,
        password: &str,
    ) -> Result<MijiaSession, String> {
        let device_id: String = {
            let mut s = String::from("0");
            let mut rng = rand::thread_rng();
            for _ in 0..6 {
                s.push((b'a' + rng.gen_range(0..26) as u8) as char);
            }
            s
        };
        let cookies = self.account_cookies(username, &device_id);

        // step1: 拿 _sign（或已登录时直接给全套）
        let url1 = "https://account.xiaomi.com/pass/serviceLogin?sid=xiaomiio&_json=true";
        let r1 = self
            .http
            .get(url1)
            .header("User-Agent", &self.agent)
            .header("Cookie", &cookies)
            .send()
            .await
            .map_err(|e| format!("小米云登录第一步失败: {}", e))?;
        let j1: serde_json::Value = serde_json::from_str(&strip_jsonp(&r1.text().await.unwrap_or_default()))
            .map_err(|e| format!("小米云登录第一步响应解析失败: {}", e))?;
        if j1.get("code").and_then(|c| c.as_i64()).unwrap_or(0) != 0 && j1.get("_sign").is_none()
            && j1.get("ssecurity").is_none()
        {
            return Err(format!("小米云登录第一步异常: {}", j1));
        }

        let (sign, mut session) = if let (Some(_ss), Some(uid), Some(_loc), Some(_st)) = (
            j1.get("ssecurity").and_then(|v| v.as_str()),
            j1.get("userId"),
            j1.get("location").and_then(|v| v.as_str()),
            j1.get("passToken"),
        ) {
            (
                String::new(),
                MijiaSession {
                    user_id: uid.as_i64().map(|v| v.to_string()).unwrap_or_default(),
                    service_token: String::new(),
                    ssecurity: _ss.to_string(),
                    saved_at: 0,
                },
            )
        } else {
            let sign = j1
                .get("_sign")
                .and_then(|v| v.as_str())
                .ok_or_else(|| "小米云登录：未返回 _sign（账号可能不存在）".to_string())?
                .to_string();
            (sign, MijiaSession { user_id: String::new(), service_token: String::new(), ssecurity: String::new(), saved_at: 0 })
        };

        // step2: 提交口令 hash
        if session.ssecurity.is_empty() {
            let qs = "https://account.xiaomi.com/pass/serviceLoginAuth2";
            let params_vec: Vec<(&str, String)> = vec![
                ("sid", "xiaomiio".to_string()),
                ("hash", password_hash(password)),
                ("callback", "https://sts.api.io.mi.com/sts".to_string()),
                ("qs", "%3Fsid%3Dxiaomiio%26_json%3Dtrue".to_string()),
                ("user", username.to_string()),
                ("_sign", sign.clone()),
                ("_json", "true".to_string()),
            ];
            let r2 = self
                .http
                .post(qs)
                .header("User-Agent", &self.agent)
                .header("Cookie", &cookies)
                .query(&params_vec)
                .send()
                .await
                .map_err(|e| format!("小米云登录第二步失败: {}", e))?;
            let j2: serde_json::Value = serde_json::from_str(&strip_jsonp(&r2.text().await.unwrap_or_default()))
                .map_err(|e| format!("小米云登录第二步响应解析失败: {}", e))?;
            if j2.get("captchaUrl").and_then(|v| v.as_str()).is_some() {
                return Err("小米云要求图形验证码，请在官方 App 完成一次验证后重试".to_string());
            }
            if j2.get("notificationUrl").and_then(|v| v.as_str()).is_some() {
                return Err("小米云要求二次验证（2FA），本模块暂不支持，请在米家 App 关闭设备锁后重试".to_string());
            }
            let code = j2.get("code").and_then(|c| c.as_i64()).unwrap_or(-1);
            session.ssecurity = j2
                .get("ssecurity")
                .and_then(|v| v.as_str())
                .filter(|s| s.len() > 4)
                .ok_or_else(|| format!("小米云登录失败（口令错误或账号异常，code={}）", code))?
                .to_string();
            session.user_id = j2
                .get("userId")
                .and_then(|v| v.to_string_or_str())
                .unwrap_or_default();
            session.saved_at = chrono::Local::now().timestamp();
            let location = j2
                .get("location")
                .and_then(|v| v.as_str())
                .ok_or_else(|| "小米云登录第三步缺少 location".to_string())?
                .to_string();
            session.service_token = self.fetch_service_token(&location, &cookies).await?;
        } else {
            // step1 已给全套：仍需走 location 换 serviceToken
            let location = j1
                .get("location")
                .and_then(|v| v.as_str())
                .unwrap_or_default()
                .to_string();
            session.service_token = self.fetch_service_token(&location, &cookies).await?;
        }

        if session.service_token.is_empty() {
            return Err("小米云登录未取到 serviceToken".to_string());
        }
        session.saved_at = chrono::Local::now().timestamp();
        sw_info!("[mijia] 小米云登录成功 userId={}", session.user_id);
        Ok(session)
    }

    /// 跟随 location 重定向链，从 Set-Cookie 里取 serviceToken
    async fn fetch_service_token(&self, location: &str, cookies: &str) -> Result<String, String> {
        let mut location = location.to_string();
        for _ in 0..5 {
            let resp = self
                .http
                .get(&location)
                .header("User-Agent", &self.agent)
                .header("Cookie", cookies)
                .send()
                .await
                .map_err(|e| format!("小米云登录第三步失败: {}", e))?;
            for hv in resp.headers().get_all("set-cookie").iter() {
                let s = hv.to_str().unwrap_or_default();
                if let Some(rest) = s.strip_prefix("serviceToken=") {
                    let token = rest.split(';').next().unwrap_or_default().to_string();
                    if !token.is_empty() {
                        return Ok(token);
                    }
                }
            }
            let next = resp
                .headers()
                .get("location")
                .and_then(|v| v.to_str().ok())
                .map(|s| s.to_string());
            match next {
                Some(n) => {
                    location = n;
                }
                None => break,
            }
        }
        Err("小米云登录第三步未能取到 serviceToken".to_string())
    }

    /// 扫码登录 cookie 串：与账密通路不同，扫码阶段没有 userId
    fn qr_cookies(device_id: &str) -> String {
        format!("deviceId={}; sdkVersion=3.4.1", device_id)
    }

    /// 扫码第一步：serviceLogin 拿 qs/_sign/callback/location，
    /// 再换 longPolling/loginUrl 得到二维码内容与长挂轮询地址
    pub async fn qr_start(&self) -> Result<MijiaQrTicket, String> {
        let device_id: String = {
            const ALPHABET: &[u8] = b"0123456789abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ";
            let mut rng = rand::thread_rng();
            (0..16).map(|_| ALPHABET[rng.gen_range(0..ALPHABET.len()) as usize] as char).collect()
        };
        let cookies = Self::qr_cookies(&device_id);
        let url1 = "https://account.xiaomi.com/pass/serviceLogin?sid=xiaomiio&_json=true";
        let r1 = self
            .http
            .get(url1)
            .header("User-Agent", &self.agent)
            .header("Cookie", &cookies)
            .send()
            .await
            .map_err(|e| format!("米家扫码登录第一步失败: {}", e))?;
        let j1: serde_json::Value =
            serde_json::from_str(&strip_jsonp(&r1.text().await.unwrap_or_default()))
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
            .header("Cookie", &cookies)
            .header("Referer", url1)
            .query(&params)
            .send()
            .await
            .map_err(|e| format!("米家扫码登录取二维码失败: {}", e))?;
        let j2: serde_json::Value =
            serde_json::from_str(&strip_jsonp(&r2.text().await.unwrap_or_default()))
                .map_err(|e| format!("米家扫码登录二维码响应解析失败: {}", e))?;
        let code = j2.get("code").and_then(|v| v.as_i64()).unwrap_or(-1);
        if code != 0 {
            return Err(format!(
                "米家扫码登录接口异常: {}",
                j2.get("desc").and_then(|v| v.as_str()).unwrap_or("未知错误")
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
        Ok(MijiaQrTicket { device_id, login_url, lp })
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
        let j: serde_json::Value =
            serde_json::from_str(&strip_jsonp(&resp.text().await.unwrap_or_default()))
                .map_err(|e| format!("米家扫码轮询解析失败: {}", e))?;
        let code = j.get("code").and_then(|v| v.as_i64()).unwrap_or(-1);
        match code {
            0 => {
                let user_id = j.get("userId").and_then(|v| v.to_string_or_str()).unwrap_or_default();
                let ssecurity = j
                    .get("ssecurity")
                    .and_then(|v| v.as_str())
                    .filter(|s| s.len() > 4)
                    .ok_or("米家扫码登录未返回 ssecurity")?
                    .to_string();
                let location = j
                    .get("location")
                    .and_then(|v| v.as_str())
                    .ok_or("米家扫码登录未返回 location")?
                    .to_string();
                let service_token = self
                    .fetch_service_token(&location, &Self::qr_cookies(&ticket.device_id))
                    .await?;
                Ok(QrPollOutcome::Success(MijiaSession {
                    user_id,
                    service_token,
                    ssecurity,
                    saved_at: chrono::Local::now().timestamp(),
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

    fn api_cookies(&self, session: &MijiaSession) -> String {
        format!(
            "userId={}; serviceToken={}; yetAnotherServiceToken={}; locale=zh_CN; timezone=GMT+08:00; is_daylight=0; dst_offset=0; channel=MI_APP_STORE",
            session.user_id, session.service_token, session.service_token
        )
    }

    /// RC4 加密调用。`as_query=true` 时签名字段进 URL query（/v2 实测走法），
    /// 否则进表单 body（miotspec 实测必须走 body）
    async fn call_encrypted(
        &self,
        path: &str,
        data_json: &str,
        session: &MijiaSession,
        as_query: bool,
    ) -> Result<serde_json::Value, String> {
        let url = format!("https://api.io.mi.com/app{}", path);
        let (fields, sn) = enc_fields(path, data_json, &session.ssecurity);
        let mut req = self
            .http
            .post(&url)
            .header("User-Agent", &self.agent)
            .header("Cookie", self.api_cookies(session))
            .header("Accept-Encoding", "identity")
            .header("x-xiaomi-protocal-flag-cli", "PROTOCAL-HTTP2")
            .header("MIOT-ENCRYPT-ALGORITHM", "ENCRYPT-RC4")
            .header("Content-Type", "application/x-www-form-urlencoded");
        req = if as_query {
            req.query(&fields)
        } else {
            req.form(&fields)
        };
        let resp = req
            .send()
            .await
            .map_err(|e| format!("小米云请求失败: {}", e))?;
        let status = resp.status();
        let text = resp.text().await.unwrap_or_default();
        if status == reqwest::StatusCode::UNAUTHORIZED || text.contains("\"code\":3") {
            return Err("SESSION_EXPIRED".to_string());
        }
        if !status.is_success() {
            return Err(format!("小米云返回异常 {}: {}", status, &text[..text.len().min(200)]));
        }
        // 有 MIOT-ENCRYPT-ALGORITHM 时响应体同样是 RC4 密文（一问一密，用本次 signed_nonce 解）
        let decoded = if text.contains("rc4_hash__") || !text.starts_with('{') {
            String::from_utf8_lossy(&rc4_decrypt(&sn, text.trim())).to_string()
        } else {
            text
        };
        serde_json::from_str(&decoded).map_err(|e| format!("小米云响应解析失败: {} ({})", e, &decoded[..decoded.len().min(120)]))
    }

    /// 家庭列表 + 共享家庭 → 全部设备（保持云端顺序 = 米家 App 排序）
    pub async fn get_all_devices(&self, session: &MijiaSession) -> Result<Vec<MijiaDevice>, String> {
        let mut homes: Vec<HomeRef> = Vec::new();
        let j = self
            .call_encrypted("/v2/homeroom/gethome", r#"{"fg":true,"fetch_share":true,"fetch_share_dev":true,"limit":300,"app_ver":7}"#, session, true)
            .await?;
        ensure_cloud_code(&j, "获取家庭列表")?;
        let list = j
            .pointer("/result/homelist")
            .and_then(|v| v.as_array())
            .ok_or_else(|| "家庭列表响应缺少 result.homelist".to_string())?;
        for h in list {
            let Some(id) = json_id(h.get("id")) else {
                sw_warn!("[mijia] 家庭缺少有效 id，已跳过: {}", summarize_cloud_payload(h));
                continue;
            };
            // 自家家庭以 homelist 的 uid 为 owner；缺失时才回退到当前登录用户。
            let owner = json_id(h.get("uid")).unwrap_or_else(|| session.user_id.clone());
            homes.push(HomeRef { id, owner });
        }

        // 共享家庭计数只用于补充 homelist 未覆盖的家庭；失败不应拖垮自有家庭。
        match self
            .call_encrypted("/v2/user/get_device_cnt", r#"{"fetch_own":true,"fetch_share":true}"#, session, true)
            .await
        {
            Ok(cnt) => {
                if let Some(fams) = cnt.pointer("/result/share/share_family").and_then(|v| v.as_array()) {
                    for f in fams {
                        let (Some(id), Some(owner)) = (
                            json_id(f.get("home_id")),
                            json_id(f.get("home_owner")),
                        ) else {
                            sw_warn!("[mijia] 共享家庭缺少有效 home_id/home_owner，已跳过");
                            continue;
                        };
                        homes.push(HomeRef { id, owner });
                    }
                }
            }
            Err(e) => sw_warn!("[mijia] 获取共享家庭计数失败，继续读取自有家庭: {}", e),
        }

        // 同一共享家庭可能同时出现在 homelist 与 share_family，按 (id, owner) 去重。
        let mut seen_homes = HashSet::new();
        homes.retain(|h| seen_homes.insert((h.id.clone(), h.owner.clone())));
        if homes.is_empty() {
            sw_warn!("[mijia] 家庭列表为空: {}", summarize_cloud_payload(&j));
            return Err("小米云未返回任何家庭，请确认账号与米家 App 登录账号一致".to_string());
        }

        let mut devices = Vec::new();
        let mut home_errors = Vec::new();
        let mut successful_homes = 0usize;
        for home in homes {
            let body = match home.device_list_body() {
                Ok(body) => body,
                Err(e) => {
                    home_errors.push(e);
                    continue;
                }
            };
            let j = match self.call_encrypted("/v2/home/home_device_list", &body, session, true).await {
                Ok(v) => v,
                Err(e) => {
                    sw_warn!("[mijia] 拉取家庭 {} 设备失败: {}", home.id, e);
                    home_errors.push(format!("家庭 {}: {}", home.id, e));
                    continue;
                }
            };
            if let Err(e) = ensure_cloud_code(&j, "获取家庭设备列表") {
                sw_warn!("[mijia] 家庭 {} 设备列表业务错误: {}", home.id, e);
                home_errors.push(format!("家庭 {}: {}", home.id, e));
                continue;
            }
            let Some(list) = j.pointer("/result/device_info").and_then(|v| v.as_array()) else {
                home_errors.push(format!("家庭 {} 响应缺少 result.device_info", home.id));
                continue;
            };
            successful_homes += 1;
            for d in list {
                let did = d.get("did").and_then(|v| v.as_str()).unwrap_or_default().to_string();
                if did.is_empty() {
                    continue;
                }
                let model = d.get("model").and_then(|v| v.as_str()).unwrap_or_default();
                devices.push(MijiaDevice {
                    did,
                    name: d.get("name").and_then(|v| v.as_str()).unwrap_or_default().to_string(),
                    model: model.to_string(),
                    localip: d.get("localip").and_then(|v| v.as_str()).unwrap_or_default().to_string(),
                    home_id: home.id.clone(),
                    position: devices.len() as i64,
                    supported: props_for_model(model).is_some(),
                });
            }
        }

        // 所有家庭都失败时必须报错：此前会把网络/权限/结构异常吞成「共 0 台」，
        // 用户只能看到空列表，无法区分「真没设备」和「根本没拉成功」。
        if successful_homes == 0 && !home_errors.is_empty() {
            return Err(format!("设备列表拉取失败：{}", home_errors.join("；")));
        }
        if devices.is_empty() {
            if !home_errors.is_empty() {
                sw_warn!(
                    "[mijia] 成功家庭的设备列表为空，但另有家庭拉取失败: {}",
                    home_errors.join("；")
                );
            } else {
                sw_warn!("[mijia] 家庭列表正常，但所有家庭都没有设备");
            }
        }
        Ok(devices)
    }

    /// miotspec/prop/get：props = [(did, siid, piid)]，返回原始 result 数组
    pub async fn prop_get(
        &self,
        props: &[(String, u8, u8)],
        session: &MijiaSession,
    ) -> Result<Vec<serde_json::Value>, String> {
        let items: Vec<serde_json::Value> = props
            .iter()
            .map(|(did, siid, piid)| serde_json::json!({"did": did, "siid": siid, "piid": piid}))
            .collect();
        let body = serde_json::to_string(&serde_json::json!({"params": items}))
            .map_err(|e| format!("序列化属性请求失败: {}", e))?;
        let j = self.call_encrypted("/miotspec/prop/get", &body, session, false).await?;
        if j.get("code").and_then(|v| v.as_i64()).unwrap_or(-1) != 0 {
            return Err(format!("读取设备属性失败: {}", j));
        }
        Ok(j.get("result").and_then(|v| v.as_array()).cloned().unwrap_or_default())
    }

    /// miotspec/prop/set：写单个属性（开关控制）
    pub async fn prop_set(
        &self,
        did: &str,
        siid: u8,
        piid: u8,
        value: serde_json::Value,
        session: &MijiaSession,
    ) -> Result<(), String> {
        let body = serde_json::to_string(&serde_json::json!({
            "params": [{"did": did, "siid": siid, "piid": piid, "value": value}]
        }))
        .map_err(|e| format!("序列化属性写入失败: {}", e))?;
        let j = self.call_encrypted("/miotspec/prop/set", &body, session, false).await?;
        // 外层 code=0 只代表请求到达，逐项 result[].code 才是设备执行结果
        let first = j.get("result").and_then(|v| v.as_array()).and_then(|a| a.first());
        let code = first
            .and_then(|r| r.get("code").and_then(|c| c.as_i64()))
            .unwrap_or(j.get("code").and_then(|c| c.as_i64()).unwrap_or(-1));
        if code != 0 {
            return Err(format!("写入设备属性失败: {}", j));
        }
        Ok(())
    }
}

/// 家庭引用。id/owner 在响应里可能是数字，也可能是十进制字符串，
/// 统一保留原文，真正组请求体时再转成数字。
#[derive(Debug, Clone, PartialEq, Eq, Hash)]
struct HomeRef {
    id: String,
    owner: String,
}

impl HomeRef {
    /// 设备列表接口要求 home_id/home_owner 是 JSON 数字；响应里却可能是字符串。
    /// 仅接受 i64 范围内的十进制 ID，避免把任意文本拼进请求 JSON。
    fn device_list_body(&self) -> Result<String, String> {
        let home_id = self
            .id
            .parse::<i64>()
            .map_err(|_| format!("家庭 {} 的 id 不是有效数字", self.id))?;
        let owner = self
            .owner
            .parse::<i64>()
            .map_err(|_| format!("家庭 {} 的 owner 不是有效数字", self.id))?;
        Ok(serde_json::json!({
            "home_owner": owner,
            "home_id": home_id,
            "limit": 200,
            "get_split_device": true,
            "support_smart_home": true,
        })
        .to_string())
    }
}

/// 宽松读取云端数字 ID：兼容 JSON number 与 decimal string。
fn json_id(value: Option<&serde_json::Value>) -> Option<String> {
    match value? {
        serde_json::Value::String(s) => {
            let id = s.trim();
            if !id.is_empty() && id.chars().all(|c| c.is_ascii_digit()) {
                Some(id.to_string())
            } else {
                None
            }
        }
        serde_json::Value::Number(n) => {
            let id = n.to_string();
            if n.as_i64().is_some() {
                Some(id)
            } else {
                None
            }
        }
        _ => None,
    }
}

/// 小米云部分接口 HTTP 200 但业务 code 非 0，不能把错误响应当空列表。
/// 识别小米云包装后的会话失效，避免把 SERVICETOKEN_EXPIRED 当作普通网络错误无限重试。
pub fn is_session_expired_error(message: &str) -> bool {
    let upper = message.to_ascii_uppercase();
    [
        "SESSION_EXPIRED",
        "SERVICETOKEN_EXPIRED",
        "SERVICE_TOKEN_EXPIRED",
        "\"CODE\":3",
        "CODE=3",
        "HTTP 401",
        "HTTP 426",
        "STATUS CODE: 401",
        "STATUS CODE: 426",
        "CLIENT ERROR (401",
        "CLIENT ERROR (426",
    ]
    .iter()
    .any(|needle| upper.contains(needle))
}

fn ensure_cloud_code(value: &serde_json::Value, action: &str) -> Result<(), String> {
    match value.get("code").and_then(|c| c.as_i64()) {
        Some(0) => Ok(()),
        Some(3) => Err("SESSION_EXPIRED".to_string()),
        Some(code) => {
            let message = value
                .get("message")
                .or_else(|| value.get("desc"))
                .and_then(|v| v.as_str())
                .unwrap_or("未知错误");
            Err(format!("{}失败（code={}）: {}", action, code, message))
        }
        None => Err(format!("{}响应缺少 code: {}", action, summarize_cloud_payload(value))),
    }
}

/// 错误摘要只保留 code/message/result 的结构信息，避免把设备 token、did 等
/// 敏感字段或整段云端响应写进日志。
fn summarize_cloud_payload(value: &serde_json::Value) -> String {
    let code = value.get("code").map(|v| v.to_string()).unwrap_or_else(|| "无".to_string());
    let message = value
        .get("message")
        .or_else(|| value.get("desc"))
        .and_then(|v| v.as_str())
        .unwrap_or("");
    let result_shape = match value.get("result") {
        Some(serde_json::Value::Object(map)) => {
            format!("result fields={:?}", map.keys().collect::<Vec<_>>())
        }
        Some(other) => format!("result type={}", match other {
            serde_json::Value::Null => "null",
            serde_json::Value::Bool(_) => "bool",
            serde_json::Value::Number(_) => "number",
            serde_json::Value::String(_) => "string",
            serde_json::Value::Array(_) => "array",
            serde_json::Value::Object(_) => "object",
        }),
        None => "result missing".to_string(),
    };
    format!("code={}, message={:?}, {}", code, message, result_shape)
}

/// 取 URL query 段里某个参数的原始（仍 URL 编码）值
fn query_param(raw: &str, key: &str) -> String {
    let query = raw.split('?').nth(1).unwrap_or(raw);
    let prefix = format!("{}=", key);
    query
        .split('&')
        .find_map(|kv| kv.strip_prefix(&prefix))
        .unwrap_or_default()
        .to_string()
}

/// 最小百分号解码（serviceParam 里只有 ASCII 转义，不做完整 WHATWG 语义）
fn percent_decode(s: &str) -> String {
    let bytes = s.as_bytes();
    let mut out: Vec<u8> = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%' && i + 2 < bytes.len() {
            if let Ok(v) = u8::from_str_radix(&s[i + 1..i + 3], 16) {
                out.push(v);
                i += 3;
                continue;
            }
        }
        out.push(bytes[i]);
        i += 1;
    }
    String::from_utf8_lossy(&out).to_string()
}

/// serde_json::Value 的宽松字符串化（userId 可能是数字或字符串）
trait ToStringOrStr {
    fn to_string_or_str(&self) -> Option<String>;
}
impl ToStringOrStr for serde_json::Value {
    fn to_string_or_str(&self) -> Option<String> {
        match self {
            serde_json::Value::String(s) => Some(s.clone()),
            serde_json::Value::Number(n) => Some(n.to_string()),
            _ => None,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const SSEC: &str = "dGVzdC1zc2VjdXJpdHktMTIzNDU2Nzg5MA==";

    #[test]
    fn password_hash_matches_python_vector() {
        assert_eq!(password_hash("passW0rd!"), "64D9D711AFDE97B61DCCD74106E71995");
    }

    #[test]
    fn signed_nonce_matches_python_vector() {
        let nonce = "AAECAwQFBgcByNA7";
        assert_eq!(signed_nonce(SSEC, nonce), "3L4ab2HmicUXcjNTOPZGbSWJVBybStSFRkAt/Dsloz0=");
    }

    #[test]
    fn enc_signature_and_rc4_match_python_vector() {
        let sn = "3L4ab2HmicUXcjNTOPZGbSWJVBybStSFRkAt/Dsloz0=";
        let path = "/miotspec/prop/get";
        let payload = r#"{"params":[{"did":"2029795114","siid":11,"piid":1}]}"#;
        let plain = vec![("data".to_string(), payload.to_string())];
        let rc4_hash = enc_signature(path, &plain, sn);
        assert_eq!(rc4_hash, "TAjgQzvLZTn1oZXmIvT+fAa1iZ0=");
        let enc_data = rc4_encrypt(sn, payload);
        assert_eq!(
            enc_data,
            "WUfxROYKHu7o+fluXMYXqcLV5FhyGi2r4/DWQhWddT/oK/387rPi76ovZm7h8S/8IZsEzQ=="
        );
        let with_hash = vec![
            ("data".to_string(), enc_data.clone()),
            ("rc4_hash__".to_string(), rc4_encrypt(sn, &rc4_hash)),
        ];
        assert_eq!(with_hash[1].1, "diTrQsURBdGQl8wkEfgmoKmZkkEkaXWts5/XTg==");
        assert_eq!(enc_signature(path, &with_hash, sn), "ZE+TCUC0allxRRICvuzmzWYcqKY=");
    }

    #[test]
    fn rc4_roundtrip_and_jsonp_strip() {
        let sn = signed_nonce(SSEC, &generate_nonce());
        let enc = rc4_encrypt(&sn, "你好米家");
        assert_eq!(String::from_utf8(rc4_decrypt(&sn, &enc)).unwrap(), "你好米家");
        assert_eq!(strip_jsonp("&&&START&&&{\"a\":1}"), "{\"a\":1}");
    }

    #[test]
    fn nonce_shape_is_12_bytes_b64() {
        let n = generate_nonce();
        let raw = B64.decode(&n).unwrap();
        assert_eq!(raw.len(), 12);
    }

    #[test]
    fn known_models_have_props_unknown_none() {
        assert!(props_for_model("cuco.plug.v3").is_some());
        assert!(props_for_model("chuangmi.plug.212a01").is_some());
        assert!(props_for_model("xiaomi.wifispeaker.lx04").is_none());
    }

    #[test]
    fn power_scale_matches_model_specific_miot_spec() {
        let cuco = props_for_model("cuco.plug.v3").unwrap();
        assert_eq!(cuco.power, Some((11, 2)));
        assert_eq!(cuco.power_factor, 1.0);

        let chuangmi = props_for_model("chuangmi.plug.212a01").unwrap();
        assert_eq!(chuangmi.power, Some((5, 6)));
        // MIOT 规格与 openHAB 数据库均为 /100，raw 6000 表示 60W。
        assert_eq!(chuangmi.power_factor, 0.01);
    }

    #[test]
    fn query_param_and_percent_decode_for_service_param() {
        let loc = "https://account.xiaomi.com/fe/service/login?serviceParam=%253Fsid%253Dxiaomiio%2526_json%253Dtrue&ccn=CN";
        let enc = query_param(loc, "serviceParam");
        assert_eq!(enc, "%253Fsid%253Dxiaomiio%2526_json%253Dtrue");
        assert_eq!(percent_decode(&enc), "%3Fsid%3Dxiaomiio%26_json%3Dtrue");
        assert_eq!(query_param(loc, "missing"), "");
        assert_eq!(percent_decode("plain"), "plain");
    }

    #[test]
    fn json_id_accepts_current_string_and_legacy_number_shapes() {
        assert_eq!(json_id(Some(&serde_json::json!("123456789"))), Some("123456789".to_string()));
        assert_eq!(json_id(Some(&serde_json::json!(123456789))), Some("123456789".to_string()));
        assert_eq!(json_id(Some(&serde_json::json!(" 123 "))), Some("123".to_string()));
        assert_eq!(json_id(Some(&serde_json::json!(""))), None);
        assert_eq!(json_id(Some(&serde_json::json!("12; drop table"))), None);
        assert_eq!(json_id(Some(&serde_json::json!(null))), None);
        assert_eq!(json_id(None), None);
    }

    #[test]
    fn home_device_list_body_uses_numeric_ids() {
        let home = HomeRef { id: "123456789".to_string(), owner: "943377287".to_string() };
        let body: serde_json::Value = serde_json::from_str(&home.device_list_body().unwrap()).unwrap();
        assert_eq!(body["home_id"], 123456789);
        assert_eq!(body["home_owner"], 943377287);
        assert_eq!(body["limit"], 200);

        let invalid = HomeRef { id: "1\"}".to_string(), owner: "943377287".to_string() };
        assert!(invalid.device_list_body().is_err());
    }

    #[test]
    fn session_expiry_classifier_handles_wrapped_cloud_errors() {
        assert!(super::is_session_expired_error("SESSION_EXPIRED"));
        assert!(super::is_session_expired_error(
            "小米云返回异常 426: {\"code\":-1,\"message\":\"SERVICETOKEN_EXPIRED\"}"
        ));
        assert!(super::is_session_expired_error(
            "HTTP status client error (401 Unauthorized)"
        ));
        assert!(!super::is_session_expired_error("请求超时"));
        assert!(!super::is_session_expired_error("HTTP 500 Internal Server Error"));
    }

    #[test]
    fn cloud_business_errors_are_not_treated_as_empty_list() {
        ensure_cloud_code(&serde_json::json!({"code": 0, "result": {}}), "测试").unwrap();
        let expired = ensure_cloud_code(&serde_json::json!({"code": 3}), "测试").unwrap_err();
        assert_eq!(expired, "SESSION_EXPIRED");
        let error = ensure_cloud_code(
            &serde_json::json!({"code": -1, "message": "bad home"}),
            "获取家庭列表",
        )
        .unwrap_err();
        assert!(error.contains("code=-1") && error.contains("bad home"));
        assert!(ensure_cloud_code(&serde_json::json!({"result": {}}), "测试").is_err());
    }
}
