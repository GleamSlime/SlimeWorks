# 概览模块（Dashboard）

## 简介

概览页面（`DashboardScreen`）是应用的首页，以实时折线图展示当前数据源的系统资源与节点请求状态，并提供可自由分区、排序和调整尺寸的功能入口、业务洞察、时钟、天气与气温组件。

## 文件位置

| 文件 | 说明 |
|------|------|
| `lib/pages/dashboard_screen.dart` | 主页面（`DashboardScreen`，`BasePage` 子类） |
| `lib/pages/dashboard/dashboard_layout_document.dart` | 布局 v2、分区/组件校验、七种尺寸与 CRUD |
| `lib/pages/dashboard/dashboard_grid_layout.dart` | 桌面 12 列/窄屏 4 列流式占位与自动补位 |
| `lib/pages/dashboard/dashboard_layout_service.dart` | 本机/当前节点布局仓库、保存队列、5 秒轮询与竞态隔离 |
| `lib/pages/dashboard/widgets/dashboard_ambient_cards.dart` | 时钟、天气、气温与城市选择 |
| `lib/core/services/weather_service.dart` | Open-Meteo 天气、城市搜索与 IP 粗略定位 |
| `rust/src/node_server/dashboard_layout.rs` | 节点布局校验、JSON 持久化与 revision 单调递增 |
| `rust/src/node_server/node_stats.rs` | `/node/call` 进程生命周期累计统计 |
| `lib/core/services/system_metrics_service.dart` | 指标采集 Service（`ChangeNotifier`，GetIt 单例） |
| `packages/slime_rust/lib/rust/api/system_metrics.dart` | 系统指标 FFI（`SystemResourceSnapshot`） |

## 核心功能

### 1. 实时性能监控

采集逻辑在 `SystemMetricsService`：应用启动后即按 **1 秒**周期（`Timer.periodic(1s)`）采样，每张指标卡通过自己的 `ListenableBuilder` 订阅，避免每秒重建分区、功能入口、环境卡片和整棵 Dashboard 树。窗口最小化/隐藏到托盘时调用 `setBackground(true)` 暂停采集，回到前台恢复。快速切换节点时以来源和代次丢弃迟到响应，避免 A 节点数据覆盖 B 节点。

| 指标卡 | 数据来源 | 说明 |
|--------|----------|------|
| CPU 占用率 | `rust_sys.SystemResourceSnapshot.cpuUsagePercent` | 本机 FFI；远程模式改调节点 `get_system_metrics` |
| 内存占用 | `SystemResourceSnapshot.memoryUsedMb / memoryTotalMb` | 同上 |
| 节点下行速率 | `SystemMetricsService.appRxKbps` | `/node/call` 响应字节速率；远程统计所选节点，本机节点启用时统计回环节点 |
| 节点上行速率 | `SystemMetricsService.appTxKbps` | `/node/call` 请求字节速率；口径同上 |
| 节点请求数 | `SystemMetricsService.nodeRequestCount` | 读取 `node_requests_total`，历史曲线为采样间隔内完成的请求增量 |

远程 `get_system_metrics` 额外返回 `node_requests_total`、`node_uplink_bytes`、`node_downlink_bytes`，统计通过鉴权、JSON 解析成功且非 ping 的 `/node/call`；成功和业务错误都计数，媒体流、上传、OPTIONS 与健康检查不计。这里的上行是客户端请求体、下行是节点响应体，不是网卡总流量。上下行速率由累计字节差除以真实采样间隔计算，节点重启导致计数回退时只重建基线。旧节点缺少这些字段或节点统计查询失败时显示不可用（`--`），不能把缺失值当成真实的零。节点断连导致整轮资源采集失败时，CPU/内存当前值同样显示 `--`，但本次数据源已有的历史曲线和窗口统计保留；失败轮次不会追加 0 或伪造采样，恢复成功后自动显示新值。

每项指标保留最近 **60 个**采样点（`kMetricsHistoryLength = 60`），绘制滚动折线图。切换数据源（本机 ↔ 节点）时会清空全部曲线，避免不同来源的数据拼在一起。

### 2. 对外字段

