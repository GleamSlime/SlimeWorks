import UIKit

/// 仅用于本地冒烟/截图验证的宿主 App（不属于键盘扩展产物）：
/// 在普通 UIViewController 中直接摆放 `KeyboardView`，走与扩展相同的按键/候选/吉祥物/浮层路径。
/// 支持启动参数：`black_cat_pink`（切皮肤）、`dark`（深色）、`demo`（模拟输入 nihao）、`sheet`（展开候选浮层）、`clipboard`（剪切板浮层）。
@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    var window: UIWindow?

    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        let window = UIWindow(frame: UIScreen.main.bounds)
        window.rootViewController = HarnessViewController()
        window.makeKeyAndVisible()
        self.window = window
        return true
    }
}
