import AVFoundation
import AVKit
import Flutter
import MediaPlayer
import UIKit
import better_player_ios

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
    if let url = launchOptions?[.url] as? URL {
      _ = WidgetHostBridge.shared.remember(url: url)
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
      quickActionsRegistrar.addSceneDelegate(WidgetLinksSceneDelegate.shared)
      QuickActionsBridge.shared.attach(messenger: quickActionsRegistrar.messenger())
      WidgetHostBridge.shared.attach(messenger: quickActionsRegistrar.messenger())
    }

    // ── 媒体会话 MethodChannel ────────────────────────────────────────────────
    let messenger = engineBridge.pluginRegistry.registrar(forPlugin: "SlimeWorksMediaSession")!.messenger()
    let channel = FlutterMethodChannel(name: "slime_works/media_session", binaryMessenger: messenger)
    mediaSessionChannel = channel
    MediaSessionBridge.shared.attach(channel)
    PipBridge.shared.attach(channel)
    AudioInterruptionBridge.shared.attach(channel)
    PlayerStatsBridge.shared.attach(messenger: messenger)

    channel.setMethodCallHandler { call, result in
      if SharedPipBridge.shared.handle(call: call, result: result) {
        return
      }
      switch call.method {
      case "setNowPlaying":
        let args = call.arguments as? [String: Any]
        MediaSessionBridge.shared.updateNowPlaying(args)
        result(nil as AnyObject?)

      case "activateAudioSession":
        do {
          let session = AVAudioSession.sharedInstance()
          try session.setCategory(.playback, mode: .moviePlayback)
          try session.setActive(true)
          result(nil as AnyObject?)
        } catch {
          result(FlutterError(code: "audio_session", message: error.localizedDescription, details: nil))
        }

      case "setKeepScreenOn":
        let args = call.arguments as? [String: Any]
        let enabled = args?["enabled"] as? Bool ?? false
        // 只在视频实际播放期间保持常亮；暂停、退出页面必须恢复系统自动锁屏。
        UIApplication.shared.isIdleTimerDisabled = enabled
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
        ) { ok, message in
          // 同时回传 ok 与失败原因：Dart 旧版本只认 Bool，新版本可据此
          // 区分「设备不支持 / 媒体无法被 AVPlayer 打开 / 画面层不可见」，
          // 而不是只显示一句笼统的「启动超时」。
          result(["ok": ok, "message": message as Any])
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

// MARK: - 系统媒体会话与远程命令

/// 负责 Now Playing 元数据，以及锁屏/控制中心命令到 Dart 的转发。
final class MediaSessionBridge: NSObject {
  static let shared = MediaSessionBridge()

  private var channel: FlutterMethodChannel?
  /// 远程命令只安装一次，避免每次 setNowPlaying 重复 addTarget 导致一次点击回调多次。
  private var didInstallCommands = false
  private var lastPositionMs = 0
  /// 单独持有最近一次有效封面，避免系统清空 nowPlayingInfo 后无法恢复。
  private var currentArtwork: MPMediaItemArtwork?
  /// 当前媒体源：换源时必须丢弃上一个视频的封面。
  private var currentSource = ""
  /// 视频引擎自带锁屏更新时，会用空标题覆盖 Dart 写入的元数据。
  /// 这里在每次写入后拦截插件的下一次覆盖，并恢复本页的完整信息。
  private var restoreWorkItem: DispatchWorkItem?
  private var lastInfo: [String: Any]?
  private var lastCanNext = false
  private var lastCanPrevious = false

  private override init() { super.init() }

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
    installRemoteCommandsIfNeeded()
    // 不调用这个方法，锁屏/控制中心可能完全不展示远程命令。
    UIApplication.shared.beginReceivingRemoteControlEvents()
  }

  func updateNowPlaying(_ args: [String: Any]?) {
    // better_player 关闭自带通知时会 endReceivingRemoteControlEvents，
    // 每次写入元数据都重新注册，确保锁屏命令保持可用。
    UIApplication.shared.beginReceivingRemoteControlEvents()
    let title = args?["title"] as? String ?? ""
    let artist = args?["artist"] as? String ?? ""
    let source = args?["source"] as? String ?? ""
    let artworkBytes = args?["artwork"] as? FlutterStandardTypedData
    let durationMs = Self.intValue(args?["duration_ms"]) ?? 0
    let positionMs = Self.intValue(args?["position_ms"]) ?? 0
    let playing = Self.boolValue(args?["playing"]) ?? false
    let canNext = Self.boolValue(args?["can_next"]) ?? false
    let canPrevious = Self.boolValue(args?["can_previous"]) ?? false

    if source != currentSource {
      currentSource = source
      currentArtwork = nil
    }

    // 基于旧信息增量更新：高频进度/暂停更新没有封面字段时，不能把已有封面清掉。
    var info = MPNowPlayingInfoCenter.default().nowPlayingInfo ?? [:]
    lastPositionMs = max(0, positionMs)
    info[MPMediaItemPropertyTitle] = title
    info[MPMediaItemPropertyArtist] = artist
    info[MPNowPlayingInfoPropertyMediaType] = MPNowPlayingInfoMediaType.video.rawValue
    info[MPMediaItemPropertyPlaybackDuration] = Double(max(0, durationMs)) / 1000.0
    info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = Double(max(0, positionMs)) / 1000.0
    info[MPNowPlayingInfoPropertyPlaybackRate] = playing ? 1.0 : 0.0
    if let bytes = artworkBytes, let image = UIImage(data: bytes.data) {
      currentArtwork = MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }
    // 本次没有有效封面时沿用当前源的封面；换源后 currentArtwork 已清空，
    // 因此不会把上一个视频的封面带给新视频。
    info[MPMediaItemPropertyArtwork] = currentArtwork
    lastInfo = info
    lastCanNext = canNext
    lastCanPrevious = canPrevious
    MPNowPlayingInfoCenter.default().nowPlayingInfo = info

    let commandCenter = MPRemoteCommandCenter.shared()
    commandCenter.nextTrackCommand.isEnabled = canNext
    commandCenter.previousTrackCommand.isEnabled = canPrevious

    // better_player 未配置通知时仍会在 setDataSource 中清空锁屏信息；
    // 下一个主循环恢复一次，避免标题/封面刚写入就被清掉。
    restoreWorkItem?.cancel()
    let work = DispatchWorkItem { [weak self] in
      guard let self, let info = self.lastInfo else { return }
      if (MPNowPlayingInfoCenter.default().nowPlayingInfo?[MPMediaItemPropertyTitle] as? String)?.isEmpty != false {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
      }
      MPRemoteCommandCenter.shared().nextTrackCommand.isEnabled = self.lastCanNext
      MPRemoteCommandCenter.shared().previousTrackCommand.isEnabled = self.lastCanPrevious
    }
    restoreWorkItem = work
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: work)
  }

  private static func intValue(_ value: Any?) -> Int? {
    // Flutter 的整数经 NSNumber 桥接，统一转换可同时覆盖 Int 与 NSNumber。
    guard let object = value else { return nil }
    if let int = object as? Int { return int }
    if let number = object as? NSNumber { return number.intValue }
    return nil
  }

  private static func boolValue(_ value: Any?) -> Bool? {
    guard let object = value else { return nil }
    if let bool = object as? Bool { return bool }
    if let number = object as? NSNumber { return number.boolValue }
    return nil
  }

  private func installRemoteCommandsIfNeeded() {
    guard !didInstallCommands else { return }
    didInstallCommands = true

    // 注册远程控制命令（锁屏播放/暂停）
    let center = MPRemoteCommandCenter.shared()
    center.playCommand.isEnabled = true
    center.pauseCommand.isEnabled = true
    center.togglePlayPauseCommand.isEnabled = true
    // 是否可切换由 Dart 按当前列表位置更新；不能默认关闭，否则锁屏不显示上下首。
    center.nextTrackCommand.isEnabled = true
    center.previousTrackCommand.isEnabled = true
    center.changePlaybackPositionCommand.isEnabled = true

    center.playCommand.addTarget { [weak self] _ in
      self?.handlePlaybackCommand("play")
      return .success
    }
    center.pauseCommand.addTarget { [weak self] _ in
      self?.handlePlaybackCommand("pause")
      return .success
    }
    center.togglePlayPauseCommand.addTarget { [weak self] _ in
      self?.handlePlaybackCommand("toggle")
      return .success
    }
    center.nextTrackCommand.addTarget { [weak self] _ in
      self?.sendCommand("next")
      return .success
    }
    center.previousTrackCommand.addTarget { [weak self] _ in
      self?.sendCommand("previous")
      return .success
    }
    center.changePlaybackPositionCommand.addTarget { [weak self] event in
      guard let self,
            let positionEvent = event as? MPChangePlaybackPositionCommandEvent else {
        return .commandFailed
      }
      let positionMs = max(0, Int((positionEvent.positionTime * 1000).rounded()))
      self.lastPositionMs = positionMs
      PipBridge.shared.syncSeek(positionMs: positionMs)
      self.sendCommand("seek", positionMs: positionMs)
      return .success
    }
  }

  private func handlePlaybackCommand(_ command: String) {
    // PiP 活跃时 Dart 的 media_kit 已暂停，直接同步原生播放器，避免锁屏按钮失效。
    PipBridge.shared.syncPlaybackCommand(command)
    sendCommand(command)
  }

  private func sendCommand(_ command: String, positionMs: Int? = nil) {
    channel?.invokeMethod(
      "mediaCommand",
      arguments: [
        "command": command,
        "position_ms": positionMs ?? lastPositionMs,
      ]
    )
  }
}

