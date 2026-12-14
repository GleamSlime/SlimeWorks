# Markdown 富文本、通用附件与文件夹加密 - Implementation Plan

## Task 1: 富文本编辑内核与 Markdown 无损往返
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 在隔离 worktree 校验 `appflowy_editor` 与项目 Flutter 3.50.1、现有依赖和 iOS/macOS 部署版本的兼容性；若不兼容，停止并回到规格确认替代内核，不直接降级全项目 SDK。
  - 引入并固定编辑内核版本，建立 Markdown → Document → Markdown 转换适配层，覆盖标题、行内样式、列表/任务、引用、代码块、表格、链接、图片和普通附件链接。
  - 编辑模式使用富文本控制器；源码模式改为可编辑多行 TextField；渲染模式保持只读。三种模式共享正文和版本状态，外部更新/冲突仅在无本地脏内容或用户明确放弃时替换编辑器。
  - 对当前内核不能无损表达的扩展语法保留原始源码块或明确的无损 fallback，不允许加载后静默删除。
- **Acceptance Criteria Addressed**: AC-1、AC-6
- **Test Requirements**:
  - `rule` TR-1.1: 现有 Markdown 样例经解析和序列化后，上述节点、附件引用及正文文字不丢失；新增往返测试并比较规范化后的结构/文本。
  - `rule` TR-1.2: Widget 测试模拟真实中文输入、光标移动、撤销/重做、工具栏格式和连续切换模式，不出现文本重复、选区越界或内容被旧 controller 覆盖。
  - `rule` TR-1.3: 自动保存、800ms 去抖、Cmd/Ctrl+S、离开 flush、版本冲突和节点切换测试继续通过；保存的是最新 Markdown 而不是富文本 JSON。
- **Notes**: 不把 AppFlowy JSON 写入节点存储；节点唯一正文格式仍是 Markdown。

## Task 2: 右下角模式切换与换行工具栏
- **Status**: `pending`
- **Priority**: medium
- **Depends On**: Task 1
- **Description**:
  - 移除文档卡片顶部 `_ViewSwitcher`，在底部状态栏 `Markdown · UTF-8` 左侧加入“编辑/渲染/源码”当前模式按钮；点击按约定顺序循环，tooltip 和语义标签说明下一模式。
  - 工具栏改为 `Wrap` 或按组换行，移除固定高度和横向 SingleChildScrollView；上传进度、禁用态和长文件名反馈保留。
  - 调整正文滚动、安全区、键盘 inset 和底部状态栏，确保 iOS 键盘弹出时当前输入位置可见。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-7
- **Test Requirements**:
  - `rule` TR-2.1: Widget 契约测试断言顶部切换器不存在、底部模式按钮相对 `Markdown · UTF-8` 的顺序正确，三次点击覆盖完整循环。
  - `rule` TR-2.2: 390px、桌面窄窗和 1440px 下工具栏无横向滚动、无 RenderFlex overflow，所有格式按钮可点击。
  - `rubric` TR-2.3: 信息密度与视觉一致性；scale 1-5；anchors 1 = 更拥挤/遮挡，3 = 可用但换行生硬，5 = 轻巧清晰且接近常见 Markdown 软件；threshold >=4；证据为 macOS/iPhone 截图。

## Task 3: 任意附件与分块上传下载
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: Task 1
- **Description**:
  - Rust 增加上传会话：start/chunk/complete/abort，校验文档、偏移、块长、总会话大小、UUID 和临时目录；块大小固定上限，会话过期清理，进程重启不接受旧会话。
  - 完成时流式落盘并计算大小/SHA-256；图片仍校验 PNG/JPEG/GIF/WebP magic，其他扩展名和格式一律作为通用附件，不做内嵌 HTML/SVG。
  - 下载使用 start/chunk（或等价流式节点通道），绑定文档和附件引用，按块解密/读取；远程响应不内联执行附件，下载文件名经过净化。
  - Dart 服务按文件路径读取和写入分块，避免整文件 Base64；文件选择器放开任意类型并支持多选，保留剪贴板图片和键盘图片；上传进度、取消/失败提示与重试接入 VM。
  - 图片在光标/选区以独立段落插入；非图片插入 `[文件名](assets/<ref>)`，渲染器区分安全图片和附件链接；图片缓存/显示按尺寸解码，大文件下载到临时文件而非常规内存字节数组。
  - 用新分块契约替代旧整文件 `markdown_upload_image/get_image`，同步 NodeActions 白名单和版本不匹配错误，不保留永久双写。
