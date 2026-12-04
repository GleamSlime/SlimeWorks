# 概览模块（Dashboard）

## 简介

概览页面（`DashboardScreen`）是应用的首页，以实时折线图展示系统资源与网络状态，并提供各主要功能模块的快速入口。

## 文件位置

| 文件 | 说明 |
|------|------|
| `lib/pages/dashboard_screen.dart` | 主页面（`DashboardScreen`，`BasePage` 子类） |
| `lib/core/services/system_metrics_service.dart` | 指标采集 Service（`ChangeNotifier`，GetIt 单例） |
| `packages/slime_rust/lib/rust/api/system_metrics.dart` | 系统指标 FFI（`SystemResourceSnapshot`） |

## 核心功能

### 1. 实时性能监控

采集逻辑在 `SystemMetricsService`：应用启动后即按 **1 秒**周期（`Timer.periodic(1s)`）采样，页面只通过 `ListenableBuilder` 订阅指标区，避免每秒重建整棵 Dashboard 树。窗口最小化/隐藏到托盘时调用 `setBackground(true)` 暂停采集，回到前台恢复。

| 指标卡 | 数据来源 | 说明 |
|--------|----------|------|
| CPU 占用率 | `rust_sys.SystemResourceSnapshot.cpuUsagePercent` | 本机 FFI；远程模式改调节点 `get_system_metrics` |
| 内存占用 | `SystemResourceSnapshot.memoryUsedMb / memoryTotalMb` | 同上 |
| 应用下行速率 | `SystemMetricsService.appRxKbps` | 节点请求流量统计 |
| 应用上行速率 | `SystemMetricsService.appTxKbps` | 节点请求流量统计 |
| 节点请求数 | `SystemMetricsService.nodeRequestCount` | 按秒求增量 |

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

### 3. 功能入口

概览页下方提供 6 张卡片式入口（通过路由跳转）：

- 数据捕获 → 抓包与流量处理
- 流水账 → 账单与收支
- 阿里云 → DDNS 与云服务状态
- 工具箱 → 压缩解压与解密
- 媒体库 → 多媒体集合管理
- 局域网传输 → 局域网文件互传

远程节点模式下，数据捕获、工具箱、局域网传输三张卡（`remoteUnsupported`）会被过滤，不显示。

## 响应式布局

- 入口与指标卡使用 `SliverGridDelegateWithMaxCrossAxisExtent`（最大列宽 `scaleW(320)`）：宽屏自动多列，窄屏退化为单列。
- 卡片高度取 `scaleW(200)` 并 clamp 到 160–260。

## 数据流向

```
本机: Rust FFI getSystemResourceSnapshot ─┐
远程: 节点 action get_system_metrics ─────┤
                                          ▼
                              SystemMetricsService（每秒采集，保留 60 点）
                                          │ notifyListeners
                                          ▼
                          DashboardScreen（ListenableBuilder 只重建指标区）
```

## 依赖服务

- `SystemMetricsService`（GetIt 单例，`ChangeNotifier`）：指标采集与历史曲线
- `NodeSettingsService`（GetIt 单例）：节点流量、节点指标、请求计数
- `rust_sys`：系统资源 FFI（`lib/src/rust/api/system_metrics.dart`）
