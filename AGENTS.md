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

- `lib/`：`pages/`（页面模块）、`view_models/`、`core/`（routes/services/theme/utils/viewmodels/widgets）、`components/`
- `packages/slime_rust/lib/rust/` 与 `rust/src/frb_generated.rs`：FRB 自动生成，**勿改**；配置见 `flutter_rust_bridge.yaml`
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
| Issue 命名与归集 | 主入口 epic：`【需求】主-<功能名>(<别名>)`（实际标题别名用圆括号，如 `【需求】主-书库(小说阅读器)`）；子 issue：`【<主入口短名>】<分组> 「<类型>」<标题>`（实际标题保留 `<分组>` 的尖括号，如 `【书库】<搜索与缓存> 「需求」书库搜索按当前文件夹范围过滤`；类型限 `需求/修复/性能/维护/安全`，标题不写编号）；只用 GitHub Sub-issues 挂载，父单正文不维护子 issue 列表；细则见 [docs/issues.md](docs/issues.md) |

### Rust 异步与高频日志

- 禁止在 Tokio/async 调用链中创建嵌套 runtime、调用 `block_on` 或使用 `std::thread::sleep`；阻塞 IO/CPU 操作放入 `spawn_blocking`，不要持锁跨越 `.await`。
- 同步 FFI、原生回调确需等待异步结果时，只在最外层运行时边界 `block_on`，不得向 async 内部蔓延。
- 扫描、媒体分片、下载/播放进度、设备轮询等高频事件不得逐条记录 `debug` 及以上日志；正常高频事件不逐条记录，确需保留的故障日志按时间窗口聚合并附重复次数。限流能力优先收敛到 `slime_logger`，不要逐模块复制计时器。

### 复杂生命周期状态机

- 节点连接/熔断、扫描与传输队列、更新/OTA、文档同步等存在多阶段、取消、重试和并发回调的流程，用 enum/sealed class 明确状态与事件，避免多个 `bool`、时间戳和计数器拼出隐式状态。
- 状态转移与网络、数据库、定时器等副作用尽量分离；定时器、流事件和异步完成统一作为事件处理，并定义过期事件、重复事件和取消后的行为。
- 新增此类流程或重构现有复杂链路时遵守本节；普通页面局部 loading 和一次性请求不强制套状态机，缺陷修复不顺带重写无关状态。

### 缓存与异步回写边界

- 新增内存/磁盘缓存、队列、去重集合或持续增长的会话表，必须明确容量、过期、淘汰和清理时机；不得只增不减，也不得把节点会话、图片/分片或下载状态长期留在全局单例。
- 节点切换、页面销毁、任务取消和用户退出后，旧请求、流与定时器不得继续回写当前状态；用请求代数、取消令牌或会话身份丢弃过期结果，并释放订阅、文件句柄和临时文件。
- 轮询、下载进度和流事件按可见区域与必要粒度更新，避免高频事件驱动整页重建或重复扫描；已有唯一缓存/下载服务的，先修共同路径。

### 私密环境信息

- 个人目录、真实 tailnet/内网域名、账号口令、token、私钥和会话 ID 不得进入源码、脚本、测试固件与提交信息；示例统一使用 `example.com`、`node.example.com`、`<your-user>` 等占位值或环境变量。
- 本地配置、日志、附件和签名材料放在已忽略的本地目录；发现已跟踪文件泄露时立即停止扩散并轮换凭据，不只删除当前工作区副本。
- 新增内容由 `python3 scripts/ci/check_private_strings.py` 检查；只扫描新增行和本地未跟踪文本文件，命中后按文件与行号处理，不把疑似凭据原文贴到日志或对话中。

### Windows 更新与托盘

