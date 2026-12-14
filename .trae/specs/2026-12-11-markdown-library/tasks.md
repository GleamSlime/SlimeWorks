# Markdown 文档库 - 实施计划

## Task 1: 建立 Rust 文档库存储与安全边界
- **Status**: `completed`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 新增独立 `markdown_module` crate 并接入 workspace；以节点/客户端指定的应用数据目录为唯一根，内部保存 `library.json`、`documents/<id>.md`、`assets/<doc-id>/`。
  - 定义文件夹、文档、版本、树 revision、稳定错误码与 UTF-8 JSON 契约；实现最多 32 级目录、同目录重名拒绝、移动/重命名/删除、不存在 ID 和循环移动校验。
  - 正文限制 5 MiB，文档列表只返回元数据；保存执行 base_version 检查、原子替换和版本递增；树变更递增 revision。
  - 实现附件 ID 校验、实际图片格式嗅探、5 MiB 限制、按文档读取和删除清理；元数据损坏时拒绝覆盖。
  - 用进程内锁串行化同一库的写操作，测试可注入独立临时根，不触碰真实用户目录。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-3、AC-5、NFR-1～NFR-3
- **Test Requirements**:
  - `rule` TR-1.1：单元测试覆盖三级目录、文档增删改移、重启后读取、重名/幽灵 ID/循环移动，且断言磁盘内容与返回元数据一致。
  - `rule` TR-1.2：伪造名称、`..`、绝对路径、符号链接、超大正文/图片、伪造图片字节和损坏 `library.json` 均返回预期稳定错误码，外部文件不变。
  - `rule` TR-1.3：并发保存同一 base_version 时仅一个成功，另一个得到 `version_conflict` 和当前正文；成功保存后版本递增且文件完整。
  - `rule` TR-1.4：附件只能通过所属文档的合法 ID 读取，删除文档后其附件不可再读；跨文档/越界 ID 均被拒绝。
- **Notes**: 不在客户端参数中接受磁盘根路径；文件 ID 使用不可猜测的 UUID，标题/文件夹名不直接拼进磁盘路径。

## Task 2: 打通 FFI、全新节点初始化与 Dart 统一服务
- **Status**: `completed`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - 在主 crate 暴露 JSON FFI 转发并运行 FRB codegen，生成层不手改；节点 `dispatch_action` 将 `markdown_` 动作放入阻塞线程执行，首次调用以 `get_app_data_path("markdown")` 初始化。
  - 在 `NodeActions` 集中登记全部动作，用契约测试锁定 Dart 常量与 Rust 支持列表；避免在页面散落 action 字符串。
  - 新增 GetIt 注册的 `MarkdownLibraryService` 与兼容模型：本机 FFI / 远程 `/node/call` 共用解析和错误语义；动态字段做类型容错。
  - 服务跟随 `resolveNodeSelection`，节点切换递增 generation 并取消/丢弃旧请求；提供树、正文、保存、附件、上传和刷新 API。
- **Acceptance Criteria Addressed**: AC-1、AC-3、AC-5、AC-6
- **Test Requirements**:
  - `rule` TR-2.1：FFI 与 HTTP 对同一组请求返回等价数据与错误码；字符串形式的版本/大小字段可安全解析，错误类型不引发类型转换异常。
  - `rule` TR-2.2：以全新空 `--data-dir` 启动真实 `slime_node`，首个文档 action 自动建库；数据只出现在该数据目录，重启后仍可读取。
  - `rule` TR-2.3：模拟 A/B 节点与慢响应，切换后 A 的迟到树/正文/保存结果不得写入或覆盖 B 的状态。
  - `rule` TR-2.4：`cargo test` 相关 crate、`cargo build --release --bin slime_node` 和 `bash scripts/full_regression.sh` 中受影响检查通过。
- **Notes**: 节点业务错误保留稳定前缀供 Dart 识别冲突；不修改现有媒体流未提交改动。

## Task 3: 建立路由入口、文档库浏览与管理交互
- **Status**: `completed`（重命名/移动/删除已有实现，真实自动化尚未逐项覆盖）
- **Priority**: high
- **Depends On**: Task 2
- **Description**:
  - 新增 `/markdown` 与 `/markdown/document/:documentId` 类型安全路由，统一登记到 `knownRoutes`、路由构造、面包屑父链、侧栏分组和权限策略；远程模式保持可见。
  - 实现文档库 ViewModel/页面：目录树或路径面包屑、当前文件夹列表、搜索当前列表、空/加载/错误状态、刷新、节点切换提示。
  - 实现新建文件夹/文档、重命名、移动到合法文件夹、删除确认和操作中禁用；所有操作以后端返回为准更新。
  - 打开文档使用统一路由；保留已访问模块状态，返回逻辑遵循现有 mobile shell 与 Escape 返回边界。
