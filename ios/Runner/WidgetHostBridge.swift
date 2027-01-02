#if canImport(FlutterMacOS)
import FlutterMacOS
#else
import Flutter
#endif
import Foundation
import Security
import CryptoKit
import WidgetKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 主 App 与 Widget 扩展之间的唯一原生写入入口。
///
/// 统计快照和节点配置放 App Group 文件；可重放的节点鉴权摘要只放 Keychain。
/// 所有 MethodChannel 参数都来自 Dart 可信业务层，但仍做类型和大小限制，
/// 避免异常序列化结果把共享容器或 Widget 时间线写坏。
final class WidgetHostBridge: NSObject {
  static let shared = WidgetHostBridge()

  private let channelName = "slime_works/widget"
  private let service = "com.gleamslime.works.widgets"
  private let appGroup = Bundle.main.object(
    forInfoDictionaryKey: "WidgetAppGroup"
  ) as? String ?? "group.com.gleamslime.works.widgets"
  private let keychainGroup = Bundle.main.object(
    forInfoDictionaryKey: "WidgetKeychainAccessGroup"
  ) as? String ?? "768STVFH48.com.gleamslime.works.shared"

  private var pendingDeepLink: String?
  private var channel: FlutterMethodChannel?
  private var didAttach = false

  func attach(messenger: FlutterBinaryMessenger) {
    guard !didAttach else { return }
    didAttach = true
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    self.channel = channel
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "updateSnapshots":
        self.updateSnapshots(call.arguments, result: result)
      case "updateDeviceSnapshot":
        self.updateDeviceSnapshot(call.arguments, result: result)
      case "getNodeIds":
        result(self.currentNodeIds())
      case "clearSnapshots":
        self.clearSnapshots(result: result)
      case "syncNodeCredential":
        self.syncNodeCredential(call.arguments, result: result)
      case "initialDeepLink":
        let link = self.pendingDeepLink
        self.pendingDeepLink = nil
        result(link)
      case "reloadKind":
        let args = call.arguments as? [String: Any]
        let kind = args?["kind"] as? String
        self.reload(kind: kind)
        result(nil)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
    ImeSharedHostBridge.shared.attach(messenger: messenger)
    ClipboardHostBridge.shared.attach(messenger: messenger)
  }

  /// 冷启动与运行时共用：通道未建立时缓存，Dart 首帧后通过 initialDeepLink 取走。
  func remember(url: URL) -> Bool {
    #if os(macOS)
    let scheme = "slimeworks-macos"
    #else
    let scheme = "slimeworks"
    #endif
    guard url.scheme == scheme, url.host == "widget" else { return false }
    let raw = url.absoluteString
    if let channel {
      channel.invokeMethod("deepLink", arguments: raw)
    } else {
      pendingDeepLink = raw
    }
    return true
  }

  private func updateSnapshots(_ arguments: Any?, result: FlutterResult) {
    guard let args = arguments as? [String: Any] else {
      result(FlutterError(code: "invalid_args", message: "快照参数无效", details: nil))
      return
    }
    // 设备响应由扩展独立保存；宿主只拥有 power/mijia/library 三个总览键。
    // 不读取或保留任何 `mijia.device.*`，避免删除扩展缓存或回写旧 did。
    var snapshots = existingSnapshots()
    for key in snapshots.keys where key.hasPrefix("mijia.device.") {
      snapshots.removeValue(forKey: key)
    }
    for kind in ["power", "mijia", "library"] {
      if let value = args[kind] as? [String: Any] {
        snapshots[kind] = value
      }
    }
    let privacyHidden = args["privacy_hidden"] as? Bool ?? false
    if privacyHidden {
      // 隐私态不得保留扩展此前下载的明文响应；恢复后重新拉取。
      removeRemoteSnapshots()
    }
    let nodes = args["nodes"] as? [String: Any] ?? [:]
    let bundle: [String: Any] = [
      "schema_version": 1,
      "updated_at": Int(Date().timeIntervalSince1970),
      "privacy_hidden": privacyHidden,
      "snapshots": snapshots,
      "nodes": nodes,
    ]
    guard writeJSON(bundle, filename: "widget_snapshots.json") else {
      result(FlutterError(code: "write_failed", message: "Widget 快照写入失败", details: nil))
      return
    }
    // 兼容旧版扩展；新版从主 bundle 的 nodes 按 kind 读取。
    if let node = args["node"] as? [String: Any] {
      _ = writeJSON(node, filename: "widget_node.json")
    }
    reload(kind: nil)
    result(nil)
  }

