//! 阶段 B 会话协议：握手（X25519 + HKDF）、端到端加密通道（ChaCha20-Poly1305）、
//! 控制消息与视频帧记录编解码。
//!
//! 设计要点：
//! - 中继只转发密文与握手公钥，无法解密画面/输入；握手在中继上明文可见（含配对码，
//!   由中继校验），会话建立后所有业务消息走加密记录。
//! - 加密记录使用方向 + 单调计数器构造 nonce，接收端严格校验递增以防重放/乱序。
//! - 明文记录以首字节区分类型：`0x00` 控制 JSON、`0x01` 视频帧二进制。

use crate::input::InputEvent;
use crate::model::{EncoderInfo, WindowInfo};
use anyhow::{bail, Context, Result};
use ring::aead::{self, Aad, LessSafeKey, Nonce, UnboundKey};
use ring::agreement::{self, EphemeralPrivateKey, UnparsedPublicKey, X25519};
use ring::digest;
use ring::hkdf::{KeyType, Salt, HKDF_SHA256};
use ring::rand::{SecureRandom, SystemRandom};
use serde::{Deserialize, Serialize};

/// 协议版本（握手 JSON 与加密记录头共用）。
pub const PROTOCOL_VERSION: u8 = 1;
/// 握手后加密记录的首字节版本号。
pub const WIRE_VERSION: u8 = 1;
/// 明文记录类型：控制 JSON。
pub const RECORD_CONTROL: u8 = 0x00;
/// 明文记录类型：视频帧。
pub const RECORD_FRAME: u8 = 0x01;
/// 单条加密记录上限（16 MiB），避免异常输入导致过大分配。
pub const MAX_WIRE_BYTES: usize = 16 * 1024 * 1024;

const NONCE_LEN: usize = 12;
const KEY_LEN: usize = 32;
const AEAD_TAG_LEN: usize = 16;
const HANDSHAKE_INFO: &[u8] = b"slimeworks-window-session-v1";
const TRANSCRIPT_PREFIX: &[u8] = b"slimeworks-window-transcript-v1\0";

/// 会话角色；同时决定 AEAD nonce 的方向字节。
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Role {
    /// 被控端（桌面捕获侧）。
    Agent,
    /// 控制端（查看/输入侧）。
    Client,
}

impl Role {
    fn send_dir(self) -> u8 {
        match self {
            Role::Agent => 1,
            Role::Client => 2,
        }
    }

    fn recv_dir(self) -> u8 {
        match self {
            Role::Agent => 2,
            Role::Client => 1,
        }
    }
}

// ── 握手消息（WS Text JSON，中继可见）────────────────────────────────────────

/// 控制端发起配对。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum HandshakeMessage {
    HelloClient {
        v: u8,
        session: String,
        client_name: String,
        pub_key: String,
        pair_code: String,
    },
    Accept {
        v: u8,
        pub_key: String,
    },
    Reject {
        v: u8,
        reason: String,
    },
}

// ── 控制消息（握手后的加密记录）──────────────────────────────────────────────

/// 窗口当前可捕获状态；控制端据此展示明确提示而不是黑屏。
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum WindowState {
    Ok,
    Minimized,
    NotOnScreen,
    Closed,
    NoFrames,
    ProtectedOrBlank,
    PermissionDenied,
    EncoderError,
}

/// 握手完成后业务消息类型（作为加密记录的 JSON 载荷）。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum ControlMessage {
    /// 被控端确认会话就绪并下发窗口/编码参数（也是密钥确认：能解密即证明持有会话密钥）。
    SessionReady {
        window: WindowInfo,
        encoder: Option<EncoderInfo>,
        target_fps: u32,
        target_bitrate_kbps: u32,
    },
    /// 被控端告警（如软件编码回退）。
    Warning { text: String },
    /// 窗口状态变化。
    WindowStatus {
        state: WindowState,
        detail: Option<String>,
    },
    /// 控制端请求立即插入关键帧。
    RequestKeyframe,
    /// 控制端上报接收侧反馈，供 QoS 调整码率/帧率。
    Feedback {
        recv_fps: f32,
        frames_received: u64,
        frames_dropped: u64,
        queue_ms: f32,
    },
    /// 控制端输入事件。
    Input { event: InputEvent },
    /// 控制端主动结束会话。
    Close { reason: String },
    /// 被控端结束会话。
    Bye { reason: String },
}

