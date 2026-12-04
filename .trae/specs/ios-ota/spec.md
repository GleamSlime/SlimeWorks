# SlimeWorks iOS OTA 热更新 - 产品需求文档

## Overview
- **Summary**: 基于 `flutter_patcher 1.1.3` 为 iOS 增加签名 Dart/资源补丁能力，覆盖宿主构建、补丁发布、客户端询问下载、下次冷启动生效、崩溃回滚和关于页状态展示。
- **Purpose**: 对不涉及 Rust/FFI、原生代码、原生插件和 Flutter SDK 的修复，缩短线上交付周期，不必每次等待完整 IPA 重新分发。
- **Target Users**: iOS 终端用户；负责发版与热修复的项目维护者。

## Goals
- 每个 CI iOS 正式包都有唯一数字构建号、可定位的加密/受控 baseline 和可验证的补丁公钥。
- 客户端只查询、下载和安装与当前宿主精确匹配且受信任的补丁；用户明确确认后才下载。
- 补丁在下次冷启动生效，不打断当前操作；启动失败可自动回滚。
- 维护者可从指定代码版本为指定构建号生成、签名、发布和撤回补丁。
- 与现有 GitHub Release 整包更新并存，避免重复打扰和版本比较回归。

## Non-Goals
- 本次不接入 Android；待 Android 构建链恢复后另行实施。
- 不热更 Rust、FRB 生成代码、`rust_builder`、iOS 原生工程、插件、Cargo 依赖或 Flutter SDK。
- 不实现强制更新、静默下载、热更后立即重启、补丁灰度/分群、差量资源包或自建节点 OTA。
- 不把 OTA 扩展到远程节点协议；补丁分发不依赖节点，也不要求新增 `node_server` action。
- 不替代 App Store/蒲公英整包分发，不绕过目标分发渠道规则。

## Background & Context
- 文章介绍的 `flutter_patcher` 当前版本为 1.1.3，支持 Flutter 3.47.0–3.50.1；本项目固定 3.50.0，满足要求。
- 普通 `flutter build` 产物中 `FlutterPatcher.isAvailable == false`，只有经 `dart run flutter_patcher build ios` 注入的宿主才能加载补丁。
- 项目已有 macOS/Windows 整包自动更新、iOS 蒲公英跳转和 GitHub Release；iOS CI 位于 `.github/workflows/release.yml`，使用手动签名与自定义 `ExportOptions.plist`。
- 项目的 Rust 业务通过 FFI 暴露。工具会固定包含 `dart:ffi` 的包及其依赖，禁止补丁在解释器中执行 FFI；因此需要把 FRB 生成代码与普通 Dart/UI 代码隔离，并用发布守卫阻止 Rust/原生变化进入补丁。
- 用户已选择：iOS 先行；全部使用 GitHub；发现补丁后询问，用户确认再下载。
- GitHub Pages 域名为 `https://works.gleamslime.com/`，Release 与 Pages 均为公开读。GitHub Draft Release 资产仅有权限的仓库成员/CI 可读取，适合保存含源码与构建输入的 baseline，无需新增对象存储凭据。
- 当前仓库为 public。签名私钥、`.env`、证书和描述文件不得提交；补丁公钥可以提交。