- **Acceptance Criteria Addressed**: AC-1、AC-6、AC-7
- **Test Requirements**:
  - `rule` TR-3.1：路由清单测试确认 `/markdown` 同时出现在 ShellRoute、knownRoutes 和侧栏元数据，远程深链不被拦截，权限策略与面包屑父链正确。
  - `rule` TR-3.2：Widget/集成测试通过真实点击完成三级目录新建、文档新建/重命名/移动/删除和非空目录二次确认，列表与服务返回一致。
  - `rule` TR-3.3：加载、空、失败、重名、幽灵 ID 均有可见状态；连续点击不会产生重复文档或重复弹窗。
  - `rubric` TR-3.4：浏览信息层级与反馈；1=目录混乱/误删风险，3=可用但对齐或状态反馈粗糙，5=路径清晰、操作可预期、与现有收藏/账本页面风格一致；阈值 >=4；证据为桌面/移动截图。

## Task 4: 实现 Markdown 编辑器、三视图、自动保存和冲突处理
- **Status**: `completed`（冲突三分支与乱序保存仍需专项真机测试）
- **Priority**: high
- **Depends On**: Task 3
- **Description**:
  - 实现编辑、渲染、源码三种模式；编辑使用受控 `TextField`，保留光标/选区与中文输入法组合状态，源码使用等宽只读文本，渲染复用并扩展统一 Markdown 样式。
  - 实现标题、粗体、斜体、删除线、列表、任务、引用、代码、链接、表格等工具栏插入，以及撤销/重做、`Cmd/Ctrl+S`、窄屏横向滚动/更多菜单。
  - 停止输入约 800ms 后自动保存，显式保存与离开前 flush；显示保存中/已保存/失败/冲突，防止重复保存和乱序响应。
  - 可见时每 15 秒检查树/当前文档版本，恢复前台、手动刷新和切节点立即检查；无脏内容才应用外部更新。
  - 冲突时展示外部版本与本地内容，支持查看外部版本、将本地内容另存为新文档、放弃本地修改；另存副本需复制正文和附件引用资源。
- **Acceptance Criteria Addressed**: AC-3、AC-4、AC-7
- **Test Requirements**:
  - `rule` TR-4.1：真实文本输入可插入中文、英文、换行和 Markdown 符号；工具栏对空选区/已有选区生成正确语法，撤销/重做和快捷键行为有测试。
  - `rule` TR-4.2：编辑/渲染/源码往返不丢正文；标题、列表、任务、引用、链接、表格和代码块均生成对应 render object，HTTP 链接可打开且危险 scheme 被拒绝。
  - `rule` TR-4.3：自动保存去抖、显式保存、失败重试、离开保存和乱序保存响应测试通过；有未保存内容时轮询绝不覆盖编辑区。
  - `rule` TR-4.4：旧 base_version 保存返回冲突，三个冲突选项均产生正确最终数据；节点切换时旧文档控制器被隔离。
  - `rubric` TR-4.5：编辑视觉与可用性；1=溢出/遮挡/输入跳变，3=功能完整但工具栏或状态设计粗糙，5=接近常见 Markdown 软件，排版舒适、状态明确、窄屏易操作；阈值 >=4；证据为编辑/源码/渲染/冲突截图。

## Task 5: 实现图片选择、剪贴板粘贴与安全渲染
- **Status**: `completed`（真实系统文件选择/图片剪贴板由测试注入，未做系统 UI 自动化）
- **Priority**: high
- **Depends On**: Task 4
- **Description**:
  - 增加支持 macOS/iOS/Windows/Android 的剪贴板图片读取能力；统一图片选择、粘贴按钮、快捷键/键盘内容插入和上传流程。
  - 上传期间在光标处插入明确的上传占位，成功后替换为相对 `assets/<id>.<ext>` 引用；失败移除占位并保留可重试错误，不插入假成功链接。
  - 实现按当前文档 ID 加载附件的图片 provider/缓存，本机与远程均通过 service 读取；限制解码尺寸和内存缓存。
  - Markdown 图片构造仅接受安全的 HTTP(S) 或当前文档相对附件引用，不允许 `file:`、任意绝对路径、`data:` 或跨文档附件 ID。