/// 视频帧记录：Annex-B H.264 裸流 + 采集时间戳（被控端单调时钟微秒）。
#[derive(Clone, Debug, PartialEq)]
pub struct FramePacket {
    pub seq: u32,
    pub capture_ts_us: u64,
    pub width: u16,
    pub height: u16,
    pub keyframe: bool,
    pub data: Vec<u8>,
}

/// 加密通道解密后的业务记录。
#[derive(Clone, Debug, PartialEq)]
pub enum Record {
    Control(ControlMessage),
    Frame(FramePacket),
}

// ── 密钥交换 ─────────────────────────────────────────────────────────────────

struct KeyLen(usize);

impl KeyType for KeyLen {
    fn len(&self) -> usize {
        self.0
    }
}

/// 一次性 X25519 密钥交换上下文。
pub struct KeyExchange {
    private: EphemeralPrivateKey,
    public: [u8; 32],
}

impl KeyExchange {
    pub fn generate() -> Result<Self> {
        let rng = SystemRandom::new();
        let private =
            EphemeralPrivateKey::generate(&X25519, &rng).map_err(|_| anyhow::anyhow!("generate X25519 key failed"))?;
        let public_key = private
            .compute_public_key()
            .map_err(|_| anyhow::anyhow!("compute X25519 public key failed"))?;
        let mut public = [0u8; 32];
        public.copy_from_slice(public_key.as_ref());
        Ok(Self { private, public })
    }

    pub fn public_bytes(&self) -> [u8; 32] {
        self.public
    }

    /// 用对端公钥计算共享秘密并派生会话密钥；`agent_pub` / `client_pub` 顺序固定，
    /// 保证两端派生结果一致，同时把会话 ID 与双方公钥绑定进 HKDF 盐值。
    pub fn derive_session_key(
        self,
        peer_public: &[u8],
        session_id: &str,
        agent_pub: &[u8; 32],
        client_pub: &[u8; 32],
    ) -> Result<[u8; 32]> {
        if peer_public.len() != 32 {
            bail!(
                "peer public key must be 32 bytes, got {}",
                peer_public.len()
            );
        }
        let shared = agreement::agree_ephemeral(
            self.private,
            &UnparsedPublicKey::new(&X25519, peer_public),
            |material| {
                let mut out = [0u8; 32];
                out.copy_from_slice(material);
                out
            },
        )
        .map_err(|_| anyhow::anyhow!("X25519 key agreement failed"))?;

        // 盐值 = SHA256(前缀 || session_id || agent_pub || client_pub)。
        let mut salt_input = Vec::with_capacity(TRANSCRIPT_PREFIX.len() + session_id.len() + 64);
        salt_input.extend_from_slice(TRANSCRIPT_PREFIX);
        salt_input.extend_from_slice(session_id.as_bytes());
        salt_input.extend_from_slice(agent_pub);
        salt_input.extend_from_slice(client_pub);
        let salt_bytes = digest::digest(&digest::SHA256, &salt_input);
        let salt = Salt::new(HKDF_SHA256, salt_bytes.as_ref());
        let prk = salt.extract(&shared);
        let okm = prk
            .expand(&[HANDSHAKE_INFO], KeyLen(KEY_LEN))
            .map_err(|_| anyhow::anyhow!("HKDF expand failed"))?;
        let mut key = [0u8; KEY_LEN];
        okm.fill(&mut key).map_err(|_| anyhow::anyhow!("HKDF fill failed"))?;
        Ok(key)
    }
}

/// 握手后双向加密通道。
pub struct SecureChannel {
    key: LessSafeKey,
    role: Role,
    send_counter: u64,
    recv_counter: u64,
}

impl SecureChannel {
    pub fn new(key: [u8; KEY_LEN], role: Role) -> Result<Self> {
        let unbound = UnboundKey::new(&aead::CHACHA20_POLY1305, &key)
            .map_err(|_| anyhow::anyhow!("invalid session key"))?;
        Ok(Self {
            key: LessSafeKey::new(unbound),
            role,
            send_counter: 0,
            recv_counter: 0,
        })
    }

    fn nonce_bytes(dir: u8, counter: u64) -> [u8; NONCE_LEN] {
        let mut nonce = [0u8; NONCE_LEN];
        nonce[0] = dir;
        nonce[4..12].copy_from_slice(&counter.to_be_bytes());
        nonce
    }

