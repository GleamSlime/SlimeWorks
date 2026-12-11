import SwiftUI
import WidgetKit

/// iOS Widget 扩展入口；具体 Widget 与共享 Swift 实现位于 WidgetCore。
@main
struct SlimeWidgetsMain: WidgetBundle {
    var body: some Widget {
        SlimeWidgetsBundle().body
    }
}
