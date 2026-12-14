# 概览面板节点数据、共享布局与自由分区 - 实施计划

> 实施约束：每个任务只提交/修改本任务相关文件；节点契约改动同步补 Rust 校验与客户端解析。任务完成后记录实际命令、测试结论和证据，不把未验证项写成通过。

## Task 1: 节点 `/node/call` 流量与请求统计
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 在 Rust 节点服务的 `/node/call` 统一入口记录鉴权后请求体字节、响应体字节、完成请求数和累计值；明确成功/业务错误计数边界，节点重启归零。
  - 扩展 `get_system_metrics` 返回节点累计请求数、累计上下行字节及必要的采样时间；CPU/内存字段保持兼容。
  - `SystemMetricsService` 远程分支消费节点统计，计算上下行速率、请求增量和重启重置；节点请求数不再读本机计数。
  - 本机节点运行时复用同一统计；无有效采样/请求失败时显示不可用而非成功零值，并处理节点切换和在途响应。
- **Acceptance Criteria Addressed**: AC-1
- **Test Requirements**:
  - `rule` TR-1.1: Rust 单测或集成测试覆盖成功 action、业务错误、未授权、OPTIONS、媒体/上传路径，只有规定的 `/node/call` 被计数，字节统计与请求数可回读。
  - `rule` TR-1.2: Dart 测试覆盖 A/B 节点切换、旧响应丢弃、节点重启计数下降、失败不写零值；定向 analyze/test 通过。
  - `rubric` TR-1.3: 指标语义清晰度；scale 1-5；1 = 仍混用本机/远程或口径不明，3 = 数据正确但状态提示含糊，5 = 来源、累计/速率、重置和错误状态均明确；threshold >= 4；证据为代码与界面状态。
- **Notes**: 优先复用 `/node/call` 已有请求/响应字节读取位置，不在每个业务 handler 复制统计。

## Task 2: 布局 v2 模型、尺寸与旧数据迁移
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 定义可序列化的完整布局文档：schema/version、revision、分区（id/title/order）、组件项（widgetId/size/order）及更新时间。
  - 实现七种尺寸枚举、桌面 12 列/窄屏 4 列占位映射、组件尺寸能力声明。
  - 保留 v1 `dashboard_widget_ids_v1` 迁移：按 kind 建三个默认分区、保序、去重、过滤未知 ID，并保证幂等。
  - 实现分区/组件 CRUD、跨区移动、重命名校验、至少一个分区和非空分区删除规则。
- **Acceptance Criteria Addressed**: AC-2, AC-3, AC-4
- **Test Requirements**:
  - `rule` TR-2.1: 单元测试覆盖默认、空、重复、未知 ID、重复迁移、JSON 损坏和旧布局顺序；迁移结果与预期快照一致。
  - `rule` TR-2.2: 单元测试覆盖名称 trim/空/超长、分区排序、跨区移动、最后分区保护、删除时移动/移除组件。
  - `rule` TR-2.3: 每种尺寸在两种列数下的占位均为正整数且不越界；非法枚举/重复项被拒绝。
- **Notes**: 先建立唯一模型与校验入口，UI、持久化和节点 JSON 共用同一契约，避免多份字段解析。

- **Completion Evidence**: `test/dashboard_layout_document_test.dart` 覆盖迁移、严格 JSON、CRUD、配置更新与跨区移动；`test/dashboard_grid_layout_test.dart` 覆盖占位/补位和 100 组随机序列 ×12/4 列；连同旧布局测试最终 102 项 Dart 定向测试通过。

## Task 3: 节点概览布局 action 与持久化校验
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 2
- **Description**:
  - 新增概览布局读取/保存 action 和节点数据目录 JSON 存储；保存校验完整文档并原子替换，revision 单调递增。
  - 限制分区数、组件数、名称与文档大小，拒绝重复分区/组件、未知组件、非法尺寸和非法 revision/字段。
  - 保持 action 不依赖 Flutter；补 Rust 单元测试和必要的节点回归。
  - 更新客户端节点 action 文档/契约说明（若仓库有唯一 action 清单则同步）。
