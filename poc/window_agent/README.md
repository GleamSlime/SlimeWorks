# window-agent-poc（窗口捕获 PoC：阶段 A 本机捕获 + 阶段 B/C 加密会话与输入注入）

独立 PoC crate（带空 `[workspace]`，**不并入主仓库 `rust/` workspace**，不影响主 CI）。
目标是把「单窗口捕获 → 硬件 H.264 编码 → 端到端加密传输 → 控制端解码渲染/输入回传 → QoS 调节」整条链路跑通，为后续产品化提供编码器、码率、时延、捕获行为与安全边界的实测依据。

- 阶段 A：本机单窗口捕获 + 硬件 H.264 编码 + 本地回放 + 统计/CLI
- 阶段 B：经中继的端到端加密会话（X25519 + HKDF + ChaCha20-Poly1305）、控制端查看器解码渲染、输入事件回传与 macOS 注入（无辅助功能权限时降级 dry-run）
- 阶段 C（PoC 范围）：自适应 QoS（发送时延 + 接收端反馈）、会话摘要/告警、配对授权确认与权限降级提示
- 明确不做：音频、剪贴板/文件传输、Android 客户端、Flutter/iOS 主工程集成、Windows 侧会话/注入 helper
- 阶段 A 输出格式：**Annex-B H.264（`.h264`）+ sidecar 统计 JSON（`.stats.json`）**；阶段 B 走 WebSocket 二进制密文记录（见 [docs/SESSION_PROTOCOL.md](docs/SESSION_PROTOCOL.md)）

> 验证状态（诚实标注，2027-01-01 更新）：
> - **Linux + mock 后端**：`cargo test --lib`（54 项）/ `cargo check` / CLI / 合成帧回放 / 输出可被 ffmpeg 解码，均在本环境实际运行通过。
> - **macOS 15.6.1 arm64（屏幕录制已授权）**：Swift helper 构建通过；阶段 A 真机捕获（SCK + VideoToolbox 硬件低延迟 H.264）、ffprobe 可解码、统计字段、非在屏窗口 `no_frames`、重复捕获回归通过；阶段 B/C 的 `relay`/`serve`/`watch`（headless 与查看器模式）、端到端加密帧收发、脚本化输入 dry-run、QoS 升档、负例（非法参数 / 错误配对码 / 会话不存在 / 第二个客户端）均实测通过。详见 [docs/REPORT-macOS-2027-01-01.md](docs/REPORT-macOS-2027-01-01.md)。
> - **macOS 输入注入（辅助功能权限）**：本机尚未授予 `CGPreflightPostEventAccess`，当前以 `--dry-run` 验证校验与回执链路，真实点击/键入注入**待授权后验证**。
> - **Windows 后端（WGC + Media Foundation）**：已编写代码，但本环境缺少 Windows target/真机，**未编译、未真机验证**；Windows 侧输入注入、helper 流式会话、查看器均未实现。
> - **iOS 客户端**：仅验证了与 iOS 同思路的 macOS `AVSampleBufferDisplayLayer` 查看器（能解码并显示远端窗口画面），**未接入 Flutter/iOS 工程**。
> - 真机验证请按 [docs/VALIDATION_MATRIX.md](docs/VALIDATION_MATRIX.md) / 报告 [docs/REPORT-macOS-2027-01-01.md](docs/REPORT-macOS-2027-01-01.md) 执行并补充未覆盖项。模板见 [docs/REPORT_TEMPLATE.md](docs/REPORT_TEMPLATE.md)。

## 目录结构

