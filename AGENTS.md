# SlimeWorks Agent 指南

> 跨平台数字内容管理工坊 | Flutter（UI）+ Rust（逻辑）| 桌面端 + 移动端
> 本文件只保留所有任务都必须知道的稳定约定；专项规则按任务加载，见 [docs/agent/README.md](docs/agent/README.md)。
> 环境与构建细节见 [docs/dev-environment.md](docs/dev-environment.md)；模块导航与架构速查见 [docs/README.md](docs/README.md)。

## 项目与技术栈

- UI：Flutter/Dart、GetX、GoRouter、ScreenUtil；FFI：flutter_rust_bridge。
- Rust：tokio、hyper、redb、rusqlite、serde、reqwest、libloading；存储：redb（KV）、SQLite、SharedPreferences。
- 状态管理：UI/页面使用 **GetX**；业务 Service、FFI、配置和数据库使用 **GetIt**。
- 路由使用 GoRouter + TypedGoRoute；动态加载模块（如 `capture_proxy`）仅桌面端可用。
- 移动端无法直接实现的 Rust 能力，按功能边界通过 HTTP 请求节点服务器中转。
- 版本号以 `pubspec.yaml` 和 CI 的 `FLUTTER_VERSION` 为准，不在本文件硬编码。

## 常驻架构约束

- **职责边界**：Flutter 负责 UI 渲染、交互、页面状态、展示格式化和轻量表单校验；Rust 负责领域业务规则、数据持久化、复杂计算、设备操作、扫描、文件与媒体处理。数据完整性、权限和业务约束必须在可信的 Rust/服务端边界校验，不能只依赖 UI。
- **本机与远程节点**：新增数据或业务功能必须默认考虑本机与远程节点双端能力；不得只实现本机 FFI 后忽略远程模式。确实依赖本机设备、动态库或本机临时资源而无法远程化的功能，按 `docs/agent/node-architecture.md` 标记为本机专属，并在远程模式隐藏入口；**禁止静默回退本机**。
- **节点隔离**：Node Server action 不得依赖 Flutter 初始化或 Flutter 传入的运行时状态。节点实现、入口隐藏、节点选择及无头构建规则见 `docs/agent/node-architecture.md`。
- **安全底线**：不得为解决当前问题引入路径穿越、越界读写、命令注入、明文口令、绕过鉴权、放宽关键校验等可利用风险；不得把账号、口令、token、私钥、真实内网地址或会话 ID 写入源码、脚本、测试固件及提交信息。具体检查与处置见 `docs/agent/engineering.md`。
- **工作区保护**：不得覆盖、回退、格式化、删除或暂存用户及并行任务已有的无关改动；提交时只纳入本次任务的明确改动。具体 Git 操作见 `docs/agent/git-workflow.md`。
- **提交证据**：不得凭命令退出码、计划或记忆宣称已提交/已推送；提交和推送必须执行真实回读验证。具体判定见 `docs/agent/git-workflow.md`。
- 复杂异步流程、缓存、资源生命周期、契约单点及改动半径遵守 `docs/agent/engineering.md`。

## 开发约定

| 项目 | 规则 |
|---|---|
| 页面命名 | 文件以 `_screen.dart` 结尾，页面类以 `Screen` 结尾，并继承 `BasePage`。 |
| 响应式 | 桌面端窗口宽度不大于 600 Flutter Logical Pixels 时使用移动端模式，通过 `SizeUtils.isMobile/isDesktop` 判断。 |
| UI 尺寸 | UI 布局尺寸、间距、字体大小优先使用 `AppTheme.metrics`；未定义时使用 `scaleW()`。禁止在 UI 布局中随意写固定尺寸或直接使用 `int.w`。非 UI 业务数值不受此限制。 |
| 日志 | Dart 使用 `Loggers`；Rust 使用 `slime_logger::{sw_info!, sw_warn!, sw_error!}`。关键流程日志使用中文；文件日志由 `slime_logger` 按天滚动并保留 30 天。高频日志另见 engineering 规范。 |
| 注释 | 新增及修改的代码注释使用中文；保留仍然有效的已有注释。行为变化时同步修正失效注释，允许删除错误、过时或无价值的注释。 |
| 弹窗 | 使用 `showDialog`，不使用 `Get.dialog`。 |
| 新模块 | 静态链接参考 `ws_module/`；动态载入参考 `capture_proxy/`。 |
| 生成文件 | `packages/slime_rust/lib/rust/`、`rust/src/frb_generated.rs`、`.g.dart` 等自动生成文件不得手工修改；按项目生成工具更新。 |

## 需求、Issue 与文档

- 处理功能、缺陷或清理 TODO 前，检索 `docs/issues.md` 中的现有 Issue，并检索 `docs/PRD/` 中相关活动 PRD；命中 PRD 时先核对范围、非目标、实现状态和验收记录。
- 新需求范围明确后，必须创建或复用 Issue；完成时更新范围、验收证据和提交关联，遗留缺陷、后续增强及待验收事项继续进入 Issue 台账。Issue 格式与状态流转以 `docs/issues.md` 为唯一依据。
- 普通缺陷修复、小范围调整或直接实现请求不强制新建 PRD；改变既有行为、范围、核心契约或验收口径时，应更新相关 PRD。
- 用户明确要求 PRD-first 时，严格遵守 `docs/agent/prd-workflow.md`：用户确认 PRD 前只做只读调研和 PRD 文档修改，不实施业务代码、测试或配置变更。

## 开工与专项规范

- 定位模块前先读 `docs/README.md`；按任务类型阅读 `docs/agent/README.md`，只加载实际涉及的专项规范，不要无差别加载全部文件。
- 运行 Flutter/Cargo/打包命令前先读 `docs/dev-environment.md`，遵守 SDK 选择、镜像环境、Xcode/签名及本地构建约定。
- 需要模拟器或真机 UI 实测时，遵守 `docs/agent/tooling.md`；MCP 实时操作不能替代可重复的 `integration_test/`。
- 只读分析、代码解释、方案讨论和代码审查任务不执行 Git 写操作。用户明确要求实现并交付代码时，默认按 `docs/agent/git-workflow.md` 完成自查、提交、推送和 Actions 验收；用户明确要求不提交/不推送时，以用户要求为准。