- **Acceptance Criteria Addressed**: AC-6, AC-9
- **Test Requirements**:
  - `rule` TR-3.1: Rust 测试覆盖空配置读取、首次保存、revision 递增、连续保存、非法 JSON/超大文档/重复 ID/未知尺寸拒绝且原文件不被破坏。
  - `rule` TR-3.2: 未授权请求不能读写布局；`cargo build --release --bin slime_node` 通过。
- **Notes**: 布局文件只存非敏感 UI 配置；复用 `read_node_json` / `write_node_json` 或抽到共享配置存储，不复制路径安全逻辑。
- **Completion Evidence**: Rust 布局测试 10/10，覆盖默认文件不落盘、revision 递增、连续保存、非法标题/重复 ID/未知尺寸/超大 config/损坏文件防覆盖；真实 release 节点 HTTP 保存+读取成功，revision=1，中文标题与杭州天气配置完整往返；未授权 HTTP=401。`cargo build --release --bin slime_node` 成功；`scripts/full_regression.sh` 100/0。

## Task 4: 本地/远程布局仓库、节点隔离与准实时同步
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 2, Task 3
- **Description**:
  - 将 `DashboardLayoutService` 重构为布局状态与同步协调层：本机 SharedPreferences，远程当前节点权威副本；按节点 ID 隔离缓存。
  - 进入页面、切换节点、回前台立即拉取；可见期间 5 秒轮询 revision，离开/后台停止。
  - 保存队列合并高频修改并携带发起节点；校验异步响应所属节点，防止 A 节点写入 B 节点。
  - 实现保存失败草稿、未同步/重试状态、读取失败缓存兜底；拖拽中不被远端更新打断。
  - 远程 action 不存在或节点版本过旧时显示可理解的降级提示。
- **Acceptance Criteria Addressed**: AC-6, AC-7
- **Test Requirements**:
  - `rule` TR-4.1: 用 fake node API 测试本机不调用远程、远程读写当前节点、A/B 切换无串写、过期响应被丢弃。
  - `rule` TR-4.2: 测试 revision 更新、5 秒轮询启停、保存失败保留草稿、重试成功、拖拽中延迟应用远端版本。
  - `rule` TR-4.3: 测试旧节点 action 返回“不支持”时的提示，不静默回退本机布局。
- **Notes**: 轮询只获取/比较 revision；若现有 action 只能返回完整文档，则先限制响应大小并复用同一读取 action，不新增第二份契约。
- **Completion Evidence**: `test/dashboard_layout_sync_test.dart` 最终 21/21 通过，覆盖本机/远程分流、节点缓存隔离、A/B 写入与缓存 await 竞态、旧来源文档拒绝、revision 收敛、5 秒轮询启停、失败草稿重试、交互中延迟应用远端、未知组件保留、旧节点 unsupported，以及两个独立客户端实例通过同一节点轮询收敛。新增首装协议回归：`revision=0/updatedAt=null` 才播种，`revision>=1` 空布局保持为空，本机自定义布局不复制到远程；播种失败保留草稿并可重试。

## Task 5: 动态分区页面与分区管理 UI
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 2, Task 4
- **Description**:
  - 移除页面按 `DashboardWidgetKind.values` 固定生成三分区的逻辑，改为按布局文档的分区顺序渲染。
  - 分区标题在编辑态提供新建、重命名、排序、删除和“移动到其他分区”入口；添加组件时选择目标分区。
  - 保留远程不支持组件的运行时隐藏与“配置仍保留”语义；空分区和空页面有明确状态。
  - 显示远程布局同步状态（已同步/同步中/未同步/重试）。
- **Acceptance Criteria Addressed**: AC-3, AC-6, AC-7
- **Test Requirements**:
  - `rule` TR-5.1: Widget 测试验证自定义分区顺序、新建/重命名/删除确认、添加到指定分区和跨区移动。
  - `rule` TR-5.2: 远程不可用组件只隐藏且不丢配置；同步失败提示和重试按钮可见。
  - `rubric` TR-5.3: 分区管理可理解性；scale 1-5；1 = 操作隐蔽且易误删，3 = 可完成但反馈不足，5 = 入口清晰、危险操作有确认、空状态与同步状态明确；threshold >= 4；证据为 Widget 测试与截图。