```
poc/window_agent/
├── Cargo.toml / Cargo.lock
├── README.md
├── docs/
│   ├── VALIDATION_MATRIX.md      # Windows/macOS 验证矩阵（阶段 A + 阶段 B/C）
│   ├── REPORT_TEMPLATE.md        # 验证报告模板
│   ├── REPORT-macOS-2027-01-01.md# macOS 真机验证报告（阶段 A + B/C 实测数据）
│   └── SESSION_PROTOCOL.md       # 阶段 B/C 会话协议、中继、输入事件、QoS 说明
├── scripts/
│   └── build_macos_helper.sh     # macOS Swift helper 构建脚本
├── swift/
│   ├── CaptureEngine.swift       # SCStream + VTCompressionSession；本地回放与流式(stdout)两种模式
│   ├── InputInjector.swift       # CGEvent 输入注入（--dry-run 校验模式；辅助功能权限检查）
│   ├── Viewer.swift              # AVSampleBufferDisplayLayer 查看器 + 事件回传（stdout NDJSON）
│   ├── CLI.swift                 # permission / list / capture / stream / input / view 入口
│   └── main.swift                # 进程入口
└── src/
    ├── lib.rs / main.rs
    ├── traits.rs          # 四个核心接口：WindowEnumerator/CaptureSession/VideoEncoder+OutputSink/Backend
    ├── model.rs           # WindowInfo/Selector/Request/Frame/Packet/Report 等数据模型
    ├── pipeline.rs        # 选窗 + 捕获→编码→输出流水线 + 报告统计
    ├── output.rs          # Annex-B 文件 + stats JSON 输出（OutputSink 实现）
    ├── stats.rs           # 单调时钟、延迟分位数（最近秩）
    ├── annexb.rs          # AVCC/长度前缀 → Annex-B 归一化
    ├── pixel.rs           # BGRA8 → NV12 / YUV420（BT.709 有限范围）
    ├── h264_ipcm.rs       # 纯 Rust 有效 H.264 I_PCM 编码器（Linux mock 回放用）
    ├── mock.rs            # mock 窗口枚举/合成帧捕获/mock 编码器
    ├── macos_protocol.rs  # Rust ↔ macOS Swift helper 的原有 JSON 契约（Linux 可单测）
    ├── helper_stream.rs   # helper 流式帧/事件记录编解码 + NDJSON 命令
    ├── protocol.rs        # 握手、X25519/HKDF 会话密钥、AEAD 通道、控制消息与帧记录
    ├── input.rs           # InputEvent 模型与 sanitized 校验/钳制
    ├── relay.rs           # WebSocket 中继（/relay，会话注册、配对码校验、密文转发）
    ├── qos.rs             # 自适应码率/帧率控制（纯计算，可单测）
    ├── agent.rs           # serve：被控端会话编排（捕获 helper + 发送 + QoS + 输入注入）
    ├── client.rs          # watch：控制端会话编排（接收 + 查看器 + 输入脚本 + 反馈）
    ├── cli.rs             # list-windows / capture / stats / gen-session / relay / serve / watch
    └── platform/
        ├── mod.rs         # 平台后端注册（按 cfg 编译）
        ├── windows_enum.rs / windows_wgc.rs / windows_mf.rs / windows.rs
        └── macos.rs       # 调用 Swift helper 的 macOS 后端
```

## 四个接口

定义见 [src/traits.rs](src/traits.rs)，`Backend` 组合四者供 CLI 使用：

| 接口 | 职责 | 现有实现 |
|---|---|---|
| `WindowEnumerator` | 枚举窗口列表 | `Win32Enumerator`（EnumWindows）、`MacOsEnumerator`（helper `list` → SCShareableContent） |
| `CaptureSession` | 按帧节拍产出 `CapturedFrame`（BGRA8）、停止、丢帧与备注 | `MockCaptureSession`、`WgcSession`（WGC 帧池 + D3D11 staging 回读） |
| `VideoEncoder` | 消费帧并产出 Annex-B `EncodedPacket`，`finish` 刷出尾帧 | `MockEncoder`、`H264IpcmEncoder`、`MfH264Encoder`（MF MFT）、macOS helper 内部 `VTCompressionSession` |
| `OutputSink` | 写码流与统计报告 | `AnnexBFileOutput`（macOS helper 直接写 `.h264`，Rust 写 `.stats.json`） |

`Backend` 提供 `list_windows()` 与 `capture(&CaptureRequest)`；`pipeline::run_pipeline` 统一完成选窗、计时、丢帧/码率/延迟统计与报告落盘。

## Linux：构建、单测与 mock 回放

```bash
cd poc/window_agent
cargo test --offline
cargo check --offline
cargo build --offline
```

CLI（默认后端在 Linux 为 `mock`，Windows 为 `windows`，macOS 为 `macos`）：