- Windows 原生入口必须保持单实例：重复启动只唤醒已有主窗口，不得再创建进程和托盘图标；窗口类名与互斥量按应用固定，避免误匹配其他 Flutter 程序。
- 托盘由 GetX 管理，`exit()`、强杀和 GetX 销毁都不会可靠执行清理。菜单退出、更新退出、切换运行模式等主动结束路径必须先调用 `SystemTrayService.prepareForExitIfRegistered()` 等待图标销毁。
- 更新/卸载前要结束所有同名界面进程及安装目录内的子进程，不能只清理当前 exe 所在目录；按目录前缀匹配时必须排除盘符根目录。重启和重试安装前确认没有残留实例，避免“安装返回 0 但旧进程仍在运行”。
- 自动更新不要用 Inno `AppMutex` 阻塞或弹窗等待用户关应用，占用清理由安装步骤和更新接力脚本完成；安装成功仍须校验构建号与 Flutter 产物，不能只看安装器退出码。

---

## PRD 阅读、维护与确认工作流

所有活动需求 PRD 统一放在 [docs/PRD/](docs/PRD/)，模板为 [docs/PRD/prd_template.md](docs/PRD/prd_template.md)，不再只留在 `.trae/documents/`。PRD 的新建、迁移和订正均纳入 Git，随本次文档或功能提交；功能交付后不得仍把唯一版本留在未跟踪本地目录。`.trae/rune-absorb` 等完整历史仓库快照中的旧文档保持原样，不作为活动 PRD 维护或迁移。

**后续任何功能或行为修改**都必须先检索 `docs/PRD/` 与相关 issue；命中已有 PRD 时先阅读，并核对当前范围、非目标、实现状态和验收记录。

- 若本次修改会改变既有行为、范围、核心契约或验收口径，先订正相关 PRD 并更新变更记录，再修改代码；实质范围变更仍需取得用户确认。
- 功能完成后回填当前实现状态、真实验收证据、未验证项和关联 issue。不得把未实施、未验证或已被替代的方案写成已交付、已验收。
- 没有对应 PRD 的普通缺陷修复、小范围调整或直接实现请求不强制补建 PRD，但仍须遵守 issue 台账、架构、抗熵增和验证规则。

当用户明确要求“**先出 PRD / 按 PRD 流程来 / PRD 确认后再改代码**”时：

1. 先读模板，按模板生成具体需求 PRD，默认保存到 `docs/PRD/<日期>-<需求短名>-prd.md`；用户指定路径时从其要求。
2. 预填项目技术栈、平台/节点约束和基础验收标准；结合只读代码调研填写涉及模块与初步方案。未知或存在分歧的信息标为 `【待确认】`，不得擅自替用户决定关键范围；不适用项写 `N/A` 及理由。
3. PRD 至少写清：用户与痛点、P0/非目标、界面与关键流程、技术与数据边界、可执行验收标准、待确认问题。把 PRD 链接交给用户审阅，并明确请求确认。
4. **用户明确确认 PRD 前，只允许只读调研和修改 PRD 文档本身**，不得修改业务代码、测试、配置，也不得提交或推送功能实现。不得把用户未回复、继续讨论其他话题或沉默视为确认；PRD 文档是否单独提交按用户明确指令执行。
5. 确认后按 PRD 实施；若范围、核心契约、技术方案或验收标准需要实质变更，先更新 PRD 的变更记录并取得确认，再继续相关实现。完成后逐项核对验收标准、回填验收记录并报告未验证项。

---

## 抗熵增：控制改动半径（硬性）

熵增主要不是代码行数，而是**同一规则的副本数 × 入口/平台数**。新增分支前先找现有唯一实现，目标是让下一次同类修改只改一处、只验证一条主链路。

