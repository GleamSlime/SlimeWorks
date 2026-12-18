# window-agent-poc（阶段 A：本机单窗口捕获 + 硬件 H.264 + 本地回放）

独立 PoC crate（带空 `[workspace]`，**不并入主仓库 `rust/` workspace**，不影响主 CI）。
目标是把「单窗口捕获 → 硬件 H.264 编码 → 本地可播放文件 + 统计」这条最小链路跑通，为后续远程窗口控制验证编码器、码率、时延与捕获行为。

- 本轮范围：本机单窗口捕获 + H.264 编码 + 本地回放 + 统计/CLI
- 明确不做：输入注入、网络传输、移动端、音频、剪贴板
- 输出格式：**Annex-B H.264（`.h264`）+ sidecar 统计 JSON（`.stats.json`）**；播放方式见下文

> 验证状态（诚实标注）：
> - **Linux + mock 后端**：`cargo test` / `cargo check` / CLI / 合成帧回放 / 输出可被 ffmpeg 解码，均在本环境实际运行通过。
> - **Windows 后端（WGC + Media Foundation）**：已编写代码，但本 Linux 环境缺少 Windows target/真机，**未编译、未真机验证**。
> - **macOS 后端（Swift helper：ScreenCaptureKit + VideoToolbox）**：已编写代码与构建脚本，但本 Linux 环境缺少 macOS SDK/真机，**未编译、未真机验证**。
> - 真机验证请按 [docs/VALIDATION_MATRIX.md](docs/VALIDATION_MATRIX.md) 执行并填写 [docs/REPORT_TEMPLATE.md](docs/REPORT_TEMPLATE.md)。

## 目录结构

```
poc/window_agent/
├── Cargo.toml / Cargo.lock
├── README.md
├── docs/
│   ├── VALIDATION_MATRIX.md   # Windows/macOS 验证矩阵
│   └── REPORT_TEMPLATE.md     # 验证报告模板
├── scripts/
│   └── build_macos_helper.sh  # macOS Swift helper 构建脚本
├── swift/
│   ├── CaptureEngine.swift        # SCStream + VTCompressionSession + Annex-B/stats 汇聚
│   ├── CLI.swift                  # permission / list / capture 入口
│   └── main.swift                 # 进程入口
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
    ├── macos_protocol.rs  # Rust ↔ macOS Swift helper 的 JSON 契约（Linux 可单测）
    ├── cli.rs             # list-windows / capture / stats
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

> 最低 macOS 12.3；本环境无法编译/运行 macOS 代码，以下为设计与真机步骤，需在 macOS 12.3+ 验证。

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

## 已知限制与后续

- 输出为裸 Annex-B，无容器时间戳；后续进入传输阶段时再评估 MP4/分片封装或直接 RTP/自定义协议。
- mock I_PCM 不控码率；硬件码率控制、编码器画质/延迟需在真机按验证矩阵采集数据。
- 本轮未做 GPU→编码器零拷贝（Windows 走 staging CPU 回读、macOS helper 走 IOSurface 由 VT 处理）；后续优化时优先在平台层收敛。
- 本轮未实现输入注入、网络传输、移动端；不在范围。

## 文档

- 真机验证矩阵：[docs/VALIDATION_MATRIX.md](docs/VALIDATION_MATRIX.md)
- 验证报告模板：[docs/REPORT_TEMPLATE.md](docs/REPORT_TEMPLATE.md)
- 前期可行性调研：[../../docs/2026-12-18-移动端远程窗口控制可行性调研.md](../../docs/2026-12-18-移动端远程窗口控制可行性调研.md)