## Functional Requirements
- **FR-1 宿主初始化**: App 在 `runApp` 前初始化补丁崩溃保护；普通开发构建不因此发起网络请求或改变现有启动流程。
- **FR-2 能力识别**: 仅 iOS OTA 宿主显示热更新状态与操作；非 iOS、普通 iOS 构建、不支持或不可用时不显示无效入口，不发送 OTA 请求。
- **FR-3 检查与优先级**: 启动检查和关于页手动检查复用统一 OTA 服务。发现新整包时优先展示整包；无整包更新或用户关闭整包提示后再检查 OTA，避免叠加弹窗。
- **FR-4 用户确认下载**: 检测到可安装补丁后展示版本/大小/说明（若发布元数据提供）和“下载并安装”“稍后”操作；用户确认前不下载补丁 payload，不自动安装。
- **FR-5 进度与结果**: 下载、校验、安装阶段显示可理解的进度；成功后明确提示“下次启动生效”；失败保留重试入口，不影响当前应用继续使用。
- **FR-6 冷启动与回滚**: 补丁仅在下一次冷启动加载；显示当前运行补丁版本/启动诊断（可得时）。提供“恢复完整应用/撤回本机补丁”的二次确认操作。连续启动失败或未通过工具的 Dart 错误保护时，由工具自动禁用问题补丁。
- **FR-7 构建号绑定**: iOS 宿主 `CFBundleVersion` 使用 GitHub `run_number` 对应的纯数字构建号，写入 `CiBuildInfo.buildCode`；tag 继续保留 `版本+日期.commit`。补丁只适用于其目标构建号。
- **FR-8 受控 baseline**: 每次 iOS OTA 宿主构建生成并校验 baseline，上传到固定的 GitHub Draft Release；资产名包含构建号与指纹/版本，禁止覆盖同名对象。发布工作流能按构建号下载并校验对应 baseline。
- **FR-9 签名与密钥**: 使用 Ed25519 补丁密钥；公钥提交到 `flutter_patcher.yaml`，私钥只通过 GitHub Secret `FLUTTER_PATCHER_KEYS` 注入发布环境。私钥导出/备份由维护者离线完成，禁止入库或写入日志。
- **FR-10 补丁发布**: 提供可重复执行的脚本/工作流，从指定发布源码与构建号生成补丁，执行安全守卫、签名、序列号发布和部署到 GitHub Pages；发布后回读 URL 与文件哈希验证。
- **FR-11 撤回**: 支持向同一宿主文件名发布 withdrawal；客户端检查到 withdrawal 后按既有 API 语义处理。撤回不删除其他构建号的补丁或历史记录。
- **FR-12 发布守卫**: 补丁前比较目标发布源码与当前源码，若 Rust/FRB 契约、iOS 原生、插件依赖、Flutter 版本、敏感资源或资源删除等不受支持变化存在，则停止并提示发整包，而不是生成“看似成功”的无效补丁。
- **FR-13 文档与运维**: 在现有发布文档中补充密钥一次性初始化、CI Secret、baseline 保留、标准发补丁/撤回步骤、回滚、常见故障和“哪些改动必须整包”。

## Non-Functional Requirements
- **NFR-1 安全**: 仅使用 HTTPS 补丁地址；客户端验证工具签名、构建号、指纹、哈希与序列号。日志和 Release 正文不得包含私钥、`.env`、Token 或签名资料。
- **NFR-2 可靠性**: OTA 检查失败不得阻塞应用启动、Rust 初始化或页面使用；不得因 OTA 异常导致重复弹窗/无限重试。
- **NFR-3 可维护性**: 业务 UI 不直接依赖补丁 CLI；平台判断、状态、错误转换和可测试的检查协调逻辑集中在服务层。
- **NFR-4 兼容性**: 不改变现有 macOS/Windows/Android 更新行为和节点模式行为；远程节点模式下 OTA 仍直接从公共 GitHub 分发，不泄露节点数据。
- **NFR-5 可验证性**: 核心解析、平台门控、更新优先级、状态转换与发布守卫有自动化测试；iOS 宿主构建和真实设备冷启动/回滚需记录实际证据，不能以静态分析代替。
- **NFR-6 构建卫生**: `.flutter_patcher/`、密钥、baseline、补丁产物、临时签名文件和下载缓存不得误提交；生成代码仍由 FRB 生成，不手工修改。

## Constraints
- **Technical**: Flutter 3.50.0 / Dart 3.14.0；iOS 13+（项目实际部署目标为 15.0）；工具要求 macOS Apple Silicon 构建 iOS 宿主，发布 CI 使用 `macos-26`/现有 Xcode 26 环境。
- **Technical**: 同一补丁必须与宿主使用完全一致的 Flutter SDK、Dart/依赖锁定状态、编译 defines 和资源输入；不能跨构建号或 Flutter 版本使用。
- **Technical**: 补丁不能删除资源，不能修改固定包；含 `dart:ffi` 的包会被固定。将 FRB 输出移到独立包只能解决普通业务代码的静态边界，不能把 Rust 行为变化伪装成可热更。
- **Business**: 公开仓库中的 Pages/Release 资产可能被任何人下载；因此 baseline 必须放 Draft Release，不得放 public Release 或 Pages。
- **Dependencies**: `flutter_patcher 1.1.3`、`dynamic_modules`（由工具传递引入）、GitHub CLI/REST、现有 Apple 证书/描述文件、GitHub Pages 部署权限。
- **Process**: 按仓库规则先提交再运行 `scripts/precommit_gate.sh`，全量测试和打包门通过后才可推送；不提交用户已有的未跟踪 `draft_*` 目录和临时 Cargo 输出。