- **契约单点定义**：路由/权限、Node action、JSON 字段与容错、错误码、平台能力、版本/构建号、发布资产名等，已有 registry、常量或模型的必须复用；需要新增时先建立唯一来源。无法跨语言直接共享的，用共享配置或契约测试锁定，不接受无约束复制。修改契约时同步解析、校验和测试。
- **先修共同路径**：同类问题重复出现时，先检查共享 service、transport、repository 或 Rust handler 是否遗漏，不要逐页面、逐平台叠加 `if`。抽象只合并已验证的重复，不为假设中的未来需求增加接口和层级。
- **替代即删除**：新实现接管旧路径时，同一次改动删除不再使用的依赖、注册、入口和资源；确需保留的兼容、降级或开关，注释写明适用对象、退出条件和清理时机，禁止永久双写或静默回退。
- **一个提交一个目的**：功能、根因修复、重构、格式化和依赖清理尽量分开；不顺手重写无关文件，不提交构建产物、本地报告及用户已有的无关改动。生成文件交给生成工具，不手改。
- **按影响面验证矩阵**：数据与业务改动同时考虑本机 FFI、远程节点、桌面和移动入口；平台差异收敛在能力层，远程不支持的入口按既有规则隐藏。修缺陷优先在共享边界补可复现测试，不以放宽断言、吞异常或假成功换取通过。
- **回归面与测试有效性**：完成前列出被改变的既有文件、运行路径及原因，只保留必要改动；缺陷回归测试针对所报告行为，能在修复前失败、修复后通过，断言用户可见结果或对外 API，不绑定私有状态和调用顺序。新增测试须确认被实际 CI 命令覆盖，仅特定 feature/平台运行的要在对应 workflow 显式启用。
- **提交前做熵检**：是否让同一规则多出第二份副本？是否新增没有清理计划的 fallback/开关？是否有被替代的旧代码可删？是否把业务规则写进了 UI 或脚本？任一项为“是”，先收敛再提交。

轻量守卫统一从 `bash scripts/guardrails.sh static` 进入（FRB 元数据、文件规模、私密信息、page 层导入与 CI 脚本测试，CI 必跑）。page 层导入守卫 `scripts/ci/check_page_imports.py` 按 `scripts/ci/page_rust_import_baseline.txt` 只降不升：`lib/pages/**` 新增 `package:slime_rust` 导入一律失败，页面要拿数据请走 service/viewmodel。`bash scripts/guardrails.sh contracts` 运行路由、Node action、无头节点和 Widget 契约测试，`all` 两者都跑。需要验证 FRB 重新生成无漂移时设置 `GUARDRAILS_FRB_CODEGEN=1`，codegen 版本必须与 `pubspec.yaml` 一致。

手写 Dart/Rust 文件以 **800 行为拆分目标、1500 行为新文件硬上限**；FRB 与 `.g.dart` 等生成文件不计。`scripts/ci/file_size_baseline.txt` 登记存量大文件，只允许下降，原有文件增长或新增超标文件会被守卫拒绝；降到 800 行以内后删除基线条目。超过 1500 行的存量文件按模块在后续重构中逐步消化，不为过线进行机械拆分或无关重写。

---

## 全量模拟回归测试（按需触发）

无头节点 / 远程节点模式的**行为回归**，与下面的 Actions 门禁是两回事：Actions 验「能不能编、测试过不过」，这个脚本验「用户在远程模式下点按钮，数据到底变没变」。

**什么时候跑**：用户明确要求时；或改动碰了以下任一区域时**必须运行**（这是行为回归要求，不是额外的本地 macOS 编译/打包前置）——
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

默认工作流是：完成必要的代码自查后直接提交、推送，再由 **GitHub Actions** 编译、测试、打包并作最终验收。提交前由 `.githooks/pre-commit` 强制执行 `flutter analyze --no-pub` 与 `flutter test --no-pub --exclude-tags golden`（仓库启用方式：`git config core.hooksPath .githooks`），未通过不得提交。**不要求在本地 macOS 先行执行 `flutter build`、`cargo build`、Xcode 构建或 `fastforge` 打包，也不要求跑完整测试套件作为提交前置**；不得因等待本地 macOS 编译或打包而阻塞提交，也不得用本地构建成功替代 Actions 结论。除 analyze 外的本地定向测试和脚本只用于复现、快速反馈与排查；涉及下面明确列出的节点高风险区域时，仍必须运行 `scripts/full_regression.sh`，依赖/锁文件校验仍按下文执行。本地 `scripts/precommit_gate.sh` 和全量 golden 基线比对同样不是提交前置条件。

