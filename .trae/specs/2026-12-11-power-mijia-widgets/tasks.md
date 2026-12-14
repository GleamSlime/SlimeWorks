# 电力统计与米家系统小组件 - 实施计划

## Task 1: 建立统一 Widget 快照契约与电力只读聚合

- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 在现有 Rust API/action 注册体系中确定唯一的 `widget_get_snapshot`（或等价单一入口）及带 `schema_version` 的 JSON DTO。
  - 电力分支复用 `power_stats_get_summary` 与 `power_stats_get_aggregated("1day")`，输出余额、今日用电/电费、可用天数所需输入、24 个小时桶、数据时间和状态。
  - 明确未配置、无采样、模块不可用、旧节点不支持和业务失败的区分；只读路径不触发抓取、轮询或配置写入。
  - 按现有 FRB 流程更新生成绑定，并同步本机 FFI、远程 handler 与 action 契约。
- **Acceptance Criteria Addressed**: AC-2、AC-5、AC-7、AC-9、AC-11
- **Test Requirements**:
  - `rule` TR-1.1: 固定电力样本下，summary/1day 桶到 Widget DTO 的字段、单位、时间戳和空值映射正确；`day_cost <= 0` 时可用天数为 `null`。
  - `rule` TR-1.2: 本机与远程同一请求返回等价 JSON；未配置/无数据/不支持 action 不被序列化成“成功的全 0”。
  - `rule` TR-1.3: 请求前后不产生云端抓取、轮询启动或配置修改；FRB 生成文件与配置一致，无手改生成物。
- **Completion Evidence**:
  - `cargo test --lib api::widget`：3 passed；`cargo build --release --bin slime_node` 成功。
  - 唯一 FFI `widgetGetSnapshot(kind, did)` 与唯一节点 action `widget_get_snapshot`；空样本范围指标和时间保持 `null`，旧节点不支持有独立错误。
- **Notes**: 先固定 DTO 示例供 Swift/Dart 共用；action 名、错误码和字段必须有契约测试。

## Task 2: 实现米家全部设备与单设备聚合

- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 在 Rust 米家模块内复用 `compute_summary`、`aggregate_trend`/电量分段和设备目录，生成总览指标、Top 5 今日用电、受支持设备目录及单设备 24 小时功率序列。
  - 仅处理 `supported == true` 的设备；保留无最新采样/无今日统计状态，不把缺失值转成 0W。
  - 全部设备请求由同一个 Widget action 返回；内部可批量读取或逐设备只读查询，但不得逐设备请求小米云，也不要求 Flutter/Swift 多次拼接。
  - 覆盖设备删除、did 不存在、不再支持、持久化关闭/仅内存最新值和旧样本空窗等情况。
- **Acceptance Criteria Addressed**: AC-3、AC-4、AC-5、AC-11
- **Test Requirements**:
  - `rule` TR-2.1: 多设备总功率、今日电量、今日开启时长和 Top 5 排序等于对同一批样本逐项调用现有聚合后的和；开启时长明确为设备秒数之和。
  - `rule` TR-2.2: 累计电量差值、功率梯形积分、跨空窗、跨自然日、重复时间戳和无样本测试全部通过；Swift 不复制这些算法。
  - `rule` TR-2.3: 指定无效/不支持 did 时返回可识别的设备不可用状态，不回退到第一台设备；设备目录不包含不支持设备。
- **Completion Evidence**:
  - 最新 `origin/main` 合并树 `cargo test -p mijia_module`：26 passed、0 failed（另有 0 个 doc tests）；覆盖今日样本、跨日/空窗、功率积分、Top 排序和无效 did。
  - 仅 `supported == true` 设备进入目录/聚合；今日无样本返回 `null`，无效或不支持 did 返回 `device_unavailable`，不回退第一台。
- **Notes**: 若需要新增 SQLite 批量窗口查询，必须保留原单设备统计口径并补存储测试。

## Task 3: 建立 Dart 快照协调、节点选择与安全同步

- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1、Task 2
- **Description**:
  - 新增一个 Widget 快照服务/协调器，复用 `NodeSettingsService.resolveNodeSelection`、现有 Dio 鉴权和电力/米家服务，不另建节点选择或第二套 HTTP 鉴权。
  - 在电力/米家数据成功刷新、节点切换、隐私开关、登录/登出和节点删除后，生成并原子写入对应快照；对 WidgetCenter 刷新请求节流。
  - 非敏感节点 URL、节点 id、显示名、schema、数据与隐私状态写入 App Group；`X-SW-Auth` 摘要通过原生安全桥写入共享 Keychain，不进入 JSON/SharedPreferences/日志。
  - 切换节点或移除凭据后清理旧节点快照/Keychain；隐私开启时不写入或保留可展示的敏感数值、设备名、节点名和图表。
  - 提供 Deep Link 到现有类型安全路由的统一解析入口，并复用快捷动作的页面导航/窗口唤起能力。
- **Acceptance Criteria Addressed**: AC-5、AC-6、AC-7、AC-8、AC-11
- **Test Requirements**:
  - `rule` TR-3.1: 本机/远程、页面记忆节点与全局节点的选择遵循现有规则；旧节点数据不会在切换后继续展示。
  - `rule` TR-3.2: 序列化测试证明共享快照与日志不含授权码/摘要；隐私模式下敏感字段被移除或遮盖，临时揭开 App 不改变 Widget 状态。
  - `rule` TR-3.3: 快照原子替换、坏 JSON/schema 降级和刷新节流有测试；服务异常不阻塞 App 启动或原页面刷新。
  - `rule` TR-3.4: 合法三类 URI、异常 host、任意 path、未编码/超长 did 和无效设备的解析测试通过；导航目标仅为白名单内现有路由。
- **Completion Evidence**:
  - 干净集成树（基于 `25103b9b`，Flutter 3.50.1）`flutter test --no-pub test/widget_snapshot_test.dart test/widget_deep_link_navigation_test.dart`：17 passed；`dart analyze` 相关目录与测试：No issues found。
  - 覆盖节点切换/删除、在途旧响应失效、启动节点变化、隐私脱敏、受控 stale、节流和 Deep Link；MethodChannel 参数契约另由测试覆盖。
- **Notes**: 不把原生 Keychain 失败静默降级为明文；失败时只禁用鉴权后台直连并保留安全空态。

## Task 4: 创建 iOS/macOS Widget Extension 与共享原生数据层

- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 3
- **Description**:
  - 建立同时接入 iOS 15+/macOS 12+ 的 WidgetKit Extension 工程与共享 Swift 源文件，固定 Bundle ID、App Group、Keychain group、显示名称和资源。
  - 实现 Codable DTO、schema 兼容、原子缓存读取、Keychain 摘要读取、有超时的单次节点 POST、401/离线/不支持节点分类和 Timeline 刷新策略。
  - 先渲染统一加载、无数据、过期、错误与隐私占位，为后续电力/米家 UI 提供同一容器；不启动 Flutter/Rust。
  - 在主 App 与 Extension 间建立必要的原生共享存储/Keychain 桥，iOS 与 macOS 的 ATS 按平台最小化配置，不为 Widget 放开任意证书校验。
- **Acceptance Criteria Addressed**: AC-1、AC-5、AC-6、AC-7、AC-9、AC-11
- **Test Requirements**:
  - `rule` TR-4.1: iOS 模拟器与 macOS 均能编译并嵌入 `.appex`，主 App/扩展 Bundle ID、App Group 和最低系统版本符合规格。
  - `rule` TR-4.2: 使用 URLProtocol/假 HTTP 覆盖成功、超时、离线、401、旧节点 unsupported、非 2xx、超大响应和坏 JSON；无无限重试或写业务 action。
  - `rule` TR-4.3: 共享容器文件与 UserDefaults 中不存在授权摘要；Keychain 不可读时显示打开 App，不写明文兜底。
  - `rule` TR-4.4: Timeline 刷新间隔、缓存回退与隐私短路有测试或可验证的调试时间线；系统预算外不做高频轮询。