// MARK: - 播放器下载统计

/// 读取 better_player AVPlayer 的累计网络传输量，供 Dart 计算实时下载速率。
///
/// 只依赖 better_player 公开的 `BetterPlayerApi.players`，不修改 Pod 源码。
final class PlayerStatsBridge: NSObject, FlutterPlugin {
  static let shared = PlayerStatsBridge()
  private var channel: FlutterMethodChannel?

  private override init() { super.init() }

  static func register(with registrar: FlutterPluginRegistrar) {}

  func attach(messenger: FlutterBinaryMessenger) {
    let channel = FlutterMethodChannel(
      name: "slime_works/player_stats",
      binaryMessenger: messenger
    )
    self.channel = channel
    channel.setMethodCallHandler { call, result in
      guard call.method == "mediaDownloadStats",
            let args = call.arguments as? [String: Any],
            let textureId = (args["texture_id"] as? NSNumber)?.int64Value,
            let player = BetterPlayerApi.players[textureId] else {
        result(nil)
        return
      }
      // accessLog 只对网络资源有值；本地文件返回 -1，Dart 侧保留上一次速率。
      let events = player.player.currentItem?.accessLog()?.events ?? []
      let bytes = events.map { $0.numberOfBytesTransferred }.max() ?? -1
      // numberOfBytesTransferred 在 HLS/部分 MP4 上可能长期不刷新；
      // observedBitrate 是 AVPlayer 估算的实际网络码率（bit/s），作为兜底。
      let observedBitrate = events.map { $0.observedBitrate }.max() ?? -1
      result(["bytes": bytes, "observed_bitrate": observedBitrate])
    }
  }
}

