# 远程设备调试日志 - 实施计划

## Task 1: 建立客户端事件模型、脱敏、设备身份与设置服务
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 新增 debug 日志设置 Service（或在现有服务中增加内聚模块），持久化开关、稳定设备 ID、会话 ID；默认关闭，支持运行时监听。
  - 定义结构化事件与级别（debug/info/warn/error）、统一 JSON 序列化、字段长度限制和敏感信息脱敏器。
  - 复用 `device_info_plus`、`package_info_plus` 获取平台、机型和应用版本；版本不可得时安全降级。
  - 不修改自动故障快照 `NodeLogReporter` 的默认开启语义。
- **Acceptance Criteria Addressed**: AC-1、AC-3、AC-8
- **Test Requirements**:
  - `rule` TR-1.1: SharedPreferences 未写入时开关为 false；开启/关闭后值正确持久化，重新 init 可恢复；设备 ID 首次生成后保持稳定。
  - `rule` TR-1.2: 对嵌套 Map、URL query、大小写变体、`password/passwd/auth/code/token/cookie/authorization/sw_auth` 等键及常见 Bearer 文本完成打码；普通搜索词保留，超长值截断。
  - `rule` TR-1.3: 事件序列化不包含不可编码对象，单条消息与堆栈长度有硬上限，异常输入不得抛出到业务调用方。
- **Notes**: 设备 ID 使用 UUID 即可，不引入真实硬件标识；敏感键清单和正则集中维护，供采集与测试共用。
- **Completion Evidence**: `debug_log_models.dart`、`debug_log_settings.dart` 已实现；`test/debug_log` 中默认开关、ID 稳定、嵌套/camelCase/URL/Bearer/Cookie 打码、长度截断和 JSON 安全测试通过（`flutter test --no-pub test/debug_log`，9 项全绿中的对应用例）。

## Task 2: 实现全局操作采集、Loggers 桥接与有界批量上报
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 新增 debug 日志采集器：路由 observer、根节点指针监听、焦点/可编辑文本监听、`Loggers` 级别日志桥接。
  - 点击记录当前路由、坐标及可提取的控件文本/tooltip/语义标签/Key；输入记录字段标识、聚焦/变化/提交/失焦和值，密码字段由 `obscureText` 与脱敏器双重处理。
  - 在 `NodeSettingsService._performNodeCall` 周边增加轻量 action 轨迹：参数摘要、耗时、地址尝试、重试、成功/业务失败/传输失败；日志上报自身必须排除。
  - 建立有界队列、定时/定量 flush、失败退避、恢复后发送、前后台/退出冲刷；远程模式跟随全局节点，本机模式在节点运行时发送到 `127.0.0.1`，未运行则不启动。
  - 上报走独立静默通道，不参与相同请求合并、失败弹窗、自动故障上报和递归日志。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-3、AC-8
- **Test Requirements**:
  - `rule` TR-2.1: 开关关闭时采集器不产生交互事件；开启后点击、输入、导航和 action 事件进入队列，字段包含时间/设备/会话/级别/类别。
  - `rule` TR-2.2: 队列超过容量时丢弃最旧 debug 事件且不无限增长；发送失败执行有限退避，不抛异常、不阻塞调用方、不触发 `reportFailure` 循环。
  - `rule` TR-2.3: 上报 payload 与节点 action 契约一致，且 `report_debug_logs` 不会被再次记录为普通 action 或触发自身上报。
  - `rule` TR-2.4: 本机节点未运行时安全跳过；运行时使用本机授权凭据，远程节点使用当前全局节点与既有鉴权。
- **Notes**: 文本监听优先通过 `FocusManager` 找到当前 `EditableTextState` 并绑定 controller，不替换全局 `TextInput` 消息处理器；输入变化需去抖/合并，避免每个字符都产生 HTTP 请求。

## Task 3: 实现节点设备日志归档、解析、筛选、限额与清理
- **Status**: `pending`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 在 `slime_logger` 或节点日志模块中新增结构化设备日志写入：独立 `debug_<deviceKey>_<YYYY-MM-DD>.log`，逐行 JSON，转义换行，保留客户端时间并补节点接收时间。
  - 对设备 ID 做严格白名单与必要的不可逆短哈希消歧；限制单批行数、单条大小、单设备每日字节数/行数。
  - 实现设备列表、日期列表、组合查询与下载所需的读取/解析：设备、起止时间、级别、关键词、分页游标、排序和最大扫描量；旧文本行按原始内容兼容。
  - 复用现有 30 天清理，确保新文件被清理；设置文件等非日志文件不被误删。
