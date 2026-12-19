# 设置模块（Settings）

## 简介

设置页面集中管理应用主题、节点连接、媒体质量、AI 集成等全局配置。关键数据通过 `SharedPreferences` 持久化，状态变更实时通过 GetX/GetIt 响应式传播到各界面。

## 文件位置

| 文件 | 说明 |
|------|------|
| `lib/pages/settings/settings_page.dart` | 主页面（`SettingsPage`，`TabController`） |
| `lib/pages/settings/components/theme_settings_tab.dart` | 主体设置 Tab |
| `lib/pages/settings/components/node_settings_tab.dart` | 节点设置 Tab |
| `lib/pages/settings/components/ollama_settings_tab.dart` | Ollama AI 设置 Tab（挂在节点设置下） |
| `lib/pages/settings/components/media_settings_tab.dart` | 媒体库设置 Tab（挂在「其他设置 → 资源库」下） |
| `lib/pages/settings/components/extract_settings_tab.dart` | 解压工具设置 Tab（桌面端本机模式） |
| `lib/pages/settings/components/aliyun_settings_tab.dart` | 阿里云设置 Tab（桌面端） |
| `lib/pages/settings/components/manga_settings_tab.dart` | Manga 设置 Tab（本机模式） |
| `lib/pages/settings/components/game_settings_tab.dart` | 游戏设置 Tab（本机模式） |
| `lib/pages/settings/components/music_player_settings_tab.dart` | 播放器设置 Tab（桌面端） |
| `lib/pages/settings/components/sentry_settings_tab.dart` | Sentry 设置 Tab（桌面端本机模式） |
| `lib/pages/settings/components/debug_log_settings_tab.dart` | 诊断日志开关、上报状态与节点日志访问开关 |
| `lib/core/services/debug_log/` | 客户端操作采集、脱敏、有界队列和节点查询 |
| `lib/pages/settings/components/mock_mode_tab.dart` | Mock 演示 Tab（debug 本机模式） |
| `lib/pages/settings/components/settings_tab_placeholder.dart` | 占位 Tab（账户、通知） |
| `lib/core/services/node/node_settings_service.dart` | 节点配置 Service（`GetxService`） |
| `lib/core/services/media_prefs_service.dart` | 媒体偏好 Service（`GetIt` 单例） |

## 页面结构

```
SettingsPage（TabController，6 个 Tab）
├── 主体设置 → ThemeSettingsTab
├── 节点设置 → _NodeSettingsWrapper（嵌套 TabController）
│   ├── 设置       → NodeSettingsTab
│   └── Ollama 设置 → OllamaSettingsTab
├── 账户设置 → SettingsTabPlaceholder（待实现）
├── 通知设置 → SettingsTabPlaceholder（待实现）
├── 工具设置（仅桌面端）→ _ToolsSettingsWrapper（嵌套 TabController）
│   ├── 解压设置 → ExtractSettingsTab（本机模式）
│   └── 阿里云   → AliyunSettingsTab
└── 其他设置 → _OtherSettingsWrapper（嵌套 TabController）
    ├── 资源库     → _ResourcesSettingsTab → MediaSettingsTab
    ├── 诊断日志   → DebugLogSettingsTab
    ├── Manga      → MangaSettingsTab（本机模式）
    ├── 游戏设置   → GameSettingsTab（本机模式）
    ├── 播放器设置 → MusicPlayerSettingsTab（桌面端）
    ├── Sentry     → SentrySettingsTab（桌面端本机模式）
    └── Mock 演示  → MockModeTab（debug 本机模式）
```

远程节点模式会隐藏 Manga / 游戏 / Sentry / Mock / 解压设置；移动端隐藏工具设置与播放器设置。