  private func updateDeviceSnapshot(_ arguments: Any?, result: FlutterResult) {
    guard let args = arguments as? [String: Any],
          let key = args["key"] as? String,
          let nodeID = args["node_id"] as? String,
          !nodeID.isEmpty,
          nodeID == currentMijiaNodeID(),
          key.hasPrefix("mijia.device."),
          key.count <= 512,
          let snapshot = args["snapshot"] as? [String: Any] else {
      result(FlutterError(code: "invalid_args", message: "设备快照参数无效", details: nil))
      return
    }
    let did = String(key.dropFirst("mijia.device.".count))
    guard !did.isEmpty,
          did.unicodeScalars.allSatisfy({ $0.value >= 0x20 && $0.value != 0x7f }) else {
      result(FlutterError(code: "invalid_did", message: "设备标识无效", details: nil))
      return
    }
    // 与扩展共用同一哈希文件名；原始 did 不进入文件路径或日志。
    let digest = sha256Hex("\(nodeID)\n\(key)")
    guard !digest.isEmpty,
          let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
          ) else {
      result(FlutterError(code: "write_failed", message: "Widget 容器不可用", details: nil))
      return
    }
    let directory = container.appendingPathComponent("widget_remote_snapshots", isDirectory: true)
    let target = directory.appendingPathComponent(digest).appendingPathExtension("json")
    do {
      try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
      let data = try JSONSerialization.data(withJSONObject: snapshot)
      guard data.count < 2_000_000 else { throw NSError(domain: "widget", code: 2) }
      try data.write(to: target, options: .atomic)
      reload(kind: "MijiaDeviceWidget")
      result(nil)
    } catch {
      result(FlutterError(code: "write_failed", message: "设备快照写入失败", details: nil))
    }
  }

  private func currentMijiaNodeID() -> String {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ), let data = try? Data(contentsOf: container.appendingPathComponent("widget_snapshots.json")),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let nodes = object["nodes"] as? [String: Any],
      let node = nodes["mijia"] as? [String: Any] else { return "" }
    return node["id"] as? String ?? node["node_id"] as? String ?? ""
  }

  private func sha256Hex(_ value: String) -> String {
    // 仅用于缓存文件名，不是授权摘要。
    SHA256.hash(data: Data(value.utf8)).map { String(format: "%02x", $0) }.joined()
  }

  private func removeRemoteSnapshots() {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ) else { return }
    try? FileManager.default.removeItem(
      at: container.appendingPathComponent("widget_remote_snapshots")
    )
  }

  private func existingSnapshots() -> [String: Any] {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ), let data = try? Data(contentsOf: container.appendingPathComponent("widget_snapshots.json")),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let snapshots = object["snapshots"] as? [String: Any] else { return [:] }
    return snapshots
  }

  private func currentNodeIds() -> [String: String]? {
    guard let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ), let data = try? Data(contentsOf: container.appendingPathComponent("widget_snapshots.json")),
      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
      let nodes = object["nodes"] as? [String: Any] else { return nil }
    var ids: [String: String] = [:]
    for kind in ["power", "mijia", "library"] {
      if let node = nodes[kind] as? [String: Any] {
        ids[kind] = node["id"] as? String ?? node["node_id"] as? String
      }
    }
    return ids
  }

  private func clearSnapshots(result: FlutterResult) {
    let manager = FileManager.default
    if let container = manager.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
      for name in ["widget_snapshots.json", "widget_node.json"] {
        try? manager.removeItem(at: container.appendingPathComponent(name))
      }
      // 扩展按节点/设备保存的独立响应也必须随节点切换和登出一起清除。
      try? manager.removeItem(at: container.appendingPathComponent("widget_remote_snapshots"))
      if let defaults = UserDefaults(suiteName: appGroup) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix("lastAttempt.") {
          defaults.removeObject(forKey: key)
        }
      }
    }
    deleteAllKeychainItems()
    reload(kind: nil)
    result(nil)
  }

  private func syncNodeCredential(_ arguments: Any?, result: FlutterResult) {
    guard let args = arguments as? [String: Any],
          let nodeId = args["node_id"] as? String,
          !nodeId.isEmpty else {
      result(FlutterError(code: "invalid_args", message: "节点标识无效", details: nil))
      return
    }
    let digest = args["digest"] as? String ?? ""
    guard digest.isEmpty || digest.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil else {
      result(FlutterError(code: "invalid_digest", message: "节点摘要格式无效", details: nil))
      return
    }
    do {
      try writeKeychain(digest, account: nodeId)
      result(nil)
    } catch {
      // 不把 OSStatus 之外的查询字典或摘要放进错误详情。
      result(FlutterError(code: "keychain_failed", message: "Widget 凭据同步失败", details: nil))
    }
  }

  private func reload(kind: String?) {
    #if canImport(WidgetKit)
      let center = WidgetCenter.shared
      if let kind {
        center.reloadTimelines(ofKind: kind)
      } else {
        center.reloadAllTimelines()
      }
    #endif
  }

  private func writeJSON(_ object: [String: Any], filename: String) -> Bool {
    guard JSONSerialization.isValidJSONObject(object),
          let data = try? JSONSerialization.data(withJSONObject: object),
          data.count < 4_000_000,
          let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup
          ) else { return false }
    let target = container.appendingPathComponent(filename)
    let temporary = target.appendingPathExtension("tmp")
    do {
      try data.write(to: temporary, options: .atomic)
      if FileManager.default.fileExists(atPath: target.path) {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
      } else {
        try FileManager.default.moveItem(at: temporary, to: target)
      }
      return true
    } catch {
      try? FileManager.default.removeItem(at: temporary)
      return false
    }
  }

  private func keychainQuery(account: String) -> [String: Any] {
    var query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccount as String: account,
    ]
    query[kSecAttrAccessGroup as String] = keychainGroup
    return query
  }

  private func writeKeychain(_ digest: String, account: String) throws {
    var query = keychainQuery(account: account)
    SecItemDelete(query as CFDictionary)
    guard !digest.isEmpty else { return }
    query[kSecValueData as String] = Data(digest.utf8)
    query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    let status = SecItemAdd(query as CFDictionary, nil)
    guard status == errSecSuccess else { throw NSError(domain: NSOSStatusErrorDomain, code: Int(status)) }
  }

  private func deleteAllKeychainItems() {
    let query: [String: Any] = [
      kSecClass as String: kSecClassGenericPassword,
      kSecAttrService as String: service,
      kSecAttrAccessGroup as String: keychainGroup,
    ]
    SecItemDelete(query as CFDictionary)
  }
}


