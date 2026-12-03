import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  /// 持有通道，避免 PiP 结束后回传事件时通道已释放
  private var mediaSessionChannel: FlutterMethodChannel?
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
    mediaSessionChannel = channel
    PipBridge.shared.attach(channel)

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
        guard #available(iOS 14.0, *) else {
          result(false)
          return
        }
        guard let args = call.arguments as? [String: Any],
              let rawUrl = args["url"] as? String,
              !rawUrl.isEmpty else {
          result(false)
          return
        }
        let url: URL
        if rawUrl.hasPrefix("http://") || rawUrl.hasPrefix("https://") {
          guard let parsed = URL(string: rawUrl) else {
            result(false)
            return
          }
          url = parsed
        } else if rawUrl.hasPrefix("file://") {
          guard let parsed = URL(string: rawUrl) else {
            result(false)
            return
          }
          url = parsed
        } else {
          url = URL(fileURLWithPath: rawUrl)
        }
        let positionMs = args["position_ms"] as? Int ?? 0
        let playing = args["playing"] as? Bool ?? true
        PipBridge.shared.start(
          url: url,
          positionMs: positionMs,
          playing: playing
        ) { ok, _ in
          result(ok)
        }

      case "stopPip":
        PipBridge.shared.stop()
        result(nil)

      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }
}

// MARK: - iOS 画中画

/// iOS 系统画中画桥。
///
/// media_kit 走 Flutter 纹理，无法直接交给 AVPictureInPictureController；
/// 进入 PiP 时用同一媒体地址另起一个原生 AVPlayer 播放（远程节点 URL 已带授权参数，
/// 本地文件直接用 file URL），退出 PiP 再把进度回传给 Dart，由 media_kit 接着播。
final class PipBridge: NSObject, AVPictureInPictureControllerDelegate {
  static let shared = PipBridge()

  private var channel: FlutterMethodChannel?
  private var player: AVPlayer?
  private var playerLayer: AVPlayerLayer?
  private var pipController: AVPictureInPictureController?
  private var hostView: UIView?
  private var statusObservation: NSKeyValueObservation?
  private var pendingCompletion: ((Bool, String?) -> Void)?
  private var suppressStopEvent = false
  /// 用户点 PiP 的「恢复」而不是关闭：回到 App 后应继续播放
  private var restoreRequested = false

  private override init() { super.init() }

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
  }

  /// 启动 PiP；completion 在真正进入/失败时回调。
  func start(
    url: URL,
    positionMs: Int,
    playing: Bool,
    completion: @escaping (Bool, String?) -> Void
  ) {
    tearDown()
    guard AVPictureInPictureController.isPictureInPictureSupported() else {
      completion(false, "设备不支持画中画")
      return
    }
    guard let window = Self.keyWindow() else {
      completion(false, "窗口未就绪")
      return
    }

    let item = AVPlayerItem(url: url)
    let player = AVPlayer(playerItem: item)
    player.actionAtItemEnd = .pause

    let layer = AVPlayerLayer(player: player)
    layer.videoGravity = .resizeAspect
    // PiP 要求 playerLayer 在视图层级里；放一个几乎不可见的 2x2 宿主视图
    let host = UIView(frame: CGRect(x: 0, y: 0, width: 2, height: 2))
    host.isUserInteractionEnabled = false
    host.alpha = 0.01
    layer.frame = host.bounds
    host.layer.addSublayer(layer)
    window.addSubview(host)
    window.sendSubviewToBack(host)

    guard let controller = AVPictureInPictureController(playerLayer: layer) else {
      host.removeFromSuperview()
      completion(false, "画中画控制器创建失败")
      return
    }
    controller.delegate = self
    controller.canStartPictureInPictureAutomaticallyFromInline = true

    self.player = player
    self.playerLayer = layer
    self.pipController = controller
    self.hostView = host
    self.pendingCompletion = completion

    statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
      guard item.status == .failed else { return }
      DispatchQueue.main.async {
        self?.fail("视频格式不支持系统画中画")
      }
    }

    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)

    player.seek(
      to: CMTime(value: CMTimeValue(max(0, positionMs)), timescale: 1000),
      toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self] _ in
      guard let self, self.player === player else { return }
      if playing { player.play() }
      self.tryStart(attempt: 0)
    }
  }

  /// 主动退出：用于 Dart 侧销毁播放器或切换视频
  func stop() {
    suppressStopEvent = true
    if let controller = pipController, controller.isPictureInPictureActive {
      controller.stopPictureInPicture()
    } else {
      tearDown()
      suppressStopEvent = false
    }
  }

  private func tryStart(attempt: Int) {
    guard let controller = pipController else { return }
    if controller.isPictureInPicturePossible {
      controller.startPictureInPicture()
      return
    }
    guard attempt < 20 else {
      fail("视频尚未就绪，无法进入画中画")
      return
    }
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in
      self?.tryStart(attempt: attempt + 1)
    }
  }

  private func fail(_ message: String) {
    pendingCompletion?(false, message)
    pendingCompletion = nil
    channel?.invokeMethod("pipFailed", arguments: ["message": message])
    tearDown()
  }

  private func tearDown() {
    statusObservation?.invalidate()
    statusObservation = nil
    player?.pause()
    playerLayer?.removeFromSuperlayer()
    hostView?.removeFromSuperview()
    player = nil
    playerLayer = nil
    hostView = nil
    pipController?.delegate = nil
    pipController = nil
    pendingCompletion = nil
  }

  private static func keyWindow() -> UIWindow? {
    let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
    return scenes.flatMap { $0.windows }.first(where: { $0.isKeyWindow })
      ?? scenes.flatMap { $0.windows }.first
  }

  // MARK: AVPictureInPictureControllerDelegate

  func pictureInPictureControllerDidStartPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    pendingCompletion?(true, nil)
    pendingCompletion = nil
    channel?.invokeMethod("pipStarted", arguments: nil)
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler
      completionHandler: @escaping (Bool) -> Void
  ) {
    restoreRequested = true
    completionHandler(true)
  }

  func pictureInPictureControllerDidStopPictureInPicture(
    _ pictureInPictureController: AVPictureInPictureController
  ) {
    let seconds = player?.currentTime().seconds ?? 0
    let positionMs = max(0, Int((seconds.isFinite ? seconds : 0) * 1000))
    // 关闭 PiP 视为结束播放；点「恢复」回 App 才继续播
    let resume = restoreRequested && player?.timeControlStatus == .playing
    if !suppressStopEvent {
      channel?.invokeMethod("pipStopped", arguments: [
        "position_ms": positionMs,
        "playing": resume,
      ])
    }
    restoreRequested = false
    suppressStopEvent = false
    tearDown()
  }

  func pictureInPictureController(
    _ pictureInPictureController: AVPictureInPictureController,
    failedToStartPictureInPictureWithError error: Error
  ) {
    let message = error.localizedDescription
    pendingCompletion?(false, message)
    pendingCompletion = nil
    channel?.invokeMethod("pipFailed", arguments: ["message": message])
    tearDown()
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