诊断日志默认关闭。开启后记录导航、点击、输入、节点 action 和异常并批量上报当前节点；密码、授权码、Token、Cookie 等敏感值打码。移动端与 PC 均可在「设置 → 诊断日志 → 查看本设备日志」直达按本机设备过滤的日志页，该入口与日志中心本机模式直接读取本机采集历史，离线或节点熔断时仍可查看已有本地日志或无日志空态，不展示节点错误文案；PC 还可从「日志中心 → 设备日志」在远程模式下查看节点设备日志，或打开节点 `/logs` 网页。App 内经节点授权的查询、导出和实时刷新不受浏览器 HTTP 公开开关影响；该开关只控制 `/logs/api/*`。节点日志 HTTP 访问默认关闭，开启后普通网页仍需节点授权码，设置页复制/打开地址时会生成 30 分钟有效的临时只读 token，节点重启后失效；本机节点服务未运行时设置页跳过该开关探测并提示启用本机节点。网页与 App 默认每 5 秒实时刷新，并显示当前设备、时间和关键词范围内的各级别数量（不受级别勾选影响）。上报通道不受 HTTP 读取开关影响。

---

## 主题设置（`ThemeSettingsTab`）

### 持久化字段（`SharedPreferences`）

| 设置项 | Key | 默认值 |
|--------|-----|--------|
| 主题模式 | `theme_mode` | `ThemeMode.system` |
| 强调色 | `accent_color` | 主色（蓝色） |
| 字体缩放 | `font_scale` | `1.0` |

### 实时生效机制

修改后直接更新 `AppTheme` 响应式变量，`MaterialApp` 内部 `Obx` 监听后立即重建：

```dart
AppTheme.themeModeObs.value = ThemeMode.dark;
AppTheme.accentColorObs.value = Colors.purple;
AppTheme.fontScaleObs.value = 1.2;
```

### 预设主题色（10 种）

| 颜色名 | 对应常量 |
|--------|---------|
| 默认蓝 | `LightColors.primary` |
| 紫 | `LightColors.purple` |
| 靛蓝 | `LightColors.indigo` |
| 天蓝 | `LightColors.blue` |
| 青 | `LightColors.cyan` |
| 薄荷 | `LightColors.mint` |
| 绿 | `LightColors.green` |
| 黄 | `LightColors.yellow` |
| 橙 | `LightColors.orange` |
| 红 | `LightColors.red` |

---

## 节点设置（`NodeSettingsTab` + `NodeSettingsService`）

### 本地节点

| 设置项 | SharedPreferences Key | 默认值 |
|--------|----------------------|--------|
| 启用本地节点 | `node_local_enabled` | `false`（内嵌版固定按 `true` 启动） |
| 节点名称 | `node_local_name` | `'本机节点'` |
| 监听端口 | `node_local_port` | `17888` |
| 本机授权码 | 钥匙串 `node_local_auth_code`（不在 prefs） | 首次加载自动生成 |
| 全局节点选择 | `node_active_node_id` | `''`（本机）；内嵌版启动忽略并清理，不落盘 |

启动/停止流程：
```dart
// 启动本地 Rust HTTP 服务器
await http_bridge_api.startNodeServer(
  host: '0.0.0.0',
  port: localNodePort.value,
  name: localNodeName.value,
  authCode: localNodeAuthCode.value, // 空串 = 不启用授权校验
);
// → Rust crate::node_server::start_node_server(host, port, name, auth_code)
//   Rust 侧只保存 sha256(auth_code)，端口/授权码变更需 restartLocalNodeServer() 重建监听
```

### 内嵌版内置节点（Win / macOS）