- **Completion Evidence**: Widget 测试覆盖新建/重命名/上移/删除、非空分区迁移删除、组件库切换目标分区、跨区移动保留尺寸配置、远程失败提示与恢复重试；远程可见性使用 `visibleSections` 副本，未知/不支持项只过滤显示，不修改原文档。隔离真实 macOS App 首装后显示默认 11 个组件并可进入编辑态，节点 action/JSON 均验证成功。TR-5.1/5.2 通过；TR-5.3 自评 4/5：入口、确认、空状态与同步提示完整，真实引擎渲染和菜单可用；未做长期人工视觉体验。

## Task 6: 响应式网格布局引擎与尺寸渲染
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 2
- **Description**:
  - 实现基于 12/4 列的流式网格：按顺序占位、换行、自动补位、跨区插入和尺寸变化后的归一化。
  - 根据组件内容类型定义行高/最小高度；指标卡、洞察卡、功能入口适配小/中/大/长/宽/高，不溢出。
  - 窗口缩放和 600px 模式切换时重新计算布局，保留顺序与配置。
- **Acceptance Criteria Addressed**: AC-4, AC-10
- **Test Requirements**:
  - `rule` TR-6.1: 纯 Dart 算法测试覆盖顺序占位、换行、补位、跨区、删除后空洞合并、窄屏重新归一化，任意结果无重叠/越界。
  - `rule` TR-6.2: Widget 测试在 599/600/1200px 宽度渲染各尺寸，验证无 RenderFlex overflow，组件配置不丢失。
  - `rubric` TR-6.3: 视觉密度与尺寸适配；scale 1-5；1 = 内容溢出或大片无意义空白，3 = 基本可用但尺寸差异不明显，5 = 各尺寸信息层级合理、对齐统一、窄屏自然；threshold >= 4；证据为截图/实测。
- **Completion Evidence**: TR-6.1 由网格算法测试及 100 组随机序列 ×12/4 列覆盖；TR-6.2 的 `test/dashboard_responsive_layout_test.dart` 在 599/600/1200px 渲染七种尺寸和时钟/天气/气温，三档均无异常或溢出，配置保持。真实 macOS 引擎 1440px 截图确认多列卡片、tall/large 补位与环境组件渲染。TR-6.3 自评 4/5：尺寸差异、对齐和窄屏测试达标；未覆盖 Windows 字体缩放与人工长期视觉体验。

## Task 7: 整卡拖拽、实时让位与 `smart_context_menu`
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 5, Task 6
- **Description**:
  - 编辑态改为整卡手势拖拽，移除右上角唯一拖拽手柄；保留删除/尺寸等小按钮的点击区域。
  - 使用完整组件作为拖拽 feedback，增加原位置占位、目标插入指示、实时让位、自动补位和边缘自动滚动。
  - 长按任意卡片区域或桌面右键调用 `smart_context_menu`：尺寸、移动到分区、移除、编辑状态；普通点击与长按手势不冲突。
  - 拖拽结束只提交一次最终顺序/分区，合并持久化；非法落点回弹。
- **Acceptance Criteria Addressed**: AC-4, AC-5
- **Test Requirements**:
  - `rule` TR-7.1: Widget/手势测试验证长按菜单、尺寸切换、普通点击不跳转、删除按钮不启动拖拽、拖拽完成后顺序与分区正确。
  - `rule` TR-7.2: 测试非法落点/拖出区域不改变布局，拖动过程中不逐次调用保存。
  - `rubric` TR-7.3: 拖拽体验；scale 1-5；1 = 仍只能拖手柄或反馈为胶囊，3 = 整卡可拖但让位/跨区/边缘滚动不完整，5 = 完整卡片跟手、实时让位、跨区和自动滚动自然；threshold >= 4；证据为 macOS 实际操作记录。
