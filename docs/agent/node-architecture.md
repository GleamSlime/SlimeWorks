# 节点与无头模式规范

## 架构与实现要求

NAS/服务器上以 `slime_node` 无头进程常驻，客户端可将数据功能切换到远程节点（侧栏「节点」下拉）。

- 新增数据或业务功能默认必须同时实现本机与节点侧能力：数据读写落在 `rust/src/node_server/handlers.rs` 的 action 上，客户端经 `NodeSettingsService` 调用；不允许只写本机 FFI 分支后结束。
- 只有客观依赖本机设备、动态库、仅本机临时文件或本机交互能力，确实无法远程化的功能，才可作为本机专属功能。不得仅为减少开发工作量将普通数据/业务功能归类为不支持远程。
- 本机专属功能在远程节点模式下必须隐藏侧栏入口与首页卡片，并登记到 `kRemoteUnsupportedPathPrefixes`；**绝不允许远程操作静默回退本机**。
- 节点 action 不得依赖 Flutter 初始化：日志、ffmpeg、数据目录由 `slime_node` 自行初始化；Rust 侧不得假设已有 Flutter 传入的运行时状态。
- 页面级节点选择统一走 `NodeSettingsService.resolveNodeSelection`：远程模式强制跟随全局节点，页面自己的记忆值只在「本机」模式下生效。
- 移动端无法直接实现的 Rust 能力，通过 HTTP 请求节点服务器中转；平台差异应收敛在能力层，不要在页面散落平台分支。

## 构建与验证

- 修改节点相关代码后，保证无头包仍可构建：`cargo build --release --bin slime_node`；不得破坏 CI 的 `build-headless-*`（macOS/Windows/Linux）。
- 具体哪些路径必须执行完整模拟回归，见 `testing.md`。完整模拟回归不是本地 macOS 编译/打包的替代要求。
- 节点 action、客户端 NodeSettingsService、路由/权限及 JSON 契约必须保持一致；优先复用已有 action、模型和契约测试，不得在 UI 与节点端维护两套不受约束的业务规则。

## 评估新功能时的检查项

1. 功能的数据读写是否能在 `slime_node` 无头进程中独立初始化？
2. 是否存在本机 FFI 与 Node action 两条路径？它们是否复用相同领域规则？
3. 远程模式下入口是否可用？若不可用，是否明确登记并隐藏？
4. 页面节点选择是否使用 `resolveNodeSelection`？
5. 移动端是否通过节点 HTTP 能力复用，而不是依赖桌面动态库？
6. 是否需要更新 action/Widget/无头构建契约测试？