    /// 加密一条记录，输出 `[version][nonce 12][ciphertext+tag]`。
    pub fn seal(&mut self, plaintext: &[u8]) -> Result<Vec<u8>> {
        self.send_counter = self
            .send_counter
            .checked_add(1)
            .ok_or_else(|| anyhow::anyhow!("send counter overflow"))?;
        let nonce_bytes = Self::nonce_bytes(self.role.send_dir(), self.send_counter);
        let mut header = [0u8; 1 + NONCE_LEN];
        header[0] = WIRE_VERSION;
        header[1..].copy_from_slice(&nonce_bytes);
        let mut body = plaintext.to_vec();
        let nonce = Nonce::assume_unique_for_key(nonce_bytes);
        self.key
            .seal_in_place_append_tag(nonce, Aad::from(&header), &mut body)
            .map_err(|_| anyhow::anyhow!("AEAD seal failed"))?;
        let mut out = Vec::with_capacity(header.len() + body.len());
        out.extend_from_slice(&header);
        out.extend_from_slice(&body);
        Ok(out)
    }

    /// 解密一条记录；拒绝错误版本、方向不符、重放与乱序。
    pub fn open(&mut self, wire: &[u8]) -> Result<Vec<u8>> {
        if wire.len() > MAX_WIRE_BYTES {
            bail!("record too large: {} bytes", wire.len());
        }
        if wire.len() < 1 + NONCE_LEN + AEAD_TAG_LEN {
            bail!("record too short: {} bytes", wire.len());
        }
        if wire[0] != WIRE_VERSION {
            bail!("unsupported record version {}", wire[0]);
        }
        let mut nonce_bytes = [0u8; NONCE_LEN];
        nonce_bytes.copy_from_slice(&wire[1..1 + NONCE_LEN]);
        if nonce_bytes[0] != self.role.recv_dir() {
            bail!("record direction mismatch");
        }
        let mut counter_bytes = [0u8; 8];
        counter_bytes.copy_from_slice(&nonce_bytes[4..12]);
        let counter = u64::from_be_bytes(counter_bytes);
        // 严格递增：拒绝重放与乱序（同方向记录按序发送）。
        if counter <= self.recv_counter {
            bail!(
                "record counter {} not greater than last received {}",
                counter,
                self.recv_counter
            );
        }
        let mut in_out = wire[1 + NONCE_LEN..].to_vec();
        let nonce = Nonce::assume_unique_for_key(nonce_bytes);
        let plaintext_len = self
            .key
            .open_in_place(nonce, Aad::from(&wire[..1 + NONCE_LEN]), &mut in_out)
            .map_err(|_| anyhow::anyhow!("AEAD open failed (wrong key or tampered record)"))?
            .len();
        in_out.truncate(plaintext_len);
        self.recv_counter = counter;
        Ok(in_out)
    }
}

// ── 帧体编解码（被控端 ↔ 控制端 ↔ helper 共用）────────────────────────────────

/// 帧二进制体：`[flags u8][seq u32 BE][capture_ts_us u64 BE][width u16 BE][height u16 BE][annex-b]`。
pub fn encode_frame_body(packet: &FramePacket) -> Vec<u8> {
    let mut out = Vec::with_capacity(17 + packet.data.len());
    out.push(if packet.keyframe { 0x01 } else { 0x00 });
    out.extend_from_slice(&packet.seq.to_be_bytes());
    out.extend_from_slice(&packet.capture_ts_us.to_be_bytes());
    out.extend_from_slice(&packet.width.to_be_bytes());
    out.extend_from_slice(&packet.height.to_be_bytes());
    out.extend_from_slice(&packet.data);
    out
}

pub fn decode_frame_body(body: &[u8]) -> Result<FramePacket> {
    if body.len() < 17 {
        bail!("frame body too short: {} bytes", body.len());
    }
    let width = u16::from_be_bytes([body[13], body[14]]);
    let height = u16::from_be_bytes([body[15], body[16]]);
    if width == 0 || height == 0 {
        bail!("frame body has zero dimension");
    }
    Ok(FramePacket {
        keyframe: body[0] & 0x01 != 0,
        seq: u32::from_be_bytes([body[1], body[2], body[3], body[4]]),
        capture_ts_us: u64::from_be_bytes([
            body[5], body[6], body[7], body[8], body[9], body[10], body[11], body[12],
        ]),
        width,
        height,
        data: body[17..].to_vec(),
    })
}