- **Acceptance Criteria Addressed**: AC-2、AC-5、AC-7
- **Test Requirements**:
  - `rule` TR-5.1：选择测试 PNG/JPEG 与模拟剪贴板图片后，实际上传并插入正确引用；重新打开和切换渲染后图片可见，远程节点回查附件字节一致。
  - `rule` TR-5.2：上传失败、非图片、超限和跨文档引用均显示错误/占位，不发生任意文件读取；重试成功后可恢复。
  - `rule` TR-5.3：长文档与多张图片滚动测试中请求可去重，图片按显示尺寸解码，页面销毁后迟到响应不更新已释放状态。
  - `rubric` TR-5.4：上传状态、图片圆角/尺寸/错误占位与整体主题一致；1=图片撑破页面或无反馈，3=基本可用但尺寸/状态粗糙，5=图文排版自然、上传反馈清晰；阈值 >=4；证据为编辑器和渲染截图。

## Task 6: 完成响应式适配、移动端入口与视觉收口
- **Status**: `completed`（仅实测 macOS 窗口与 iPhone 16 模拟器，其他尺寸/横屏/字体放大待覆盖）
- **Priority**: medium
- **Depends On**: Task 5
- **Description**:
  - 桌面宽屏优化目录树/文档列表/编辑区的信息密度；窄窗和移动端改为文件夹页到文档页的逐级导航，补底部内容避让、安全区与键盘弹出处理。
  - 在概览组件目录和功能卡中加入 Markdown 入口，遵循现有布局注册和节点能力；不新增第五个底部 tab。
  - 统一使用 AppTheme/AppSemantic 与现有组件，处理长标题、路径面包屑、弹窗、空状态、横屏、系统字体放大和图片/表格超宽滚动。
  - 检查远程节点、加载失败、保存失败和无图片权限时的入口与提示，不隐藏核心编辑能力。
- **Acceptance Criteria Addressed**: AC-1、AC-6、AC-7
- **Test Requirements**:
  - `rule` TR-6.1：概览功能卡在本机和远程模式均可进入正确路由；节点能力刷新后不出现仅本机可用的误导入口。
  - `rule` TR-6.2：在 390×844、430×932、768×1024、1440×900 及桌面窄窗测试尺寸下无 RenderFlex overflow；键盘弹出时当前输入区可见，底部内容不被导航遮挡。
  - `rubric` TR-6.3：按 AC-7 的 1～5 锚点评分，自评 >=4；必须实际检查桌面和 iOS 模拟器截图并记录发现的问题及修复结果。

## Task 7: 真实 macOS/iOS 输入点击、截图与全量回归
- **Status**: `in_progress`（核心 macOS/iOS 已通过；全量脚本与部分截图矩阵见完成证据）
- **Priority**: high
- **Depends On**: Task 6
- **Description**:
  - 新增可重复运行的 Markdown 集成测试与必要的截图 driver；测试使用隔离 HOME/CFFIXED_USER_HOME、SharedPreferences mock 和临时数据目录，禁止写真实文档库。
  - macOS 场景连接真实 `slime_node`，通过真实手势/文本输入覆盖新建多级目录、新建文档、中英文正文、工具栏、三视图、保存、图片上传和冲突提示；节点侧回查。
  - iOS 模拟器运行同一套核心本机交互与截图；系统文件选择/真实剪贴板若无法自动操作，使用明确的测试注入接缝，并另外记录手动或模拟器验证边界。
  - 运行定向 `flutter analyze`、Rust/Dart 测试、依赖锁校验（如有依赖变化）、`scripts/full_regression.sh`；人工查看截图并修复阻断问题。
