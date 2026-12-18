import Foundation
import Security
import CryptoKit

public enum WidgetStoreError: Error, Equatable, Sendable {
    case notConfigured
    case invalidData
}

public enum WidgetBridgeContract {
    public static let appGroup = "group.com.gleamslime.works.widgets"
    public static let snapshotsFileName = "widget_snapshots.json"
    public static let nodeFileName = "widget_node.json"
    public static let remoteSnapshotsDirectory = "widget_remote_snapshots"
    public static let keychainService = "com.gleamslime.works.widgets"
    public static let keychainAccessGroup = "768STVFH48.com.gleamslime.works.shared"
    public static let infoAppGroupKey = "WidgetAppGroup"
    public static let infoKeychainAccessGroupKey = "WidgetKeychainAccessGroup"
}

public enum WidgetSharedConfiguration {
    public static func appGroup(
        bundle: Bundle = .main,
        defaults: UserDefaults? = .standard
    ) -> String {
        if let configured = bundle.object(forInfoDictionaryKey: WidgetBridgeContract.infoAppGroupKey) as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured
        }
        if let configured = defaults?.string(forKey: WidgetBridgeContract.infoAppGroupKey),
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured
        }
        return WidgetBridgeContract.appGroup
    }

    public static func keychainAccessGroup(
        bundle: Bundle = .main,
        defaults: UserDefaults? = .standard
    ) -> String {
        if let configured = bundle.object(forInfoDictionaryKey: WidgetBridgeContract.infoKeychainAccessGroupKey) as? String,
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured
        }
        if let configured = defaults?.string(forKey: WidgetBridgeContract.infoKeychainAccessGroupKey),
           !configured.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return configured
        }
        return WidgetBridgeContract.keychainAccessGroup
    }

    public static func containerURL(appGroup: String? = nil) -> URL? {
        FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: appGroup ?? self.appGroup()
        )
    }
}

public final class WidgetSnapshotStore: @unchecked Sendable {
    public let directory: URL?
    public let appGroup: String
    /// 测试可注入独立 suite；正式扩展保持 nil，使用 appGroup 对应的共享 defaults。
    public let refreshDefaults: UserDefaults?

    public init(
        appGroup: String? = nil,
        directory: URL? = nil,
        refreshDefaults: UserDefaults? = nil
    ) {
        let resolvedGroup = appGroup ?? WidgetSharedConfiguration.appGroup()
        self.appGroup = resolvedGroup
        self.refreshDefaults = refreshDefaults
        self.directory = directory ?? WidgetSharedConfiguration.containerURL(appGroup: resolvedGroup)
    }

    public var snapshotsURL: URL {
        (directory ?? URL(fileURLWithPath: "/nonexistent-widget-container"))
            .appendingPathComponent(WidgetBridgeContract.snapshotsFileName)
    }

    public var nodeURL: URL {
        (directory ?? URL(fileURLWithPath: "/nonexistent-widget-container"))
            .appendingPathComponent(WidgetBridgeContract.nodeFileName)
    }