- **Completion Evidence**: 已移除右上角拖拽手柄并更新过时提示；普通模式长按/右键、编辑态更多按钮使用 `smart_context_menu`；编辑态整卡 `LongPressDraggable` 使用原尺寸完整卡片 feedback。修复 `DragTargetDetails.offset` 是浮层左上角而非指针的问题，改用源卡片按下 anchor 还原真实坐标。Widget 测试验证顺序保存、七种尺寸、跨区菜单移动和非法落点不变。隔离原生 macOS 测试实测 feedback=345×153 且其中包含 CPU 标题；完整 App 真实指针长按拖动后保存到节点并回读 revision=1。TR-7.1/7.2 通过；TR-7.3 自评 4/5：整卡、完整反馈、让位、跨区与自动滚动均有实现/测试证据，但人工手感和长列表边缘滚动的主观体验未评分。

## Task 8: 时钟、天气、气温组件与位置配置
- **Status**: `completed`
- **Priority**: medium
- **Depends On**: Task 6
- **Description**:
  - 增加组件目录项、渲染工厂和组件配置模型；时钟独立局部刷新。
  - 新增天气 service：Open-Meteo、超时、字段校验、15 分钟以上缓存、手动城市搜索/保存、IP 粗略定位及失败转手动。
  - 天气与气温共享数据；城市配置进入组件项并随布局同步，自动定位结果不写共享敏感配置或日志。
  - 提供加载、失败、重试和手动设置城市状态。
- **Acceptance Criteria Addressed**: AC-8
- **Test Requirements**:
  - `rule` TR-8.1: mock HTTP 测试覆盖成功解析、超时、非 200、缺字段、缓存有效期和手动城市参数；失败不返回伪造 0°。
  - `rule` TR-8.2: Widget 测试验证时钟格式化、天气/气温显示、失败重试和城市设置；城市配置序列化后可从节点文档恢复。
  - `rubric` TR-8.3: 信息可读性与隐私提示；scale 1-5；1 = 状态含糊或定位无说明，3 = 功能完整但提示较弱，5 = 数据/更新时间/错误清晰，自动定位明确为粗略位置且可手动覆盖；threshold >= 4；证据为界面与日志检查。
- **Completion Evidence**: `test/weather_service_test.dart` 11/11、`test/dashboard_ambient_cards_test.dart` 5/5 通过；真实 Open-Meteo 北京样例返回 temperature_2m/apparent_temperature/weather_code，字段与解析一致；真实节点 HTTP 验证杭州城市 config 原样往返。自动定位只在内存，共享配置仅 `{"mode":"auto"}`，失败不记录 IP/位置；天气与气温共享同坐标请求和 15 分钟缓存，失败显示错误/重试而非 0°。代码与界面证据支持隐私/可读性评分 4/5；最终视觉仍可在实测中复核。

## Task 9: 节点切换、生命周期与性能整合
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1, Task 4, Task 5, Task 8
- **Description**:
  - 统一处理节点切换、页面可见性、应用前后台、窗口缩放和编辑状态，避免旧节点数据/布局回流。
  - 指标、时钟、天气使用各自局部刷新，避免整页每秒重建；检查拖拽和轮询重建范围。
  - 对远程不可用、旧节点、空分区、空布局和首次加载做端到端状态收口。
- **Acceptance Criteria Addressed**: AC-1, AC-6, AC-7, AC-10
- **Test Requirements**:
  - `rule` TR-9.1: 集成测试或可复现脚本覆盖快速切换 A/B/本机、前后台切换、离开页面停止轮询、迟到响应丢弃。
  - `rubric` TR-9.2: 刷新性能与稳定性；scale 1-5；1 = 整页每秒重建/明显卡顿，3 = 无严重卡顿但存在多余重建，5 = 仅相关组件刷新、滚动和拖拽稳定；threshold >= 4；证据为 Flutter 构建计数测试或 performance 记录。
- **Completion Evidence**: 新增 A→B→本机连续切换回归；Widget 生命周期测试验证 paused 停止轮询、resumed 立即刷新、离开页面后不再请求；布局 fetch 缓存 await 后二次校验来源，页面 CRUD/拖拽/天气配置均携带来源代次。构建计数测试验证指标通知不重建 `DashboardScreen` 和功能卡，监听器已下沉到单张指标卡。TR-9.1 通过；TR-9.2 自评 4/5，有构建计数但无 timeline FPS 实测。