- 判定：编译期 `--dart-define=SLIME_EMBEDDED_NODE=true` 或应用可执行目录/Resources 存在 `slime_node`；普通客户端版不显示该区块。
- 进程：`EmbeddedNodeManager` 以子进程启动 `slime_node`，复用 `HeadlessNodeLauncher` 参数/环境契约（授权码走环境变量 `SLIME_NODE_AUTH`，不出现在命令行）；数据目录为 `getApplicationSupportDirectory()/embedded_node/data`，日志目录为 `.../embedded_node/logs`，进程输出日志为 `.../embedded_node/embedded_node.log`。
- 端口：优先使用 `node_local_port`，被占用时自动分配空闲端口，本机回环调用使用 `localNodeEffectivePort`（实际端口），本机 API 列表同步展示实际端口。
- 状态：`stopped / starting / running / failed`；启动时轮询 `/health`（250ms 间隔、15s 超时）；异常退出在 60s 时间窗内最多自动重启 3 次（1s 延迟），失败展示错误、日志目录与最近 30 行输出；应用退出/更新退出通过 `shutdownEmbeddedNode()` 先 SIGTERM 等待 3s 再强杀。
- 模式切换：设置页可在「内置节点 / 外部无头节点」间手动切换，确认后停止旧进程、启动目标进程并重连；失败回滚到切换前模式；每次启动回到内置节点，不记忆上次选择。
- 回退：开发环境启用内嵌版但缺少包内二进制时，启动回退本机 FFI 并展示诊断；非内嵌版完全不显示内置节点选项。

本地节点 HTTP 服务提供以下路由（由 Rust `node_server` 模块实现）：

| 路由 | 方法 | 说明 |
|------|------|------|
| `/health` | GET | 健康检查，返回节点名称和端口（免授权） |
| `/node/call` | POST | 功能调用分发（`{ action, params }` JSON Body） |
| `/node/media` | GET | 媒体文件服务（支持 Range 请求） |
| `/node/upload` | POST | 文件上传（`multipart/form-data`） |
| `/node/upload/archive` | POST | 归档上传（请求体为 zip 原始字节，`?dest=` 指定已存在的绝对目录，节点流式落盘后解压） |

### 授权码（节点连接凭据）

节点配置授权码后，除 `/health` 与 `OPTIONS` 预检外的请求一律要求凭据，缺失/错误直接 401（且在读 body 之前拒绝）：

- 请求头 `X-SW-Auth: sha256(授权码)`，由 Dio 拦截器 `_NodeAuthInterceptor` 按 URL 匹配节点自动注入；
- `/node/media` 额外接受 `?sw_auth=<sha256(授权码)>`，因为图片/视频 URL 会直接交给 `Image.network` 与播放器，无法带自定义请求头；
- 设置页开启本机节点后显示「本机授权码」，复制按钮写入剪切板、重置按钮换发新码；
- 远程节点编辑器新增「授权码」字段，填对端显示的同一段明文即可；
- 401 显示为「授权码错误，请核对节点授权码」，不触发熔断（节点本身是在线的）。

详见 `docs/node_server_security.md` §6。

### 远程节点

```dart
// 节点配置
class NodeEndpoint {
  String id;           // 节点唯一 ID（格式：node_<timestamp>_<rand>）
  String name;         // 显示名称
  String apiBaseUrl;   // 基础 URL（如 http://192.168.1.100:17888）
  bool enabled;        // 是否启用
  bool supportsMove;   // 是否支持集合移动
  bool supportsCoverUpdate;  // 是否支持封面更新
  String authCode;     // 对端授权码明文（'' = 该节点不校验）
}
```

持久化：`SharedPreferences` key `node_remote_nodes`（JSON 数组，**不含 authCode**；
对端授权码单独进钥匙串，键 `node_auth_code_<节点 id>`）。

#### 熔断机制

节点被判定「本轮运行不再自动请求」时进入熔断集合（`_circuitBreakedNodes`，内存态、不落盘）：

- **自动触发**：连接超时/断开 → 确认档探测（`_quickProbeNode`，逐个候选地址）仍无响应 → 加入熔断集合并打日志
  `节点已熔断: <名称>（请求超时且 N 个候选地址均无响应）`；连通性检测走同样口径
  （快速档 200ms → 确认档 1500ms 复探），两条路径都会输出可定位原因的日志
- **只有真的连不上才算死**：401（授权码错）、429/503（并发满）都表示节点在线，一律不熔断
- **熔断后效果**：业务请求先做一次确认档复探（`_ensureNodeReachable`，同节点并发共用一次探测）——
  节点活着就当场解除并继续正常请求，确实不通才抛 `StateError('节点已熔断…')`