// ── 明文记录编解码（加密前/解密后）────────────────────────────────────────────

pub fn encode_frame_record(packet: &FramePacket) -> Vec<u8> {
    let body = encode_frame_body(packet);
    let mut out = Vec::with_capacity(1 + body.len());
    out.push(RECORD_FRAME);
    out.extend_from_slice(&body);
    out
}

pub fn encode_control_record(message: &ControlMessage) -> Result<Vec<u8>> {
    let json = serde_json::to_vec(message)?;
    let mut out = Vec::with_capacity(1 + json.len());
    out.push(RECORD_CONTROL);
    out.extend_from_slice(&json);
    Ok(out)
}

pub fn decode_record(plaintext: &[u8]) -> Result<Record> {
    let (kind, body) = plaintext
        .split_first()
        .ok_or_else(|| anyhow::anyhow!("empty record"))?;
    match *kind {
        RECORD_CONTROL => {
            let message: ControlMessage =
                serde_json::from_slice(body).context("parse control record JSON")?;
            Ok(Record::Control(message))
        }
        RECORD_FRAME => Ok(Record::Frame(decode_frame_body(body)?)),
        other => bail!("unknown record kind 0x{other:02x}"),
    }
}

// ── 校验辅助 ─────────────────────────────────────────────────────────────────

/// 会话 ID 允许的字符：字母数字、`-`、`_`，长度 6–48。
pub fn validate_session_id(session: &str) -> Result<()> {
    let len = session.len();
    if !(6..=48).contains(&len) {
        bail!("session id must be 6..=48 characters");
    }
    if !session
        .bytes()
        .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
    {
        bail!("session id may only contain ASCII letters, digits, '-' and '_'");
    }
    Ok(())
}

/// 配对码：6–12 位大写字母/数字，避免易混淆字符。
pub fn validate_pair_code(code: &str) -> Result<()> {
    if !(6..=12).contains(&code.len()) {
        bail!("pair code must be 6..=12 characters");
    }
    if !code
        .bytes()
        .all(|b| b.is_ascii_uppercase() || b.is_ascii_digit())
    {
        bail!("pair code must be uppercase ASCII letters or digits");
    }
    Ok(())
}

/// 生成指定长度的随机配对码（去除 0/O/1/I 等易混淆字符）。
pub fn generate_pair_code(len: usize) -> Result<String> {
    const ALPHABET: &[u8] = b"ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
    if !(6..=12).contains(&len) {
        bail!("pair code length must be 6..=12");
    }
    let rng = SystemRandom::new();
    let mut raw = vec![0u8; len];
    rng.fill(&mut raw)
        .map_err(|_| anyhow::anyhow!("random generation failed"))?;
    let code: String = raw
        .iter()
        .map(|b| ALPHABET[*b as usize % ALPHABET.len()] as char)
        .collect();
    Ok(code)
}

/// 生成随机会话 ID（小写十六进制）。
pub fn generate_session_id() -> Result<String> {
    let rng = SystemRandom::new();
    let mut raw = [0u8; 8];
    rng.fill(&mut raw)
        .map_err(|_| anyhow::anyhow!("random generation failed"))?;
    Ok(raw.iter().map(|b| format!("{b:02x}")).collect())
}

#[cfg(test)]
mod tests {
    use super::*;
    use base64::Engine as _;

    fn b64(bytes: &[u8]) -> String {
        base64::engine::general_purpose::STANDARD.encode(bytes)
    }

    fn handshake_pair() -> (SecureChannel, SecureChannel) {
        let agent = KeyExchange::generate().unwrap();
        let client = KeyExchange::generate().unwrap();
        let agent_pub = agent.public_bytes();
        let client_pub = client.public_bytes();
        let session = "sess-abc123";
        let client_key = client
            .derive_session_key(&agent_pub, session, &agent_pub, &client_pub)
            .unwrap();
        let agent_key = agent
            .derive_session_key(&client_pub, session, &agent_pub, &client_pub)
            .unwrap();
        assert_eq!(agent_key, client_key);
        (
            SecureChannel::new(agent_key, Role::Agent).unwrap(),
            SecureChannel::new(client_key, Role::Client).unwrap(),
        )
    }