    /// 坏 JSON、schema 不兼容和缺失容器都退化为空缓存，不展示旧值或零值。
    public func loadBundle() -> WidgetSnapshotBundle {
        guard directory != nil,
              let data = try? Data(contentsOf: snapshotsURL),
              let bundle = try? JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: data),
              bundle.schemaVersion == 1 else {
            return WidgetSnapshotBundle()
        }
        return bundle
    }

    public func loadNode(for kind: WidgetSnapshotKind? = nil) -> WidgetNodeConfig? {
        // 新格式优先读快照 bundle 内的按 kind 配置；旧 widget_node.json
        // 仅作为兼容回退，下一版可删除。
        let bundle = loadBundle()
        if let kind, let node = bundle.nodes[kind.rawValue], !node.nodeID.isEmpty {
            return node
        }
        guard directory != nil,
              let data = try? Data(contentsOf: nodeURL),
              let node = try? JSONDecoder.widgetSnapshots.decode(WidgetNodeConfig.self, from: data),
              !node.nodeID.isEmpty else {
            return nil
        }
        return node
    }

    public func cachedSnapshot(for kind: WidgetKind, did: String?) -> WidgetSnapshot? {
        loadBundle().snapshot(for: kind, did: did)
    }

    private var remoteDirectoryURL: URL? {
        directory?.appendingPathComponent(WidgetBridgeContract.remoteSnapshotsDirectory, isDirectory: true)
    }

    /// 扩展响应按“节点 + 缓存键”独立存放，绝不回写宿主 bundle。
    /// 文件名只使用 nodeID/cacheKey 的 SHA-256，避免把 did 或节点 ID 当路径。
    private func remoteSnapshotURL(nodeID: String, cacheKey: WidgetSnapshotKind) -> URL? {
        guard let remoteDirectoryURL, !nodeID.isEmpty else { return nil }
        let digest = WidgetKeychain.sha256Hex(nodeID + "\n" + cacheKey.rawValue)
        return remoteDirectoryURL.appendingPathComponent(digest).appendingPathExtension("json")
    }

    public func loadRemoteSnapshot(nodeID: String, cacheKey: WidgetSnapshotKind) -> WidgetSnapshot? {
        guard let url = remoteSnapshotURL(nodeID: nodeID, cacheKey: cacheKey),
              let data = try? Data(contentsOf: url),
              let snapshot = try? JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: data),
              snapshot.schemaVersion == 1 else { return nil }
        return snapshot
    }

    public func saveRemoteSnapshot(
        _ snapshot: WidgetSnapshot,
        nodeID: String,
        cacheKey: WidgetSnapshotKind
    ) throws {
        guard let url = remoteSnapshotURL(nodeID: nodeID, cacheKey: cacheKey) else {
            throw WidgetStoreError.notConfigured
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONEncoder.widgetSnapshots.encode(snapshot)
        try data.write(to: url, options: [.atomic])
    }

    /// 宿主配置是隐私和节点归属的唯一来源。远端缓存只有在非隐私且节点
    /// 完全一致时才叠加；节点切换/隐私开启后旧响应不会被展示或持久回写。
    public func loadMergedBundle() -> WidgetSnapshotBundle {
        let host = loadBundle()
        guard !host.privacyHidden else { return host }
        var snapshots = host.snapshots
        for (kind, node) in host.nodes where !node.nodeID.isEmpty {
            let key = WidgetSnapshotKind(rawValue: kind)
            guard key == .power || key == .mijia || key == .library else { continue }
            if let remote = loadRemoteSnapshot(nodeID: node.nodeID, cacheKey: key) {
                // 慢请求返回时，App 可能已写入更新的本机/远程快照。
                // 只采用不早于宿主 generated_at 的远端数据，避免新旧倒挂。
                if let local = snapshots[key],
                   let localDate = local.generatedAt,
                   let remoteDate = remote.generatedAt,
                   remoteDate < localDate {
                    continue
                }
                snapshots[key] = remote
            }
        }
        // 单设备缓存无法从 nodes 枚举 did；目录内的元数据索引只保存随机键与
        // 节点 ID，不保存设备名。读取时由调用方按当前 did 精确查询。
        return WidgetSnapshotBundle(
            schemaVersion: 1,
            updatedAt: host.updatedAt,
            privacyHidden: host.privacyHidden,
            snapshots: snapshots,
            nodes: host.nodes
        )
    }

    public func remoteSnapshot(for kind: WidgetKind, did: String?, nodeID: String) -> WidgetSnapshot? {
        let host = loadBundle()
        guard !host.privacyHidden,
              let currentNode = host.nodes[kind.snapshotKind.rawValue]?.nodeID,
              currentNode == nodeID else { return nil }
        let key = host.cacheKey(for: kind, did: did)
        return loadRemoteSnapshot(nodeID: nodeID, cacheKey: key)
    }

    /// host 可复用的原子写入；Extension 刷新时不直接调用也不影响读取。
    public func saveBundle(_ bundle: WidgetSnapshotBundle) throws {
        guard let directory else { throw WidgetStoreError.notConfigured }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.widgetSnapshots.encode(bundle)
        try data.write(to: snapshotsURL, options: [.atomic])
    }

    /// host 可直接传入 Dart 生成的完整 JSON；先校验再原子替换，保留最后一份好缓存。
    public func saveRawSnapshotData(_ data: Data) throws {
        guard let directory else { throw WidgetStoreError.notConfigured }
        let decoded = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: data)
        guard decoded.schemaVersion == 1 else { throw WidgetStoreError.invalidData }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: snapshotsURL, options: [.atomic])
    }

    public func saveRawNodeData(_ data: Data) throws {
        guard let directory else { throw WidgetStoreError.notConfigured }
        let decoded = try JSONDecoder.widgetSnapshots.decode(WidgetNodeConfig.self, from: data)
        guard !decoded.nodeID.isEmpty else { throw WidgetStoreError.notConfigured }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: nodeURL, options: [.atomic])
    }

    public func saveNode(_ node: WidgetNodeConfig) throws {
        guard let directory else { throw WidgetStoreError.notConfigured }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let data = try JSONEncoder.widgetSnapshots.encode(node)
        try data.write(to: nodeURL, options: [.atomic])
    }

    public func clear() {
        try? FileManager.default.removeItem(at: snapshotsURL)
        try? FileManager.default.removeItem(at: nodeURL)
        if let remoteDirectoryURL {
            try? FileManager.default.removeItem(at: remoteDirectoryURL)
        }
    }
}