```bash
# 枚举窗口
./target/debug/window-agent-poc list-windows --backend mock
./target/debug/window-agent-poc list-windows --backend mock --json

# 按标题捕获（最短 1s，默认 5s / 15fps / 2000kbps）
./target/debug/window-agent-poc capture \
  --backend mock --title "Mock Editor - Design Notes" \
  --duration 2 --fps 10 --bitrate 1500 \
  --output /tmp/wa_out.h264

# 按 pid 捕获
./target/debug/window-agent-poc capture --backend mock --pid 4243 \
  --duration 1 --fps 10 --output /tmp/wa_term.h264

# 按 id（Windows 的 --hwnd、macOS 的 --window-id 均映射到窗口 id 字段）
./target/debug/window-agent-poc capture --backend mock --window-id 1001 \
  --duration 1 --fps 10 --output /tmp/wa_id.h264

# 查看统计（支持传 .h264 自动找 sidecar，或直接传 .json）
./target/debug/window-agent-poc stats --input /tmp/wa_out.h264
./target/debug/window-agent-poc stats --input /tmp/wa_out.h264.stats.json --json
```

mock 窗口：

| id | pid | 标题 | 尺寸 | 说明 |
|---|---|---|---|---|
| 1001 | 4242 | `Mock Editor - Design Notes` | 320x240 | 常规窗口，渐变 + 彩条 + 移动白块 |
| 1002 | 4243 | `Mock Terminal` | 256x160 | 常规窗口 |
| 1003 | 4244 | `Mock Minimized Window` | 256x160 | 最小化窗口，返回 `no_frames` |

选择规则：`--title` 优先大小写不敏感精确匹配，再子串匹配；多个条件 AND；匹配多个窗口时报错并列出候选，需用 `--hwnd/--window-id` 精确指定。未匹配时会列出可用窗口。`--stats` 未指定时默认写 `<output>.stats.json`。

### 本地回放

输出是裸 Annex-B H.264 流（无容器时间戳，播放器按码流帧率播放）：

```bash
ffplay -f h264 /tmp/wa_out.h264
# 或 VLC 直接打开 /tmp/wa_out.h264
ffprobe -f h264 -count_frames -show_streams /tmp/wa_out.h264
```

### mock 编码器说明（不控码率）

Linux 无硬件编码器，mock 使用纯 Rust 生成的 **H.264 Constrained Baseline I_PCM** 码流（每帧 IDR，首帧带 SPS/PPS），保证任何播放器可解码。I_PCM 是未压缩宏块，**不服从 `--bitrate`**（320x240@10fps 约 9.6 Mbps），仅用于验证管线、文件可播放性与统计字段；Windows/macOS 真机走真实硬件编码器后才评估码率控制。

## 统计字段与指标口径

`CaptureReport`（见 [src/model.rs](src/model.rs)）同时写入 `--stats` 文件和 CLI 输出：

- `window`：目标窗口信息（id/pid/app_name/title/width/height/is_minimized/is_on_screen/backend）
- `encoder`：实现、codec、`hardware`、`software_fallback`、`fallback_reason`、`note`
- `frames_captured` / `frames_encoded` / `frames_dropped` / `keyframes` / `bytes_written`
- `target_fps` / `actual_fps`、`target_bitrate_kbps` / `actual_bitrate_kbps`（实际码率 = 字节数 × 8 / 1000 / 实际秒数）
- `duration_requested_ms` / `duration_actual_ms`
- `capture_queue_ms`：帧在捕获端就绪到送进编码器前（含回读拷贝）的等待
- `encode_ms`：编码调用耗时（Windows 同步 `ProcessInput/Output`；macOS 为送入 VT 到输出回调）
- `output_write_ms`：写文件耗时
- `end_to_end_ms`：帧捕获就绪 → 编码包落盘的本地端到端时延
- 分位数采用最近秩（nearest-rank）P50/P95，同时给 `mean_ms`/`max_ms`
- `status`：`ok` / `no_frames`（最小化、受保护、已关闭等）/ `encode_empty`；`warnings` 含软件回退等显式告警，`notes` 含实现限制说明

## Windows：WGC + Media Foundation

