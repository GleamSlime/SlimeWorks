# 阶段 B/C 会话协议与中继说明（`window-agent-poc`）

- 适用版本：`window-agent-poc 0.1.0`（PoC）
- 实现位置：`src/protocol.rs`、`src/relay.rs`、`src/qos.rs`、`src/input.rs`、`src/helper_stream.rs`、`src/agent.rs`、`src/client.rs`
- 定位：验证「经中继的配对会话 → 端到端加密视频帧 → 控制端解码渲染 → 输入事件回传注入 → 发送端 QoS 调节」的完整链路。**不是最终生产协议**（见文末「与生产化的差距」）。

## 1. 拓扑与角色

```text
[Agent 桌面端 serve] ── WSS/WS ──> [Relay 中继 relay] <── WSS/WS ── [Client 控制端 watch]
  捕获 helper (SCK+VT)                   只转发密文/握手               查看器 (AVSampleDisplayLayer)
  输入注入 helper (CGEvent)                                             或 headless 统计模式
```

- 中继地址：`ws://<host>:<port>/relay?role=agent|client&session=<id>&code=<pair_code>`。
- 一个会话同一时刻只允许 1 个 agent + 1 个 client；任一端断开即整会话失效（一次性）。
- 中继只看到：握手 JSON（含配对码、双方 X25519 公钥）与密文记录；**看不到画面与输入明文**。
- PoC 中继默认监听 `127.0.0.1:8787`，**未启用 TLS/WSS**；跨公网部署必须前置 TLS 反向代理或补 rustls（见「与生产化的差距」）。

## 2. 握手（WebSocket Text JSON，中继可见）

```jsonc
// Client → 中继（由中继校验 session/code 后转发给 Agent）
{"type":"hello_client","v":1,"session":"<6..48 位字母数字-_>","client_name":"<1..64 字符>","pub_key":"<X25519 公钥 base64>","pair_code":"<6..12 位大写字母数字>"}
// Agent → Client
{"type":"accept","v":1,"pub_key":"<X25519 公钥 base64>"}
{"type":"reject","v":1,"reason":"pairing rejected by agent user"}
// 中继错误（中继直接作为 Text 发送，随后 Close）
{"type":"relay_error","reason":"session not found | pair code rejected | session already has a client | session already exists (one agent per session) | agent disconnected"}
```

- 配对码由中继用常量时间比较校验；Agent 侧在收到 `hello_client` 后再做一次 `pair_code` / `session` / 版本校验，并按交互确认（`serve` 默认询问；`--approve` 仅自动化测试）决定 `accept` 或 `reject`。
- 角色约束：Agent 连接时必须已存在会话（由 `serve` 先连中继创建），Client 只能在会话存在且配对码正确时接入。

## 3. 密钥派生（X25519 + HKDF-SHA256）

- 双方各自生成一次性 X25519 密钥对，公钥经握手交换。
- `shared = X25519(own_private, peer_public)`
- `salt = SHA256("slimeworks-window-transcript-v1\0" || session_id || agent_pub(32B) || client_pub(32B))`
- `session_key = HKDF-SHA256(salt, ikm = shared, info = "slimeworks-window-session-v1", len = 32)`
- 双方按固定顺序拼接 `agent_pub`/`client_pub`，保证两端派生一致；会话 ID 与双方公钥绑定进盐值。
- 首个能成功解密 `SessionReady` 的客户端即证明持有会话密钥（密钥确认）。

## 4. 加密记录（WebSocket Binary）

```text
[version u8 = 1][nonce 12B][ciphertext || Poly1305 tag 16B]
nonce = [dir u8][0 u8 ×3][counter u64 BE]
dir: agent→client = 1，client→agent = 2
AAD = [version][nonce]（前 13 字节头部）
```

- 算法：ChaCha20-Poly1305（`ring::aead::CHACHA20_POLY1305`）。
- 发送方每个方向维护独立递增计数器（从 1 开始）；接收方要求 `counter > 上次收到的 counter`，拒绝重放、乱序与方向不符。
- 单条记录上限 16 MiB；过短（< 1+12+16）或版本不符直接拒绝。

### 4.1 解密后的明文记录

首字节为类型：

| 类型 | 值 | 载荷 |
|---|---|---|
| 控制消息 | `0x00` | UTF-8 JSON（`ControlMessage`，`type` 字段 tag） |
| 视频帧 | `0x01` | 帧二进制体（见 4.2） |

### 4.2 帧二进制体（17 字节头 + Annex-B H.264）

