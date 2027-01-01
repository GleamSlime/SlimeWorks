# 真机验证矩阵（阶段 A 捕获/编码 + 阶段 B/C 加密会话与输入注入）

- 适用版本：`window-agent-poc 0.1.0`
- 验证目标：阶段 A 本机单窗口捕获 + 硬件 H.264 编码 + 本地回放的可播放性、捕获行为边界、编码器行为与统计指标口径；阶段 B/C 经中继的端到端加密会话、查看器渲染、输入回传注入、QoS 与负例边界（见第 9 节）
- 当前状态（2027-01-01 更新，明细见 [REPORT-macOS-2027-01-01.md](REPORT-macOS-2027-01-01.md)）：
  - Linux + mock：已在本仓库 CI/开发环境执行（`cargo test`、`cargo check`、mock CLI、ffmpeg 解码回放）
  - **Windows：代码已编写，本环境未编译、未真机验证**（阶段 B/C 的 Windows 注入/流式 helper/查看器未实现）
  - **macOS 15.6.1 arm64：阶段 A 与阶段 B/C（不含辅助功能真实注入）已真机验证通过**；macOS 12.3–14、Intel Mac、软件回退、弱网降档、多显示器/DRM 等仍未覆盖
- 记录方式：每项填写「实际结果 / 证据文件 / 状态」，证据建议放本地输出目录（如 `out/win-<场景>.h264` 与对应 `.stats.json`），**不要把大体积 `.h264`/截图提交进仓库**；最终汇总到 [REPORT_TEMPLATE.md](REPORT_TEMPLATE.md)。

状态图例：`PASS` / `FAIL` / `PARTIAL` / `BLOCKED` / `N/A`

## 0. 环境与前置条件

| 项 | Windows 记录 | macOS 记录 |
|---|---|---|
| 操作系统版本 / Build | 例：Windows 11 23H2 (22631.xxxx) | 例：macOS 14.5 (23F79)，另测 12.3 最低版本 |
| CPU / GPU / 驱动 | 例：i7-xxxx / NVIDIA RTX xxxx / 驱动 xxxx | 例：Apple M2 / Intel iGPU |
| 显示器与缩放 | 例：2 屏 3840x2160@150% + 2560x1440@100% | 例：内置 Retina 2x + 外接 1x |
| 编码器实际路径 | 硬件 MFT 名称 / 软件 MFT（看 stats `encoder`） | VideoToolbox 硬件 / 软件回退（看 stats `encoder`） |
| 工具版本 | `window-agent-poc --version`、`ffprobe` 版本 | `window_capture_helper --version`、`ffprobe` 版本 |
| 权限状态 | 无特殊权限（WGC 无需录屏授权） | 系统设置 > 隐私与安全性 > 屏幕与系统音频录制 已授权；必要时重启终端 |

## 1. 通用功能与回放

| 编号 | 场景 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|
| G1 | 窗口枚举 | `list-windows` / `list-windows --json` | 列出可见有标题窗口；`id` 在 Windows 为 HWND、macOS 为 CGWindowID；windows 含 pid/app/title/size | | | |
| G2 | 按标题捕获 | `capture --title "<精确标题>" --duration 5 --fps 30 --bitrate 3000 --output out.h264` | 生成 `.h264` + `.stats.json`；`status=ok`；`frames_encoded>0` | | | |
| G3 | 按 pid 捕获 | `capture --pid <pid> ...` | 唯一窗口时成功；同 pid 多窗口时报错并列出候选 | | | |
| G4 | 按精确 id 捕获 | Windows `--hwnd <十进制>`；macOS `--window-id <id>` | 选窗成功，不依赖标题匹配 | | | |
| G5 | 标题子串/歧义 | 用部分标题匹配；构造多个候选 | 精确优先→子串；多个候选报错并给出候选列表 | | | |
| G6 | 文件可播放性 | `ffprobe -f h264 -count_frames -show_streams out.h264`；`ffplay -f h264 out.h264` / VLC 打开 | 可解码播放，无花屏/绿屏；帧数与 `frames_encoded`/`keyframes` 量级一致（解码器可能计入 flush 帧，如有差异记录） | | | |
| G7 | 码率/帧率/时长 | 对比 `--fps/--bitrate/--duration` 与 stats 的 `actual_fps/actual_bitrate_kbps/duration_actual_ms` | 实际值接近目标（编码器 GOP/场景变化会导致偏差，记录偏差范围） | | | |
| G8 | 统计命令 | `stats --input out.h264`；`stats --input out.h264.stats.json --json` | 输出与 sidecar 一致；无 sidecar 时给出明确报错 | | | |
| G9 | 非法参数 | `--fps 0`、`--bitrate 0`、`--duration 0`、缺少选择器/输出 | 明确报错，不产生半截文件或静默成功 | | | |
| G10 | 软件回退显式提示 | Windows 禁用/无硬件编码器环境；macOS 无硬件 VT 环境或强制软件 | `encoder.hardware=false`、`software_fallback=true`、`fallback_reason` 非空；CLI 打印 `WARNING: software H.264 fallback in use: ...` | | | |
| G11 | 目标窗口关闭 | 捕获中途关闭目标窗口 | 会话自然结束（不崩溃）；已有帧落盘；生成 stats；必要时 `status=no_frames` 或 `ok`（记录实际） | | | |

