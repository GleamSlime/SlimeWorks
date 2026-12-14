# 电力统计与米家系统小组件 - 需求规格

## Overview

- **Summary**：为 iOS 与 macOS 增加真正的 WidgetKit 系统小组件，分别展示电力统计、米家全部设备总览及可选单设备的重要指标与统计图表。
- **Purpose**：无需打开 App 即可查看余额、用电、电费、设备功率与趋势；复用现有 Rust/节点统计口径，避免端侧重新实现一套业务算法。
- **Target Users**：已配置电力统计或米家，并希望在 iPhone/iPad 主屏、macOS 桌面或通知中心快速查看数据的用户。

## Goals

1. 提供两类电力 Widget（余额/今日用电/今日电费/可用天数，以及近 24 小时用电图表）和两类米家 Widget（全部设备、单设备）。
2. 重要数值与图表均来自现有统计结果或新增的唯一只读 Widget 聚合 action；iOS、macOS 共用数据契约与展示规则。
3. App 在本机/远程节点数据刷新后更新共享快照；Widget 在系统允许的后台刷新预算内可直接读取当前节点。
4. 无登录、无表号、无采样、节点离线、鉴权失败和旧快照均有可区分、不伪造数据的状态。
5. 点击 Widget 打开 App 内对应页面；单设备 Widget 在 iOS 17/macOS 14+ 可通过系统配置选择设备。
6. 主 App、Widget Extension、CI 签名与发布产物形成可验证的完整链路。

## Non-Goals

- 不做 Android、Windows、Linux 系统桌面组件。
- 首版不提供开关、抓取、充值、修改配置等 Widget 内交互；点击只负责打开对应 App 页面，控制仍在 App 内完成。
- 不把完整 Rust 核心、SQLite、FFmpeg 或米家登录流程搬进 Widget。
- 不新增多节点聚合、跨设备电价计算、家庭公摊、预测算法或自定义时间范围。
- 不在 iOS 15–16/macOS 12–13 上实现 SiriKit 设备选择器；这些系统只提供电力与米家总览，不出现无法配置的单设备入口。
- 不将节点授权码明文写入 App Group 共享偏好、JSON、日志或快照。

## Background & Context

### 现有数据

- 电力：`PowerStatsSummary` 提供余额、今日/近 7/30 天用电与费用；`power_stats_get_aggregated(range: "1day")` 返回 24 个小时桶及 `consumption_kwh`、`cost_yuan`、`balance_yuan`、`balance_kwh`。本机走 FFI，远程节点已有 `power_stats_get_summary`、`power_stats_get_aggregated` action。
- 米家：`MijiaSummary` 提供 `today_kwh`、`current_power_w`、`today_on_seconds` 等；`mijia_get_trend(range: "1day")` 提供半小时桶的 `avg_power`、`energy_kwh`；`mijia_get_overviews` 提供设备名称、型号、在线/最新采样。
- 米家当前 `summary(did)` 与 `trend(did, range)` 均按单设备查询；没有现成的全部设备统计契约。不能让 Widget 对每台设备逐请求，也不能在 Swift 中复制电量段、跨空窗和累计电量差值算法。
- 现有 App 启动时已预热电力与米家服务，并在页面/轮询中刷新；但并非所有刷新都会产生统一快照。
- 节点调用为 HTTP POST `{"action": "...", "params": {...}}`，成功时 `success == true`，业务数据位于 `data` 或既有响应字段；鉴权头为 `X-SW-Auth: sha256(授权码原文)`。该摘要可直接重放，必须按凭据保护。

### 平台与发布

- 当前 iOS 最低 15.0，macOS 最低 12.0；Widget Extension 可使用更高的系统要求而不提高主 App 最低版本。
- 当前主 Bundle ID 为 `com.gleamslime.works`，开发 Team 为 `768STVFH48`；拟用 Widget Bundle ID：
  - iOS：`com.gleamslime.works.widgets`
  - macOS：`com.gleamslime.works.widgets`
  - iOS App Group：`group.com.gleamslime.works.widgets`
  - macOS App Group：优先验证 `768STVFH48.group.com.gleamslime.works.widgets`（Apple 规定的 Team ID 前缀免注册形式）；若现有签名不接受，再使用与 iOS 相同的 `group.com.gleamslime.works.widgets` 并配置 provisioning。
  - 共享 Keychain access group：`768STVFH48.com.gleamslime.works.shared`（若使用通配 Team 组，最终以实际 entitlement 为准）；若 macOS 自签分发无法使用共享 Keychain，则只能降级为 App Group 内受保护配置/快照并取消鉴权节点直连，不能把摘要明文落盘。