- **Acceptance Criteria Addressed**: AC-3、AC-4、AC-6、AC-8
- **Test Requirements**:
  - `rule` TR-3.1: 两台设备同日写入生成两个文件，同设备跨日切换文件；重启后可从磁盘列出设备、日期、大小和最后活跃信息。
  - `rule` TR-3.2: `../`、绝对路径、分隔符、控制字符和伪造日期不能造成越界路径；符号链接不能逃逸日志目录。
  - `rule` TR-3.3: 设备/时间/级别/关键词组合过滤与分页边界正确，坏行不影响其他事件；超过扫描上限返回明确错误或可继续的游标。
  - `rule` TR-3.4: 超配额写入被拒绝且不 panic；清理只删除超期 `.log` 文件并保留当天及非日志设置文件。
  - `rule` TR-3.5: 节点写入前再次脱敏嵌套参数和常见敏感文本，原始秘密不出现在归档中。
- **Notes**: 查询结果只来自固定日志目录中的 `debug_*.log`，不接受客户端传入完整路径。

## Task 4: 增加节点接收/设置/查询 action 与无头配置
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 3
- **Description**:
  - 在 `handlers.rs` 增加 `report_debug_logs`、`get_debug_log_settings`、`set_debug_log_access`、`list_debug_log_devices`、`query_debug_log_events`，并保持旧 `report_client_log` 兼容。
  - `report_debug_logs` 不受读取开关限制，但必须鉴权、限批、脱敏和限额；查询类 action 在读取开关关闭时拒绝，设置读取开关本身始终可用。
  - 将 `debug_log_http_enabled` 默认 false 持久化到节点日志目录的原子替换 JSON；运行时修改立即生效。
  - `slime_node` 增加配置文件、`SLIME_NODE_DEBUG_LOG_HTTP` 与 `--allow-debug-log-http/--no-...` 启动项；显式启动配置优先，未显式指定时使用持久化值。
  - 增加客户端专用调用封装与请求大小/超时约束。
- **Acceptance Criteria Addressed**: AC-2、AC-5、AC-8、AC-9
- **Test Requirements**:
  - `rule` TR-4.1: action 参数缺失、类型错误、空批次、超大批次均返回明确错误；合法批次返回接受数与服务器时间。
  - `rule` TR-4.2: 读取关闭时设备列表/查询 action 返回“未开启”错误，开启后成功；设置状态在节点重启后按既定优先级恢复。
  - `rule` TR-4.3: `cargo build --release --bin slime_node` 成功，`--help` 与配置解析测试覆盖新选项，节点初始化不依赖 Flutter。
- **Notes**: 不把开关塞进 Flutter SharedPreferences 冒充节点状态；PC 查询以节点返回值为准。

## Task 5: 增加节点日志 HTTP API、授权与安全响应头
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 4
- **Description**:
  - 在生产原生 TCP 路由与 `router.rs` hyper 分支保持一致地提供 `/logs` 静态壳、静态 JS/CSS，以及 `/logs/api/devices`、`/logs/api/events`、`/logs/api/download`。
  - 数据 API 只接受 `X-SW-Auth`，不接受 `sw_auth` query；执行现有授权与日志访问开关检查。`/logs` 与静态资源可公开返回不含数据的页面壳。
  - 增加请求/查询参数长度限制、安全响应头、`nosniff` 与内容安全策略；所有用户内容由前端 `textContent` 渲染。
  - 下载复用相同筛选与授权，不提供任意路径下载。
- **Acceptance Criteria Addressed**: AC-4、AC-5、AC-6、AC-8
- **Test Requirements**:
  - `rule` TR-5.1: 无授权码节点在回环可访问；配置授权码时，未带或错误 `X-SW-Auth` 返回 401；日志 API 使用 `?sw_auth=` 仍被拒绝。
  - `rule` TR-5.2: 开关关闭时数据 API 返回 403 且不含设备信息；开启后授权请求成功，关闭后立即拒绝；静态壳不含日志数据。
  - `rule` TR-5.3: 非法设备/日期/级别/时间范围/游标返回 400，未知路径与错误方法保持既有 404 行为。