## 2. 遮挡

| 编号 | 平台 | 场景 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|---|
| O1 | Windows | 完全遮挡 | 用其他窗口完全盖住目标窗口后捕获 5s | WGC 仍捕获目标窗口内容，帧数正常、画面不包含上层窗口 | | | |
| O2 | Windows | 部分遮挡 + 弹窗 | 部分遮挡，并弹出目标应用下拉菜单/子窗口 | 主窗口内容正确；子窗口是否包含记录（Windows 11 24H2 支持 `IncludeSecondaryWindows`，旧系统仅主窗口并在 notes 提示） | | | |
| O3 | macOS | 完全遮挡 | 用其他窗口完全盖住目标窗口后捕获 5s | SCK 窗口过滤仍捕获目标窗口内容 | | | |
| O4 | macOS | 部分遮挡/跨 Space | 部分遮挡；切换 Space 后捕获 | 记录遮挡行为与目标在其它 Space 时是否有帧 | | | |
| O5 | 两平台 | 透明/圆角/阴影 | 捕获带圆角/阴影/半透明背景窗口 | 记录背景像素表现（macOS 14+ 单窗口忽略阴影；Windows 保留 DWM 合成效果） | | | |

## 3. 最小化

| 编号 | 平台 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|
| M1 | Windows | 最小化目标窗口后捕获 3s | 无新帧；`status=no_frames`、`frames_captured=0`、`warnings` 说明可能最小化/受保护/关闭；不崩溃 | | | |
| M2 | macOS | 最小化目标窗口后按 `--window-id`/标题捕获 3s | 无帧或极少帧；`status=no_frames`；notes 提示窗口不在屏上/SCK 不暴露最小化标志 | | | |
| M3 | 两平台 | 最小化再恢复，继续捕获 | 恢复后重新出帧（记录是否需要重新启动捕获） | | | |

## 4. DRM / 受保护内容

| 编号 | 平台 | 场景 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|---|
| D1 | Windows | 受保护播放器/流媒体 | 捕获设置了 `WDA_EXCLUDEFROMCAPTURE`/DRM 的窗口（如受保护视频播放器） | 捕获结果黑屏/无内容/无帧，**不得绕过**；记录实际表现与帧数 | | | |
| D2 | macOS | 受保护窗口 | 捕获 DRM/受保护视频播放窗口 | 黑屏或 `blank` 帧告警（helper 记录 blank 计数与 warning），不崩溃 | | | |
| D3 | 两平台 | 普通浏览器 DRM 视频 | 捕获浏览器含 DRM 视频页面 | 记录视频区域是否黑屏、窗口其余区域是否正常 | | | |

## 5. 多显示器 / DPI / 缩放

| 编号 | 平台 | 场景 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|---|
| P1 | Windows | 主屏 100% | 捕获主屏窗口，对照 stats `window.width/height` 与 ffprobe 解码宽高 | 记录 WGC 实际帧尺寸与逻辑尺寸/物理像素关系（是否含边框/缩放） | | | |
| P2 | Windows | 副屏 150%/200% 缩放 | 把目标窗口移到高 DPI 副屏，捕获并跨屏拖动 | 画面清晰无拉伸；记录不同屏/跨屏时宽高变化与行为（跨屏 resize 可能报错要求重启捕获） | | | |
| P3 | Windows | 负坐标/左侧副屏 | 显示器排列在左侧（负坐标），捕获该屏窗口 | 正常捕获，无裁剪错位 | | | |
| P4 | macOS | Retina 2x | 捕获 Retina 屏窗口，`ffprobe` 查宽高 | 编码像素尺寸约为点数×2（偶数取整）；stats notes 记录 points/pixels/scale | | | |
| P5 | macOS | 外接 1x + Retina 混合 | 窗口分别置于 1x/2x 屏；把窗口拖到不同缩放屏 | 按所在 NSScreen 取 scale；记录拖屏后尺寸/清晰度变化 | | | |
| P6 | macOS | 多显示器不同分辨率 | 捕获副屏窗口并与全屏/主屏对照 | 单窗口过滤正确，不混入其它屏内容 | | | |