```text
[flags u8 (bit0=keyframe)][seq u32 BE][capture_ts_us u64 BE][width u16 BE][height u16 BE][Annex-B H.264]
```

- `capture_ts_us` 为被控端单调时钟微秒时间戳；`width/height` 为编码像素尺寸，必须非 0。
- 该布局同时作为 Rust 侧 `encode_frame_body/decode_frame_body` 与 helper 流式协议、查看器解码器的共用契约。

### 4.3 控制消息 `ControlMessage`

| type | 方向 | 字段 | 说明 |
|---|---|---|---|
| `session_ready` | Agent→Client | `window: WindowInfo`、`encoder: Option<EncoderInfo>`、`target_fps`、`target_bitrate_kbps` | 会话首条加密消息，同时作为密钥确认 |
| `warning` | Agent→Client | `text` | 软件编码回退、辅助功能未授权 dry-run 等告警；去重后发送并记入摘要 |
| `window_status` | Agent→Client | `state`（`ok/minimized/not_on_screen/closed/no_frames/protected_or_blank/permission_denied/encoder_error`）、`detail` | 窗口可捕获状态变化，供控制端明确提示而非黑屏 |
| `request_keyframe` | Client→Agent | — | 控制端首关键帧前/丢帧时请求立即 IDR |
| `feedback` | Client→Agent | `recv_fps: f32`、`frames_received: u64`、`frames_dropped: u64`、`queue_ms: f32` | 控制端每 1s 上报一次接收统计，供 QoS 判断对端是否跟得上 |
| `input` | Client→Agent | `event: InputEvent` | 输入事件（见第 6 节） |
| `close` | Client→Agent | `reason` | 控制端主动结束（时长到期、关闭查看器窗口、Ctrl-C） |
| `bye` | Agent→Client | `reason` | 被控端结束（helper 退出、窗口关闭、Ctrl-C 等） |

## 5. 中继行为（`src/relay.rs`）

- 仅接受 `/relay` 路径与 `role/session/code` 三个查询参数；`session` 须为 6..=48 位 ASCII 字母数字 `-_`，`code` 须为 6..=12 位大写字母数字（与服务端 `protocol::validate_*` 同源）。
- 信息：Text 消息（握手阶段）`timeout 5s`；Binary 消息：`>= 8 KiB` 视为大消息（视频帧），通道满时直接丢弃并计数（latest-wins），`< 8 KiB` 的小消息（控制/输入）满时 `timeout 5s` 等待。
- 任一端关闭即移除整个会话并向另一端发送 WS Close；日志形如 `[relay] {role} left session '{s}' (active_sessions={n})`。
- 已用单测覆盖：双向转发、错误配对码/缺失会话/第二个客户端拒绝、查询解析与 URL 构造、常量时间比较。

## 6. 输入事件（`src/input.rs`）

Client/查看器 → Agent 的 `InputEvent` 为 tagged JSON；坐标 `u/v ∈ [0,1]` 是相对目标窗口内容区的归一化值，由 Agent 换算为本地屏幕坐标。Agent 侧在转发与注入前调用 `sanitized()`：非有限数拒绝、坐标钳制到 `[0,1]`、滚轮增量钳制到 ±2000、修饰键去重、文本 ≤1024 字符。

| type | 字段 | 说明 |
|---|---|---|
| `mouse_move` | `u, v` | 指针移动（查看器拖动/移动时发送） |
| `mouse_button` | `button: left\|right\|middle`, `down`, `u`, `v` | 按键按下/抬起 |
| `scroll` | `dx`, `dy`, `u`, `v` | 滚轮滚动 |
| `key` | `keycode: u32`, `down`, `modifiers?: [shift\|ctrl\|alt\|meta]` | 物理键码（macOS 虚拟键码） |
| `text` | `text: String` | Unicode 文本输入（≤1024 字符） |

macOS 辅助功能权限（`CGPreflightPostEventAccess`）未授权时，Agent 启动注入 helper 会自动加 `--dry-run`：事件完成校验与回执但**不投递到系统**，摘要记 `input_mode=dry_run` / `input_events_dry_run`，并向 Client 发送 `warning`。

## 7. helper 流式协议与命令

### 7.1 helper → Rust（stdout 二进制记录）