- **手动恢复**：设置页面点击「重试」→ `resetNodeCircuitBreaker(nodeId)` + 重新连通性检测
- **离线复探只在用远程数据时发生**：`recheckOfflineNodes()` 由媒体库后台刷远程那一轮
  （`_refreshRemoteBackground`，即进页面 / 点工具栏刷新）先跑一次，只探判为离线或已熔断的启用节点，
  全在线时零流量；探通的节点补预热元数据并 `libraryMutationTick++` 通知已打开的页面重取。
  **没有后台定时轮询**——节点长期不可达时定时复探只会每 20 秒刷一串超时日志，救不活任何东西

> 服务端配合：`ping` 在连接线程就地回答（不进共享 tokio runtime 队列），并发打满时回 `503`
> 而不是静默断连。否则节点一忙，探测就排在缩略图/导入任务后面超时，健康节点会被错误熔断。
> 客户端对 503/429 退避重试 2 次（`_nodeBusyRetries`）。

#### 连通性检测

```dart
// 检测单个节点（手动操作）
await nodeSettingsService.checkNodeConnectivity(nodeId);

// 检测全部节点（启动时一轮 + 由调用方按需触发）
await nodeSettingsService.refreshNodeConnectivity();
```

结果存储：
- `nodeConnectivity[nodeId]`：`true` = 在线
- `nodeConnectivityError[nodeId]`：错误信息文本

#### 内网 / 外网地址选择

节点同时填了 `lanApiBaseUrl`（内网）和 `apiBaseUrl`（外网）时，`effectiveApiBaseUrl` 恒等于内网地址——
内网一旦失效（换网段、对端不在了），取数会每轮先付一遍连接超时，图片/上传 URL 更是直接指向死地址，
表现为"外网明明通，媒体库里却没有这个节点的内容"。因此服务层额外记一份 **最近应答过的那一路**：

- 记入时机：`checkNodeConnectivity`（并发探 LAN/WAN，取第一个应答，LAN 优先）、`_reprobeNode`、
  `_quickProbeNode`、以及 `_performNodeCall` 拿到任意 HTTP 应答时
- 使用范围：`getNodeEffectiveBaseUrl` / `buildNodeMediaUrl` / `buildNodeUploadUrl` /
  归档上传地址，以及 power_stats、aliyun_ddns 的节点端点
- 业务调用的候选地址是 `[首选, LAN, WAN]` 去重后的全集，所以上一次失败也能就地换到另一路
- 编辑或删除节点时该记录作废，避免旧地址压着新配置
- 内存态、不落盘：重启后仍先按 LAN 优先试

#### 智能 URL 修正

节点首次成功响应后，若实际生效的 URL 与配置不同（例如补全了端口号 `17888`），会自动将修正后的地址写回配置，下次直接使用正确地址。

### 流量统计

| 状态变量 | 说明 |
|----------|------|
| `appRxKbps` | 应用下行速率（kB/s） |
| `appTxKbps` | 应用上行速率（kB/s） |
| `nodeRequestCount` | 本地节点累计请求数 |

流量数据由节点请求/响应时通过 `_recordAppTraffic(txBytes, rxBytes)` 实时累积，`Dashboard` 页面每秒调用 `syncTrafficDisplayNow()` 刷新展示值，1.5 秒无新流量后自动归零。

### 去重并发控制（In-Flight 请求缓存）

相同 `nodeId + action + params` 的并发请求会复用同一个 `Future`（`_inFlightNodeCalls`），避免在快速刷新时向同一节点重复发起相同请求。

---

## 媒体库设置（`MediaSettingsTab` + `MediaPrefsService`）