## 6. 编码器矩阵

每格记录：实际 encoder 名称/路径（stats `encoder`）、hardware 标志、是否软件回退、目标/实际码率、actual_fps、end_to_end_ms P50/P95、encode_ms P50/P95、文件能否播放。

### 6.1 Windows（Media Foundation H.264 MFT）

| 编号 | 环境/编码器 | 预期选择 | 验证命令/操作 | 实测 encoder | hardware | fallback 警告 | 码率/延迟 | 可播放 | 状态 |
|---|---|---|---|---|---|---|---|---|---|
| W-E1 | NVIDIA GPU（NVENC MFT） | 硬件 MFT | `capture ...` | | | 不应出现 | | | |
| W-E2 | AMD GPU（VCE/AMF MFT） | 硬件 MFT | 同上 | | | 不应出现 | | | |
| W-E3 | Intel iGPU（Quick Sync MFT） | 硬件 MFT | 同上 | | | 不应出现 | | | |
| W-E4 | 无硬件编码器/远程桌面/虚拟机 | 软件 MFT 回退 | 同上 | | false | 必须显式 `WARNING` + `fallback_reason` | | | |
| W-E5 | 1080p / 30fps / 2Mbps 与 5Mbps | 硬件优先 | 调整 `--bitrate` 对比 | | | | | | |
| W-E6 | 720p / 60fps / 3Mbps | 硬件优先 | 调整 `--fps 60` | | | | | | |

### 6.2 macOS（VideoToolbox H.264）

| 编号 | 环境/编码器 | 预期选择 | 验证命令/操作 | 实测 encoder | hardware | fallback 警告 | 码率/延迟 | 可播放 | 状态 |
|---|---|---|---|---|---|---|---|---|---|
| M-E1 | Apple Silicon（VideoToolbox 硬件） | 硬件 + 低延迟码率控制 | `capture ...` | | | 不应出现 | | | |
| M-E2 | Intel Mac（硬件 VT） | 硬件 + 低延迟（如可用） | 同上 | | | 若低延迟不可用应写 notes | | | |
| M-E3 | 无硬件/强制软件回退 | 软件编码并显式告警 | 记录触发方式（如虚拟化环境） | | false | 必须显式 `WARNING` + `fallback_reason` | | | |
| M-E4 | macOS 12.3 最低版本 | VideoToolbox 低延迟能力可用或降级有提示 | 在 12.3 真机/虚拟机运行 | | | 记录低延迟是否降级 | | | |
| M-E5 | 1080p / 30fps / 2Mbps 与 5Mbps | 硬件优先 | 调整 `--bitrate` 对比 | | | | | | |
| M-E6 | 720p / 60fps / 3Mbps | 硬件优先 | 调整 `--fps 60` | | | | | | |

## 7. 平台专项

| 编号 | 平台 | 场景 | 操作步骤 | 预期结果 | 实际结果 | 证据文件 | 状态 |
|---|---|---|---|---|---|---|---|
| X1 | Windows | 光标控制 | 移动鼠标到目标窗口内捕获 | `SetIsCursorCaptureEnabled(false)` 生效则画面无光标；旧系统失败时 notes 有提示 | | | |
| X2 | Windows | 捕获边框 | 观察捕获画面与屏幕 | 记录是否出现系统黄色捕获边框（PoC 未请求去边框授权） | | | |
| X3 | Windows | 窗口 resize | 捕获中拖动改变窗口大小 | 帧尺寸变化后给出明确错误/提示需重启捕获（不越界/不崩溃） | | | |
| X4 | Windows | 特殊窗口 | UWP/cloaked、管理员权限窗口、独占全屏 | 记录无帧/黑屏/失败信息，不崩溃；不静默回退整屏 | | | |
| X5 | macOS | 录屏权限未授权 | 撤销屏幕录制授权后运行 `list-windows`/`capture` | 返回退出码 3 与可操作提示；Rust 侧输出授权引导，不崩溃 | | | |
| X6 | macOS | 权限请求流程 | `window_capture_helper permission --request` | 触发系统弹窗；授权并重启终端后可正常捕获 | | | |
| X7 | macOS | 光标与阴影 | 捕获含鼠标/阴影窗口 | `showsCursor=false` 画面无光标；macOS 14+ 单窗口无阴影 | | | |
| X8 | 两平台 | 空闲帧 | 捕获静态窗口 | 记录 `actual_fps` 与 `idle_frames`/丢帧语义；macOS 跳过 idle 帧并写 notes | | | |
| X9 | 两平台 | 长时稳定性 | 连续捕获 60s（如 30fps） | 内存/句柄无异常增长；文件可播放；stats 完整 | | | |