- **Notes**: 鉴权逻辑集中在 `is_authorized` 与日志处理器两层，避免只改 hyper 测试分支而漏掉生产 TCP 路径。

## Task 6: 实现节点内置日志筛选网页
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 5
- **Description**:
  - 使用少量原生 HTML/CSS/JS 实现无外部 CDN 的响应式页面：授权码输入（仅内存）、节点状态、设备、日期/时间、级别、关键词筛选。
  - 提供结果列表、级别色标、长消息/堆栈展开、手动与可选自动刷新、加载更多、重置、下载；区分未授权、未开启、无设备、无匹配、网络/查询失败。
  - 不使用 `innerHTML` 插入日志内容；不把授权码写入 URL、localStorage 或日志。
- **Acceptance Criteria Addressed**: AC-6、AC-10
- **Test Requirements**:
  - `rule` TR-6.1: 浏览器中完成授权、选择设备、组合筛选、重置、加载更多和下载；请求参数与结果条数和测试数据一致。
  - `rule` TR-6.2: 构造含 `<script>`、HTML 和超长堆栈的日志，页面只按文本显示，不执行脚本、不破坏布局。
  - `rubric` TR-6.3: 桌面与手机浏览器可用性；scale 1-5；1=溢出且状态难辨，3=主要功能可用但视觉粗糙，5=层级清晰、状态完整、无横向溢出且适合长日志阅读；threshold >= 4；证据为两种视口实测/截图。
- **Notes**: 样式与节点现有无面板的现状无关，保持克制、直接、适合运维工具即可，不引入前端构建链。

## Task 7: 扩展 PC 日志中心的“设备日志”模式
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 4
- **Description**:
  - 在 `SentryLogScreen` 增加“设备日志”模式，保留 Sentry 与应用日志现有行为；新增对应 ViewModel，管理节点、设备、时间、级别、关键词、分页、加载与错误状态。
  - 远程模式使用 `resolveNodeSelection` 跟随全局节点；本机模式允许按既有规则选择节点。
  - 复用现有过滤栏、列表、级别色标、主题与滚动组件；提供刷新、自动刷新、加载更多和导出。
  - 读取开关关闭时显示明确空态与“在当前节点开启”操作；设置操作经节点 action 完成。
- **Acceptance Criteria Addressed**: AC-7、AC-10
- **Test Requirements**:
  - `rule` TR-7.1: ViewModel 发出的设备/时间/级别/关键词/分页参数正确；响应按时间合并展示，加载更多不重复；切换节点后旧响应不能覆盖新节点数据。
  - `rule` TR-7.2: 远程模式全局节点变化后查询目标随之变化，页面私有选择不覆盖；401、节点离线、访问未开启和无数据有不同错误文案。
  - `rule` TR-7.3: 现有 Sentry/应用日志 widget 测试不新增失败，设备日志页在窄桌面窗口无 RenderFlex 溢出。
  - `rubric` TR-7.4: 与现有日志中心视觉/交互一致性；scale 1-5；anchors 同 AC-10；threshold >= 4；证据为桌面实测与截图。
- **Notes**: 不把设备日志筛选面板加入移动端设置页；路由仍保持桌面专用。

## Task 8: 接入 App 设置开关与本机/远程状态展示
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 2、Task 4
- **Description**:
  - 在设置页合适的位置新增“调试日志模式”卡片：开关、设备 ID、当前上报目标、队列/最近发送状态、隐私与流量说明。
  - 提供“节点日志访问”设置区（PC 可见）：显示当前节点读取开关并允许开启/关闭，说明网页入口 `http://<节点地址>/logs`；App 移动端不展示完整筛选器。
  - 开关变化即时通知采集器；初始化链在 NodeSettingsService 之后接入 DebugLogService，并注入真实应用版本。
  - 更新 `docs/settings.md` 与 `docs/README.md` 的路由/日志说明，保持现有文档风格。
