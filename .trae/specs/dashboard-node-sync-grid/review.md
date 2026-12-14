# 概览面板节点数据、共享布局与自由分区 - Review

# Review R1
- **Result**: `blocked`
- **Checks Performed**:
  - `flutter analyze`：Dashboard 页面、`lib/pages/dashboard/`、指标/天气/节点客户端及新增测试，最终目标无 issue。
  - `flutter test`：布局模型/迁移/同步、网格算法、天气、环境卡片、节点速率、组件契约、动态分区、响应式、节点切换等定向套件通过；最后一次完整集合为 102/102，后续新增同步错误用例后相关 23/23 通过。
  - `cargo test --lib node_server::dashboard_layout::tests`：10/10；`node_stats::tests`：1/1。
  - `cargo build --release --bin slime_node`：成功。
  - `bash scripts/full_regression.sh`（Flutter 3.50.1 PATH）：100 通过 / 0 失败 / 3 跳过。
  - 真实 release 节点 HTTP：未授权 401、ping/OPTIONS/上传不计数；指标请求计数与累计字节可回读；布局保存/读取、revision、中文与天气配置往返通过。
  - macOS Debug 构建：`✓ Built build/macos/Build/Products/Debug/史莱姆工坊.app`。
  - 真 App 隔离冒烟：`integration_test/real_app_smoke_test.dart` R0 拒绝继续，隔离环境发现异常，测试实例已停止。
- **Evidence**:
  - 自动化测试日志位于 `$TMPDIR/slime_dashboard_final_tests.log`、`slime_dashboard_tests.log`、`slime_dashboard_rust_tests.log`。
  - 节点回归日志：`$TMPDIR/slime_works_regress/20261210-002408/`。
  - 真实 HTTP 验证日志：`$TMPDIR/slime-dashboard-http.RyzfkB/`。
  - macOS 构建日志：`$TMPDIR/slime_dashboard_real_app_run2.log`。
  - 真 App 测试日志显示 R0 数据目录断言失败；日志同时出现真实节点 M2 的连接尝试。新建测试 PID 已退出，`/Applications/史莱姆工坊.app` 正式进程未终止；正式数据目录最近 8 分钟未发现新写入。
- **Checkpoint Results**:
  - CP-R1（规则：节点统计/布局契约/同步/网格/天气/拖拽自动化）：`pass`，证据为上述测试与真实节点 HTTP。
  - CP-R2（规则：macOS 真 App 数据隔离与窗口主流程）：`blocked`；隔离自检未通过，不能把 widget 测试当成真实窗口实测。
  - CP-U1（评分：分区可理解性、尺寸视觉、拖拽手感，阈值 >=4）：`blocked`；缺少可信隔离环境下的真实截图/操作记录。
- **Findings**:
  - 暂无独立代码审查结论；等待只读 reviewer。
  - ENV-1：`actionable`（测试环境）；真 App 的 HOME/CFFIXED_USER_HOME 隔离未被 R0 接受，且可能读取既有节点配置。不得在未解决隔离前继续真实窗口自动化。
- **Recommended Issues**:
  - 解决真 App 数据目录覆盖后，补做远程指标、共享布局、分区 CRUD、七种尺寸、整卡拖拽、天气与重启恢复实测；Windows 由 CI 验证。

# Review R2
- **Result**: `fail`
- **Checks Performed**:
  - 全新只读 reviewer 核对首装修复后的 Dart/Rust 实现、异步来源校验、保存队列、指标采集和节点契约。
  - 复核 fetch 缓存 await 后二次校验、`DashboardLayoutMutationContext`、未知组件保留、首装空文档守卫均在最新代码中。
- **Evidence**:
  - reviewer 确认除以下 P1 外，其余重点路径未发现可证实 P0/P1；首装问题已修复且不计入本轮失败。
  - 真实隔离 macOS App + 节点主链路此前通过；本轮未重复运行 App。
- **Checkpoint Results**:
  - CP-R1（节点统计/布局契约/同步/网格/天气/拖拽自动化）：`fail`，映射 I-1。
  - CP-R2（macOS 真 App 数据隔离与窗口主流程）：`pass`，完整隔离 App 已验证首装、远程指标、真实拖拽和节点落盘。
  - CP-U1（分区/尺寸/拖拽评分）：`pass`（实现者自评 4/5，reviewer 未提出新的可证实阻断）；真实双物理设备、Windows 与长期手感仍未实测，由 CI/后续体验补充。
- **Findings**:
  - I-1：`actionable` / P1；远程节点成功采样后断连，`_refresh` 仅设置 `hasError` 并保留 `_lastSnapshot`，CPU/内存卡又只判断 `snapshot == null`，因此继续显示断连前的 CPU/内存当前值，而不是 `--`。违反 FR-1、AC-1。
- **Recommended Issues**:
  - 修复 CPU/内存当前值在 `hasError` 时的显示，并补“成功→失败→恢复”的服务与 Widget 回归。