// MARK: - 音频中断

/// 将系统音频焦点变化与耳机拔出通知给 Dart。
///
/// mpv 被电话、其他 App 或路由变化打断时通常只暂停，不一定重建 Flutter 控件；
/// Dart 收到事件后读取真实播放状态，并显示中央「继续播放」入口。
final class AudioInterruptionBridge: NSObject {
  static let shared = AudioInterruptionBridge()
  private weak var channel: FlutterMethodChannel?

  private override init() { super.init() }

  func attach(_ channel: FlutterMethodChannel) {
    self.channel = channel
    let center = NotificationCenter.default
    center.addObserver(
      self,
      selector: #selector(handleInterruption(_:)),
      name: AVAudioSession.interruptionNotification,
      object: nil
    )
    center.addObserver(
      self,
      selector: #selector(handleRouteChange(_:)),
      name: AVAudioSession.routeChangeNotification,
      object: nil
    )
  }

  @objc private func handleInterruption(_ notification: Notification) {
    guard let rawType = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? NSNumber,
          let type = AVAudioSession.InterruptionType(rawValue: rawType.uintValue) else { return }
    switch type {
    case .began:
      channel?.invokeMethod("audioInterrupted", arguments: ["reason": "began"])
    case .ended:
      // 不自动恢复：是否应继续播放应由用户决定；只刷新中央按钮/锁屏状态。
      channel?.invokeMethod("audioInterrupted", arguments: ["reason": "ended"])
    @unknown default:
      channel?.invokeMethod("audioInterrupted", arguments: ["reason": "unknown"])
    }
  }