- **Completion Evidence**:
  - `swift test --package-path widgets/WidgetCore`：25 passed，含响应上限、坏 JSON/schema、401/超时/离线/旧节点、节点隔离及失败回退隐私竞态。
  - iOS `xcodebuild -project ios/Runner.xcodeproj -target SlimeWidgets -sdk iphonesimulator -configuration Debug CODE_SIGNING_ALLOWED=NO build`：BUILD SUCCEEDED；macOS 完整 workspace Debug 构建此前通过。
  - 两端 `python3 scripts/ci/widget_release.py check-source --platform ios|macos` 通过，plist/entitlements lint 通过。
- **Notes**: pbxproj 的 file reference、build phase、embed phase 和 entitlements 必须提交；不能只在本机 Xcode 改 scheme。

## Task 5: 实现电力 Widget 组件与图表

- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 4
- **Description**:
  - 实现电力 small/medium 组件：余额、今日用电、今日电费、可用天数、数据时间/过期状态；medium 显示近 24 小时用电柱状图。
  - 使用支持 iOS 15/macOS 12 的 SwiftUI 轻量图表，不依赖仅新系统可用的 Swift Charts；统一数值格式化、单位缩写、深浅色与隐私占位。
  - 点击通过 Widget URL 打开 `/power-stats`；空数据时仍可点击进入配置/排障页面。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-5、AC-6、AC-8、AC-10
- **Test Requirements**:
  - `rule` TR-5.1: 固定快照的金额/kWh/费用/天数/时间与图表桶映射有 Swift 测试；全零、负值异常、缺失桶和极大数值不崩溃。
  - `rule` TR-5.2: small/medium 与深浅色截图中无溢出、重叠或截断；隐私与过期状态清晰。
  - `rule` TR-5.3: Widget URL 只使用约定 host/path，Dart 侧点击测试进入电力页。
- **Completion Evidence**:
  - 固定样本的金额、电量、费用、天数、日期和 24 桶映射由 Swift 测试覆盖；缺失值保持 `—`，不伪造成 0。
  - 独立 ImageRenderer 已核对 small/medium、深浅色、辅助功能大字体与极大数值；未发现文字/图表溢出。该证据仅证明 SwiftUI 布局，不证明真实 WidgetKit 图库添加和点击。
- **Notes**: 图表不需要交互选中；不要把 App 的复杂动画搬进 Widget。

## Task 6: 实现米家总览、单设备组件与 App Intent 选择器

- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 4
- **Description**:
  - 实现米家总览 small/medium：总功率、今日电量、今日设备开启时长、Top 5 设备用电条形图及无数据状态，点击进入 `/mijia`。
  - 实现单设备 small/medium：当前功率、今日电量、今日开启时长和 24 小时平均功率图，点击进入 `/mijia/stats?did=...`。
  - 用 iOS 17+/macOS 14+ 的 App Intent/EntityQuery 提供受支持设备列表、默认设备与配置摘要；旧系统的 WidgetBundle 不暴露该可配置组件。
  - 设备改名按 did 更新；失效绑定、节点不匹配和空设备列表显示明确提示，不自动换成其他设备。
- **Acceptance Criteria Addressed**: AC-1、AC-3、AC-4、AC-5、AC-6、AC-8、AC-10
- **Test Requirements**:
  - `rule` TR-6.1: 固定多设备快照的总览指标、Top 5、空图和“设备时”单位有 Swift 测试；无采样设备不显示为在线 0W。
  - `rule` TR-6.2: EntityQuery 从同一设备目录取数，覆盖改名、删除、不支持、空目录与节点切换；did 配置序列化稳定。
  - `rule` TR-6.3: 单设备 URL 的 did 编码与 Dart 解码/路由测试通过；旧系统可用性门控经编译或运行证据验证。
  - `rubric` TR-6.4: 信息层级与长设备名适配；scale 1–5，1=不可读/溢出，3=主要数据可读但长名称或图表有明显瑕疵，5=各尺寸和状态均清晰；threshold >= 4；证据为多尺寸截图与评分。