**只提交本次改动（硬性）**：工作区经常同时存在并行任务和用户尚未提交的改动。提交前先按下面步骤收窄范围，**不要因为文件"看起来相关"或"反正要提交"就整批带上**：

1. 用 `git status --short` 列出工作区全部改动，对照本次任务实际修改的文件清单，只把本次文件显式传给 `git add`。
2. 其他已修改/未跟踪文件一律不暂存、不回退、不格式化、不删除；也不要为了"清爽"执行 `git checkout .`、`git reset --hard`、`git clean`。
3. 同一文件里混有本次与他人 hunk 时，用 `git add -p` 只暂存本次 hunk；无法安全拆分（同一段代码交织）则先向用户确认，禁止把他人半成品一起提交。
4. 提交后回读 `git status --porcelain -uno`，确认暂存内容只含本次文件；其余改动应原样留在工作区。
5. 涉及 issue 的功能、修复和 TODO 按 [docs/issues.md](docs/issues.md) 在提交正文使用 `Refs/Fixes #编号`，并在 Actions/验收后更新状态；不要求每个提交机械评论或建单。
6. 分支落后 `origin/main` 时先同步再推送（rebase 到远端）；同步过程中同样只处理本次文件，不覆盖、不丢弃他人改动。

顺序是**先提交推送，再追踪 Actions**：

```bash
git add <显式文件路径>
git commit -m "..."
git log -1 --oneline              # 回读提交 sha
git push origin main
git fetch origin main
git log origin/main..HEAD --oneline  # 必须为空

# 后台脚本每分钟轮询并持续跟随 main；Agent 等待完成通知，不要定时醒来查状态
bash scripts/watch_actions.sh --sha "$(git rev-parse HEAD)"
# 已知 run id 时：bash scripts/watch_actions.sh --run-id <run-id>
# 只需等待当前 run 终态时显式加 --once；成功后继续跟踪新提交是默认行为
```

判定口径：

- 必须查看**最新 `main` 提交对应 run** 的 `test`、`test-rust` 和各 `build-*` / `build-headless-*` 结果；需要发布时继续跟踪 `release`、`publish-pgyer` 等后续 job。
- **轮询交给 `scripts/watch_actions.sh`，不要让 Agent 每 1/2/5 分钟唤醒查询**：用后台命令启动，默认每 60 秒查一次，等待期间不反复调用 `gh`、不轮询后台任务、不读取进度。默认持续跟随 `main`：当前 run 成功也不退出，后续新 run 的失败/取消或连续查询异常会退出并通知 Agent；最终输出全部 job 结论及过滤后的失败摘要，完整日志落在 `$TMPDIR/slime_works_actions/`。`--once` 仅用于明确只需要单次结论的场景，不能在持续开发时用它代替跟随；不要因为切换监控 SHA 或人工整理后台任务而停止仍在跟随 `main` 的进程。
- 脚本发现更新的 `main` run 会自动切换。旧 run 被 `cancelled` 且已有新提交时，**不要重跑旧 run，也不要把它算成失败**；没有更新提交但最新 run 被取消时，再重跑或重新触发 workflow。
- 只有最新 `main` 对应 run 的实际 `failure` 才是门禁失败。Agent 优先读脚本输出的摘要；需要更多上下文时，只按输出中的 job id / 日志目录读取对应片段，不要拉取整份日志。
- 失败后：立即告知失败 job 和关键错误，修问题 → 新 commit（不 amend/force push）→ 推送 → 再由脚本跟踪新的 Actions run，直到相关检查通过。
- 纯文档等被 `paths-ignore` 跳过的改动不要求必须产生 Release run；需要验证 CI/发布流程时用 `gh workflow run release.yml --ref main` 手动触发。
- 改动依赖后，提交前用 `.github/workflows/release.yml` 中 `FLUTTER_VERSION` 对应的 SDK，并以 `PUB_HOSTED_URL=https://pub.dev flutter pub get --enforce-lockfile` 校验；`pubspec.lock` 的 hosted URL 保持 `pub.dev`，避免镜像源导致 CI 判定依赖整体变化。