## Assumptions
- 维护者拥有 GitHub 仓库 Actions/Secrets/Release/Pages 管理权限及现有 iOS 分发证书；可完成一次真实 iPhone 或模拟器验证（若工具仅支持真机架构，则使用真机）。
- GitHub-hosted macOS runner 能下载工具所需的托管引擎/编译器产物；若网络或磁盘受限，需要维护者提供自托管 Apple Silicon runner。
- Draft Release 可作为长期 baseline 存储；GitHub Release 单资产与总量限制满足当前 baseline 体积。若接近限制，改为加密 Release 资产或私有对象存储，并重新评审。
- 补丁说明不是 `flutter_patcher` 协议的必需字段；首版不承诺从补丁包读取变更日志，UI 可显示通用说明或由发布工作流提供同构建号元数据。
- 现有 `run_number` 单调递增，可作为 iOS `CFBundleVersion`；不同工作流重跑同一 run 时保持相同构建号，因此同构建号宿主必须内容一致，重跑不得覆盖已发布 baseline。

## Acceptance Criteria

### AC-1: 平台与普通构建门控
- **Type**: `rule`
- **Given**: 非 iOS 平台、Debug 普通运行或未经 `flutter_patcher build` 的 iOS 包
- **When**: 启动或进入关于页
- **Then**: 不发送 OTA 网络请求，不显示可执行的补丁下载入口，不影响原有整包更新
- **Pass Condition**: 自动化测试证明门控；普通构建上 `isAvailable == false` 时无请求/无下载；现有更新测试不回归
- **Evidence**: `flutter test` 相关用例、普通 iOS/模拟运行日志或服务适配层测试、关于页截图（可行时）

### AC-2: 检查优先级与非阻塞启动
- **Type**: `rule`
- **Given**: 整包 Release 与 OTA 补丁同时可用，或 GitHub/OTA 网络失败
- **When**: 启动自动检查或用户手动检查
- **Then**: 有新整包时只显示整包提示；整包不可用/无更新时才检查 OTA；OTA 失败不阻塞 Rust 初始化和页面操作，不连续弹窗
- **Pass Condition**: 优先级、单次并发、失败静默与手动重试均有测试；桌面/节点模式无行为变化
- **Evidence**: 服务/协调器单测、现有更新测试、启动日志

### AC-3: 用户确认后下载安装
- **Type**: `rule`
- **Given**: 当前构建号存在更新的有效补丁
- **When**: 用户在提示中选择“稍后”或“下载并安装”
- **Then**: “稍后”不下载 payload；确认后才调用下载/安装并展示进度；成功提示下次冷启动生效，失败显示原因且可重试，当前会话不重启
- **Pass Condition**: 使用可注入的 fake patcher 覆盖全部状态；真实签名包至少完成一次确认下载与安装
- **Evidence**: 状态机测试、真实设备/模拟器操作记录、插件返回结果日志

### AC-4: 冷启动生效、诊断与手动恢复
- **Type**: `rule`
- **Given**: 补丁已安装
- **When**: 应用完全终止并重新冷启动，或用户在关于页确认恢复
- **Then**: 补丁在下次冷启动加载；关于页显示运行/安装状态与可得诊断；手动恢复需二次确认，成功后下次冷启动回到内置版本
- **Pass Condition**: 至少一次冷启动前后状态证据；rollback 调用与 UI 确认测试通过；不提供无确认的破坏性操作
- **Evidence**: 设备日志/截图、插件诊断输出、rollback 服务测试

