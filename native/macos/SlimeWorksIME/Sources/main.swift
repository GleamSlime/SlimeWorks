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

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.prohibited)
application.run()