> 本环境无法编译/运行 Windows 代码，以下为设计与真机步骤，需在 Windows 10/11 上验证。

- 枚举：`EnumWindows` 过滤可见、有标题、非零尺寸窗口；`id` 即 HWND 数值，`--hwnd <十进制 id>` 按 HWND 选窗（`--window-id` 同样映射到该 id）。
- 捕获：`IGraphicsCaptureItemInterop::CreateForWindow(HWND)` → `Direct3D11CaptureFramePool::CreateFreeThreaded(..., 2, size)` → `FrameArrived`；D3D11 staging 纹理 CPU 回读 BGRA8，有界通道容量 2 帧，队列满时丢帧计数。
- 编码：先 `MFTEnumEx(MFT_CATEGORY_VIDEO_ENCODER, HARDWARE | SORTANDFILTER)` 枚举硬件 H.264 MFT；不可用则回退 `SYNCMFT | SORTANDFILTER` 软件 MFT，并在 `EncoderInfo.software_fallback=true`、`fallback_reason` 与 `warnings` 中输出 `software H.264 fallback in use: ...`，CLI 还会打印 `WARNING:`。
- 码流：CPU 将 BGRA 转 NV12（BT.709 有限范围）→ 同步 MFT `ProcessInput/ProcessOutput` → 归一化为 Annex-B；关键帧缺少 SPS/PPS 时补 `MF_MT_MPEG_SEQUENCE_HEADER`。
- 低延迟：在 MFT 属性上请求 `MF_LOW_LATENCY=1`、NV12 输入、关闭 B 帧/全部帧独立；`MinUpdateInterval` 按 fps 设置（旧系统不支持时写入 notes）。帧时间戳按 100ns 单位传入。
- 已知限制：窗口 resize 后帧尺寸变化会报错并提示重启捕获；不处理 `DwmGetWindowAttribute(DWMWA_CLOAKED)` 特判；独占全屏/受保护内容（`WDA_EXCLUDEFROMCAPTURE`）可能黑屏或无帧；黄色捕获边框受系统策略控制（未调用需要用户同意的去边框流程）。

构建与运行（需 VS Build Tools + Rust MSVC target）：

```powershell
cd poc\window_agent
cargo build --release
.\target\release\window-agent-poc.exe list-windows
.\target\release\window-agent-poc.exe capture --title "记事本" --duration 5 --fps 30 --bitrate 4000 --output out.h264
.\target\release\window-agent-poc.exe capture --hwnd 0x1A2B3C --duration 3 --fps 30 --bitrate 2000 --output hwnd.h264
```

## macOS：ScreenCaptureKit + VideoToolbox（Swift helper）

> 最低 macOS 12.3；**已在 macOS 15.6.1 arm64 真机完成构建与阶段 A/B/C 验证**（见 [docs/REPORT-macOS-2027-01-01.md](docs/REPORT-macOS-2027-01-01.md)）；macOS 12.3–13/14、Intel Mac、软件回退与辅助功能真实注入仍待验证。

- 采用 Swift helper 承载 `SCStream` + `VTCompressionSession`（避开不稳定的 Rust SCK 绑定）；Rust `MacOsBackend` 负责选窗、参数校验、调用 helper、解析 JSON 并写统一 `CaptureReport`。
- 权限：helper 通过 `CGPreflightScreenCaptureAccess()` 检查屏幕录制权限，未授权返回退出码 3，Rust 侧给出可操作提示；`helper permission --request` 调用 `CGRequestScreenCaptureAccess()` 触发系统弹窗。命令行二进制通常继承终端/宿主 App 的 TCC 授权，授权后需重启终端；打包成 App 时需在 `Info.plist` 增加 `NSScreenCaptureUsageDescription`（主仓库当前 macOS App 最低版本为 12.0，正式集成时需提到 12.3 或在 12.0–12.2 隐藏入口）。
- 捕获：`SCShareableContent` 查询窗口（`--window-id` 即 CGWindowID，`SCWindow.windowID`）；`SCContentFilter(desktopIndependentWindow:)` 仅捕获目标窗口；`showsCursor=false`、`minimumFrameInterval=1/fps`、`queueDepth=2`、像素格式 420v；macOS 14+ 设置 `ignoreShadowsSingleWindow=true`。按窗口所在 `NSScreen.backingScaleFactor` 计算偶数像素宽高（多显示器 DPI 验证项之一）。
- 编码：`VTCompressionSessionCreate` 依次尝试：
  1. 强制硬件 + 低延迟码率控制（`kVTVideoEncoderSpecification_RequireHardwareAcceleratedVideoEncoder` + `EnableLowLatencyRateControl`）
  2. 优先硬件 + 低延迟码率控制（不强制硬件）
  3. 优先硬件 + 标准码率控制（低延迟不建议时降级并写 notes）
  通过 `kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder` 判定实际是否硬件；非硬件时 `encoder_software_fallback=true` 并输出显式告警。属性设置：`RealTime=true`、`AllowFrameReordering=false`、`MaxFrameDelayCount=1`、H.264 High AutoLevel、`AverageBitRate=bitrate*1000`、每 2 秒一个关键帧。