### AC-5: 自动崩溃保护
- **Type**: `rule`
- **Given**: 问题补丁在启动验证窗口内连续失败或触发工具定义的致命 Dart 错误
- **When**: 再次冷启动
- **Then**: 工具按既有策略禁用/回滚问题补丁，应用能回到可用版本；诊断可在关于页/日志中查到
- **Pass Condition**: 使用测试补丁或工具模拟方式验证至少一种失败路径；不自行实现削弱工具默认保护的逻辑
- **Evidence**: 测试记录、`lastBootDiagnostic`/日志、恢复后的启动结果

### AC-6: 数字构建号与整包版本比较
- **Type**: `rule`
- **Given**: Release workflow 运行于 `run_number=N`
- **When**: 构建 iOS 宿主并生成关于页构建信息
- **Then**: `CFBundleVersion == N`、`CiBuildInfo.buildCode == N`，tag/Release 仍含 `v<version>+<date>.<sha>`；现有整包更新比较继续使用 `N`
- **Pass Condition**: 构建后读取 Info.plist/IPA 与 `build_info.dart` 一致；`app_update_release_parse_test` 和版本比较测试通过
- **Evidence**: CI 日志、`plutil`/IPA 检查、测试输出

### AC-7: iOS OTA 宿主可构建、签名和安装
- **Type**: `rule`
- **Given**: 配置完整 Apple 证书、描述文件与补丁公钥
- **When**: 手动触发或运行现有 Release workflow 的 iOS job
- **Then**: `flutter_patcher build ios` 完成编译、baseline 归档和 OTA 引擎注入，并复用现有手动签名/描述文件导出可安装 IPA；产物版本与构建号正确
- **Pass Condition**: CI iOS job 成功，IPA 可安装到测试设备，启动不立即崩溃，`isAvailable == true`；若签名证书/设备不可用，本项只能记为 blocked，不能由静态检查替代
- **Evidence**: workflow run URL、IPA 产物与校验日志、设备安装/启动记录

### AC-8: baseline 受控且可恢复
- **Type**: `rule`
- **Given**: 一次 iOS OTA 宿主构建成功
- **When**: 查看发布产物与 baseline 位置，并在干净缓存中为同一构建号执行补丁准备
- **Then**: 两份 schema 5 对象（或工具要求的完整对象）上传到受控 Draft Release；public Release/Pages 不含 baseline；干净环境能按构建号下载、校验并命中同一 release/compile 对象；重复构建不覆盖既有对象
- **Pass Condition**: 资产可见性检查、下载校验和 `doctor --version-code N` 通过；Draft Release 中资产清单完整
- **Evidence**: Release URL/API 可见性与资产摘要、CI 日志、doctor 输出

### AC-9: 签名密钥与敏感信息保护
- **Type**: `rule`
- **Given**: 开发者本地和 CI 执行初始化、构建、发布
- **When**: 检查 Git 历史/暂存内容、日志和发布产物
- **Then**: 仅公钥和配置入库；私钥仅来自 `FLUTTER_PATCHER_KEYS` 或本机安全目录；`.env`、证书、描述文件、baseline 和密钥不入库/不出现在公开日志；已泄露测试密钥必须作废替换
- **Pass Condition**: `git diff --cached`/扫描与 `.gitignore` 检查通过，CI 日志无密钥，发布脚本不打印敏感环境变量
- **Evidence**: 密钥指纹（非私钥）、扫描结果、配置 diff、CI 日志审查

### AC-10: 补丁发布闭环与缓存更新
- **Type**: `rule`
- **Given**: 指定发布构建号的 baseline、相同 Flutter SDK/锁文件/`.env`、合法 Dart 修复和私钥均可用
- **When**: 维护者运行补丁发布工作流/脚本
- **Then**: 生成目标为 `N-ios-arm64.fptc` 的签名补丁，seq 递增，发布到 Pages 指定目录；回读 HTTP 状态、长度和 SHA-256 与发布回执一致，设备随后能检查到
- **Pass Condition**: 测试构建号完成一次真实发布或本地等价端到端发布；公开 URL 无重定向、`Content-Length` 正确、缺失文件返回 404；不覆盖其他构建号文件
- **Evidence**: workflow/脚本输出、receipt、HTTP 响应头与哈希、设备检查结果