| 设置项 | SharedPreferences Key | 默认值 | 说明 |
|--------|----------------------|--------|------|
| 缩略图质量（1-5） | `media_thumb_quality` | 3 | 控制 ffmpeg 缩放分辨率和质量参数 |
| 缩略图并发量（1-20） | `media_thumb_concurrency` | 2 | 同时生成缩略图的最大任务数 |
| 远程封面宽度（px） | `media_remote_cover_width` | 240 | 节点返回封面图的最大宽度 |
| 远程图片预览宽度（px） | `media_remote_image_width` | 0 | 0 = 原图 |
| 本地图片预览宽度（px） | `media_local_preview_width` | 480 | 本地加载时的最大宽度 |
| 缓存大小上限（字节） | `media_cache_limit_bytes` | 1 GB | 超出后清理最旧缓存 |

缩略图质量等级对照：

| 等级 | 分辨率（宽） | qscale | 帧采样数 |
|------|------------|--------|---------|
| 1（最低） | 120 px | 10 | 3 帧 |
| 2 | 180 px | 8 | 5 帧 |
| **3（默认）** | **240 px** | **6** | **6 帧** |
| 4 | 360 px | 4 | 8 帧 |
| 5（最高） | 480 px | 2 | 10 帧 |

---

## Ollama 设置（`OllamaSettingsTab`）

配置本地或远程 Ollama 服务，用于 AI 辅助功能（书籍摘要、智能搜索等，未来功能）。

| 设置项 | Key | 默认值 |
|--------|-----|--------|
| Ollama 地址 | `ollama_base_url` | `http://localhost:11434` |
| 默认模型 | `ollama_model` | — |

---

## 数据持久化总览

所有设置均通过 `SharedPreferences` 持久化，Service 在应用启动时通过 `init()` 方法同步加载，无 Server 端依赖：

```dart
// 应用启动流程
GetIt.instance.registerSingletonAsync<NodeSettingsService>(() async {
  final service = NodeSettingsService();
  await service.init();  // 加载 SharedPreferences + 启动本地节点（若已启用）
  return service;
});
```

---

## 设备唤醒（`DeviceWakeScreen`）

独立页面 `/device-wake`，用于远程唤醒局域网主机。魔术包是二层广播，无法跨路由器，因此按设备选择下发路径：

| 模式 | 发包方 | 适用场景 |
|------|--------|----------|
| 自动（默认） | 按网络环境决定 | 设备可能在也可能不在局域网：同一个局域网内直发＋中继并发，否则只走中继 |
| 节点中继 | 局域网内常开的本应用节点 | 客户端在外网；调用节点 `wake_host` 动作代发 |
| 本机直发 | 当前设备 | 客户端与目标同网段，或路由器已把 UDP 端口映射到广播地址 |

自动模式的判定依据是**中继节点的内网地址是否可达**（`isNodeLanReachable`）：可达说明本机与中继节点同处一个局域网，此时直发与中继两路并发；不可达则认为本机在外网，只走中继。未配置中继节点时等同本机直发。

- 持久化：`SharedPreferences` key `node_wake_devices`（设备名、MAC、目标地址、端口、模式、中继节点、检测节点）
- 节点动作：`POST /node/call` → `{"action":"wake_host","params":{"mac":"AA:BB:CC:DD:EE:FF","target":"","port":9,"count":3}}`，走现有授权码校验
- 直发会同时发往「配置地址 + 本机网段定向广播 + 255.255.255.255」，每个地址各发 `count` 次，任一成功即算送出
- 发包套接字绑定到 Wi-Fi/有线网卡地址并排除蜂窝网卡：手机开着移动数据时，不绑定的广播会走蜂窝出口，导致局域网内收不到
- 路由器若开启客户端隔离或丢弃无线侧广播，手机直发必然无效；路由器自带的唤醒由路由器代发，因此不受此限制
- 唤醒后若配置了「上线检测节点」，按 2 秒间隔轮询 `/health` 最多 60 秒，状态依次为 唤醒中 → 已发送 → 已上线 / 未确认上线
- 目标主机要求：BIOS 开启网络唤醒并关闭 ErP，网卡勾选「魔术包唤醒」与「关机网络唤醒」，关闭快速启动