    #[test]
    fn handshake_derives_same_key_and_roundtrips() {
        let (mut agent, mut client) = handshake_pair();
        let msg = ControlMessage::SessionReady {
            window: WindowInfo {
                id: 1,
                pid: 2,
                app_name: "app".into(),
                title: "title".into(),
                width: 800,
                height: 600,
                is_minimized: false,
                is_on_screen: true,
                backend: "macos".into(),
            },
            encoder: None,
            target_fps: 15,
            target_bitrate_kbps: 2000,
        };
        let plain = encode_control_record(&msg).unwrap();
        let wire = agent.seal(&plain).unwrap();
        // 密文不应泄露明文 JSON。
        assert!(!wire.windows(6).any(|w| w == b"window"));
        let opened = client.open(&wire).unwrap();
        assert_eq!(decode_record(&opened).unwrap(), Record::Control(msg));

        // 反方向：客户端也可以加密，代理端解密。
        let input = ControlMessage::Input {
            event: InputEvent::MouseMove { u: 0.5, v: 0.25 },
        };
        let wire = client
            .seal(&encode_control_record(&input).unwrap())
            .unwrap();
        let opened = agent.open(&wire).unwrap();
        assert_eq!(decode_record(&opened).unwrap(), Record::Control(input));
    }

    #[test]
    fn tampered_or_replayed_records_are_rejected() {
        let (mut agent, mut client) = handshake_pair();
        let wire = agent.seal(b"\x00{}").unwrap();
        let mut tampered = wire.clone();
        *tampered.last_mut().unwrap() ^= 0xFF;
        assert!(client.open(&tampered).is_err());
        // 原始记录仍可解（篡改失败不应推进接收计数器）。
        assert!(client.open(&wire).is_ok());
        // 重放同一记录必须失败。
        assert!(client.open(&wire).is_err());

        // 方向不符：代理端回发 agent 方向的记录给 agent 本身。
        let (mut agent2, _clients2) = handshake_pair();
        let wire = agent2.seal(b"\x00{}").unwrap();
        assert!(agent2.open(&wire).is_err());

        // 错误密钥无法解密。
        let (mut _agent3, mut client3) = handshake_pair();
        assert!(client3.open(&wire).is_err());
    }

    #[test]
    fn frame_record_roundtrip() {
        let packet = FramePacket {
            seq: 42,
            capture_ts_us: 123_456_789,
            width: 1440,
            height: 900,
            keyframe: true,
            data: vec![0, 0, 0, 1, 0x67, 0x42, 0x00, 0x1E],
        };
        let record = encode_frame_record(&packet);
        assert_eq!(record[0], RECORD_FRAME);
        match decode_record(&record).unwrap() {
            Record::Frame(back) => assert_eq!(back, packet),
            other => panic!("unexpected record {other:?}"),
        }
        // 损坏/截断帧体应报错而不是 panic。
        assert!(decode_record(&record[..10]).is_err());
        let mut zero_dim = record.clone();
        zero_dim[14] = 0;
        zero_dim[15] = 0;
        zero_dim[16] = 0;
        assert!(decode_record(&zero_dim).is_err());
    }

    #[test]
    fn handshake_json_roundtrip() {
        let msg = HandshakeMessage::HelloClient {
            v: PROTOCOL_VERSION,
            session: "sess-abc123".into(),
            client_name: "iPhone".into(),
            pub_key: b64(&[7u8; 32]),
            pair_code: "ABC234".into(),
        };
        let json = serde_json::to_string(&msg).unwrap();
        assert!(json.contains("\"type\":\"hello_client\""));
        let back: HandshakeMessage = serde_json::from_str(&json).unwrap();
        assert_eq!(back, msg);
    }

    #[test]
    fn validators_and_generators() {
        assert!(validate_session_id("abc-123").is_ok());
        assert!(validate_session_id("bad id!").is_err());
        assert!(validate_session_id("short").is_err());
        assert!(validate_pair_code("ABC234").is_ok());
        assert!(validate_pair_code("abc234").is_err());
        let code = generate_pair_code(8).unwrap();
        assert_eq!(code.len(), 8);
        assert!(validate_pair_code(&code).is_ok());
        let sid = generate_session_id().unwrap();
        assert!(validate_session_id(&sid).is_ok());
    }
}