  @objc private func handleRouteChange(_ notification: Notification) {
    guard let rawReason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? NSNumber,
          let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason.uintValue) else { return }
    if reason == .oldDeviceUnavailable {
      channel?.invokeMethod("audioInterrupted", arguments: ["reason": "route_unavailable"])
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
  private var possibleObservation: NSKeyValueObservation?
  private var readinessDeadline: Date?
  private var didRequestStart = false
  private var isReadinessPollScheduled = false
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
    // 不能放到 Flutter 视图背后：被不透明视图完全遮挡时，系统会认为
    // playerLayer 不可见，isPictureInPicturePossible 可能一直为 false。
    // 2×2、alpha=0.01 不影响视觉，同时保持在窗口层级中可见且不拦截触摸。
    window.bringSubviewToFront(host)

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
    self.readinessDeadline = Date().addingTimeInterval(15)
    self.didRequestStart = false
    self.isReadinessPollScheduled = false

    statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
      let status = item.status
      let errorDescription = item.error?.localizedDescription
      DispatchQueue.main.async {
        guard let self, self.player?.currentItem === item else { return }
        if status == .failed {
          let reason = errorDescription ?? "AVPlayerItem.status=.failed"
          self.fail("视频加载失败，无法进入画中画：\(reason)")
        } else if status == .readyToPlay {
          self.tryStart()
        }
      }
    }
    // isPictureInPicturePossible 的 KVO 比固定次数盲等可靠；轮询只作为兜底。
    possibleObservation = controller.observe(\.isPictureInPicturePossible, options: [.new]) {
      [weak self, weak controller] _, change in
      guard change.newValue == true else { return }
      DispatchQueue.main.async {
        guard let self, let controller, self.pipController === controller else { return }
        self.tryStart()
      }
    }
    scheduleReadinessPoll(for: player, controller: controller)

    try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
    try? AVAudioSession.sharedInstance().setActive(true)

