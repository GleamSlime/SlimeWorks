# 输入法原生壳与平台适配（native/）

> 需求与验收口径：[docs/PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md](../docs/PRD/2026-12-31-跨平台中文输入法与统一联想键盘-prd.md)
> 模块说明与契约：[docs/ime_and_clipboard.md](../docs/ime_and_clipboard.md)

| 目录 | 平台 | 说明 | 本机验证状态 |
|------|------|------|--------------|
| `native/shared/themes/` | 共享 | 两套皮肤 Token（`slime_works.json`、`black_cat_pink.json`），颜色/圆角/高亮唯一来源 | 已接入 macOS/iOS 壳并读取 |
| `native/macos/SlimeWorksIME/` | macOS 13+（本机实测需跟随 Homebrew librime 最低系统版本） | Swift InputMethodKit 输入法 `.app` + librime 引擎适配 + AppKit 自绘候选窗 + 安装脚本 | **可构建**；`--self-test` 45 项通过（真实 librime 出词）；未安装为系统输入源、未做第三方 App 实机输入验收 |
| `native/ios-keyboard/` | iOS 16+ | 独立 xcodeproj 的 Keyboard Extension（`.appex`）：自绘键盘、候选栏、两套皮肤、黑猫吉祥物动画、剪切板面板、共享配置读取 | **模拟器构建成功**；逻辑测试 681 项断言通过；Harness 截图验证 UI；未嵌入 Runner、未作为系统键盘安装、未真机签名/内存测试 |
| `native/windows/` | Windows 10/11 x64 + x86 | TSF 文本服务源码 + Win32 候选窗 + 注册/卸载脚本；Win32 剪切板监听与敏感内容排除 + Flutter 通道适配器源码 | **未在 Windows 编译/运行**（本机 macOS）；仅纯逻辑部分用 clang++ 自测；不得视为已验收 |

各子目录 README 记录了构建/验证命令、架构与已知限制。三端与主应用/节点的在线联想、选词上报、词库包热替换等未闭环项以 PRD §5.6 与 `docs/ime_and_clipboard.md` 为准。