**分支规则**：后续功能/修复直接在默认分支 `main` 上开发、提交和推送，不再创建功能分支。

## 提交/推送结果必须回读校验（硬性）

**禁止凭记忆、凭计划、凭"命令应该成功了"宣称已提交或已推送。** 每说一句"已提交/已推送"，之前必须有一条真实回读命令的输出作证据，且报告时引用该证据（提交短 sha）。历史多次出现"声称已提交、本地 HEAD 根本没动"，这条用于杜绝它。

```bash
git add <显式文件路径>            # 不用 git add -A / .
git commit -m "..."
git log -1 --oneline              # 回读：HEAD 必须是本次新提交
git status --porcelain -uno       # 回读：确认没有误带文件；用户已有改动不要求清空
git push origin main
git ls-remote origin refs/heads/main  # 回读：远端 SHA 必须等于本次 HEAD
```

判定口径：

- `git commit` 退出码非 0（钩子拦截、`nothing to commit`、身份/索引锁问题）→ **未提交**，修完重新 `git commit`（新 commit，不 amend），不得对外称已提交。
- pre-commit / commit-msg 钩子失败时提交根本没发生，必须先看 `git log -1` 确认。
- 只 `git add` 不 commit、或 commit 后没回读，一律按"未提交"处理。
- 推送成功以 `git ls-remote origin refs/heads/main` 回读到的远端 SHA 等于本次 HEAD 为准，而不是以 `git push` 无报错或本地 `origin/main` 引用为准（远端拒绝、非快进、网络中断、remote-tracking 未刷新都可能造成误判）。
- 一次汇报多个提交时逐条列 sha，不要笼统说"以上改动已提交"。

---

## 开工前必读

- 处理缺陷、功能或清理 TODO 前，先读 [docs/issues.md](docs/issues.md) 并检索现有 issue；提交关联、状态流转和代码 `TODO(#编号)` 按该文档执行。纯只读问答不必新建 issue。
- **新需求必须进入 issue 台账**：需求确定后及时新建或复用对应 issue；完成需求时同步更新范围、验收证据和提交关联，并把遗留缺陷、后续增强及待验收事项另建或更新 issue 跟踪，不能只留在对话、本地文档或代码注释中。开工时漏建的，必须在需求收尾时补建并关联相关提交。
- 跑 flutter/cargo/打包命令前，先读 [docs/dev-environment.md](docs/dev-environment.md)：SDK 选择、镜像 env、Xcode/签名与本地打包方法。最终打包结果以 GitHub Actions 为准。
- 定位模块代码前，先读 [docs/README.md](docs/README.md)：导航索引，减少盲目搜索。

## AI 开发工具

仓库提供 `.mcp.json`（Dart/Flutter 官方 MCP Server，`dart mcp-server` 统一入口，含分析/测试/hot reload 等工具），并开启 `flutter_app_lifecycle`、`run_tests`。本地 `dart` 命令必须解析到与 `.dart_tool/version` 一致的 SDK，详见 [docs/dev-environment.md](docs/dev-environment.md)。

需要模拟器或真机 UI 实测时，用 `list_devices` 选择设备，通过 `launch_app` 指定 `test_driver/app.dart` 启动；该入口只注册 Flutter Driver 并调用正式 `main()`，不要把 Driver 扩展加进正式入口。连接后先用 `widget_inspector` 读取真实 widget 树，再用 `flutter_driver_command` 点击、输入、滚动、等待或截图，禁止凭空猜测选择器。固定回归仍写入 `integration_test/`，MCP 实时操作不能替代可重复测试；可能写入业务数据时必须先隔离数据目录。