## 8. 验证结论

- 通过项 / 失败项 / 阻塞项统计：
- 关键指标摘要（硬件编码端到端时延 P50/P95、实际码率偏差、丢帧情况）：
- 阻断问题与后续 issue：
- 未验证项说明（例如本 Linux 环境未覆盖的 Windows/macOS 编译与真机项）：


## 9. 阶段 B/C 验证矩阵（macOS 已验证；Windows / iOS 未实现）

状态图例同前：`PASS` / `FAIL` / `PARTIAL` / `BLOCKED` / `N/A`。`2027-01-01` 实测记录见 [REPORT-macOS-2027-01-01.md](REPORT-macOS-2027-01-01.md)。

| 编号 | 平台 | 场景 | 操作步骤 | 预期结果 | 实测（macOS 15.6.1） | 状态 |
|---|---|---|---|---|---|---|
| B1 | 两平台 | 中继配对与会话生命周期 | 启动 `relay`、`serve --approve`、`watch` | 握手成功、会话建立、任一端结束即释放 | relay 日志 join/leave 且 `active_sessions=0`；`watch` 退出码 0 | PASS（macOS 本机回环） |
| B2 | 两平台 | 错误配对码/会话不存在/第二个客户端 | 见报告 4.4 | 中继拒绝并返回明确原因，不影响已有会话 | 分别返回 `pair code rejected` / `session not found` / `session already has a client` | PASS |
| B3 | 两平台 | 端到端加密帧收发 | headless `watch --no-viewer --duration 4` | 收发帧数/字节一致，收到关键帧后正常解码 | 52 帧 / 2 关键帧 / 191,905 字节，两端一致；帧间隔 P50 67.54 ms | PASS |
| B4 | macOS | 查看器解码渲染 | `watch` 默认模式 + 截屏 | 查看器窗口显示远端窗口实时画面，无解码错误 | `viewer_frames_written=112`，`layer status=1`，按窗口 ID 截屏确认画面 | PASS |
| B5 | macOS | 输入事件回传 + sanitized 校验 | `--input-script` 6 个事件（move/click/scroll/key+meta/text） | 事件全部加密转发；无辅助功能权限时 dry-run 并告警 | `received=6 forwarded=6 injected=0 dry_run=6`，`input_mode=dry_run`，双方收到 warning | PASS（dry-run 部分） |
| B6 | macOS | 辅助功能真实输入注入 | 授权后执行 `--input-script` 点击/键盘 | `input_events_injected>0` 且目标窗口实际响应 | 需在「系统设置 → 隐私与安全性 → 辅助功能」授权后验证 | BLOCKED（权限未授予） |
| B7 | 两平台 | QoS 升档 | 本地回环 15fps/1500kbps 会话 ≥4s | 连续健康发送 + 接收端反馈达标后码率 +10% | t≈4.05s 升到 1650 kbps；8s 会话继续升到 1815 kbps | PASS |
| B8 | 两平台 | QoS 降档/拥塞恢复 | 限速/丢包/代理延迟制造拥塞 | 连续拥塞 2 次先降码率 -20%，到底后降帧率；恢复需连续健康 | 仅单测覆盖；本地回环无拥塞未实测 | BLOCKED（缺弱网环境） |
| B9 | 两平台 | 首关键帧前丢帧与按需关键帧 | 中途接入/丢首关键帧 | 丢弃首关键帧前 delta 帧并限频发送 `request_keyframe` | 单测覆盖；端到端观测 `dropped_before_keyframe=0`（本地无丢包） | PARTIAL |
| B10 | 两平台 | 会话摘要与审计字段 | `serve/watch --report <file>` | 输出完整 AgentSummary / ClientSummary JSON | 报告字段完整（帧数/字节/输入计数/QoS/warnings/close_reason） | PASS（仅本地 JSON，无持久化审计） |
| B11 | 两平台 | 交互配对确认（非 `--approve`） | `serve` 不带 `--approve`，`watch` 接入 | 被控端提示客户端名称，拒绝时返回 `reject` | 代码路径存在；本轮自动化主要用 `--approve`，交互分支未逐项记录 | PARTIAL |
| B12 | 两平台 | 中继 TLS/WSS 与鉴权票据 | 跨公网部署 | 密文全程 TLS，配对码不落日志，票据短时有效 | 未实现（PoC 为明文 WS 本机回环） | N/A（未实现） |
| B13 | Windows | 注入/流式 helper/查看器 | — | 与 macOS 同等能力 | 未实现 | N/A |
| B14 | iOS | 客户端解码渲染与手势 | — | AVSampleBufferDisplayLayer 或 FlutterTexture 方案 | 未接入 Flutter/iOS 工程 | N/A |