- 现有 iOS CI 只导入并指定主 App 的一个描述文件，且 archive 用空的 `Runner/CIAdHoc.entitlements` 覆盖主 App 配置。接入扩展后必须修正，否则 App Group 与扩展签名不完整。
- macOS 当前直接分发使用固定自签证书重签；该身份不是 Apple Developer ID，不能假定其描述文件能授权 restricted App Group。需同时支持无需 provisioning 的 Team ID 前缀组，或补齐正式 Apple 签名/描述文件；最终以实际构建和 `codesign` 校验为准。
- 用户确认可在 Apple 开发者后台启用 App Groups 并更新描述文件；选择仅新系统 App Intent 设备选择器。

## Functional Requirements

### FR-1：组件家族与尺寸

- 提供一个 Widget Extension 产物，包含电力组件、米家总览组件、米家单设备组件。
- 电力与米家总览至少支持 systemSmall、systemMedium；systemMedium 同时显示重要指标和图表。可按系统支持情况增加 accessoryCircular/accessoryRectangular，但不作为首版验收必需项。
- 单设备组件至少支持 systemSmall、systemMedium；仅在 iOS 17+/macOS 14+ 的组件配置界面出现。
- 图表必须有可辨识的单位、时间范围与空数据态；文字不得因长设备名、大数值或字体设置溢出。

### FR-2：电力指标与口径

- 主数值：剩余金额（元）；次指标：今日用电量（kWh）、今日电费（元）、按今日电费估算的可用天数。
- 可用天数沿用 App 当前公式：`dayCost > 0 ? currentYuan / dayCost : null`；没有可信日电费时显示“—”，不得显示无限大或 0 天。
- 图表：近 24 小时每小时用电量；使用 `1day` 聚合桶，零值桶保留，缺失时段不伪造非零数据。
- 同时显示数据时间；超过既定新鲜度阈值时标记“可能不是最新”，但仍可展示最后一次成功数据。
- 点击任一电力 Widget 打开 `/power-stats`。

### FR-3：米家全部设备总览

- 统计范围仅为当前设备列表中 `supported == true` 的设备；无有效采样的设备计入“无数据”数量，不按 0W 在线设备处理。
- 主指标：当前总功率（W/kW 自适应）、今日总用电量（kWh）、今日开启总时长。
- “今日开启总时长”定义为各受支持设备的 `today_on_seconds` 算术和，单位显示为“设备时/小时”，不得解释为房间实际经过时间。
- 图表：今日各设备用电量对比（Top N + 其他）或合计 24 小时用电；首版选择**今日各设备用电 Top 5 横向条形图**，使“全部设备”与单设备趋势有明确区别。设备数不足以构成对比时显示已有设备，不补假数据。
- 无有效今日电量的设备不进入 Top 图；若全部无数据，图表区显示“暂无今日用电统计”。
- 点击打开 `/mijia`（设备列表）。现有 `/mijia/stats` 必须带具体设备 did，不把空 did 伪装成“全部设备统计”；总览图表只在 Widget 展示，App 内聚合统计页不在本次范围内。

### FR-4：米家单设备

- 配置项为当前节点下受支持设备；设备列表来自共享设备目录快照/节点只读查询，不允许手填任意 did。
- 指标：当前功率、今日用电量、今日开启时长；图表为近 24 小时功率趋势（avg/max 采用现有 `trend` 聚合结果，首版绘制 avgPower 折线/柱状，必要时以 maxPower 作峰值标注）。
- 设备改名后按 did 保持绑定，并显示最新名称；设备删除、不再支持或无权访问时显示“设备不可用，请重新选择”，不得回退展示其他设备数据。
- 点击打开 `/mijia/stats?did={did}`，直接进入该设备统计页；did 必须进行 query 编码，路由解析后再使用。若生成路由对空/特殊字符另有编码约定，以类型安全路由的唯一实现为准并补契约测试。
- 旧系统不提供该配置组件；不得用空白组件或无效配置项占位。

