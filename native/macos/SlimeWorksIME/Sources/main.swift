import AppKit
import InputMethodKit

// 入口：`--self-test` 只跑无 UI 自测；`--version` 输出版本；其余情况作为 IMK 输入法常驻进程运行。
let arguments = CommandLine.arguments
if arguments.contains("--self-test") {
    let ok = SelfTest.run()
    exit(ok ? 0 : 1)
}
if arguments.contains("--version") {
    let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    print("SlimeWorksIME \(short), librime \(RimeEngine.version)")
    exit(0)
}
if let index = arguments.firstIndex(of: "--render-floating-preview"), index + 1 < arguments.count {
    let path = arguments[index + 1]
    ThemeManager.shared.reload()
    let controller = FloatingKeyboardPanelController()
    let dark = arguments.contains("--dark")
    let theme = ThemeManager.shared.theme(skinID: "slime_works", isDark: dark)
    controller.apply(theme: theme)
    let highlight = arguments.contains("--highlight") ? "fk_letter_j" : nil
    let ok = controller.renderPreview(to: path, highlightKeyID: highlight)
    print(ok ? "已输出浮动虚拟键盘预览：\(path)" : "渲染失败")
    exit(ok ? 0 : 1)
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.prohibited)
application.run()
