# window-agent-poc 真机验证报告（macOS，阶段 A + 阶段 B/C）

## 1. 基本信息

| 项 | 值 |
|---|---|
| 验证日期 | 2027-01-01 |
| 平台 | macOS（arm64，Mac mini） |
| 操作系统版本 | macOS 15.6.1 |
| 工具版本 | `window-agent-poc 0.1.0`（`cargo build` debug）；`bin/window_capture_helper`（`scripts/build_macos_helper.sh`，目标 `arm64-apple-macos12.3`） |
| 权限状态 | 屏幕录制：已授权（`{"granted":true,...}`）；辅助功能：**未授权**（`input_granted=false`） |
| 关联 issue | #125（阶段 A）；阶段 B/C issue 见提交正文 |
| 测试窗口 | WorkBuddy `[6421]` 1440x900（常规在屏窗口）；系统设置 `[6393]` 715x625（静态画面）；活动监视器 `[52]`（`is_on_screen=false`） |
| 证据文件 | 均为本机 `/tmp` 临时产物（`.h264` 与 JSON 报告，不提交仓库），关键数值抄录如下 |

## 2. 单元测试与构建

| 项 | 结果 |
|---|---|
| `cargo build`（无警告） | PASS（4 处 `unused_assignments` 已清理） |
| `cargo test --lib` | PASS，54 passed / 0 failed |
| `bash scripts/build_macos_helper.sh` | PASS |
| `window-agent-poc gen-session` | PASS（输出 16 位 hex session 与 8 位配对码；`--json` 输出 JSON） |

## 3. 阶段 A：本机单窗口捕获 + 硬件 H.264 + 本地回放

| 编号 | 场景 | 实测结果 | 状态 |
|---|---|---|---|
| G1 | 窗口枚举 | `list-windows --backend macos --json` 枚举到 16 个窗口，含 `is_on_screen` 标记与 pid/标题/尺寸；`--window-id 6421` 可精确选窗 | PASS |
| G2/M-E1 | 按 id 捕获（15fps/2000kbps，3s） | `status=ok`，frames captured=45 / encoded=45 / keyframes=2，actual fps=12.88，actual bitrate=327.0 kbps；encoder=VideoToolbox H264 hardware + low-latency；`encode_ms` P50 6.11 / P95 6.87 / max 42.61 ms；`end_to_end_ms` P50 6.29 / P95 7.10 / max 43.10 ms；`queue_ms` P50 0.06 / P95 0.09 ms；`write_ms` P50 0.07 / P95 0.12 ms | PASS |
| M-E5 | 30fps/4000kbps，4s | frames=118，actual fps=26.41，actual bitrate=326.6 kbps，`encode_ms` P50 6.19 / P95 9.64 / max 53.31 ms，`end_to_end_ms` P50 6.37 / P95 9.93 ms | PASS（码率远低于目标源于画面变化少，见说明） |
| G6 | 本地回放 | `ffprobe -f h264` 识别为 H.264 High 1440x900，45 帧可解码 | PASS |
| X8 | 静态窗口（系统设置，2s/15fps/1000kbps） | 仅 3 帧，`idle_frames` 跳过 28 帧，actual bitrate 78.9 kbps（SCK 静止不出帧，低码率低帧率符合预期） | PASS |
| M2 | 非在屏窗口（活动监视器 `[52]`） | `status=no_frames`，notes 提示目标不在屏/最小化 | PASS |
| G11 | 重复捕获回归 | 另一次捕获 1382x828 输出 2 帧可解码流，未崩溃 | PASS |

说明：SCK 只在画面变化时出帧，`actual_fps/actual_bitrate` 低于目标主要因为测试窗口大部分时间静止；真实编码器选择、低延迟码控与单帧编码耗时已实测。

## 4. 阶段 B/C：经中继的端到端加密会话

### 4.1 helper 流式模式（`window_capture_helper stream`）

- 窗口 6421，15fps/2000kbps：输出 `ready` 事件（1440x900，`bitrate_kbps=2000`，`encoder_hardware=true`），共 32 帧 / 3 关键帧。
- 运行中通过 stdin 下发 `{"cmd":"bitrate","kbps":800}`、`{"cmd":"fps","fps":5}`、`{"cmd":"keyframe"}`、`{"cmd":"stop"}` 均生效：`keyframes=3`，notes 含 `stop command received`，末条 `status` 为 `ok`，退出码 0。

### 4.2 端到端 headless（relay + serve + watch --no-viewer + input-script）

- 拓扑：`relay --listen 127.0.0.1:<port>` + `serve --window-id 6421 --fps 15 --bitrate 1500 --approve` + `watch --no-viewer --duration 4 --input-script`（6 个事件：move/左键按下抬起/滚轮/key+meta/text）。
- 结果：`watch` 退出码 0；双方帧数/关键帧/字节一致（52 帧 / 2 关键帧 / 191,905 字节）；`recv_fps=12.99`；帧间隔 P50 67.54 / P95 71.46 / max 94.61 ms；`dropped_before_keyframe=0`。
- 输入：Agent `received=6 forwarded=6 injected=0 dry_run=6`，`input_mode=dry_run`；Client `input_sent=6`。
- QoS：约 4.05s 时（连续 40 次健康发送样本且接收端帧率达标）升档 `1650 kbps / 15 fps (send_delay 0.1ms)`；8s 会话中继续升到 1815 kbps。
- 告警：双方均收到 `input injection disabled: accessibility permission not granted; events are validated in dry-run mode`。
- 会话日志：relay 记录 agent/client join 与 leave，会话结束后 `active_sessions=0`。