## Task 10: 全量回归、双端实测与交付
- **Status**: `blocked`
- **Priority**: high
- **Depends On**: Task 1, Task 3, Task 4, Task 7, Task 8, Task 9
- **Blocked By**: 提交/推送尚未获得用户明确授权，因此无法运行提交后的 GitHub Actions；真实双物理设备与 Windows UI 也不在当前可操作环境中。
- **Unblock Condition**: 用户明确授权提交/推送后，按 AGENTS.md 收窄文件、同步 origin/main、推送并跟踪最新 main run；Windows 由 CI 构建验证，双物理设备由用户或后续可操作环境补验。
- **Description**:
  - 运行定向 Dart 测试、analyze、Rust 节点测试、`cargo build --release --bin slime_node` 和 `scripts/full_regression.sh`。
  - macOS 构建并使用隔离数据目录实测：远程/本机指标、布局增删改、尺寸、整卡拖拽、关闭重开、天气和节点共享；Windows 以 CI 构建验证。
  - 按 AGENTS.md 只暂存本次文件，单一目的提交；推送后跟踪最新 main Actions 的 test、test-rust、build-windows、build-macos 和 build-headless-*。
- **Acceptance Criteria Addressed**: AC-1 至 AC-10
- **Test Requirements**:
  - `rule` TR-10.1: `scripts/full_regression.sh` 退出码 0，结论表无 FAIL；无头节点 release 构建通过。
  - `rule` TR-10.2: 所有新增/修改测试与 `flutter analyze` 通过；CI 对应提交的必需 job 全部成功，Windows 若无法本机运行需明确未实测。
  - `rubric` TR-10.3: 端到端体验；scale 1-5；1 = 主流程仍断裂，3 = 功能可用但有明显交互问题，5 = 指标、共享、分区、拖拽、天气主流程均符合规格且无明显回归；threshold >= 4；证据为实测记录和截图。
- **Completion Evidence（验证部分）**: I-1 修复后最终 Dart 定向套件 116/116 通过；本次涉及文件 analyze 无 issue；Rust 布局 10/10、统计 1/1；release `slime_node` 构建成功；`scripts/full_regression.sh` 100 通过 / 0 失败 / 3 跳过。隔离真实 macOS App + 真实无头节点完整链路 PASS：空偏好/沙箱凭据/临时数据目录、首装 11 组件、远程指标 `hasData && nodeStatsSupported && !hasError`、真实指针整卡拖拽、`get_dashboard_layout` 与磁盘 JSON 均为 revision=1 且组件集合不变。日志：`$TMPDIR/slime_dashboard_real_app_e2e6.log`。两个独立客户端实例的轮询收敛测试补充多设备共享证据。TR-10.1 与 TR-10.2 本地部分通过；CI 尚未运行，TR-10.2 不能整体关闭。TR-10.3 自评 4/5：macOS 主流程通过，真实双物理设备、Windows UI、天气人工选城和长期手感未实测。提交/推送等待用户明确授权。

**R4 追加证据**: 提交前复审又修复 A→B→A 指标残留、布局 stop/start 竞态、保活路由不可见轮询、旧 customization 测试、拖拽旧 hover 残留及平板真实卡片溢出；详见 Issue I-R4-1 至 I-R4-5。最终 11 个修改文件 `flutter analyze` 无 issue，响应式守卫 6/6，全仓 `flutter test --exclude-tags golden --no-pub` 实跑 **2305 passed / 4 skipped**、退出码 0。该结果只关闭本地 Dart 全量测试部分；CI、真实双物理设备、Windows UI 和人工长期体验仍未验证，Task 10 继续 blocked。

## Issue I-1: 节点断连后 CPU/内存仍显示旧值
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1, Task 9
- **Discovered By**: Review R2
- **Description**:
  - 远程节点成功采样后停机或断网，下一轮采集失败只设置 `hasError`，而 CPU/内存当前值仍读取保留的 `_lastSnapshot`，导致断连前数值继续显示。