- **Acceptance Criteria Addressed**: AC-3、AC-6、AC-8
- **Test Requirements**:
  - `rule` TR-3.1: 大于 5 MiB 的 PNG 上传/下载成功且 SHA-256 一致；PDF/ZIP/其他任意格式至少一种上传成功，不再出现旧 5 MiB 限制。
  - `rule` TR-3.2: 分块乱序/重复/越界偏移、截断、超长块、幽灵文档、跨文档引用、路径穿越和符号链接均被拒绝，不留下已提交的假附件。
  - `rule` TR-3.3: Dart 测试证明上传按块读取并有进度，失败时移除正文占位；真实节点抓包/日志或请求断言不存在整个附件的单个 Base64 JSON 请求。
  - `rule` TR-3.4: 非图片附件链接可触发保存/分享流程，下载字节哈希一致；HTML/SVG 不会作为网页或图片内联执行。

## Task 4: Rust 加密 schema、密钥管理与文件信封
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: None
- **Description**:
  - 为 `library.json` 增加向后兼容 schema/字段：folder/document 的 `vault_id`（缺省空=明文）、vault 记录（folder 范围、Argon2id salt/参数、包装数据密钥、版本）；标题、名称、parent、时间仍明文。
  - 引入 Argon2id + AEAD 和 OS CSPRNG；每个 vault 使用随机 DEK，密码派生 KEK 包装 DEK。进程内保存解锁后的 DEK，提供 unlock/lock/status；重启默认锁定，密码/KEK 不写日志或索引。
  - 定义带 magic/version/vault_id/base_nonce 的文件信封，正文和附件按固定块加密，AAD 绑定 vault、文档/附件 ID、块序号和结束标记；拒绝错误密码、篡改、重排和截断。
  - 明文 v1 索引可读取；先写临时索引并完整校验再原子替换，迁移前保留备份；无法识别的新版本/损坏索引拒绝覆盖。
- **Acceptance Criteria Addressed**: AC-4、AC-5、AC-6、AC-8
- **Test Requirements**:
  - `rule` TR-4.1: 现有明文 fixture 可读取并保存；新索引不包含测试密码、明文 DEK/KEK，错误密码无法解包且不修改文件。
  - `rule` TR-4.2: 密文/篡改/截断/块重放测试全部失败；正确密钥可逐字节恢复正文和附件；节点重启后必须重新 unlock。
  - `rule` TR-4.3: 本机 FFI 与节点 action 的 locked/unlocked/wrong_password 错误码一致，日志扫描无密码和正文。

## Task 5: 文件夹递归加密、解密与新建继承
- **Status**: `in_progress`
- **Priority**: high
- **Depends On**: Task 3、Task 4
- **Description**:
  - 增加 `markdown_encrypt_folder`、`markdown_decrypt_folder`、`markdown_unlock_folder`、`markdown_lock_folder`/状态查询 action；密码仅存在请求内存，校验长度与确认密码在 Dart 侧完成，Rust 再次校验非空和上限。
  - 加密/解密遍历目标 folder 及全部后代，转换所有正文和附件，并更新 vault 引用；子文件夹新建文档、上传和保存自动继承所属 vault。
  - 批量转换使用可恢复 journal/manifest 和临时文件，逐文件保留旧正文/备份；重试能识别已转换文件，失败返回具体条目且不丢失旧内容。读取到“索引明文但文件已加密”的 pending 状态时要求完成恢复，禁止直接覆盖保存。
  - 删除、重命名、复制和冲突处理保留 vault 语义；复制加密文档到同域使用目标 ID 重新加密附件，不能复制后共用附件路径。
- **Acceptance Criteria Addressed**: AC-4、AC-5、AC-6
- **Test Requirements**:
  - `rule` TR-5.1: 多级文件夹加密后，磁盘正文/图片/附件均无原始内容且带有目标 vault 信封；标题/目录名仍可列树；子文件夹新建内容自动加密。
  - `rule` TR-5.2: 正确密码递归解密后，全部正文和附件与加密前 SHA-256 一致，新建内容恢复明文；错误密码和取消确认不产生变化。
  - `rule` TR-5.3: 在文件转换中途注入失败后，重试可完成且无空正文、无丢失附件；进程重启后的 pending journal 不被当成普通空文档覆盖。
  - `rule` TR-5.4: 删除加密文档/文件夹和版本冲突不绕过密钥校验，不产生跨 vault 的附件读取。