### AC-11: 不受支持变更必须被拦截
- **Type**: `rule`
- **Given**: 当前工作区相对目标发布修改了 `rust/`、FRB 绑定、iOS 原生工程、原生插件、Flutter/锁文件中固定包、资源删除或 `.env`
- **When**: 尝试为该发布生成 OTA 补丁
- **Then**: 发布守卫在上传前失败，明确列出需整包发布的路径；不会把 Rust/原生不一致的补丁发给用户
- **Pass Condition**: 对每类关键变化有自动化测试或 dry-run 证据；工具自身的 FFI/native/pinned/resource-delete 规则保持启用
- **Evidence**: 守卫单测、各场景命令输出、`PATCH_*` 检查报告

### AC-12: 撤回与多构建号隔离
- **Type**: `rule`
- **Given**: 构建号 N 的补丁需要停用，同时存在其他构建号补丁
- **When**: 发布 N 的 withdrawal 并让设备重新检查
- **Then**: 仅 N 的同一文件名被更高 seq 的 withdrawal 替换；N 设备按工具语义移除/停用补丁，其他构建号文件不受影响；重新发布普通补丁需更高 seq
- **Pass Condition**: 本地 file store + 静态 HTTPS 测试或真实 Pages 测试验证文件名、seq、HTTP 404/200 与设备状态
- **Evidence**: publish receipt、URL 回读、客户端诊断/恢复结果

### AC-13: 运维文档可执行
- **Type**: `rule`
- **Given**: 未参与实施的维护者需要发补丁或处理故障
- **When**: 按 `RELEASE_GUIDE.md` 操作
- **Then**: 能完成密钥备份/配置、定位发布源码与构建号、发布/撤回、恢复 baseline、判断必须整包的变更，并知道私钥丢失和 Flutter 升级的影响
- **Pass Condition**: 文档中的命令与实际脚本参数一致，至少一次按文档 dry-run/实际执行成功
- **Evidence**: 文档 diff、命令执行记录

### AC-14: 完整质量门
- **Type**: `rule`
- **Given**: 实现完成并提交
- **When**: 运行仓库规定的 `scripts/precommit_gate.sh`
- **Then**: `flutter analyze` 无 error、全量 `flutter test` 不新增失败、桌面打包门通过；本次改动相关测试全部通过；若执行节点相关改动则按规运行全量回归
- **Pass Condition**: 门禁退出码 0（或按基线比较无新增失败且打包通过），提交已回读；不得跳过测试/打包后宣称完成
- **Evidence**: 门禁摘要、提交 sha、必要的基线对比与回归报告

### AC-15: 更新体验与视觉一致性
- **Type**: `rubric`
- **Dimension**: 关于页与更新弹窗的信息层级、反馈清晰度和主题一致性
- **Scale**: 1-5
- **Anchors**: 1 = 出现无意义技术错误、重复弹窗或状态错乱；3 = 功能可用但文案/布局粗糙、移动端出现溢出；5 = 状态明确、操作有确认、错误可理解，沿用现有主题/尺寸规范，桌面与 iOS 均无布局问题
- **Pass Threshold**: >= 4
- **Evidence**: Widget 测试、亮色/暗色与不同尺寸截图或真机检查

### AC-16: 发布流程可审计性
- **Type**: `rubric`
- **Dimension**: 发布记录、失败定位与长期可恢复性
- **Scale**: 1-5
- **Anchors**: 1 = 只有手工步骤且无产物/哈希记录；3 = 有日志和部分回执但构建号/baseline 难以对应；5 = 源码 commit、Flutter/工具版本、构建号、指纹、seq、产物哈希、baseline 位置和操作人/run 均可追溯，失败有明确下一步
- **Pass Threshold**: >= 4
- **Evidence**: CI summary、receipt、Release 资产命名、运维文档与一次完整发布记录

## Open Questions
- [ ] Apple 签名证书是否包含测试设备 UDID，以及能否实际安装 OTA 注入后的 IPA？若不能，真实设备验收需维护者配合。
- [ ] 现有 Draft Release 总量/资产配额是否足够长期保存每个 iOS 版本的 baseline？首次生成后记录实际体积并复核；不足时切换到加密私有资产或 S3/R2。
- [ ] 是否需要在首个版本就提供中文补丁更新说明？当前按“无独立说明元数据，使用通用提示”实施；若需要发布说明，再定义同构建号 JSON 元数据与缓存策略。