### FR-5：统一只读 Widget 数据契约

- 新增一个面向 Widget 的只读快照接口/action，例如 `widget_get_snapshot`，参数包含 `kind`（power/mijia）、`device_did`（可空）与 `schema_version`。最终命名在任务阶段固定，并同步本机 FFI、远程 handler、Dart 仓库与 Swift DTO。
- 一次调用返回该 kind 所需的全部指标、图表桶、设备目录、数据时间、统计口径版本与状态；禁止 iOS/macOS 分别调用多个 action 后自行拼接统计。
- 米家全部设备聚合在 Rust 层复用 `compute_summary`、`aggregate_trend`/`energy_stats` 的同一套采样切分、累计电量差值和空窗规则；逐设备读取后由同一 Rust 用例汇总，避免 Swift 复制算法。
- 接口只读，不触发云端抓取、不启动/停止轮询、不修改配置、不执行设备控制；本地/远程均不得因为 Widget 请求而写数据库或产生额外云端请求。
- 节点 action 必须注册到现有统一 handler；本机 FFI 与远程返回保持同一 JSON 结构和错误语义。新增 action 后按 AGENTS.md 运行节点全量行为回归。
- 对不支持该 action 的旧节点返回明确 `unsupported`/不可用状态，不得静默退回错误接口或伪造空数据。

### FR-6：App 快照与节点直连

- App 在电力/米家概览、summary、趋势或轮询成功后更新相应快照；切换节点、退出登录、删除节点或清除凭据后立即移除对应敏感配置/凭据，并停止展示上一节点数据。
- 快照至少包含：schema 版本、节点 id、显示名称、Base URL 候选、当前是否远程、数据时间、状态和已聚合 DTO。节点鉴权摘要写入共享 Keychain；App Group 仅保存非敏感配置和数据。
- 本机模式下，iOS 无法访问 macOS/desktop 的 loopback 节点时，Widget 不得把 `127.0.0.1` 当作手机自身节点；应使用 App 最近快照或已配置的可达远程地址。macOS 本机节点可使用回环地址，但必须沿用鉴权。
- Widget 刷新先展示共享缓存，再按 Timeline 策略尝试一次当前节点只读请求；成功则更新缓存并刷新时间线，失败则保留过期标记。不得无限重试或高频请求节点。
- 主 App 与 Widget 的缓存写入需原子化（写临时文件后替换），损坏/版本不兼容 JSON 按空态处理，不能导致 Widget 崩溃。
- 节点 HTTP 请求必须有超时，限制响应大小，校验 HTTPS 或用户已明确配置的局域网 HTTP；不得因 Widget 放宽现有 ATS、鉴权或证书校验。

### FR-7：时间线与系统预算

- Widget Timeline 不使用高频定时器；电力/米家总览常规刷新目标为 15–30 分钟，系统可自行延迟。App 主动更新数据后通过 WidgetCenter 请求相应 kind 刷新，但需做节流，避免 30 秒轮询每次都刷新全部 Widget。
- 单设备配置变化、节点切换、登录/登出后立即请求相关 Widget 重载。
- 所有日期由 Rust 时间戳与节点本地统计边界生成；Swift 只做格式化，不自行重算“今日”边界。

### FR-8：点击 Deep Link 与导航

- 使用自定义 URL Scheme（建议 `slimeworks://widget/...`）或现有通用链接机制；不得与现有快捷动作 URI 冲突。
- Flutter 侧统一解析并校验 host/path：电力 → `/power-stats`；米家总览 → FR-3 确定的页面；单设备 → 已登记的 `/mijia/device/:did`。
- App 未运行时先完成必要初始化再导航；已运行时不重复创建页面栈。无效/已删除设备只进入米家列表或显示提示，不崩溃、不打开任意路径。
- 远程节点模式下遵循现有路由权限与远程能力隐藏规则；无权限时显示现有无权限/概览行为，不绕过校验。

### FR-9：隐私与安全

