import Cocoa
import FlutterMacOS
import desktop_multi_window

/// 只当背景、不参与命中测试的振动视图。
///
/// 必须重写 hitTest：NSVisualEffectView 一旦被插进 NSThemeFrame，AppKit 就会把
/// 鼠标按下事件路由给它而不是 contentView——实测表现为 hover 照常进 Flutter
/// （hover 走 NSTrackingArea，不经过窗口 hitTest），但 down/up 全部被它吃掉，
/// 整个应用点不动。让它在命中测试阶段直接返回 nil，事件才会落到 FlutterView。
class BackdropVisualEffectView: NSVisualEffectView {
  override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// 阅读窗 Esc 时隐藏整个应用，而不是只关掉当前焦点窗口。
private enum AppWindowVisibilityBridge {
  static let channelName = "slime/app_window_visibility"

  static func register(with messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { call, result in
      guard call.method == "hideAllWindows" else {
        result(FlutterMethodNotImplemented)
        return
      }
      DispatchQueue.main.async { NSApp.hide(nil) }
      result(nil)
    }
  }
}

class MainFlutterWindow: NSWindow {
  private var hasBeenVisible = false
  private var awakeCompleted = false

  override func orderFront(_ sender: Any?) {
    super.orderFront(sender)
    if awakeCompleted && isVisible {
      hasBeenVisible = true
    }
  }

  override func setIsVisible(_ flag: Bool) {
    super.setIsVisible(flag)
    if awakeCompleted && flag && isVisible {
      hasBeenVisible = true
    }
  }

  override func awakeFromNib() {
    // MainMenu.xib 不再在启动时 orderFront；Dart 完成窗口恢复和首页首帧后显示。
    // 这里同步隐藏，覆盖 XIB 恢复或系统状态恢复可能提前显示的路径。
    orderOut(nil)

    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)

    RegisterGeneratedPlugins(registry: flutterViewController)
    FlutterMultiWindowPlugin.setOnWindowCreatedCallback { controller in
      // 第二阅读引擎同样需要 window_manager、安全存储等插件。
      RegisterGeneratedPlugins(registry: controller)
      AppWindowVisibilityBridge.register(with: controller.engine.binaryMessenger)
    }
    AppWindowVisibilityBridge.register(with: flutterViewController.engine.binaryMessenger)
    WidgetHostBridge.shared.attach(messenger: flutterViewController.engine.binaryMessenger)

    enableBehindWindowVibrancy()

    DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
      guard let self, !self.hasBeenVisible else { return }
      self.makeKeyAndOrderFront(nil)
      NSApp.activate(ignoringOtherApps: true)
    }

    super.awakeFromNib()
    awakeCompleted = true
  }

  /// 让窗口能透出桌面内容，并在 Flutter 层正下方垫一层 behindWindow 振动视图。
  ///
  /// 侧栏的磨砂靠的就是这一层：Flutter 侧把根 Material 设成透明、内容区自己补
  /// 半透明底，透明像素才会露出下面的振动视图。
  ///
  /// 振动视图挂在主题框（contentView.superview）里、排在 contentView 下面，
  /// 而不是往 contentView 内部插 subview：后者的层级会和 Flutter 自己的渲染层抢，
  /// 换 container 又会和 contentViewController 冲突。代价是它会抢走鼠标按下事件，
  /// 所以必须用 BackdropVisualEffectView。
  private func enableBehindWindowVibrancy() {
    isOpaque = false
    backgroundColor = .clear
    titlebarAppearsTransparent = true
    styleMask.insert(.fullSizeContentView)

    // Flutter 的渲染层默认不透明，必须清掉底色才留得住 alpha
    contentViewController?.view.wantsLayer = true
    contentViewController?.view.layer?.backgroundColor = NSColor.clear.cgColor

    guard let themeFrame = contentView?.superview else { return }

    let effectView = BackdropVisualEffectView(frame: themeFrame.bounds)
    effectView.autoresizingMask = [.width, .height]
    // 用 fullScreenUI 而不是语义上更贴切的 sidebar：实测（同一张桌面图、同样的
    // 采样框，玻璃 stdDev ÷ 裸桌面 stdDev 当作"透出结构比例"）sidebar 只有 0.11，
    // 背景基本被抹成一块浅板；fullScreenUI 是 0.30，且亮度均值和 sidebar 持平
    // （229 vs 229），所以透得更多却不牺牲文字对比度。
    // windowBackground / contentBackground / sheet / underPageBackground 实测完全不透。
    effectView.material = .fullScreenUI
    effectView.blendingMode = .behindWindow
    effectView.state = .followsWindowActiveState

    themeFrame.addSubview(effectView, positioned: .below, relativeTo: contentView)

    // FlutterView 这一层自己的图层底色是不透明黑：Flutter 场景里 alpha=0 的像素
    // 不会露出振动层，而是露出这块黑，侧栏因此变成"压在黑底上的灰板"。
    // 必须在它建好之后再清一次；引擎可能晚于 awakeFromNib 才设这个底色，
    // 所以补两次延迟重设。
    clearFlutterSurfaceBackground()
    for delay in [0.5, 2.0] {
      DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
        self?.clearFlutterSurfaceBackground()
      }
    }
  }

  private func clearFlutterSurfaceBackground() {
    guard let root = contentViewController?.view else { return }
    // FlutterView 没有导出到 Swift 侧，只能按 ObjC 类名匹配
    let flutterViewName = "FlutterView"
    func walk(_ view: NSView) {
      if NSStringFromClass(type(of: view)) == flutterViewName {
        view.wantsLayer = true
        view.layer?.isOpaque = false
        view.layer?.backgroundColor = NSColor.clear.cgColor
      }
      view.subviews.forEach(walk)
    }
    walk(root)
  }
}