    player.seek(
      to: CMTime(value: CMTimeValue(max(0, positionMs)), timescale: 1000),
      toleranceBefore: .zero,
      toleranceAfter: .zero
    ) { [weak self, weak controller] _ in
      DispatchQueue.main.async {
        guard let self,
              self.player === player,
              self.pipController === controller else { return }
        if playing { player.play() }
      }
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

  private func tryStart() {
    guard let controller = pipController,
          let player = player,
          let item = player.currentItem,
          pendingCompletion != nil,
          !didRequestStart else { return }

    if item.status == .failed {
      let reason = item.error?.localizedDescription ?? "AVPlayerItem 加载失败"
      fail("视频加载失败，无法进入画中画：\(reason)")
      return
    }

    // 必须同时满足 item 可播放与画面层允许 PiP，不能只靠固定 2 秒盲等。
    if item.status == .readyToPlay && controller.isPictureInPicturePossible {
      didRequestStart = true
      controller.startPictureInPicture()
      return
    }

    if let deadline = readinessDeadline, Date() >= deadline {
      let statusText: String
      switch item.status {
      case .unknown: statusText = "unknown"
      case .readyToPlay: statusText = "readyToPlay"
      case .failed: statusText = "failed"
      @unknown default: statusText = "unknown(\(item.status.rawValue))"
      }
      let detail = "status=\(statusText)，isPictureInPicturePossible=\(controller.isPictureInPicturePossible)"
      if item.status != .readyToPlay {
        fail("视频在 15 秒内未就绪（\(detail)），请检查网络或视频地址")
      } else {
        fail("视频已就绪，但画中画画面层在 15 秒内仍不可用（\(detail)）")
      }
    }
  }

  /// KVO 之外的低频兜底轮询：某些远程视频的 possible 状态变化不会及时触发回调。
  private func scheduleReadinessPoll(for player: AVPlayer, controller: AVPictureInPictureController) {
    guard !isReadinessPollScheduled else { return }
    isReadinessPollScheduled = true
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self, weak controller] in
      guard let self,
            let controller,
            self.player === player,
            self.pipController === controller else { return }
      self.isReadinessPollScheduled = false
      guard self.pendingCompletion != nil, !self.didRequestStart else { return }
      self.tryStart()
      guard self.pendingCompletion != nil, !self.didRequestStart else { return }
      self.scheduleReadinessPoll(for: player, controller: controller)
    }
  }

  /// PiP 活跃时 Dart 播放器已暂停，锁屏播放/暂停需直接作用于原生播放器。
  func syncPlaybackCommand(_ command: String) {
    guard let player = player,
          let controller = pipController,
          controller.isPictureInPictureActive else { return }
    switch command {
    case "play":
      player.play()
    case "pause":
      player.pause()
    case "toggle":
      if player.timeControlStatus == .playing {
        player.pause()
      } else {
        player.play()
      }
    default:
      break
    }
  }

  /// 控制中心拖动进度时同步原生 PiP 播放器；普通播放仍由 Dart 处理。
  func syncSeek(positionMs: Int) {
    guard let player = player,
          let controller = pipController,
          controller.isPictureInPictureActive else { return }
    let target = CMTime(value: CMTimeValue(max(0, positionMs)), timescale: 1000)
    player.seek(to: target, toleranceBefore: .zero, toleranceAfter: .zero)
  }

  private func fail(_ message: String) {
    // 启动失败已经通过 enterPip 的 completion 返回给 Dart；不要再发
    // pipFailed，否则同一次失败会触发两次应用内小窗切换。
    if let completion = pendingCompletion {
      pendingCompletion = nil
      completion(false, message)
    } else {
      channel?.invokeMethod("pipFailed", arguments: ["message": message])
    }
    tearDown()
  }

  private func tearDown() {
    statusObservation?.invalidate()
    statusObservation = nil
    possibleObservation?.invalidate()
    possibleObservation = nil
    // 轮询闭包会核对 player/controller 身份；清空引用后旧任务不会操作新会话。
    readinessDeadline = nil
    didRequestStart = false
    isReadinessPollScheduled = false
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
    if let completion = pendingCompletion {
      pendingCompletion = nil
      completion(false, message)
    } else {
      channel?.invokeMethod("pipFailed", arguments: ["message": message])
    }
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
    case "location":
      type = .location
    default:
      type = .compose
    }
    return UIApplicationShortcutIcon(type: type)
  }
}

/// Widget 自定义 URL 的场景回调；非 widget 链接返回 false，交给其他插件。
final class WidgetLinksSceneDelegate: NSObject, FlutterSceneLifeCycleDelegate {
  static let shared = WidgetLinksSceneDelegate()

  private override init() {}

  func scene(
    _ scene: UIScene,
    willConnectTo session: UISceneSession,
    options connectionOptions: UIScene.ConnectionOptions?
  ) -> Bool {
    guard let url = connectionOptions?.URLContexts.first?.url else { return false }
    return WidgetHostBridge.shared.remember(url: url)
  }