- Widget 可能在锁屏/通知中心展示；若用户开启应用隐私模式，Widget 默认只显示“隐私内容，打开 App 查看”，不得展示余额、设备名、用电或节点名称。
- 隐私模式状态由现有统一隐私配置单点同步到共享快照；解锁仅在 App 内临时生效，不自动解除 Widget 遮盖。
- 不在系统日志、Widget 诊断或异常文案中输出授权码、摘要、完整请求头、会话 cookie 或设备敏感信息。
- 共享 Keychain 的访问组、可访问性级别需适配后台刷新；设备锁定时无法读取则显示需打开 App，不得因此把凭据降级到文件或 UserDefaults。

### FR-10：Xcode、CI 与发布

- iOS App 与 Widget 均嵌入同一个 App Group 和 Keychain 共享能力；Widget 仅使用网络客户端与 App Group 所需能力。
- macOS Widget 同样嵌入主 App 的 Contents/PlugIns，并正确签名；不使用 `codesign --deep` 覆盖扩展的独立 entitlement。现有 DMG 重签流程需先签 Widget，再签主 App，并分别校验 entitlements。
- iOS CI 需安装/描述主 App 与 Widget 两个描述文件，按 target 指定；ExportOptions 包含两者的 `provisioningProfiles`。移除会清空 App Group 的空 entitlements 覆盖，改用仓库中的正式 entitlements 或由 CI 生成完整等价内容。
- 构建后校验：`.app/PlugIns/*.appex` 存在、Bundle ID 正确、主/扩展 App Group 一致、iOS 描述文件包含对应 entitlement、签名有效；macOS 校验 `codesign --verify` 与 entitlements。
- 不提交 `.mobileprovision`、`.p12`、密码、账号 session、节点授权码或本地签名产物。GitHub Secret 只增加必要的 profile 内容，不写入日志。
- OTA 热更新不能新增/修改原生 Widget；涉及本功能的 Dart 快照/路由改动可随普通补丁发布，但原生扩展和 Rust action 必须走整包/节点版本发布，发布守卫继续生效。

## Non-Functional Requirements

- **NFR-1 架构边界**：统计聚合唯一实现在 Rust；Dart 负责服务编排、节点选择与快照，Swift 只负责 DTO 解码、格式化、图表和 Timeline。
- **NFR-2 兼容**：不提高 iOS 15/macOS 12 的主 App 最低版本；旧系统忽略不可用的单设备 App Intent 组件。不改变 Android/Windows/Linux 行为。
- **NFR-3 性能**：Widget 不启动 Rust，不扫描文件，不拉取完整设备历史；单次快照只返回展示所需桶与设备摘要。主 App 快照序列化不得阻塞 UI。
- **NFR-4 可靠性**：任何网络、Keychain、JSON 或扩展错误均不得导致主 App 启动失败；Widget 应显示安全占位或上次成功数据。
- **NFR-5 可测试性**：DTO 解码、 schema 兼容、数值格式、隐私遮盖、Deep Link 校验、节点选择和快照脱敏有自动化测试；Rust 聚合有空窗口、跨天、累计电量、无采样与多设备汇总测试。
- **NFR-6 可维护性**：Bundle ID、App Group、URL host、action 名和 schema 版本尽量由共享配置/契约测试锁定，避免 iOS、macOS、Dart、Rust 多处漂移。
- **NFR-7 安全**：不引入明文节点凭据、任意 URL 跳转、路径穿越或绕过节点鉴权；共享容器中的数据按“可能被备份/读取”对待。

## Constraints & Dependencies

- 需要 Apple 开发者账号管理权限：启用 App Groups、创建/更新 iOS App ID 与两个描述文件，并更新 GitHub Secrets；用户已确认可按规范配置。
- 若使用共享 Keychain access group，需同时更新主 App/Widget entitlement 与 iOS 描述文件；否则退化为只共享非敏感快照，不承诺 Widget 后台直连鉴权节点。
- macOS 当前自签分发身份与 App Group provisioning 的兼容性必须实测；若不兼容，需要用户提供 Apple Developer ID/描述文件或接受 Team ID 前缀组方案。
- Xcode 工程当前以手写 pbxproj 为主，不能依赖本机一次性 Xcode 修改而不提交工程文件。
- 本机完整 Rust 构建/flutter build 不是提交前置；但 Widget 的 Swift 编译、DTO 测试和可运行模拟器验证是本功能的直接验证证据，不能只跑 Dart 分析就宣称系统组件完成。
- 改动 `rust/src/node_server/**`、`rust/mijia_module/**` 后必须运行 `scripts/full_regression.sh`；具体受影响测试按 AGENTS.md 执行。

