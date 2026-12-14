# Markdown 文档库评审记录

## 第一轮：实现与独立审查

发现并修复：

1. 初始化期间可能把索引替换的暂时缺失误判为新库：首次 `prepare_root/load_library` 纳入全局锁。
2. 删除文档/文件夹和保存正文时，文件与索引提交顺序存在崩溃窗口：删除改为先提交索引再清理不可达文件；保存保留正文 `.bak` 并在索引失败时恢复；读取时按索引大小匹配备份。
3. 节点切换时在途加载可能吞掉新请求、旧正文可能覆盖草稿：增加排队加载、generation 隔离和脏草稿保留提示。
4. 文档返回列表时读取未注册的 GetIt 实例导致崩溃：改为列表页等待路由返回后刷新。
5. 键盘图片尚未接入：补齐 `contentInsertionConfiguration`。

## 第二轮：终审

只读终审提出三项阻断边界，均已核实并修复：

1. 主索引缺失且存在多个 `.bak` 时，UUID 文件名顺序不代表新旧。改为完整校验候选索引，按 `revision`、修改时间和文件名稳定排序，只提升最新有效备份；测试故意让旧备份文件名排在前面。
2. 节点切换后 `saveNow/flushBeforeLeave` 仍可能使用旧 `baseVersion` 向新节点保存。增加 `_nodeChanging` 和 `nodeChanged` 保存门禁，首次加载中也禁止保存；新增真实切换 `activeNodeId` 的 ViewModel 测试。
3. 5 MiB 正文经 JSON 控制字符转义后可能超过节点 8 MiB 通用请求上限。上限调整为 32 MiB；仍在分配前检查，业务正文和图片限制不变。

另在 CI 发现概览 `feature_markdown` 未登记节点布局白名单，已补齐并通过 `dashboard_widget_contract_test.dart`。

提交：

- `e62bca90 feat(markdown): 新增支持远程节点的文档库`
- `4e53a99c fix(markdown): 恢复索引替换中断留下的备份`
- `cbc552e6 fix: 恢复 rebase 前索引带入的上游文件版本`（仅纠正第二次提交误带入的上游回退；最终树相对 `e62bca90` 当时仅两个 Markdown 文件差异）
- `babd2988 fix(markdown): 收紧节点切换保存与索引恢复边界`

## 复测证据

- Rust：12/12 `markdown_module` 单测通过；`cargo check --bin slime_node` 通过；此前 release headless 构建成功。
- Dart：37 项 Markdown、路由、节点 action、概览契约测试通过；终审文件 `dart format --output=none --set-exit-if-changed` 通过。
- 节点行为回归：最终提交 `babd2988` 重新构建后，C/D/E/F/G/H/I/J/Q 共 63 项通过、0 失败；另以真实节点完成 24 MiB JSON 请求、4 MiB 控制字符正文的保存与逐字回读。
- macOS 真 App × 真节点核心链路通过；iPhone 16 模拟器核心链路通过。截图已人工检查并复制到主工作区 `build/markdown_verification/{macos,ios}/`（忽略，不入库）。
- 上一轮 Actions：`test-rust`、Windows、Linux headless 成功；`test` 唯一失败为 `dashboard_widget_contract_test.dart` 缺少 `feature_markdown`，已修复。macOS/iOS 构建因 GitHub macOS runner 容量排队被取消，不作为代码失败。

## 未关闭的验证边界

- 真实系统文件选择器、真实图片剪贴板和键盘图片的系统 UI 自动化未执行；上传通过测试注入接缝验证，剪贴板按钮验证了无图反馈。
- 重命名、移动、删除、复制和冲突三分支的全部真实点击组合未逐项自动化；底层动作与部分 Widget 状态有测试。
- 430×932、768×1024、横屏、字体放大、Android/Windows 真机未覆盖。
- iOS/macOS E2E 的隔离 worktree 曾临时移除高德依赖/地图 iOS 原生视图，以绕过主工作区并行地图代码故障；这些裁剪未提交，不能据此宣称完整地图依赖 App 已通过真机验证。
- 全量 `flutter test`、全部回归小节和最终 Actions 以推送后的实际结果为准。

结论：已发现的阻断级代码问题已修复；上述验证缺口不伪装为通过，最终验收状态由最新 main 的 Actions 与未覆盖项共同决定。
