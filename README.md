<div align="center">

<img src="assets/logo.png" alt="史莱姆工坊 Logo" width="120" />

# 史莱姆工坊 · SlimeWorks

**一座属于自己的数字内容工坊。**

图片与影音、小说与漫画、备忘录与流水账、游戏与音乐——所有珍视的内容，都值得一个温柔而有序的家。

[![Platform](https://img.shields.io/badge/平台-macOS%20·%20Windows%20·%20iOS%20·%20Linux%20节点-blue?style=flat-square)](#平台支持)
[![Version](https://img.shields.io/badge/版本-v1.0.0-orange?style=flat-square)](https://github.com/GleamSlime/SlimeWorks/releases)
[![Status](https://img.shields.io/badge/状态-持续迭代中-brightgreen?style=flat-square)](#已落地能力)

</div>

---

## ✨ 项目简介

史莱姆工坊（SlimeWorks）是一款**跨平台个人数字内容管理应用**，Flutter 负责界面与交互，Rust 负责数据存储、扫描、媒体处理、节点服务与设备能力，让图片影音、小说、备忘录、漫画、游戏与音乐在同一处安家。

它以「节点」为骨架，让多台设备彼此发现、互相服务：桌面端可以一键开启本机节点，NAS 或服务器可以常驻无头节点 `slime_node`，手机与远程设备则通过节点访问同一套数据。远程模式下，没有节点侧实现的本机能力会隐藏入口，不会静默回退本机数据。

内容形态之外，AI 翻译与语音识别、自适应压缩、局域网互传、米家与电力统计、自动更新与 iOS OTA 热修复等能力，把它们串联为一个有机整体。

## 🧩 功能模块

### 🖼️ 媒体库 — 图片、视频与音频的收藏馆

- 一键扫描本地目录，自动识别图片、视频与音频，以瀑布流或网格温柔呈现；
- 缩略图清晰度五档可调，并发、缓存上限与预览尺寸也能按设备调整；
- **智能文件夹**按文件名规则自动归集内容，收藏、封面与多选管理一应俱全；
- 多设备联合浏览：本机与远程节点的内容集合在同一界面汇合，大图与视频即点即看；
- 视频续播、隐私模式与伪装封面，让私人收藏保持从容。

[→ 模块文档](docs/media_library.md)

### 📚 书库与阅读器 — 让长文安静下来

- 支持 **TXT、EPUB、DOCX、PDF** 四种格式，TXT 编码自动识别，大部头也能流畅打开；
- 文件夹分组、标签整理、排序与阅读进度无缝续读；
- 书名实时过滤与**全文内容搜索**，本地与远程书库都能快速命中；
- 沉浸式阅读器：字号、行距、背景随心调节，目录与书签直达，支持分页、双栏与仿真翻页；
- 划词高亮、想法批注与段落重译，所有批注可随时回看定位；
- **AI 翻译**：接入 Ollama 模型，选好语言方向后逐段流式翻译，失败段落可单独或批量重试。

[→ 模块文档](docs/novel_library.md)

### 📝 备忘录 — 随手写下的 Markdown 书架

- 文件夹树与搜索，文档支持编辑、渲染与 Markdown 源码三种视图，自动保存并提示冲突；
- 图片可直接粘贴上传，任意文件作为附件分片上传与下载，节点侧统一存储；
- **加密文件夹**：可递归加密正文、图片与附件，每次重启 App 或节点后需重新解锁；
- **邮件备份**：支持每日定时或手动备份，按变化发送或固定发送，经 SMTP 分卷发送加密归档（ZIP + AES-256），并附带只读恢复脚本；
- 本机与远程节点共用同一套文档、附件与备份配置。

[→ 邮件备份 PRD](docs/PRD/2026-12-14-备忘录邮件备份-prd.md)

### 🎮 游戏库 — 每一小时游玩都被记住

- 手动录入、拖拽或整目录批量导入，封面与介绍自动从 Steam、VNDB、Bangumi 等资料源补全；
- 启动即计时：游玩时长、会话记录、进度备注全程自动留存，也支持手动补录；
- 分类管理与统计面板，今日玩了什么、玩多久，一目了然；
- 支持备份导出与导入，游戏记忆随身携带。

[→ 模块文档](docs/game_library.md)

### 📖 Manga 漫画 — 完整的阅读与下载闭环

- 账号登录后浏览首页推荐与随机推荐、排行榜、搜索、详情、收藏与评论；
- 搜索历史、排序与屏蔽词管理，让找书更心无旁骛；
- 阅读器沉浸模式与**下载管理器**，离线追番、观看记录自动留存；
- 直连、多条分流、自定义 CDN IP、反代与局域网中转通道，支持并行测速、代理与图片服务器切换。

[→ 模块文档](docs/manga.md)

### 🎵 音乐播放器 — 黑胶转动的听觉角落

- 本地路径映射、播放列表与收藏，黑胶唱片动效、波形进度条与沉浸式全屏播放；
- **十段均衡器**与自定义预设，调出属于你的声音形状；
- 内嵌封面自动提取，CUE 分轨无损呈现整张专辑，播放进度自动记忆；
- 集成**语音识别字幕**：优先调用内网识别服务，可回退本地 sherpa-onnx / SenseVoice 引擎，单曲或批量生成 CUE 时间轴与字幕；支持内网 NMT 翻译为中文或双语 `.zh.srt`。

[→ 模块文档](docs/music_player.md)

### 💰 流水账 — 每天的对账单自己走进账本

- 手动记一笔快如呼吸，账户、类别、商户、备注一应俱全；
- **邮件自动入账**：绑定收信邮箱后定时取回账单邮件（内置招商银行每日账单模板，也可自定义 IMAP/POP3 规则），解析正文成一条条流水；
- 解析结果先进**待确认队列**，带着发件人与标题的溯源供你逐笔核对，确认后才计入统计；也可一键切为自动入账；
- 同一封邮件重复投递不会记重账，同日同商户同金额的手补记录会被温和提醒；
- 日趋势、月度趋势、类别环图与商户榜全部自绘，窄屏同样从容；
- 支持 CSV / JSON 导出与 CSV 导入；连接强制 TLS，邮箱口令只进**系统安全存储**（macOS/iOS 钥匙串、Windows 凭据），绝不落库、绝不进日志；
- 移动端可通过远程节点完成取信与记账，流程与本机一致。

[→ 模块文档](docs/ledger.md)

### 🔗 节点服务器与无头节点 — 多设备内容的分布式底座

- 桌面端一键开启本机节点，手机与远程设备即刻接入，内容跨端同屏；
- **无头节点 `slime_node`**：面向 NAS / 服务器，独立初始化日志、FFmpeg 与各业务模块，不依赖 Flutter；
- **授权码机制**把守每一扇远程的门，非回环监听必须配置授权码（推荐环境变量 `SLIME_NODE_AUTH`）；
- 故障节点自动熔断跳过，手动重试即刻恢复；实时流量统计让每一条跨端请求清晰可见；
- 节点自带自更新：配合同目录 `slime_node_updater` 完成下载、校验、替换与重启；
- 媒体、书库、游戏、音乐、流水账、备忘录、米家、电力、定位、压缩、日志等能力均有节点侧 action；远程模式无法承载的入口会隐藏，**绝不静默回退本机**。

[→ 设置文档](docs/settings.md) · [→ 节点安全说明](docs/node_server_security.md)

### 🛠️ 实用工具箱

| 工具 | 能力 |
|------|------|
| **自适应压缩** | 按目录扫描音视频，依据规则选择压缩档位与源文件策略，由 FFmpeg 执行；支持任务队列、并发、进度、取消、失败重试与重启恢复，任务可在本机或远程节点运行，桌面端提供任务页与悬浮进度，iOS 可查看只读状态 |
| **解压专家** | 常见压缩格式批量并行解压，进度可视、随时取消，密码统一管理（桌面端） |
| **NCM 解密** | 网易云加密歌曲批量还原，成功与失败清晰回报（桌面端） |
| **日志中心** | Sentry 兼容日志上报、检索、统计与导出；本机应用日志与远程设备日志汇聚一处（桌面端），移动端可在设置中查看本设备诊断日志 |
| **阿里云 DDNS** | 监控公网 IP，变化后自动更新阿里云解析记录，支持多域名与更新日志 |
| **电力统计** | 绑定电表账号后定时抓取余额、用电量与费用趋势，支持手动刷新、轮询开关与日志 |
| **米家** | 小米云扫码或账号登录，查看插座设备与开关控制，采集功率、今日/累计电量，提供小时/日/月/年统计与对比，并支持 iOS / macOS 小组件 |
| **设备唤醒** | Wake-on-LAN 远程唤醒主机，支持本机直发、节点中继与自动判定，可配置上线检测节点 |
| **虚拟定位** | 通过节点或本机上的 iOS 设备工具连接 iPhone，检测/安装组件、准备设备并设置模拟位置，支持快捷收藏、历史记录与还原真实位置 |
| **局域网互传** | 同网设备自动发现，文件与文本即选即发，支持信任管理与视频内嵌播放，全程无需第三方服务器（macOS / Windows / iOS） |

[→ 互传文档](docs/lan_transfer.md) · [→ 设置文档](docs/settings.md) · [→ 自适应压缩 PRD](docs/PRD/2026-12-15-自适应压缩-prd.md)

> 工具箱页面与解压、NCM、日志等本机工具仅桌面端提供；远程节点模式下，工具页只保留具备节点侧实现的入口。

### 📊 概览仪表盘

启动即见工坊的实时脉搏：处理器、内存、上下行流量、节点请求等指标逐项呈现，还可自由增删与排序**组件库**中的卡片——时钟、天气、气温、本月收支、电力余额、米家设备、游戏库、书库等常用入口一键直达。

[→ 模块文档](docs/overview.md)

### ⚙️ 体验细节

- **主题系统**：跟随系统 / 亮 / 暗三态，琥珀、海蓝、森绿、雾紫四套强调色预设，字号缩放与实时预览；
- **响应式布局**：宽屏是侧边栏的从容，窄屏是底部导航的轻巧；桌面窗口收窄到 600 及以下自动切换移动端布局；
- **自动更新**：macOS 与 Windows 支持应用内下载、校验并自动安装重启；iOS 整包更新跳转蒲公英，同时支持 iOS arm64 **OTA 热修复**（补丁下载后在下次冷启动生效）；
- **系统托盘与窗口记忆**：桌面端最小化到托盘、单实例与窗口位置/尺寸记忆；
- **桌面与主屏小组件**：iOS / macOS WidgetKit 小组件展示电力统计与米家总览/单设备数据。

## 💻 平台支持

| 平台 | 状态 | 说明 |
|------|:----:|------|
| macOS | ✅ 桌面客户端 | GitHub Release 下载 DMG；支持应用内自动更新、系统托盘、桌面工具与本机节点 |
| Windows | ✅ 桌面客户端 | GitHub Release 下载 Inno Setup 安装包；支持应用内自动更新、单实例托盘与本机节点 |
| iOS | ✅ 移动客户端 | 蒲公英分发（[pgyer.com/SlimeWork](https://www.pgyer.com/SlimeWork)）；支持连远程节点、移动端内容与工具，以及 iOS arm64 OTA 热修复 |
| Linux | ✅ 无头节点 | CI 构建 `slime_node` / `slime_node_updater`（x86_64）并随 Release 发布；桌面客户端暂未提供官方安装包 |
| Android | ❌ 不再支持 | 工程与 CI 打包入口已移除，不提供安装包或 OTA 热修复 |

**能力边界**：解压专家、NCM 解密、日志中心、米家/电力/定位/压缩等本机桌面能力在 iOS 上隐藏或仅作远程只读；iOS 不提供本地 FFmpeg 视频缩略图。远程节点模式下，`/lan-transfer`、`/ncm-decrypt`、实验室等没有节点侧实现的入口会自动隐藏。

## 📥 获取与安装

1. 前往 [Releases](https://github.com/GleamSlime/SlimeWorks/releases) 下载对应平台的安装包（macOS DMG、Windows EXE，以及无头节点压缩包）；
2. iOS 用户可经由 [蒲公英](https://www.pgyer.com/SlimeWork) 分发安装，最新版支持整包更新与 OTA 热修复；
3. 首次启动后，在「设置」中挑选主题与强调色，按需开启本机节点，解锁多设备协同；
4. 部署无头节点时，建议通过环境变量传入授权码，并把 `slime_node_updater` 放在 `slime_node` 同目录：

```bash
SLIME_NODE_AUTH='<你的授权码>' ./slime_node \
  --data-dir /var/lib/slimeworks \
  --host 0.0.0.0 \
  --port 17888 \
  --auto-update
```

> 非回环地址监听必须配置授权码，否则节点会拒绝启动；证书、数据目录与日志请放在合适权限的路径下，详见 [节点安全说明](docs/node_server_security.md)。

## 🚀 快速开始

**环境要求**（以 CI 与 `.dart_tool/version` 为准）：

- Flutter `3.50.1` / Dart `3.14.0`（`flutter_rust_bridge` `2.11.1`）
- Rust `1.92.0`（需 `libclang` 供 bindgen 使用）
- macOS / iOS 需 Xcode 与 CocoaPods；Windows 需 Visual Studio 构建工具
- 媒体扫描、缩略图与自适应压缩依赖 `ffmpeg` / `ffprobe`

```bash
# 依赖与代码生成
flutter pub get
flutter_rust_bridge_codegen generate
flutter pub run build_runner build --delete-conflicting-outputs
dart run tool/stroke_icons/generate.dart

# 静态检查与测试
flutter analyze
flutter test --no-pub
cd rust && cargo test --workspace && cd ..

# 开发运行（示例：macOS）
flutter run -d macos

# 构建无头节点
cd rust && cargo build --release --bin slime_node --bin slime_node_updater && cd ..

# 守卫与节点行为回归
bash scripts/guardrails.sh static
bash scripts/full_regression.sh
```

正式打包与发布以 GitHub Actions 为准：桌面端由 `fastforge` 打包（macOS DMG / Windows EXE），CI 同时产出无头节点包与 iOS 蒲公英安装包。本机 SDK 切换、镜像环境、签名与打包细节见 [docs/dev-environment.md](docs/dev-environment.md) 与 [RELEASE_GUIDE.md](RELEASE_GUIDE.md)。

### 目录指引

```
lib/pages/                 页面模块（_screen.dart 结尾，按业务分目录）
lib/core/services/         业务服务与节点客户端（GetIt 单例）
lib/view_models/           GetX ViewModel
lib/core/routes/           GoRouter 路由、侧栏与权限/远程访问策略
rust/src/                  主 crate：FFI API、node_server 与 slime_node 入口
rust/<crate>/              媒体、书库、备忘录、压缩、节点与设备等业务 crate
packages/slime_rust/       flutter_rust_bridge 生成绑定
widgets/                   iOS / macOS 小组件 Swift Package
docs/                      模块文档、PRD、开发环境与节点安全说明
scripts/                   guardrails、全量回归与发版脚本
.github/workflows/         CI 测试、构建与发布流水线
```

## 📖 文档导航

完整的使用与设计说明收录于 [docs/](docs/README.md)：

| 文档 | 主题 |
|------|------|
| [docs/README.md](docs/README.md) | 文档总索引与架构速查 |
| [docs/overview.md](docs/overview.md) | 概览仪表盘 |
| [docs/media_library.md](docs/media_library.md) | 媒体库 |
| [docs/novel_library.md](docs/novel_library.md) | 书库与阅读 |
| [docs/game_library.md](docs/game_library.md) | 游戏库 |
| [docs/manga.md](docs/manga.md) | Manga 漫画 |
| [docs/music_player.md](docs/music_player.md) | 音乐播放器 |
| [docs/ledger.md](docs/ledger.md) | 流水账 |
| [docs/lan_transfer.md](docs/lan_transfer.md) | 局域网互传 |
| [docs/settings.md](docs/settings.md) | 设置项详解 |
| [docs/node_server_security.md](docs/node_server_security.md) | 节点服务器安全 |
| [docs/PRD/](docs/PRD/) | 活动需求 PRD 与验收记录 |
| [docs/dev-environment.md](docs/dev-environment.md) | 开发环境、构建命令与回归脚本 |
| [RELEASE_GUIDE.md](RELEASE_GUIDE.md) | 打包、签名、CI 发版与 iOS OTA |
| [docs/issues.md](docs/issues.md) | Issue 台账与提交约定 |
| [docs/ui_labs.md](docs/ui_labs.md) | 桌面端界面实验室 |

## 🗺️ 已落地能力

- [x] 内容模块：媒体库、书库与阅读器、备忘录、游戏库、Manga 漫画、音乐播放器、流水账
- [x] 设备与家庭：节点服务器 / 无头节点、米家插座、电力统计、阿里云 DDNS、设备唤醒、虚拟定位
- [x] 工具与效率：自适应压缩、解压专家、NCM 解密、日志中心、备忘录邮件备份、局域网互传
- [x] AI 能力：小说翻译、音频语音识别字幕与 NMT 翻译
- [x] 体验：macOS/Windows 应用内自动更新、iOS OTA 热修复、系统托盘与窗口记忆、iOS/macOS 小组件

## 💜 关于

史莱姆工坊由 [GleamSlime](https://github.com/GleamSlime) 独立设计与开发，
源于一个朴素愿望：**让散落各设备的数字生活，回到同一张温暖的桌面上。**

如果它帮到了你，欢迎点个 ⭐ 或提交 Issue 分享你的用法。