## Assumptions

- 用户所说“重要数据 + 统计图表”采用已确认的核心指标方案；电力图为近 24 小时用电，米家总览为今日设备用电对比，单设备为近 24 小时功率。
- 当前节点已有电力/米家登录与采样数据；Widget 不负责首次登录、配置电表或启动采集。
- Widget 后台联网是否被系统执行、刷新是否及时取决于电量、网络、系统预算和用户设置，不承诺实时秒级刷新。
- 主 App 与 Widget 必须使用同一 App Group 和同一节点配置；多设备间不通过 iCloud 同步节点凭据或统计快照。
- 首版以中文界面为主，数字格式跟随当前 Locale；若实现成本可控，再补英文 Localizable 字符串。

## Approval

- 2026-12-11：用户在方案确认中选择“按当前方案实施”，确认本规格与任务范围。

## Acceptance Criteria

### AC-1：真正的 iOS/macOS 系统组件

- **Type**: `rule`
- **Given**: 安装包含本改动的 iOS/macOS App，且系统版本满足要求
- **When**: 进入系统添加小组件界面
- **Then**: 能找到电力、米家总览；iOS 17+/macOS 14+ 还能找到米家单设备组件，并可添加到支持的位置
- **Pass Condition**: 两种平台均有扩展编译/安装证据和添加后的截图或自动化 UI 证据；旧系统不出现不可配置的单设备死入口
- **Evidence**: Xcode 构建产物、模拟器/桌面截图、`plugIns` 与 bundle 校验

### AC-2：电力指标与 24 小时图表正确

- **Type**: `rule`
- **Given**: 节点存在已知余额、今日 summary 与 1day 聚合桶
- **When**: 刷新电力 Widget
- **Then**: 金额、电量、电费、可用天数及图表与同一节点/同一时间窗口的 App 统计一致，单位和数据时间可见
- **Pass Condition**: 使用固定 JSON 的 Swift/Dart 契约测试与 Rust 聚合测试通过；至少一组真实或模拟节点数据完成 Widget 截图核对
- **Evidence**: 测试结果、固定快照、Widget 截图

### AC-3：米家总览聚合口径正确

- **Type**: `rule`
- **Given**: 多台受支持设备具有不同功率、今日电量、开启时长、空窗口和无采样状态
- **When**: 请求全部设备 Widget 快照
- **Then**: 总功率/今日电量/开启时长等于 Rust 对同一批样本的聚合；无数据设备不被当作 0；Top 图不包含虚构设备或电量
- **Pass Condition**: Rust 多设备测试覆盖累计电量差值、功率积分、跨空窗、跨天与无样本；action 返回一次请求所需完整 DTO
- **Evidence**: Rust 测试、节点回归、固定 JSON 与 Widget 图表测试

### AC-4：单设备绑定与异常状态

- **Type**: `rule`
- **Given**: iOS 17+/macOS 14+ 用户选择一台受支持设备，随后设备改名、删除或节点切换
- **When**: Widget 刷新或点击
- **Then**: 改名后仍按 did 展示；删除/不支持/节点不匹配时显示重新选择或安全空态；点击打开正确设备页，不显示其他设备数据
- **Pass Condition**: App Intent 设备列表来自同一目录；did 编码、路由解析、失效绑定与节点切换测试通过
- **Evidence**: Intent 配置测试/截图、Deep Link 测试、路由测试

### AC-5：后台刷新、缓存与失败状态

- **Type**: `rule`
- **Given**: 已有成功快照，随后节点离线、超时、401、返回旧节点或 JSON 损坏
- **When**: Widget 执行 Timeline 刷新
- **Then**: 最多进行一次有界只读请求；失败时保留并标记旧数据或显示明确错误，不崩溃、不无限重试、不写业务数据
- **Pass Condition**: 使用 URLProtocol/假 HTTP 的 Swift 测试覆盖成功、失败、401、超时、旧 schema 和坏缓存；主 App 切换/删除节点后旧快照与凭据被清除
- **Evidence**: Swift 测试、Dart 节点清理测试、请求日志（脱敏）