- **Acceptance Criteria Addressed**: AC-1、AC-7、AC-10
- **Test Requirements**:
  - `rule` TR-8.1: 设置 widget 展示默认关闭状态，点击后 Service 与 UI 同步；重启后状态恢复；远程目标名称随全局节点变化。
  - `rule` TR-8.2: 未运行本机节点时显示“仅保留本地日志”，不自动启动节点；PC 修改读取开关后重新查询状态一致。
  - `rubric` TR-8.3: 设置信息层级与现有卡片一致；scale 1-5；1=布局破坏/说明缺失，3=可用但文案或间距明显不一致，5=目标、状态、隐私提示清楚且无溢出；threshold >= 4；证据为 `flutter analyze`、设置页 widget/桌面实测。
- **Notes**: 所有尺寸/颜色/文字样式使用 `AppTheme`；不新增散落的硬编码样式。

## Task 9: 全量回归、独立评审问题修复与交付验证
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: Task 5、Task 6、Task 7、Task 8
- **Description**:
  - 为新增 action/HTTP 能力补充 `scripts/full_regression.sh` 小节或等价自动化检查：冷启动、上报、设备列表、组合查询、关闭开关、错误参数与路径穿越。
  - 运行格式化、Dart 定向测试、Rust 节点/slime_logger 测试、`scripts/full_regression.sh`、无头 release 构建和 `scripts/precommit_gate.sh`；对照基线确认全量 Flutter 测试不新增失败。
  - 队列完成后进入独立 Review，修复所有 actionable finding，并为每个发现建立回归 issue。
- **Acceptance Criteria Addressed**: AC-1 至 AC-10
- **Test Requirements**:
  - `rule` TR-9.1: `bash scripts/full_regression.sh` 无 FAIL，既有 `report_client_log`、鉴权、上传与幽灵 ID 等回归保持通过。
  - `rule` TR-9.2: `cargo test` 相关模块、`cargo build --release --bin slime_node` 与定向 `flutter test` 退出码 0。
  - `rule` TR-9.3: `bash scripts/precommit_gate.sh` 退出码 0；若 golden 失败，按仓库基线 worktree 对比确认无新增失败。
  - `rule` TR-9.4: 独立 Review 的每个 AC 都有可核验证据，所有 actionable finding 均已修复并复测；最终 Review 结果为 pass。
- **Notes**: 不把整份回归日志贴入上下文，只读取失败小节；提交只 add 本次涉及的显式路径，不触碰用户已有的无关改动，推送前按用户偏好确认。
- **Completion Evidence（截至 2026-12-05）**:
  - Task 1/2：`test/debug_log` 共 14 项通过，覆盖默认关闭与持久化、设备 ID、脱敏（含带空格引号值、Authorization）、队列上限/退避/强制冲刷、真实点击与输入、远程节点跟随、导出筛选、360px 设备日志页与设置页排版、开关即时更新。
  - Task 3/4：`cargo test --lib node_server::` 99 项通过，其中 `debug_logs` 11 项；覆盖多设备/日期、组合筛选、游标绑定、坏行隔离、配额、全局设备/字节限制、路径与符号链接、元数据链接、极端时间参数、设置持久化和 HTTP 400/401/403/200。
  - Task 5/6：`scripts/full_regression.sh --only Q` 15 项通过；完整核心回归此前 97 项通过、0 失败。真实节点验证默认 403、授权后查询、query auth 拒绝、路径穿越拒绝、关闭即时失效。浏览器完成授权、筛选、重置、详情、XSS 文本化验证；390px CDP 实测 `innerWidth=scrollWidth=390`。
  - Task 7/8：PC 设备日志、时间精度到分钟、当前筛选全量导出、节点切换代次保护和设置开关已接入；`flutter analyze --no-pub` 全量无 issue。尚未做真实 macOS App 桌面端点击验收，AC-7/AC-10 的桌面人工证据仍待补，不以 widget 测试冒充。
  - Task 9：`cargo build --release --bin slime_node` 成功。全量 `flutter test --no-pub` 完成：2206 通过、4 跳过、109 失败；失败清单未包含 `test/debug_log`、日志中心或诊断设置，日志以 golden 像素差异为主。尚需按仓库要求与 `HEAD^` 基线比较失败集合，并运行 `precommit_gate.sh`；因此 Task 9 仍为 `in_progress`，不得标记最终完成。