  func scene(_ scene: UIScene, openURLContexts URLContexts: Set<UIOpenURLContext>) -> Bool {
    guard let url = URLContexts.first?.url else { return false }
    return WidgetHostBridge.shared.remember(url: url)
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
import AVKit
import Flutter
import UIKit
import better_player_ios

/// 复用 better_player 当前 AVPlayer 的系统画中画桥。
///
/// 插件自带实现新建 layer 后只等待固定 0.2 秒，且 start 失败不回传原因；
/// 这里等待 `isPictureInPicturePossible`，并把失败原因通过 FlutterResult
/// 返回给 Dart。不会创建第二个播放器，因此不存在双路声音/进度不同步。
final class SharedPipBridge: NSObject, AVPictureInPictureControllerDelegate {
    static let shared = SharedPipBridge()

    private var controller: AVPictureInPictureController?
    private var playerLayer: AVPlayerLayer?
    private var startCompletion: (([String: Any]) -> Void)?
    private var timeoutWorkItem: DispatchWorkItem?
    private var isStarting = false

    func handle(call: FlutterMethodCall, result: @escaping FlutterResult) -> Bool {
        switch call.method {
        case "enterSharedPip":
            let args = call.arguments as? [String: Any]
            let textureId = (args?["texture_id"] as? NSNumber)?.int64Value
            start(textureId: textureId, result: result)
            return true
        case "stopSharedPip":
            controller?.stopPictureInPicture()
            result(nil)
            return true
        default:
            return false
        }
    }

    private func start(textureId: Int64?, result: @escaping FlutterResult) {
        DispatchQueue.main.async {
            if self.isStarting {
                result(["ok": false, "message": "画中画正在启动中"])
                return
            }
            guard let textureId,
                  let player = BetterPlayerApi.players[textureId]?.player else {
                result(["ok": false, "message": "找不到当前 AVPlayer（textureId=\(textureId.map(String.init) ?? "nil")）"])
                return
            }
            guard AVPictureInPictureController.isPictureInPictureSupported() else {
                result(["ok": false, "message": "当前设备不支持系统画中画"])
                return
            }

            self.tearDownLayerOnly()
            // 优先使用正在显示的真实 AVPlayerLayer；对不可见/透明小 layer，
            // iOS 可能一直把 possible 保持为 false。
            let visibleLayer = (BetterPlayerApi.players[textureId]?.playerView as? BetterPlayerView)?.playerLayer
            let layer: AVPlayerLayer
            let ownsLayer: Bool
            if let visibleLayer, visibleLayer.superlayer != nil {
                layer = visibleLayer
                ownsLayer = false
            } else {
                layer = AVPlayerLayer(player: player)
                layer.videoGravity = .resizeAspect
                // 挂到当前窗口的可见视图层级。PiP 不要求 layer 占满屏幕，但必须
                // 属于 window；完全离屏的 layer 会导致 possible 一直为 false。
                guard let window = self.keyWindow(), let rootView = window.rootViewController?.view else {
                    result(["ok": false, "message": "找不到可见窗口，无法初始化画中画"])
                    return
                }
                layer.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
                layer.opacity = 0.01
                rootView.layer.addSublayer(layer)
                ownsLayer = true
            }
            self.playerLayer = ownsLayer ? layer : nil

            guard let pip = AVPictureInPictureController(playerLayer: layer) else {
                if self.playerLayer === layer {
                    layer.removeFromSuperlayer()
                    self.playerLayer = nil
                }
                result(["ok": false, "message": "无法创建 AVPictureInPictureController"])
                return
            }
            pip.delegate = self
            if #available(iOS 14.2, *) {
              pip.canStartPictureInPictureAutomaticallyFromInline = true
            }
            self.controller = pip
            self.isStarting = true
            self.startCompletion = result

            let deadline = Date().addingTimeInterval(12)
            let work = DispatchWorkItem { [weak self] in
                guard let self, self.isStarting else { return }
                self.finishStarting(
                    ok: false,
                    message: "等待系统画中画就绪超时（possible=\(pip.isPictureInPicturePossible)）"
                )
            }
            self.timeoutWorkItem = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 12, execute: work)

            self.pollPossible(pip: pip, deadline: deadline)
        }
    }

    private func pollPossible(pip: AVPictureInPictureController, deadline: Date) {
        guard isStarting, controller === pip else { return }
        if pip.isPictureInPicturePossible {
            pip.startPictureInPicture()
            return
        }
        if Date() >= deadline { return } // 超时 workItem 负责回调
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
            self?.pollPossible(pip: pip, deadline: deadline)
        }
    }

    private func finishStarting(ok: Bool, message: String?) {
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        isStarting = false
        let completion = startCompletion
        startCompletion = nil
        completion?(["ok": ok, "message": message as Any])
        if !ok {
            controller?.delegate = nil
            controller = nil
            tearDownLayerOnly()
        }
    }

    private func tearDownLayerOnly() {
        playerLayer?.removeFromSuperlayer()
        playerLayer = nil
    }

    private func keyWindow() -> UIWindow? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow)
    }

    // MARK: AVPictureInPictureControllerDelegate

    func pictureInPictureControllerDidStartPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        finishStarting(ok: true, message: nil)
    }

    func pictureInPictureController(_ pictureInPictureController: AVPictureInPictureController,
                                    failedToStartPictureInPictureWithError error: Error) {
        finishStarting(ok: false, message: "系统拒绝启动画中画：\(error.localizedDescription)")
    }

    func pictureInPictureControllerDidStopPictureInPicture(_ pictureInPictureController: AVPictureInPictureController) {
        controller = nil
        tearDownLayerOnly()
    }
}