# Review R3
- **Result**: `blocked`（代码审查 `pass`；完整交付门禁尚有外部阻塞）
- **Checks Performed**:
  - 全新只读 reviewer 复核 I-1 修复及本机节点统计失败、来源切换、部分统计不可用等相邻状态路径。
  - 实现者使用 Flutter 3.50.1 运行完整定向套件 116/116 通过，并分析本次涉及文件无 issue；reviewer 本机默认 Flutter 3.47.5 无法编译当前 SDK 要求的测试，因此未独立复跑。
- **Evidence**:
  - I-1 闭合：CPU/内存当前值在 `hasError` 时为 `--`，恢复后显示新快照；成功→503→恢复服务测试和 Widget 显示测试均由实现者运行通过。
  - reviewer 未发现该修复引入新的可证实 P0/P1，并明确“最新整体 Review 在代码范围内可以 pass”。
- **Checkpoint Results**:
  - CP-R1（节点统计、布局同步、动态分区、网格、天气、拖拽与生命周期）：`pass`。
  - CP-R2（隔离真实 macOS App + 真实节点主链路）：`pass`。
  - CP-U1（分区/尺寸/拖拽评分）：`pass`（实现者自评 4/5；长期人工手感未单独评分）。
  - CP-D1（提交后 CI、Windows 构建、真实双物理设备与完整多端验收）：`blocked`；尚无用户提交/推送授权，Actions 未运行，真实双设备和 Windows UI 未实测。
- **Findings**:
  - 无剩余 actionable 代码发现；I-1 已验证闭合。
- **Recommended Issues**:
  - 获得提交/推送授权后执行聚焦提交、同步 main、推送并跟踪 Actions；不要把当前 blocked 交付项报告为 CI 或多端实测通过。

# Review R4 — 提交前复审修复与全量测试
- **Result**: `pass`（本地代码复审问题已闭环；CI 与多端交付验证不在此结论内）
- **Findings And Fixes**:
  - I-R4-1（major）：A 慢请求期间 A→B→A，同 sourceKey 的在途去重先于来源重置，导致 B 的快照/历史留在 A 名下。已把来源变化、generation 递增、`_resetSeries` 和通知移到在途去重之前；新增真实 HTTP A/B/A 回归，修复前实际得到 B 的非空快照，修复后 `system_metrics_service_test.dart` 4/4 通过。
  - I-R4-2（major）：`startSync` 在 await 期间被 `stopSync` 后仍会注册 Timer；保活分支切走也没有路由可见性处理。已增加 `_syncStartSequence`，await 后校验启动有效性；页面合并应用生命周期与 `TickerMode` 可见性，隐藏时停止、恢复时启动。新增初始化等待中停止回归（修复前多一次 fetch）及 `TickerMode` 隐藏/恢复 Widget 回归（修复前隐藏后继续轮询），均转绿。
  - I-R4-3（major）：`dashboard_customization_test.dart` 三个旧用例仍假设长按直接进入编辑、拖动旧手柄。迁移为长按菜单选择“进入编辑”和整卡长按拖到内存卡；该文件实测 5/5 通过。无页面引用的 `DashboardEditableItem`/`_EditControls` 已删除。
  - I-R4-4（1/2 分歧项，按明确手势收敛）：源卡或无效目标的 hover 不更新会留下旧插入位。新增当前 `_hoverCardId` 与卡片 `onLeave`，无法计算目标或离开当前卡片时清除预览；旧行为下“回到源卡后 CPU 仍停在预览位置”的断言实际失败，修复后通过。正常整卡拖拽、跨区菜单和空白拖放测试通过。
  - I-R4-5（minor）：尺寸能力声明与真实内容矩阵不足。未发现具体不适用尺寸，因此没有凭空禁用组件；新增真实指标、功能和时钟卡在 1280/390 × 七尺寸的无异常测试。账本/电力/米家因测试环境缺服务只显示错误卡，未计入真实内容覆盖。
  - I-R4-6（全量测试新发现，major）：响应式守卫在 768/1024/1366 平板档发现指标标题行、数值区和功能卡底部溢出。根因是卡片外框宽高未扣除 padding，且功能卡为纵向结构，宽卡仍可能只有一行高。已让紧凑判断覆盖窄外框/移动布局，功能卡在 `height<200` 时独立压缩图标和间距并隐藏“进入”，标题单行省略。`responsive_layout_guard_test.dart` 6/6 通过。
- **Verification**:
  - `flutter analyze` 最终 11 个本次文件：`No issues found!`。
  - Dashboard 完整集合一次通过：143 passed / 1 skipped；密度修复后相关交互套件 30/30 通过。
  - `responsive_layout_guard_test.dart`：6/6 通过。
  - 全仓 `flutter test --exclude-tags golden --no-pub` 初次运行暴露 I-R4-6；修复后最终实跑 **2305 passed / 4 skipped**，退出码 0，`All other tests passed!`。日志：`/tmp/full_flutter_after_dashboard_review2.log`。
- **Unchanged Scope**:
  - 本轮未修改 Rust、节点 action、存储协议或天气服务；既有 Rust 单测、headless 构建、100/0/3 节点回归和真实 macOS App 主链路证据仍属于修改前的核心实现。
  - 本机节点开关的流量/请求历史是否应跨口径清空仍为产品语义待确认项，未擅自更改。
  - 真实双物理设备、Windows UI、长期人工天气选城/拖拽手感和 GitHub Actions 仍未验证。