- 码流：VT 输出 AVCC → helper 转 Annex-B（首帧强制关键帧，关键帧缺 SPS/PPS 时补设备参数集）；`SCFrameStatus == .idle` 跳过并计数，`.blank` 记告警，`.suspended` 计丢帧，`.stopped`/`didStopWithError` 结束。
- 已知限制：`SCShareableContent` 不暴露最小化标志（`is_minimized` 恒为 false，最小化窗口通常无帧并记入 notes）；SCK 内部在回调前丢弃的帧不可观测（helper 的 `frames_dropped` 只统计编码背压/挂起/未刷出的在途帧，notes 中已说明）；DRM/受保护内容可能为 blank 或黑屏；窗口跨 Space 行为需实测。
- 流式模式（阶段 B/C）：`helper stream --window-id <id> --fps <n> --bitrate <kbps>` 不写文件，改为向 stdout 输出 `[len u32 BE][kind u8][payload]`（kind 0=JSON 事件，kind 1=帧体），并从 stdin 接收 NDJSON 命令（`bitrate`/`fps`/`keyframe`/`stop`）。`helper view` 为查看器（AVSampleBufferDisplayLayer 渲染 + 输入事件 NDJSON 输出），`helper input --window-id <id> [--dry-run]` 为 CGEvent 注入，`helper permission` 同时报告屏幕录制与辅助功能授权状态（`granted`/`input_granted`）。

构建与运行：

```bash
cd poc/window_agent
bash scripts/build_macos_helper.sh          # 产物 bin/window_capture_helper，目标 <arch>-apple-macos12.3
./bin/window_capture_helper permission --request
cargo build --release --offline
./target/release/window-agent-poc list-windows
./target/release/window-agent-poc capture --title "Safari" --duration 5 --fps 30 --bitrate 3000 --output /tmp/mac.h264
```

helper 查找顺序：环境变量 `WINDOW_AGENT_MACOS_HELPER` → 可执行文件同目录/`../bin/` → `poc/window_agent/bin/window_capture_helper`。

## 阶段 B/C：经中继的端到端加密会话与输入注入

协议细节（握手、密钥派生、AEAD 记录格式、控制消息、helper 流式协议、QoS 规则、安全缺口）见 [docs/SESSION_PROTOCOL.md](docs/SESSION_PROTOCOL.md)。下表只列常用命令。

```bash
# 0) 生成会话 ID 与配对码（也可省略，serve 自动生成）
./target/debug/window-agent-poc gen-session [--code-length 8] [--json]

# 1) 启动中继（PoC 默认 127.0.0.1:8787，未启用 TLS；跨公网须前置 TLS 反代）
./target/debug/window-agent-poc relay --listen 127.0.0.1:8787

# 2) 被控端（桌面）：选择窗口并等待控制端配对（默认交互确认；--approve 仅自动化测试）
./target/debug/window-agent-poc serve --relay ws://127.0.0.1:8787 \
  --session <sid> --pair-code <CODE> --window-id <CGWindowID> \
  --fps 15 --bitrate 1500 --max-bitrate 4000 --report /tmp/agent_report.json

# 3) 控制端（另一终端/另一台机器）：打开查看器窗口并连接
./target/debug/window-agent-poc watch --relay ws://127.0.0.1:8787 \
  --session <sid> --pair-code <CODE> --client-name my-viewer --report /tmp/client_report.json

# 4) headless 统计模式 + 脚本化输入（用于自动化验证与弱网测试）
./target/debug/window-agent-poc watch --relay ws://127.0.0.1:8787 \
  --session <sid> --pair-code <CODE> --no-viewer --duration 4 \
  --input-script /tmp/input_script.json --report /tmp/client_report.json
```

