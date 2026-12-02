import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    // 主屏快捷菜单的冷启动兜底：部分系统版本会把快捷项仍放在 launchOptions 里
    if let shortcut = launchOptions?[.shortcutItem] as? UIApplicationShortcutItem {
      QuickActionsBridge.shared.remember(shortcut)
    }

    // 预配置音频会话类别以支持后台播放；不主动 setActive，
    // 避免启动时抢占打断正在播放的其他 App 音乐，实际播放时由播放器自行激活。
    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)

    // ── 主屏快捷菜单（长按应用图标）────────────────────────────────────────────
    // 场景型 App 的快捷项由 SceneDelegate 接收，这里注册场景生命周期代理，
    // 负责冷启动与后台唤醒两种入口。
    if let quickActionsRegistrar = engineBridge.pluginRegistry.registrar(
      forPlugin: "SlimeWorksQuickActions"
    ) {
      quickActionsRegistrar.addSceneDelegate(QuickActionsSceneDelegate.shared)
      QuickActionsBridge.shared.attach(messenger: quickActionsRegistrar.messenger())
    }

    // ── 媒体会话 MethodChannel ────────────────────────────────────────────────
    let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "SlimeWorksMediaSession")!.messenger()
    let channel = FlutterMethodChannel(name: "slime_works/media_session", binaryMessenger: messenger)

    channel.setMethodCallHandler { call, result in
      switch call.method {
      case "setNowPlaying":
        let args = call.arguments as? [String: Any]
        let title = args?["title"] as? String ?? ""
        let artist = args?["artist"] as? String ?? ""
        let artworkBytes = args?["artwork"] as? FlutterStandardTypedData

        var info: [String: Any] = [
          MPMediaItemPropertyTitle: title,
          MPMediaItemPropertyArtist: artist,
          MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let bytes = artworkBytes, let image = UIImage(data: bytes.data) {
          info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info

        // 注册远程控制命令（锁屏播放/暂停）
        let commandCenter = MPRemoteCommandCenter.shared()
        commandCenter.playCommand.isEnabled = true
        commandCenter.pauseCommand.isEnabled = true
        commandCenter.togglePlayPauseCommand.isEnabled = true
        result(nil as AnyObject?)

      case "isPipSupported":
        if #available(iOS 14.0, *) {
          result(AVPictureInPictureController.isPictureInPictureSupported())
        } else {
          result(false)
        }

      case "enterPip":
        // media_kit 的视频通过原生 AVPlayerLayer 渲染；PiP 需由原生层控制。
        // 此处返回 false 表示需通过其他途径实现（如 media_kit_video 1.3+ 的内置 PiP）。
        result(FlutterError(code: "UNSUPPORTED",
                            message: "PiP 需要 media_kit_video 1.3+ 的内置支持",
                            details: nil))

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// MARK: - 主屏快捷菜单

/// 主屏长按快捷菜单（UIApplicationShortcutItem）桥接。
///
/// Dart 侧按唤醒设备列表动态下发菜单项；点击菜单项后把 type 回传给 Dart。
/// 冷启动时原生先收到回调、Dart 通道可能还没建立，因此先缓存，
/// 等 Dart 侧首帧后主动取走（consumePendingShortcut）。
final class QuickActionsBridge {
  static let shared = QuickActionsBridge()

  private var channel: FlutterMethodChannel?
  private var pendingShortcutId: String?

  private init() {}

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "slime_works/quick_actions",
      binaryMessenger: messenger
    )
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "setShortcuts":
        let args = call.arguments as? [String: Any]
        self.applyShortcuts(args?["items"] as? [[String: Any]] ?? [])
        result(nil)
      case "consumePendingShortcut":
        let pending = self.pendingShortcutId
        self.pendingShortcutId = nil
        result(pending)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    self.channel = channel
  }

  /// 冷启动时先记下来，等 Dart 侧就绪后取走
  func remember(_ item: UIApplicationShortcutItem) {
    pendingShortcutId = item.type
  }

  /// 应用已在运行时直接回传
  func handle(_ item: UIApplicationShortcutItem) {
    if let channel = channel {
      channel.invokeMethod("shortcut", arguments: item.type)
    } else {
      pendingShortcutId = item.type
    }
  }

  private func applyShortcuts(_ items: [[String: Any]]) {
    let shortcuts: [UIApplicationShortcutItem] = items.compactMap { item in
      guard let id = item["id"] as? String, !id.isEmpty else { return nil }
      let title = (item["title"] as? String) ?? "未命名"
      let subtitle = item["subtitle"] as? String
      let iconName = (item["icon"] as? String) ?? ""
      return UIApplicationShortcutItem(
        type: id,
        localizedTitle: title,
        localizedSubtitle: subtitle,
        icon: Self.icon(for: iconName),
        userInfo: nil
      )
    }
    // 主屏最多展示 4 个快捷操作，多余的系统不会展示
    UIApplication.shared.shortcutItems = Array(shortcuts.prefix(4))
  }

  private static func icon(for name: String) -> UIApplicationShortcutIcon {
    let type: UIApplicationShortcutIcon.IconType
    switch name {
    case "play":
      type = .play
    case "bookmark":
      type = .bookmark
    case "time":
      type = .time
    case "search":
      type = .search
    default:
      type = .compose
    }
    return UIApplicationShortcutIcon(type: type)
  }
}

/// 通过 Flutter 的场景生命周期代理接收快捷菜单回调。
///
/// Flutter 自带 `FlutterSceneDelegate` 已实现 `UIWindowSceneDelegate` 的转发，
/// 注册到这里即可同时兼容冷启动（connectionOptions.shortcutItem）
/// 和后台唤醒（windowScene:performActionForShortcutItem:）。
final class QuickActionsSceneDelegate: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = QuickActionsSceneDelegate()

  private override init() {}

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    if let shortcut = connectionOptions?.shortcutItem {
      QuickActionsBridge.shared.remember(shortcut)
    }
    // 返回 false 表示不独占连接流程，Flutter 默认逻辑继续执行
    return false
  }

  func windowScene(
    _ windowScene: UIWindowScene,
    performActionFor shortcutItem: UIApplicationShortcutItem,
    completionHandler: @escaping (Bool) -> Void
  ) -> Bool {
    QuickActionsBridge.shared.handle(shortcutItem)
    completionHandler(true)
    return true
  }
}