- **Acceptance Criteria Addressed**: AC-1、AC-3、AC-4、AC-5、AC-6、AC-7、AC-8
- **Completion Evidence（2026-12-12）**:
  - macOS 真 App × 真节点：`/tmp/markdown_macos_verify16.log`，`01:23 +1: All tests passed!`。真实点击新建两级文件夹/文档、中英文输入、粗体、编辑/渲染/源码、保存、返回重开、PNG 上传及节点字节回查通过。截图 `/tmp/sw_markdown_screenshots/markdown_01_library.png` 至 `markdown_06_after_paste_button.png`，已人工查看，未见溢出/遮挡。
  - iPhone 16 模拟器（iOS 18.6，UDID `38DE1F64-F29D-4C22-A25D-D2BF57D44534`）：`/tmp/markdown_ios_verify10.log`，`00:29 +1: All tests passed!`。同一真实点击/输入与节点断言通过。截图由测试 HTTP 收集到 `/tmp/sw_markdown_screenshots_ios/`，已查看列表、编辑、渲染、源码和远程图片；修复了标题侵入状态栏、路由过渡点击误判及 `CNTabBar` 启动时 Cupertino 本地化缺失。
  - Rust：最终 `cargo test -p markdown_module --lib` 12/12 通过（含索引崩溃恢复及多备份按 revision 选新）；干净提交 worktree 中 `cargo check --bin slime_node` 通过；`cargo build --release --bin slime_node` 成功（3m18s）且 `--help` 可执行。
  - Dart：最终 Markdown、路由、节点 action 与概览契约共 37 项测试通过（新增节点切换后禁止保存/离开覆盖）；相关文件 `flutter analyze` 无问题；`flutter pub get --enforce-lockfile` 通过。
  - 节点行为回归：早期临时兼容副本首轮 69 PASS / 1 偶发 HTTP 000，H 单独重跑 16/16 通过；最终提交 `babd2988` 重新 `cargo build --bin slime_node` 后运行原生 `scripts/full_regression.sh --only C,D,E,F,G,H,I,J,Q`，63 PASS / 0 FAIL（日志 `$TMPDIR/slime_works_regress/20261212-043634`）。另用真实节点验证 24 MiB JSON 请求保存并逐字回读 4 MiB 控制字符正文，证明已越过旧 8 MiB 上限。未运行 B/K/L/M/N/O 等无关或需外部样本/真实 App 的小节。
  - 独立终审：修复多备份不能按 UUID 文件名选新、节点切换后手动/离开保存可能写新节点、5 MiB 正文 JSON 转义超过 8 MiB 请求上限，以及概览 Markdown 卡片未登记节点白名单。对应提交 `babd2988`。
  - 验证边界：未做真实系统文件选择器、真实图片剪贴板和键盘图片的系统 UI 自动化（上传链路使用测试注入，剪贴板按钮仅验证无图反馈）；未逐项自动验证重命名/移动/删除、冲突三分支、430×932/768×1024/横屏/字体放大；未运行 Windows/Android 真机。iOS 隔离 App 曾临时移除高德依赖/地图原生视图以绕过主工作区并行代码故障，未提交这些裁剪；最终 CI 仍需验证完整工程。
- **Test Requirements**:
  - `rule` TR-7.1：macOS 真 App × 真节点命令退出码为 0；测试含真实点击/输入而非仅 service 调用，节点回查证明文档、正文和图片已落盘。
  - `rule` TR-7.2：指定 iOS 模拟器上的集成测试退出码为 0，生成列表、编辑、渲染、源码及图片/冲突关键截图；无灰屏、异常堆栈或未捕获溢出。
  - `rule` TR-7.3：`scripts/full_regression.sh` 退出码为 0，Rust 节点 release 构建通过；所有失败或未执行的验证逐项如实记录，不以本地结果替代 Actions。
  - `rubric` TR-7.4：按 AC-7 锚点对真实截图独立自评 >=4；截图文件与检查结论写入任务完成证据，不把静态 mock 图当作运行截图。

## Task 8: 收窄提交、推送并跟踪 CI
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: Task 7
- **Description**:
  - 对照 `git status --short` 仅暂存本功能源码、生成代码、测试与必要锁文件；不处理他人的媒体流、Podfile、AGENTS.md 等未提交改动。
  - 按现有提交风格按目的拆分提交；提交后回读 `git log -1` 和 `git status --porcelain -uno`，推送后用 `git ls-remote origin refs/heads/main` 核对远端 SHA。
  - 启动 `scripts/watch_actions.sh` 后台跟踪最新 main 的 test、test-rust、桌面、iOS 和 headless 构建；失败则修复并新增提交，不 amend、不强推。
- **Acceptance Criteria Addressed**: AC-6、NFR-6、NFR-7
- **Test Requirements**:
  - `rule` TR-8.1：每个提交只含本次文件，提交 sha 与远端 main SHA 均有命令回读证据，工作区其他未提交改动原样保留。
  - `rule` TR-8.2：最新 main 对应 Actions 的必需检查通过；若被更新提交取消，按项目规则跟踪最新 run，不把旧 run 算作失败或成功。