- **Acceptance Criteria Addressed**: AC-1
- **Test Requirements**:
  - `rule` TR-I-1.1: 服务测试覆盖成功采样→节点不可达→恢复；失败时 `hasError=true`，恢复后清除错误并更新快照。
  - `rule` TR-I-1.2: Widget 测试验证断连后 CPU/内存当前值为 `--`，不显示旧实时百分比/容量；恢复后重新显示新值。
- **Notes**: 历史曲线和窗口峰值/均值是过去采样的统计，可保留；不得写入 0 或伪造新采样点。
- **Completion Evidence**: `_buildMetricData` 在 `hasError` 时将 CPU/内存当前值设为 `--`，恢复成功后由 `_hasError=false` 自动显示新快照。`system_metrics_service_test.dart` 用真实本地 HTTP 节点覆盖成功→503→恢复，验证失败不追加历史、恢复清除错误；`dashboard_dynamic_sections_test.dart` 验证旧 CPU/内存值消失、显示 `--`、恢复显示 55.0%/10240 MB。两文件合计 14/14 通过。TR-I-1.1/1.2 通过。

## Issue I-R4-1: A→B→A 快速回切时旧节点指标残留
- **Status**: `completed`
- **Priority**: high
- **Discovered By**: Review R4（双路独立复核）
- **Test Requirements**: 慢 A 请求在途，B 成功后切回 A；必须立即清空 B 的快照、计数与历史，旧 A 响应不得写入。
- **Completion Evidence**: 新增真实 HTTP 回归，修复前实际得到非空 B 快照而失败；将来源重置移到在途去重之前后，`system_metrics_service_test.dart` 4/4 通过。

## Issue I-R4-2: 布局同步可在 stop 后重启，保活分支不可见时继续轮询
- **Status**: `completed`
- **Priority**: high
- **Discovered By**: Review R4（双路独立复核）
- **Test Requirements**: 初始化 await 中 stop 不得再注册 Timer；`TickerMode` 隐藏保活分支时停止，恢复时立即刷新。
- **Completion Evidence**: 启动序号使旧 start 失效；页面合并生命周期与路由可见性。两个回归均先失败后通过；响应式导航相关测试与动态分区套件通过。

## Issue I-R4-3: 旧 customization 测试仍使用已替换的长按和手柄契约
- **Status**: `completed`
- **Priority**: high
- **Discovered By**: Review R4 与实际测试
- **Test Requirements**: 长按菜单进入编辑、整卡拖拽、删除补回和窄屏操作均按当前交互通过。
- **Completion Evidence**: `test/dashboard_customization_test.dart` 修复前 +2 -3，迁移后 5/5 通过；旧 `DashboardEditableItem`/`_EditControls` 已删除。

## Issue I-R4-4: 拖拽离开当前目标后旧插入位残留
- **Status**: `completed`
- **Priority**: medium
- **Discovered By**: Review R4（1/2 分歧，按源卡还原语义收敛）
- **Test Requirements**: 先形成有效换位预览，再回到源卡，预览必须还原；正常拖拽、跨区菜单和空白放置不得回归。
- **Completion Evidence**: 旧行为下新增断言实际为 `x=334.82`、预期 `22.8`；增加当前卡片标识和 `onLeave` 清理后通过，交互套件 22/22、随后相关套件 30/30 通过。

## Issue I-R4-5: 平板宽度下真实卡片内容溢出
- **Status**: `completed`
- **Priority**: high
- **Discovered By**: 全仓 `flutter test --exclude-tags golden` 的 `responsive_layout_guard_test.dart`
- **Test Requirements**: 768×1024、1024×1366、1366×1024、844×390 及桌面外壳守卫均无 RenderFlex 溢出。
- **Completion Evidence**: 指标标题单行省略；紧凑判断覆盖窄外框和移动布局；功能卡在一行高时独立压缩图标/间距并隐藏“进入”。`responsive_layout_guard_test.dart` 6/6 通过。