/// 输入法共享配置写入桥（`slime_works/ime_shared`）。
///
/// 只写非敏感运行配置 `ime_config.json` 到 Widget App Group 容器；
/// 原生侧再做一次敏感键拒绝，避免 Dart 层误把授权码/密钥写入共享容器。
final class ImeSharedHostBridge: NSObject {
  static let shared = ImeSharedHostBridge()

  private let channelName = "slime_works/ime_shared"
  private let fileName = "ime_config.json"
  private var didAttach = false

  private var appGroup: String {
    Bundle.main.object(forInfoDictionaryKey: "WidgetAppGroup") as? String
      ?? "group.com.gleamslime.works.widgets"
  }

  func attach(messenger: FlutterBinaryMessenger) {
    guard !didAttach else { return }
    didAttach = true
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "imeSharedContainerPath":
        result(self.sharedDirectory()?.path)
      case "writeImeSharedConfig":
        self.writeConfig(call.arguments, result: result)
      case "readImeSharedConfig":
        self.readConfig(result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  /// 共享目录：优先 Widget App Group 容器；无 App Group entitlement 的环境回退用户应用支持目录。
  private func sharedDirectory() -> URL? {
    if let container = FileManager.default.containerURL(
      forSecurityApplicationGroupIdentifier: appGroup
    ) {
      return container
    }
    #if os(macOS)
    let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)
      .first?
      .appendingPathComponent("SlimeWorks", isDirectory: true)
    if let base {
      try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
    }
    return base
    #else
    return nil
    #endif
  }

  private func containsSensitiveKey(_ object: Any) -> Bool {
    if let dict = object as? [String: Any] {
      for (key, value) in dict {
        let lower = key.lowercased()
        for forbidden in ["auth_code", "secret", "token", "password", "private_key", "cipher", "plaintext"] {
          if lower.contains(forbidden) { return true }
        }
        if containsSensitiveKey(value) { return true }
      }
    } else if let list = object as? [Any] {
      return list.contains(where: containsSensitiveKey)
    }
    return false
  }

  private func writeConfig(_ arguments: Any?, result: FlutterResult) {
    guard let args = arguments as? [String: Any],
          let raw = args["json"] as? String,
          let data = raw.data(using: .utf8),
          data.count <= 16_384 else {
      result(FlutterError(code: "invalid_args", message: "共享配置参数无效或过大", details: nil))
      return
    }
    guard let object = try? JSONSerialization.jsonObject(with: data),
          let dict = object as? [String: Any],
          (dict["schema_version"] as? Int) == 1 else {
      result(FlutterError(code: "invalid_json", message: "共享配置不是合法的版本化 JSON", details: nil))
      return
    }
    if containsSensitiveKey(dict) {
      result(FlutterError(code: "sensitive_field", message: "共享配置不得包含凭据/密钥字段", details: nil))
      return
    }
    guard let directory = sharedDirectory() else {
      result(FlutterError(code: "no_container", message: "无法访问输入法共享容器", details: nil))
      return
    }
    let target = directory.appendingPathComponent(fileName)
    let temporary = directory.appendingPathComponent(".ime_config.\(UUID().uuidString).tmp")
    do {
      try data.write(to: temporary, options: .atomic)
      try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: temporary.path)
      if FileManager.default.fileExists(atPath: target.path) {
        _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
      } else {
        try FileManager.default.moveItem(at: temporary, to: target)
      }
      result(target.path)
    } catch {
      try? FileManager.default.removeItem(at: temporary)
      result(FlutterError(code: "write_failed", message: "输入法共享配置写入失败", details: nil))
    }
  }

