# SlimeWorks Agent 指南

> 跨平台数字内容管理工坊 | Flutter（UI）+ Rust（逻辑）| 桌面端 + 移动端
> 本文件只放**不随环境/版本变化的稳定约定**，保持精简以减少上下文缓存失效。
> 环境与构建细节见 [docs/dev-environment.md](docs/dev-environment.md)；模块导航与架构速查见 [docs/README.md](docs/README.md)。

---

## 架构核心原则

- **Flutter 只负责 UI 显示和 UI 相关数据处理**，Rust 负责逻辑运算/数据存储/物理设备/扫描/文件处理，**禁止职责越界**
- 状态管理：UI/页面 → **GetX**，业务 Service/FFI/配置/数据库 → **GetIt**
- 路由：GoRouter + TypedGoRoute（类型安全）
- 动态加载模块（capture_proxy 等）**仅桌面端可用**
- 移动端兼容：Rust 功能无法在移动端实现时，通过 HTTP 请求节点服务器中转

## 节点与无头模式（硬性）

NAS/服务器上以 `slime_node` 无头进程常驻，客户端可把全部数据功能切到远程节点（侧栏「节点」下拉）。因此：

- **新功能必须同时有节点侧实现**：数据读写落在 `rust/src/node_server/handlers.rs` 的 action 上，客户端经 `NodeSettingsService` 调用；不允许只写本机 FFI 分支就收工。
- **节点 action 不得依赖 Flutter 初始化**：日志、ffmpeg、数据目录由 `slime_node` 自行初始化，Rust 侧不得假设已有 Flutter 传入的运行时状态。
- **无法远程实现的功能要隐藏入口**：依赖本机设备/动态库/临时文件等的功能（如互传、捕获、工具箱）在远程节点模式下必须隐藏侧栏入口与首页卡片，登记到 `kRemoteUnsupportedPathPrefixes`，**绝不静默回退本机**。
- **改动后要保证无头包仍可构建**：`cargo build --release --bin slime_node` 能过，CI 的 `build-headless-*`（macOS/Windows/Linux）不被破坏。
- 页面级节点选择统一走 `NodeSettingsService.resolveNodeSelection`：远程模式强制跟随全局节点，页面自己的记忆值只在「本机」模式下生效。

## 技术栈

UI：Flutter/Dart、GetX、GoRouter、ScreenUtil ｜ FFI：flutter_rust_bridge ｜ Rust：tokio、hyper、redb、rusqlite、serde、reqwest、libloading ｜ 存储：redb(KV)、SQLite、SharedPreferences

具体版本号以 `pubspec.yaml` 与 CI 的 `FLUTTER_VERSION` 为准，不在本文件硬编码。

## 目录速览

- `lib/`：`pages/`（页面模块）、`view_models/`、`core/`（routes/services/theme/utils/viewmodels/widgets）、`components/`、`src/rust/`（FRB 自动生成，**勿改**）
- `rust/`：`src/`（主库 api/ + node_server/）+ 各业务子模块 crate
- 完整目录树、Rust 模块依赖图、服务层/ViewModel 速查、Node Server 路由：见 [docs/README.md](docs/README.md)

---

## 开发规范

| 项 | 规则 |
|------|------|
| 页面命名 | `_screen.dart` 结尾，class `Screen` 结尾，继承 `BasePage` |
| 响应式 | 桌面端窗口≤600 强制移动端模式，用 `SizeUtils.isMobile/isDesktop` |
| 尺寸 | 参考 `AppTheme.metrics`，禁止直接数字或 `int.w`，未定义用 `scaleW()` |
| 日志 | Dart: `Loggers` class，Rust: `slime_logger::{sw_info!, sw_warn!, sw_error!}`，关键流程中文；文件日志由 `slime_logger` 按天滚动保留 30 天 |
| 注释 | 必须中文，不要删除已有注释 |
| 安全底线 | **别为了解决目前的问题埋下安全隐患**，尤其是「临时方案 + 注释说这么做是合理的」——临时实现可以存在，但不许留下可被利用的洞（路径穿越、越界读写、明文口令、命令注入、放宽校验、关闭鉴权等） |
| 弹窗 | `showDialog` 而非 `Get.dialog` |
| 新模块 | 静态链接参考 `ws_module/`，动态载入参考 `capture_proxy/` |

---

## 全量模拟回归测试（按需触发）

无头节点 / 远程节点模式的**行为回归**，与上面的提交门是两回事：提交门验「能不能编、测试过不过」，这个脚本验「用户在远程模式下点按钮，数据到底变没变」。

**什么时候跑**：用户明确要求时；或 Agent 判断改动碰了以下任一区域时**应当主动跑**——
`rust/src/node_server/**`、`rust/media_collection/**`、`rust/ledger_module/**`、
`lib/core/services/node/**`、`lib/view_models/media_library_**`、
`lib/view_models/novel_library**`、`lib/view_models/ledger/**`。