### AC-6：隐私模式不泄露内容

- **Type**: `rule`
- **Given**: 用户开启应用隐私模式，或共享 Keychain 在设备锁定时不可读
- **When**: 查看任意 Widget
- **Then**: 不显示余额、设备名、节点名、用电量或图表；只显示统一隐私占位/打开 App 提示，且临时揭开 App 不会同步揭开 Widget
- **Pass Condition**: 隐私状态同步与渲染测试通过；共享快照中不包含隐私模式下仍应隐藏的展示值（或渲染前已统一清除）
- **Evidence**: Dart 序列化测试、Swift 快照渲染测试、截图

### AC-7：凭据与共享容器安全

- **Type**: `rule`
- **Given**: 配置了带授权码的远程节点
- **When**: App 同步 Widget 配置、Widget 发起请求或输出错误
- **Then**: 授权码及其可重放摘要只存在于受保护的共享 Keychain；App Group 文件/偏好、日志和 UI 诊断不含明文或摘要；请求仍发送既有鉴权头且不绕过 TLS 校验
- **Pass Condition**: 安全测试扫描共享快照与日志字段；Keychain access group/entitlement 校验通过；无 ATS 放宽或证书校验关闭
- **Evidence**: 测试、entitlement 与 `codesign` 输出、代码审查

### AC-8：Deep Link 与导航不回归

- **Type**: `rule`
- **Given**: App 未启动、已在前台或位于其他页面，用户点击三类 Widget
- **When**: 链接被 Flutter 接收
- **Then**: 分别进入 `/power-stats`、`/mijia` 和 `/mijia/stats?did=...`；无效链接被拒绝，不出现双返回、重复页面栈或绕过节点权限
- **Pass Condition**: Dart URI 解析/导航测试与至少一次真实点击验证通过；现有 route contract 与移动外壳测试通过
- **Evidence**: 测试、路由日志、真机/模拟器点击记录

### AC-9：签名、嵌入与 CI 发布完整

- **Type**: `rule`
- **Given**: 按更新后的发布流程构建 iOS/macOS 正式包
- **When**: 校验归档、导出包、DMG 和 GitHub Actions
- **Then**: Widget 已嵌入并使用正确 Bundle ID/App Group/描述文件/entitlement；主 App 原有功能和自动更新签名不回归；最新 main 的 test、test-rust、build-ios、build-macos 等必需检查通过
- **Pass Condition**: 构建后验签脚本/步骤通过，Actions 成功；若 Apple 后台配置未完成，则该项保持未完成且不得宣称可正式发布
- **Evidence**: 归档与 `codesign`/profile 校验输出、Actions run 链接

### AC-10：小尺寸可读性与平台观感

- **Type**: `rubric`
- **Dimension**: 信息层级、图表可读性与长文本适配
- **Scale**: 1–5；1 表示无法辨认或严重溢出，3 表示主要数值可读但图表/长名称存在明显瑕疵，5 表示数值、单位、图表和状态在小/中尺寸及深浅色下均清晰且符合平台习惯
- **Pass Threshold**: >= 4
- **Pass Condition**: 电力、总览、单设备在小/中尺寸、深浅色、长设备名、大数值和辅助功能字体下截图评估达到阈值；发现的问题已修复或记录明确限制
- **Evidence**: 多尺寸截图与评分记录

### AC-11：维护成本与改动半径

- **Type**: `rubric`
- **Dimension**: 契约单一性与重复实现控制
- **Scale**: 1–5；1 表示 iOS/macOS/Dart/Rust 各自复制统计与 URL 规则，3 表示存在少量有测试锁定的重复，5 表示统计、action、字段解析和导航均有唯一来源或契约测试，且没有无清理计划的永久双写
- **Pass Threshold**: >= 4
- **Pass Condition**: 审查确认未在 Swift 重写电量算法，未新增第二套节点鉴权/路由规则，临时兼容均有退出条件
- **Evidence**: 代码差异、契约测试与独立审查结论
