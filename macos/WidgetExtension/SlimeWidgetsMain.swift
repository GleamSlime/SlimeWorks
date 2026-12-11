import SwiftUI
import WidgetKit

/// macOS Widget 扩展入口；与 iOS 共用 WidgetCore 中的 Widget 配置和视图。
@main
struct SlimeWidgetsMain: WidgetBundle {
    var body: some Widget {
        SlimeWidgetsBundle().body
    }
}