```bash
bash scripts/full_regression.sh                  # 核心回归，约 40s
bash scripts/full_regression.sh --with-app       # 再加真 macOS App 集成测试
bash scripts/full_regression.sh --all            # 全量（含 flutter test 基线对照）
bash scripts/full_regression.sh --only C,E,F     # 只跑指定小节
bash scripts/full_regression.sh --list           # 列出小节
```

它起一个**全新空 `--data-dir`** 的真 `slime_node`（这是关键：热进程会掩盖「模块未初始化」这类缺陷），
然后逐条验证：冷启动模块初始化、对幽灵 id 的写操作必须报错（不能假成功）、
条目 ID 稳定性、幽灵体积、重新扫描、单文件上传（含同名唯一化/路径穿越/越界拒绝）、
账本口令清空、Sentry 清空事件。

**输出只有结论表**（每条 PASS/FAIL 一行，失败时附一句现场），细节全在
`$TMPDIR/slime_works_regress/<时间戳>/` 的日志里——**不要把整个日志贴进上下文**，
需要哪条就只读对应文件。退出码非 0 即视为回归。

设计依据（为什么这么测）与各小节的判据写在脚本头部注释里。

## 校验与提交（硬性门槛）

顺序是**先提交推送、后门禁**：改完先提交推送，再跑校验脚本，有问题就修、再提交推送、再跑门禁，直到全绿后再推送。

```bash
git commit -m "..."             # 1. 先提交本次改动
bash scripts/precommit_gate.sh  # 2. 提交后立即跑完整校验
git push                        # 3. 三道门全绿后再推送
```

脚本把三道门固定在同一套环境里（SDK 读 `.dart_tool/version`、补镜像变量、`--no-pub`、打包前清旧产物），只输出结论摘要，完整日志落在 `$TMPDIR/slime_works_gate/<时间戳>/`。工作区在 `HEAD` 干净状态下运行时，测试门自动拿 `HEAD^` 当基线，失败集合只要求本次提交不新增失败。

脚本内部的三道门：

1. **`flutter analyze` 干净** —— 不许有 error，warning/info 也尽量清零。
2. **全量 `flutter test`** —— 必须是全量，不是只跑改动相关的文件。golden 基线失败属既有环境问题，判定标准是**对比基线失败集合**：用 `git worktree` 起基线 commit，两边用同一 SDK 跑全量，head 侧不得新增任何失败。
3. **打包能过** —— `fastforge`，命令与本机姿势见 [docs/dev-environment.md](docs/dev-environment.md)。

`--skip-package` / `--skip-test` 只用于临时排查，**收尾必须补跑完整的一遍**；脚本退出码非 0 即视为不通过。

门禁失败时：修问题 → 提交（新 commit，不用 amend/force push）→ 重跑 `precommit_gate.sh`，循环到达标为止。三道门全绿即结束，无需再询问。

**分支规则**：后续功能/修复直接在默认分支 `main` 上开发、提交和推送，不再创建功能分支。

## 提交/推送结果必须回读校验（硬性）

**禁止凭记忆、凭计划、凭"命令应该成功了"宣称已提交或已推送。** 每说一句"已提交/已推送"，之前必须有一条真实回读命令的输出作证据，且报告时引用该证据（提交短 sha）。历史多次出现"声称已提交、本地 HEAD 根本没动"，这条用于杜绝它。

```bash
git add <显式文件路径>            # 不用 git add -A / .
git commit -m "..."
git log -1 --oneline              # 4. 回读：HEAD 必须是本次新提交
git status --porcelain -uno       # 5. 回读：已跟踪改动应为空
git push
git log origin/main..HEAD --oneline  # 6. 回读：应为空，否则就是没推上去
```

判定口径：

- `git commit` 退出码非 0（钩子拦截、`nothing to commit`、身份/索引锁问题）→ **未提交**，修完重新 `git commit`（新 commit，不 amend），不得对外称已提交。
- pre-commit / commit-msg 钩子失败时提交根本没发生，必须先看 `git log -1` 确认。
- 只 `git add` 不 commit、或 commit 后没回读，一律按"未提交"处理。
- 推送成功以 `origin/main..HEAD` 为空为准，而不是以 `git push` 无报错为准（远端拒绝、非快进、网络中断都可能静默失败）。
- 一次汇报多个提交时逐条列 sha，不要笼统说"以上改动已提交"。

---

## 开工前必读

- 跑 flutter/cargo/打包命令前，先读 [docs/dev-environment.md](docs/dev-environment.md)：SDK 选择（现读 `.dart_tool/version`）、镜像 env、Xcode/签名、打包门。
- 定位模块代码前，先读 [docs/README.md](docs/README.md)：导航索引，减少盲目搜索。

## AI 开发工具

仓库提供 `.mcp.json`（Dart/Flutter 官方 MCP Server，`dart mcp-server` 统一入口，含分析/测试/hot reload 等工具）。本地 `dart` 命令必须解析到与 `.dart_tool/version` 一致的 SDK，详见 [docs/dev-environment.md](docs/dev-environment.md)。