- 查看器（`watch` 默认）：macOS 上由 `window_capture_helper view` 提供窗口，`AVSampleBufferDisplayLayer` 硬件解码渲染；窗口内鼠标/键盘/滚轮事件按 `InputEvent` JSON 回传；关闭窗口即结束会话。
- 输入脚本格式：`[{"at_ms": 900, "event": {"type":"mouse_move","u":0.5,"v":0.5}}, {"at_ms":1100,"event":{"type":"mouse_button","button":"left","down":true,"u":0.5,"v":0.5}}]`，事件类型见协议文档第 6 节。
- 权限：屏幕录制权限用于捕获（`window_capture_helper permission --request`）；输入注入需要「隐私与安全性 → 辅助功能」（`window_capture_helper permission --request-input` 触发弹窗）。**本机当前辅助功能未授权**，`serve` 会自动为注入 helper 加 `--dry-run`：事件完成校验与回执但不投递，摘要记 `input_mode=dry_run`，并向控制端发送 `warning`。
- 实测链路（macOS 15.6.1，WorkBuddy 窗口 1440x900，15fps / 1500kbps）：`relay` + `serve --approve` + `watch`（headless 与查看器两种模式）均以退出码 0 结束；收发帧数/字节完全一致（例：headless 52 帧 2 关键帧 191,905 字节；查看器模式 112 帧 4 关键帧，`viewer_frames_written=112` 且截屏确认画面渲染）；6 条脚本输入全部转发并进入 dry-run（`received=6 forwarded=6 dry_run=6`）；QoS 在 ~4s 连续健康发送后升档到 1650 kbps（后续再升到 1815 kbps）；负例分别返回 `pair code rejected`、`session not found`、`session already has a client`。
- 阶段 C 的边界：QoS、会话摘要与告警、配对确认已实现；**统一审计持久化、设置页/权限引导 UI、Flutter 集成、自适应分辨率与弱网测试脚本尚未实现**。

## 已知限制与后续

- 输出为裸 Annex-B，无容器时间戳；远端会话直接按帧记录传 Annex-B，后续进入产品化再评估分片/重组与丢包恢复。
- mock I_PCM 不控码率；macOS VideoToolbox 低延迟码控与硬件编码已实测，Windows 硬件 MFT 码率/延迟仍待真机验证。
- 中继为明文 `ws://` 且无鉴权账号体系、无速率限制/空闲超时/审计持久化；跨公网部署前必须补 TLS 与票据机制（见协议文档第 10 节）。
- 输入注入目前仅 macOS 实现且本机未授予辅助功能权限（dry-run 验证）；Windows `SendInput` 未实现。
- iOS/Flutter 集成未开始；当前查看器只是与 iOS 同思路的 macOS 验证实现（`AVSampleBufferDisplayLayer`）。
- Windows 侧 helper 流式会话/查看器/注入均未实现，阶段 A 的 Windows 后端仍待编译与真机验证。

## 文档

- 阶段 B/C 会话协议与安全说明：[docs/SESSION_PROTOCOL.md](docs/SESSION_PROTOCOL.md)
- 真机验证矩阵：[docs/VALIDATION_MATRIX.md](docs/VALIDATION_MATRIX.md)
- 验证报告模板：[docs/REPORT_TEMPLATE.md](docs/REPORT_TEMPLATE.md)
- macOS 真机验证报告：[docs/REPORT-macOS-2027-01-01.md](docs/REPORT-macOS-2027-01-01.md)
- 前期可行性调研：[../../docs/2026-12-18-移动端远程窗口控制可行性调研.md](../../docs/2026-12-18-移动端远程窗口控制可行性调研.md)