  private func readConfig(result: FlutterResult) {
    guard let directory = sharedDirectory() else {
      result(nil)
      return
    }
    let target = directory.appendingPathComponent(fileName)
    guard let data = try? Data(contentsOf: target), data.count <= 16_384 else {
      result(nil)
      return
    }
    result(String(data: data, encoding: .utf8))
  }
}

/// 系统剪切板原生桥（`slime_works/clipboard`）：桌面端实时剪切板使用。
///
/// 安全约束：concealed/transient/auto-generated 与密码管理器标记内容一律不返回；
/// 文本 >256KB、图片 >10MB 只返回 tooLarge 标记，不把内容读入 Dart。
final class ClipboardHostBridge: NSObject {
  static let shared = ClipboardHostBridge()

  private let channelName = "slime_works/clipboard"
  private var didAttach = false

  func attach(messenger: FlutterBinaryMessenger) {
    guard !didAttach else { return }
    didAttach = true
    let channel = FlutterMethodChannel(name: channelName, binaryMessenger: messenger)
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else {
        result(FlutterMethodNotImplemented)
        return
      }
      switch call.method {
      case "isClipboardBridgeAvailable":
        #if os(macOS)
        result(true)
        #else
        result(false)
        #endif
      case "readClipboardChange":
        self.readChange(call.arguments, result: result)
      case "writeClipboardText":
        self.writeText(call.arguments, result: result)
      case "writeClipboardImage":
        self.writeImage(call.arguments, result: result)
      case "writeClipboardRichText":
        self.writeRichText(call.arguments, result: result)
      default:
        result(FlutterMethodNotImplemented)
      }
    }
  }

  #if os(macOS)
  private static let concealedTypes: [NSPasteboard.PasteboardType] = [
    NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
    NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    NSPasteboard.PasteboardType("org.nspasteboard.AutoGeneratedType"),
    NSPasteboard.PasteboardType("com.apple.isSensitive"),
    NSPasteboard.PasteboardType("com.agilebits.onepassword"),
    NSPasteboard.PasteboardType("com.1password.sensitive"),
  ]
  private static let maxTextBytes = 256 * 1024
  private static let maxImageBytes = 10 * 1024 * 1024
  #endif

  private func readChange(_ arguments: Any?, result: FlutterResult) {
    #if os(macOS)
    let args = arguments as? [String: Any]
    let since = args?["sinceChangeCount"] as? Int ?? -1
    let pasteboard = NSPasteboard.general
    let count = pasteboard.changeCount
    if since >= 0 && count == since {
      result(["changeCount": count])
      return
    }
    if Self.concealedTypes.contains(where: { pasteboard.availableType(from: [$0]) != nil }) {
      result(["changeCount": count, "concealed": true])
      return
    }
    if let text = pasteboard.string(forType: .string), !text.isEmpty {
      let bytes = Array(text.utf8)
      if bytes.count > Self.maxTextBytes {
        result(["changeCount": count, "kind": "text", "tooLarge": true])
        return
      }
      result([
        "changeCount": count,
        "kind": "text",
        "text": text,
        "mime": "text/plain; charset=utf-8",
      ])
      return
    }
    var png = pasteboard.data(forType: .png)
    if png == nil, let tiff = pasteboard.data(forType: .tiff),
       let rep = NSBitmapImageRep(data: tiff) {
      png = rep.representation(using: .png, properties: [:])
    }
    if let data = png, !data.isEmpty {
      if data.count > Self.maxImageBytes {
        result(["changeCount": count, "kind": "image", "tooLarge": true])
        return
      }
      result([
        "changeCount": count,
        "kind": "image",
        "bytesBase64": data.base64EncodedString(),
        "mime": "image/png",
      ])
      return
    }
    result(["changeCount": count])
    #else
    result(["changeCount": 0])
    #endif
  }

  private func writeText(_ arguments: Any?, result: FlutterResult) {
    #if os(macOS)
    guard let args = arguments as? [String: Any],
          let text = args["text"] as? String,
          !text.isEmpty,
          text.utf8.count <= Self.maxTextBytes else {
      result(FlutterError(code: "invalid_args", message: "剪切板文本为空或超过上限", details: nil))
      return
    }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    result(pasteboard.changeCount)
    #else
    result(FlutterError(code: "unsupported", message: "当前平台不支持系统剪切板实时写入", details: nil))
    #endif
  }

  /// 富文本（HTML + 纯文本回退）写入系统剪切板；仅 macOS 支持，其他平台返回 unsupported。
  private func writeRichText(_ arguments: Any?, result: FlutterResult) {
    #if os(macOS)
    guard let args = arguments as? [String: Any],
          let html = args["html"] as? String,
          let text = args["text"] as? String,
          !html.isEmpty,
          html.utf8.count <= Self.maxTextBytes,
          text.utf8.count <= Self.maxTextBytes else {
      result(FlutterError(code: "invalid_args", message: "剪切板富文本为空或超过上限", details: nil))
      return
    }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    pasteboard.setString(text, forType: .string)
    pasteboard.setString(html, forType: .html)
    result(pasteboard.changeCount)
    #else
    result(FlutterError(code: "unsupported", message: "当前平台不支持写入富文本剪切板", details: nil))
    #endif
  }

  private func writeImage(_ arguments: Any?, result: FlutterResult) {
    #if os(macOS)
    guard let args = arguments as? [String: Any],
          let raw = args["bytesBase64"] as? String,
          let data = Data(base64Encoded: raw),
          !data.isEmpty,
          data.count <= Self.maxImageBytes else {
      result(FlutterError(code: "invalid_args", message: "剪切板图片为空或超过上限", details: nil))
      return
    }
    let pasteboard = NSPasteboard.general
    pasteboard.clearContents()
    let wrotePng = pasteboard.setData(data, forType: .png)
    if !wrotePng, let image = NSImage(data: data) {
      pasteboard.writeObjects([image])
    }
    result(pasteboard.changeCount)
    #else
    result(FlutterError(code: "unsupported", message: "当前平台不支持系统剪切板实时写入", details: nil))
    #endif
  }
}