- **Completion Evidence**:
  - Swift 测试覆盖 Top 排序、设备目录/改名/不支持/隐私、趋势字段和 did 编码；App Intent 与渲染共用同一可选设备目录。
  - ImageRenderer 多尺寸、深色、长名称、辅助功能与大数值截图已核对；TR-6.4 暂评 **4/5**：主要指标和图表清晰，长名称省略、极大数值采用缩写/截断，真实桌面尺寸仍需 Task 7/9 复核。
- **Notes**: 不在 Widget 内做开关控制；App Intent 只负责设备配置，不执行设备操作。

## Task 7: 打通点击导航、生命周期刷新与隐私联动

- **Status**: `blocked`
- **Blocked By**: 尚未在 iOS 模拟器/真机和 macOS 上实际添加 Widget 并完成冷启动、已运行点击验证；编译、Dart 导航测试和 renderer 截图不能替代该验收。
- **Unblock Condition**: 在可用模拟器/真机与 macOS 上完成 TR-7.2 的实际添加、冷启动和运行时点击，并记录截图/系统版本与结果。
- **Description**:
  - 完成 iOS/macOS URL 接收、冷启动初始链接、已运行时导航和窗口唤起；复用现有快捷动作导航与节点权限检查。
  - App 启动/回到前台、节点切换、隐私切换、登录状态变化和相关轮询成功后按节流策略更新 Widget；配置变化立即重载对应时间线。
  - 验证未启动、后台、前台、当前已在目标页等场景，不重复 push 页面或破坏现有返回栈。
- **Acceptance Criteria Addressed**: AC-6、AC-8、AC-11
- **Test Requirements**:
  - `rule` TR-7.1: Dart 初始链接/运行时链接测试与三种目标导航测试通过；现有 `route_contract_test.dart`、`mobile_shell_test.dart` 和相关隐私测试通过。
  - `rule` TR-7.2: 至少一次 iOS 模拟器和一次 macOS 实际点击 Widget 验证，覆盖冷启动与已运行；无法自动点击时记录人工证据，不以编译代替。
  - `rule` TR-7.3: 连续轮询不会每次都触发 WidgetKit 重载；节点/隐私/设备配置变化会触发必要刷新。
- **Notes**: 若引入 URL 接收插件，必须使用 CI 对应 Flutter SDK 执行 `pub get --enforce-lockfile` 并提交锁文件变化。

## Task 8: 配置 Apple 签名、 entitlement 与发布校验

- **Status**: `blocked`
- **Blocked By**: Actions run `48877453646`（`c0208e35`）的 `build-ios` 在 profile 安装阶段失败：主 App profile 未授权 `group.com.gleamslime.works.widgets`（实际 `[]`）。`publish-pgyer` 因无 IPA 连带失败。尚无真实 archive/导出/签名与 Apple 后台能力核验；macOS 固定签名 Secrets 虽使本次 `build-macos` 成功，仍需核对实际发布包。
- **Unblock Condition**: 在 Apple 后台为 `com.gleamslime.works` 与 `com.gleamslime.works.widgets` 启用/更新 App Groups 和 Keychain Sharing；重新生成包含 `group.com.gleamslime.works.widgets` 与 `768STVFH48.com.gleamslime.works.shared` 的两个 profile。更新 GitHub `IOS_PROVISIONING_PROFILE`（主 App）与 `IOS_WIDGET_PROVISIONING_PROFILE`（Widget）后重跑 Actions；真实 iOS archive/IPA、macOS DMG 的扩展嵌入和 entitlement 校验通过。
- **Description**:
  - 配置 iOS 主 App/Widget 的 App Groups、Keychain sharing 与两个 Bundle ID；更新本地 entitlements、CI 描述文件安装、target 级 profile 映射和 ExportOptions。
  - 移除/替换 iOS archive 中清空主 App entitlement 的 `CIAdHoc.entitlements` 覆盖；检查 OTA 与常规两条 archive 路径，避免只修一条。
  - macOS 使用实测可行的 Team ID 前缀组或 provisioned App Group；先签 `.appex` 再签主 App，调整现有 `codesign --deep` 重签，确保扩展 entitlement 不被覆盖。
  - 增加构建后校验：扩展存在、Bundle ID、group、profile、签名、架构与 Info.plist 关键项；明确需要新增的 GitHub Secret（如第二个 iOS profile）且不输出内容。