### 4.3 端到端查看器模式（`watch` 默认窗口）

| 会话 | 帧数 / 关键帧 | viewer_frames_written | 查看器状态 | 结果 |
|---|---|---|---|---|
| 5s 会话 | 67 / 3，353,310 字节 | 67 | 无 `[viewer]` 错误日志 | PASS |
| 4s 会话 | 52 / 2，202,448 字节 | 52 | `layer status=1 (.rendering)`、`ready=true`、`size=1440x900` | PASS |
| 8s 会话（截屏验证） | 112 / 4，487,611 字节 | 112 | 单独截取 `E2E Viewer` 窗口确认显示 WorkBuddy 实时画面（含侧栏与正文） | PASS |

- 查看器窗口由 helper `view` 创建（`CGWindowListCopyWindowInfo` 可查到 `window_capture_helper / E2E Viewer / 1440x928`）。
- 说明：独立截图第一次截图因与底层目标窗口重叠，肉眼难辨是否显示；改为按窗口 ID 单独 `screencapture -l` 后确认画面渲染正确。诊断日志 `rendered=1 skipped=0 status=1 ready=true` 与截图一致。

### 4.4 负例与边界

| 场景 | 命令/操作 | 结果 | 状态 |
|---|---|---|---|
| 非法 session | `serve --session 'bad session!'` | 立即报 `session id may only contain ASCII letters, digits, '-' and '_'`，退出码 1 | PASS |
| 非法配对码 | `watch --pair-code xx` | `pair code must be 6..=12 characters`，退出码 1 | PASS |
| 会话不存在 | `watch --session deadbeef00000000` | `relay rejected connection: session not found`，退出码 1 | PASS |
| 错误配对码 | `watch --pair-code WRONGCODE` | `relay rejected connection: pair code rejected`，退出码 1 | PASS |
| 第二个客户端 | 第一个 client 进行中再连第二个 | `relay rejected connection: session already has a client`，退出码 1；第一个客户端会话不受影响并正常结束 | PASS |
| 无效窗口 | `serve --window-id 6357`（窗口已不在屏） | `no window matched selector` 并列出可用窗口，退出码 1 | PASS |

## 5. 未覆盖 / 待验证项

| 项 | 当前状态 | 解除条件 |
|---|---|---|
| macOS 辅助功能真实输入注入（点击/滚轮/键盘/文本实际生效） | **未验证**：`input_granted=false`，全链路为 dry-run（校验 + 回执 + 告警） | 在「系统设置 → 隐私与安全性 → 辅助功能」授权运行 helper 的宿主（或 `window_capture_helper permission --request-input`），重启后执行带 `--input-script` 的会话，核对 `injected>0` 且目标窗口实际响应 |
| 弱网 / 拥塞降档（QoS 降码率、降帧率） | 未实测（仅单测覆盖逻辑；本地回环仅触发升档） | 用 `pfctl`/代理限速或丢包工具构造拥塞，验证 `qos_changes` 出现 downgrade |
| macOS 12.3–13/14、Intel Mac、软件回退 | 未验证 | 对应真机/虚拟机 |
| 多显示器 / Retina 缩放 / 遮挡 / 跨 Space / DRM | 未验证 | 按 `VALIDATION_MATRIX.md` 补测 |
| Windows 后端与 Windows `SendInput` 注入 | 未编译、未验证、注入与流式 helper 未实现 | Windows 真机 + 后续实现 |
| iOS 客户端接入（Flutter + VideoToolbox/AVSampleBufferDisplayLayer + 手势） | 未开始 | 立项后按可行性调研第 6 节实施 |
| 真实中继（TLS/WSS、鉴权票据、限流、审计持久化） | 未做（PoC 仅明文 WS 与本机 JSON 摘要） | 产品化立项 |

## 6. 结论

- **阶段 A（macOS）**：本机单窗口捕获 + 硬件 H.264 低延迟编码 + 本地可播放 + 统计字段完整，真机通过；编码 P50 约 6 ms、本机端到端 P50 约 6.3 ms。
- **阶段 B（macOS 范围）**：中继转发、X25519+HKDF 密钥派生、ChaCha20-Poly1305 端到端加密帧收发、查看器解码渲染、输入事件回传与 dry-run 校验链路全部真机通过；负例符合预期。
- **阶段 C（PoC 范围）**：自适应 QoS 升档、会话摘要、权限降级告警与交互配对确认已实现并验证；审计持久化、权限引导 UI、Flutter/iOS 集成与 Windows 侧仍需后续立项。
