# 阶段 A 窗口捕获 PoC 验证报告

> 复制本模板到本地验证目录或作为 issue 评论填写；不要把 `.h264`、截图等大文件提交进仓库。
> 字段与 `CaptureReport`（`<output>.stats.json`）一一对应，可从 stats 文件直接抄录关键项。

## 1. 基本信息

| 项 | 值 |
|---|---|
| 验证日期 | YYYY-MM-DD |
| 验证人 | |
| 平台 | Windows / macOS |
| 操作系统版本 / Build | |
| CPU / GPU / 驱动 | |
| 显示器配置与缩放 | |
| 工具版本（`window-agent-poc --version`，macOS 含 `window_capture_helper --version`） | |
| 关联 issue / PR | |
| 测试命令 | 例：`window-agent-poc capture --title "..." --duration 5 --fps 30 --bitrate 3000 --output out.h264` |
| 证据目录（本地路径） | 例：`out/20261218-win/` |

## 2. 验证结果总览

| 分类 | 通过 | 失败 | 阻塞 | 备注 |
|---|---|---|---|---|
| 通用功能与回放（G1–G11） | | | | |
| 遮挡（O1–O5） | | | | |
| 最小化（M1–M3） | | | | |
| DRM / 受保护内容（D1–D3） | | | | |
| 多显示器 / DPI（P1–P6） | | | | |
| 编码器矩阵（W-E*/M-E*） | | | | |
| 平台专项（X1–X9） | | | | |

## 3. 单次捕获核心指标

| 指标（stats 字段） | 目标值 | 实测值 | 说明 |
|---|---|---|---|
| 窗口（`window`：id/pid/title/尺寸/是否最小化/是否在屏） | | | |
| 输出格式（`output_format`） | `annex-b-h264` | | |
| 编码器实现（`encoder.implementation`） | 硬件优先 | | |
| `encoder.hardware` / `encoder.software_fallback` | `true` / `false` | | 软件回退时必须记录 `fallback_reason` 与告警文案 |
| `encoder.fallback_reason` / `encoder.note` | | | |
| 目标/实际帧率（`target_fps` / `actual_fps`） | | | |
| 目标/实际码率 kbps（`target_bitrate_kbps` / `actual_bitrate_kbps`） | | | |
| 请求/实际时长 ms（`duration_requested_ms` / `duration_actual_ms`） | | | |
| 帧数（`frames_captured` / `frames_encoded`） | 三者一致或说明原因 | | |
| 丢帧（`frames_dropped`） | 0 或说明来源（Windows 队列满 / macOS 编码背压/挂起；SCK 内部丢帧不可观测） | | |
| 关键帧数（`keyframes`） | 与 GOP 设置相符 | | |
| 写出字节数（`bytes_written`） | 与文件大小一致 | | |
| 捕获队列时延 `capture_queue_ms`（samples / P50 / P95 / max） | | | |
| 编码时延 `encode_ms`（samples / P50 / P95 / max） | | | |
| 写盘时延 `output_write_ms`（samples / P50 / P95 / max） | | | |
| 端到端时延 `end_to_end_ms`（samples / P50 / P95 / max） | | | 本机捕获→文件落盘，不含传输/解码/渲染 |
| `status` | `ok` | | `no_frames` / `encode_empty` 需填原因 |
| `warnings` | 空或逐条列出 | | 软件回退必须出现在这里和 CLI `WARNING:` |
| `notes` | 逐条列出（权限/边框/缩放/空闲帧/丢帧口径等） | | |

播放校验：

- `ffprobe -f h264 -count_frames -show_streams <output>` 结果（codec/profile/width/height/解码帧数）：
- 人工播放结果（ffplay / VLC，是否流畅、有无花屏/绿屏/颜色异常）：

## 4. 场景明细

> 按 [VALIDATION_MATRIX.md](VALIDATION_MATRIX.md) 的编号逐项填写；每项不少于：操作、预期、实际、证据文件、PASS/FAIL/BLOCKED。

### 4.1 遮挡

| 编号 | 操作 | 预期 | 实际 | 证据 | 结果 |
|---|---|---|---|---|---|
| O1/O3 完全遮挡 | | 仍捕获目标窗口内容 | | | |
| O2/O4 部分遮挡/弹窗/跨 Space | | 子窗口/跨 Space 行为明确 | | | |
| O5 透明/圆角/阴影 | | 记录背景像素表现 | | | |

### 4.2 最小化

| 编号 | 操作 | 预期 | 实际 | 证据 | 结果 |
|---|---|---|---|---|---|
| M1/M2 最小化捕获 | | 无帧/`no_frames`，不崩溃 | | | |
| M3 最小化后恢复 | | 恢复后可出帧（记录是否需重启捕获） | | | |

### 4.3 DRM / 受保护内容

| 编号 | 操作 | 预期 | 实际 | 证据 | 结果 |
|---|---|---|---|---|---|
| D1/D2 受保护窗口 | | 黑屏/无帧/blank 告警，不绕过 | | | |
| D3 浏览器 DRM 视频 | | 记录视频区域与窗口其余区域 | | | |

### 4.4 多显示器 / DPI

| 编号 | 操作 | 预期 | 实际 | 证据 | 结果 |
|---|---|---|---|---|---|
| P1/P4 100% 与 Retina | | 尺寸换算符合平台规则 | | | |
| P2/P5 不同缩放/跨屏拖动 | | 画面清晰无拉伸；跨屏行为记录 | | | |
| P3/P6 负坐标/多屏 | | 无裁剪错位/不混入其他屏 | | | |

### 4.5 编码器矩阵

| 编号 | 编码器/环境 | 实测 encoder | hardware | software_fallback | 告警 | 实际码率 | P50/P95 端到端 ms | 可播放 | 结果 |
|---|---|---|---|---|---|---|---|---|---|
| W-E1 / M-E1 | 主硬件编码器 | | | | | | | | |
| W-E2 / M-E2 | 第二硬件编码器/Intel | | | | | | | | |
| W-E4 / M-E3 | 无硬件/软件回退 | | | | 必须显式 | | | | |
| W-E5 / M-E5 | 1080p 2Mbps vs 5Mbps | | | | | | | | |
| W-E6 / M-E6 | 720p 60fps | | | | | | | | |

### 4.6 平台专项

| 编号 | 操作 | 预期 | 实际 | 证据 | 结果 |
|---|---|---|---|---|---|
| X1–X4 Windows 光标/边框/resize/特殊窗口 | | | | | |
| X5–X7 macOS 权限/请求流程/光标阴影 | | | | | |
| X8–X9 空闲帧/60s 稳定性 | | | | | |

## 5. 问题与限制

| 问题 | 严重度 | 复现步骤 | 现象/日志 | 关联 issue | 处理建议 |
|---|---|---|---|---|---|
| | | | | | |

已知设计限制（验证时确认是否可接受）：

- Annex-B 裸流无容器时间戳，播放器按码流帧率播放；
- Windows 窗口 resize 后需重启捕获；
- macOS `is_minimized` 恒为 false，SCK 内部丢帧不可观测；
- Linux mock 使用 I_PCM，不控码率，仅用于管线/回放验证；
- 本 Linux 开发环境无法编译或运行 Windows/macOS 后端（需在真机构建后补填本报告）。

## 6. 结论

- 是否满足阶段 A 目标（本机单窗口捕获 + 硬件 H.264 + 本地可播放 + 统计完整）：
- 硬件编码器与软件回退是否按预期显式区分：
- 是否建议进入阶段 B（远程传输/输入注入）及前置条件：
- 未验证项 / 后续计划：