```dart
// SystemMetricsService
rust_sys.SystemResourceSnapshot? lastSnapshot  // 最近一次 CPU + 内存快照
double appRxKbps, appTxKbps                   // 实时网速 kB/s
int nodeRequestCount                          // 节点请求计数
bool hasData                                  // 最近一次采集是否成功
List<double> cpuHistory, memHistory            // 折线图历史数组
List<double> rxHistory, txHistory, reqHistory
```

### 3. 动态分区与组件

- 大区不再固定为“系统状态 / 业务概览 / 功能模块”。用户可新建、重命名、上移/下移和删除分区；删除非空分区时可把组件迁移到其他分区。
- 组件库可选择目标分区，支持指标、业务洞察、功能入口、时钟、天气和气温。卡片可跨区移动、移除和调整尺寸。
- 普通模式长按或桌面右键通过 `smart_context_menu` 打开菜单；编辑态可整卡按住拖拽，拖拽反馈为完整组件，支持实时让位、跨区放置、自动补位和边缘自动滚动。
- 远程节点模式下，数据捕获、工具箱、局域网传输等本机依赖入口（`remoteUnsupported`）只在可见副本中过滤，不修改节点文档中的原组件及其配置。

### 4. 布局存储与节点同步

布局文档 `schemaVersion=2`，包含 `revision`、`updatedAt` 和有序 `sections`；每个组件项保存 `widgetId`、`size` 与 `config`。旧版 `dashboard_widget_ids_v1` 仅在本机按指标/洞察/功能迁移一次。

- **本机模式**：读写 SharedPreferences 的 `dashboard_layout_v2`。
- **远程模式**：调用节点 action `get_dashboard_layout` / `save_dashboard_layout`，文件位于节点数据目录 `dashboard/dashboard_layout.json`；缓存按节点 ID 隔离，不把本机自定义布局冒充远程布局。
- 进入页面、切换节点和回前台立即刷新，可见时每 **5 秒**轮询；保存采用串行队列和 debounce，节点磁盘 revision 单调递增。编辑或拖拽期间的新版本暂存，不覆盖草稿；保存失败保留修改并提供重试。
- 节点从未保存布局时返回 `revision=0 / updatedAt=null` 的空壳，客户端用该节点缓存或默认组件播种并自动保存；不会把本机自定义布局复制到远程节点。`revision>=1` 的空文档则是用户主动删空的有效布局，不会被重新填满。
- 异步变更携带来源节点与代次，节点切换后拒绝旧文档提交。节点严格校验重复 ID、非法尺寸/标题、组件数量和文档大小；损坏文件不会被后续保存静默覆盖。
- 时钟、天气和气温默认不加入老用户布局。天气使用 Open-Meteo，自动位置仅通过 ipapi.co 做 IP 级粗略定位；手动城市坐标随组件配置同步，自动定位结果不写入共享文档。

## 响应式布局

- 宽度大于 600px 使用 **12 列**，不超过 600px 使用 **4 列**；宽度系数仍由 `AppTheme.metrics` / `scaleW()` 统一计算。
- 支持 `default`、`small`、`medium`、`large`、`long`、`wide`、`tall` 七种尺寸；网格按文档顺序扫描空位，支持 tall/large 旁边补位，不保存自由像素坐标或任意空白。

## 数据流向

```
本机: Rust FFI getSystemResourceSnapshot ─┐
远程: 节点 action get_system_metrics ─────┤
                                          ▼
                              SystemMetricsService（每秒采集，保留 60 点）
                                          │ notifyListeners
                                          ▼
                          各指标卡 ListenableBuilder（仅指标卡局部重建）
```

## 依赖服务

- `SystemMetricsService`（GetIt 单例，`ChangeNotifier`）：指标采集与历史曲线
- `NodeSettingsService`（GetIt 单例）：节点流量、节点指标、请求计数、布局 action 与当前节点选择
- `DashboardLayoutService`（GetIt 单例）：布局文档、草稿、远程同步与节点竞态隔离
- `WeatherService`（GetIt 单例）：天气、城市搜索与粗略定位
- `rust_sys`：系统资源 FFI（`lib/src/rust/api/system_metrics.dart`）