## Task 6: 移动、跨域转换与锁定用户流程
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 5
- **Description**:
  - 明确并实现移动时的 vault 变更：同域只改 parent；明文移入加密域先加密；加密移到明文外保留 vault id 和密钥，仍可解锁/单独解密；跨 vault 在两个密钥均解锁时重加密并更新子树，否则拒绝且保持原状。
  - 文件夹菜单“删除”下方增加“加密/解密”，根据状态显示锁图标；增加密码输入/确认、解锁、错误密码、处理进度和完成结果对话框。
  - 文档打开时若 locked，显示解锁页而不是空白/加载失败；解锁后加载正文和附件。锁定、切换节点、离开页面和重启后的内存密钥按节点实例隔离，防止 A 节点密钥用于 B 节点。
  - 列表显示加密/锁定徽标；远程节点模式保留入口，不静默回退本机。
- **Acceptance Criteria Addressed**: AC-4、AC-5、AC-7、AC-8
- **Test Requirements**:
  - `rule` TR-6.1: 同域移动、明文→加密、加密→明文外、跨域移动和缺密钥拒绝均有 Rust/VM 测试；移动后内容可解密，错误时源/目标结构不变。
  - `rule` TR-6.2: Widget 真实点击覆盖菜单顺序、密码确认、错误密码、解锁后正文、解密后徽标消失；节点切换后不复用错误密钥或旧正文。
  - `rubric` TR-6.3: 密码与锁定状态的可理解性；scale 1-5；anchors 1 = 不知道密码是否错误/数据是否已加密，3 = 可用但进度和范围提示不完整，5 = 明确“仅正文与附件、不可找回”、递归范围、错误和进度；threshold >=4；证据为桌面/iOS 截图。

## Task 7: 真机/节点全链路验收与文档契约
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 2、Task 6
- **Description**:
  - 更新现有 macOS/iOS 集成测试和测试注入接缝，实际执行富文本输入、源码编辑、模式循环、工具栏换行、大图片/任意附件、加密/解锁/解密；保存真实截图和节点数据目录证据。
  - 更新 NodeActions、路由/概览契约、FRB 仅在有生成 API 变化时重新生成；若继续使用通用 JSON action，不手改 FRB。
  - 运行 Markdown Rust/Dart 定向测试、依赖锁校验、`cargo check --bin slime_node`、必要的节点回归和 `scripts/full_regression.sh` 受影响小节。
- **Acceptance Criteria Addressed**: AC-1、AC-2、AC-3、AC-4、AC-5、AC-6、AC-7、AC-8
- **Test Requirements**:
  - `rule` TR-7.1: macOS 真 App × 真节点核心流程退出码 0；iPhone 16 模拟器同一核心流程通过，包含真实点击/输入和节点回查。
  - `rule` TR-7.2: >5 MiB 图片和任意格式附件哈希一致；加密磁盘扫描、重启锁定、错误密码、递归解密和移动边界均通过。
  - `rule` TR-7.3: 定向 `flutter analyze` 无新增问题；Rust 测试和节点检查通过；依赖变更使用指定 Flutter SDK `--enforce-lockfile` 校验。
  - `rubric` TR-7.4: 按 AC-7 锚点检查真实桌面/iOS 截图并记录分数、问题和修复；未覆盖尺寸、系统文件选择器和平台逐项列明。

## Task 8: 收窄提交、推送、Actions 与独立复审
- **Status**: `pending`
- **Priority**: high
- **Depends On**: Task 7
- **Description**:
  - 在干净基线 worktree 合并本功能，避免主工作区并行 Widget、地图、媒体和更新改动；显式文件清单提交，提交后回读 HEAD、提交文件和暂存区。
  - 推送前 fetch 并在隔离 worktree rebase 最新 main；推送后 `git ls-remote` 回读 SHA；后台运行 `scripts/watch_actions.sh`，不高频轮询。
  - 队列排空后进行一次全新上下文的只读独立安全/功能审查；所有可执行发现物化为修复任务并复审。
- **Acceptance Criteria Addressed**: AC-8
- **Test Requirements**:
  - `rule` TR-8.1: 提交只含本功能源码、测试、必要依赖/生成文件；远端 main SHA 等于所跟踪 HEAD，未误带或回退他人改动。
  - `rule` TR-8.2: 查看最新 main 的 test、test-rust、build-*、build-headless-* 实际结论；失败修复后创建新提交并跟踪，不 amend/force push。
  - `rule` TR-8.3: 独立审查覆盖密码/密钥、路径边界、密文完整性、移动/崩溃恢复、远程节点和编辑器数据丢失；无遗留 actionable finding 才可结束。