```text
[payload_len u32 BE][kind u8][payload]
kind = 0：JSON 事件
  {"event":"ready","width":W,"height":H,"fps":F,"bitrate_kbps":B,"encoder_implementation":"...","encoder_hardware":bool,"encoder_software_fallback":bool,"encoder_fallback_reason":...,"encoder_note":...}
  {"event":"warning","text":"..."}  {"event":"note","text":"..."}
  {"event":"status","status":"ok|no_frames|...","frames_captured":..,"frames_encoded":..,"frames_dropped":..,"idle_frames":..,"keyframes":..,"bytes_written":..}
kind = 1：帧体（第 4.2 节 17 字节头 + Annex-B H.264）
```

### 7.2 Rust → helper（stdin NDJSON 命令）

```json
{"cmd":"bitrate","kbps":1200}
{"cmd":"fps","fps":10}
{"cmd":"keyframe"}
{"cmd":"stop"}
```

`bitrate`/`fps` 对应 `VTSessionSetProperty(AverageBitRate)` 与 `SCStream.updateConfiguration(minimumFrameInterval)`；`keyframe` 置位强制下一帧为关键帧；`stop` 触发优雅收尾并发 `status`；stdin EOF 视作 `stop`。

### 7.3 查看器 `window_capture_helper view`

- 从 stdin 读取同样的 `[len u32 BE][kind u8][payload]` 记录（`kind=1` 为帧体），用 `AVSampleBufferDisplayLayer` 解码显示（与 iOS 端同思路）。
- 把窗口内鼠标/键盘/滚轮事件按第 6 节 JSON 写到 stdout（NDJSON），生命周期事件为 `{"event":"ready"|"closed"|"stdin_closed"}`。
- 积压时 `flush()` 丢弃旧帧只追最新画面；`layer.status == .failed` 时 `flush()` 并继续。

## 8. 自适应 QoS（`src/qos.rs`）

- 发送端观察每次加密+WS 发送耗时；控制端每 1s 发送 `feedback.recv_fps`。
- 拥塞：发送耗时 `>= 80ms` 连续 2 次 → 码率 `-20%`（向下取整）；码率到达下限（默认 300 kbps）后帧率 `-25%`（下限默认 `min(5, 初始 fps)`）。
- 恢复：发送耗时 `<= 20ms` 连续 40 次且接收端健康 → 码率 `+10%`；码率达到上限（`--max-bitrate`，默认 `max(4000, bitrate)`）后帧率 `+5`（不超过初始 fps）。
- 接收端健康条件：最近一次 `feedback.recv_fps >= 0.9 × 当前目标 fps`；不健康时阻止升档并清零健康计数。
- 每次目标变化记入 Agent 摘要 `qos_changes`（`at_ms/direction/bitrate_kbps/fps/reason`），并下发 helper `bitrate`/`fps` 命令。

## 9. 会话摘要与审计（PoC 形态）

- `serve --report <file>` 输出 `AgentSummary` JSON：会话、窗口、时长、发送帧数/关键帧/字节、发送前丢弃、输入接收/转发/注入/dry-run 计数、`input_mode`、`qos_changes`、`close_reason`、`warnings`。
- `watch --report <file>` 输出 `ClientSummary` JSON：会话、窗口、编码器、收帧数/关键帧/首帧前丢弃、字节、`recv_fps`、帧间隔 P50/P95/max、发送输入数、查看器写入帧数/收到事件数、`window_state`、`close_reason`、`warnings`。
- 这些摘要目前仅落本地 JSON / 终端输出，**尚未接入统一日志与持久化审计**。

## 10. 安全属性与已知缺口

已具备：

- 配对码 + 会话 ID 双校验（中继侧常量时间比较）；会话一次性、单 agent/单 client。
- 握手后全部业务消息端到端 AEAD 加密；方向/计数器防重放乱序；密钥绑定会话与双方公钥。
- 被控端默认交互确认（`serve` 无 `--approve` 时会询问是否允许接入，并展示客户端名称）。
- 输入事件在 Agent 侧 `sanitized()` 校验；坐标归一化避免客户端直接指定屏幕坐标。
- 输入注入无权限时降级 dry-run 并显式告警，不静默失败。

缺口（进入产品前必须补齐）：

- 中继当前为明文 `ws://`，无 TLS；跨公网需 WSS（前置反向代理或 rustls）与连接限流。
- 配对码/会话 ID 经查询串传递，可能进入代理日志；生产应由控制面签发一次性短时票据。
- 无会话创建/授权的账号体系，无速率限制、无空闲超时、无持久化审计与可撤销机制。
- `--approve` 为自动化测试入口，产品形态必须保留人工确认与窗口级授权。
- 仅 macOS 实现了捕获/注入/查看器 helper；Windows 的捕获/编码仍停留在阶段 A（未真机验证），Windows `SendInput` 注入与 iOS 客户端未实现。