public enum WidgetKeychain {
    public static let service = WidgetBridgeContract.keychainService
    public static let defaultAccessGroup = WidgetBridgeContract.keychainAccessGroup

    public static func sha256Hex(_ authCode: String) -> String {
        let digest = SHA256.hash(data: Data(authCode.trimmingCharacters(in: .whitespacesAndNewlines).utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    public static func readDigest(
        nodeID: String,
        accessGroup: String? = nil,
        service: String = service
    ) -> String? {
        guard !nodeID.isEmpty else { return nil }
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeID,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne,
        ]
        let group = accessGroup ?? WidgetSharedConfiguration.keychainAccessGroup()
        if !group.isEmpty { query[kSecAttrAccessGroup as String] = group }
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess,
              let data = result as? Data,
              let digest = String(data: data, encoding: .utf8),
              digest.count == 64 else {
            return nil
        }
        return digest
    }

    /// host 传入明文授权码；Keychain 只保存 trim 后的 sha256 十六进制摘要。
    @discardableResult
    public static func saveAuthCode(
        _ authCode: String,
        nodeID: String,
        accessGroup: String? = nil,
        service: String = service
    ) -> Bool {
        saveDigest(sha256Hex(authCode), nodeID: nodeID, accessGroup: accessGroup, service: service)
    }

    @discardableResult
    public static func saveDigest(
        _ digest: String,
        nodeID: String,
        accessGroup: String? = nil,
        service: String = service
    ) -> Bool {
        guard !nodeID.isEmpty, digest.range(of: #"^[0-9a-fA-F]{64}$"#, options: .regularExpression) != nil else {
            return false
        }
        let group = accessGroup ?? WidgetSharedConfiguration.keychainAccessGroup()
        var base: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeID,
        ]
        if !group.isEmpty { base[kSecAttrAccessGroup as String] = group }
        SecItemDelete(base as CFDictionary)
        var attributes = base
        attributes[kSecValueData as String] = Data(digest.lowercased().utf8)
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(attributes as CFDictionary, nil) == errSecSuccess
    }

    public static func delete(
        nodeID: String,
        accessGroup: String? = nil,
        service: String = service
    ) {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: nodeID,
        ]
        let group = accessGroup ?? WidgetSharedConfiguration.keychainAccessGroup()
        if !group.isEmpty { query[kSecAttrAccessGroup as String] = group }
        SecItemDelete(query as CFDictionary)
    }
}