- **Acceptance Criteria Addressed**: AC-7、AC-9
- **Test Requirements**:
  - `rule` TR-8.1: iOS archive/export 与 macOS DMG 均通过扩展嵌入、`codesign --verify`、entitlement 和描述文件校验；主 App 原签名/Sparkle 更新链路未被破坏。
  - `rule` TR-8.2: CI 日志只输出 profile 名称/UUID/过期时间等非敏感诊断，不输出证书、私钥、profile 内容或节点凭据。
  - `rule` TR-8.3: 全新 main 的 Actions `test`、`test-rust`、`build-ios`、`build-macos`、headless 构建及相关发布 job 成功；失败必须区分代码问题与 Apple 后台配置未完成。
- **Notes**: 用户需在 Apple 后台启用 App Groups、更新两个 App ID 和描述文件，并提供新的 Widget profile Secret。若该外部条件未满足，本任务保持 `blocked`，不能标记正式发布验收完成。

## Task 9: 全量行为回归、跨平台视觉与交付核对

- **Status**: `blocked`
- **Blocked By**: TR-9.2 的真机/正式签名证据和最新 main Actions 尚未完成；renderer 已核对浅色/深色、隐私、长名称、辅助功能与大数值，但不等同于真实桌面/iOS Widget 图库验收。
- **Unblock Condition**: 完成 Task 7、8 的实际系统与签名验收，最新 main Actions 全部通过，并逐项归档 AC 证据。
- **Description**:
  - 运行 Rust/Dart 定向测试、FRB 一致性检查、路由/隐私回归和 `scripts/full_regression.sh`；按改动范围执行节点 action 与冷启动验证。
  - 在 iOS 模拟器/真机和 macOS 上添加各尺寸 Widget，使用固定数据、空数据、隐私、离线、401、长设备名和大数值场景截图。
  - 核对本机 FFI、远程节点、iOS/macOS、旧系统降级和 OTA 发布边界；只提交本功能文件并跟踪最新 main Actions。
  - 逐项记录 AC 证据与未完成的真机/签名事项，不把未验证项写成通过。
- **Partial Evidence**:
  - 最新 `origin/main` 合并树 `scripts/full_regression.sh`：102 passed、0 failed、3 skipped（日志 `/var/folders/rd/l1qz_t256qbcq2ty9xpqw45m0000gn/T/slime_works_regress/20261212-050544`）；新增冷启动 Widget action 已包含在 C 小节。
  - 已提交并推送 `6c01030a`（功能）与 `c0208e35`（Swift 测试隔离修复）；远端 SHA 分别回读一致。Actions run `48877453646`：test、test-rust、macOS/Windows/Linux 及 headless 构建通过；iOS 因主 App profile 缺 App Group 失败，详见 Task 8。
  - `cargo build --release --bin slime_node` 成功；`mobile_shell_test.dart` 与 `privacy_content_test.dart` 此前共 22 passed，干净树 Widget/Deep Link/路由契约合计 22 passed。
  - renderer 截图位于 `/tmp/slime_widget_previews/`（临时验证产物，不入库）；AC-10 暂评 **4/5**，最终评分待真实 Widget 图库复核。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-3、AC-4、AC-5、AC-6、AC-7、AC-8、AC-9、AC-10、AC-11
- **Test Requirements**:
  - `rule` TR-9.1: `scripts/full_regression.sh` 通过（预期核心回归 100 项左右，以实际输出为准），失败数为 0；新增 action 在全新空数据目录节点上不会因模块未初始化而假成功。
  - `rule` TR-9.2: 所有规则型 AC 均有可回溯的命令、测试、截图或构建输出；无法执行的真机/正式签名项明确标记未验证。
  - `rubric` TR-9.3: 视觉与信息层级按 AC-10 评分 >= 4；契约单一性按 AC-11 评分 >= 4，证据为差异审查与契约测试。
- **Notes**: 本地不强制完整 Flutter/Rust 构建作为提交前置，但本功能必须有 Swift 编译和 Widget 实际渲染证据；最终门禁以最新 main Actions 为准。
