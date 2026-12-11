import Foundation

public struct WidgetNodeConfig: Codable, Equatable, Sendable {
    public let nodeID: String
    public let name: String?
    public let baseURL: String
    public let candidateBaseURLs: [String]
    public let isLocal: Bool
    /// 旧共享配置没有该字段时按需要鉴权处理，避免失败时误发匿名请求。
    public let authRequired: Bool

    enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case id
        case name
        case baseURL = "base_url"
        case candidateBaseURLs = "candidate_base_urls"
        case isLocal = "is_local"
        case authRequired = "auth_required"
    }

    public init(
        nodeID: String,
        name: String? = nil,
        baseURL: String,
        candidateBaseURLs: [String] = [],
        isLocal: Bool = false,
        authRequired: Bool = true
    ) {
        self.nodeID = nodeID
        self.name = name
        self.baseURL = baseURL
        self.candidateBaseURLs = candidateBaseURLs
        self.isLocal = isLocal
        self.authRequired = authRequired
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        nodeID = c.lenientString(.nodeID) ?? c.lenientString(.id) ?? ""
        name = c.lenientString(.name)
        baseURL = c.lenientString(.baseURL) ?? ""
        candidateBaseURLs = c.lenientArray(String.self, forKey: .candidateBaseURLs)
        isLocal = c.lenientBool(.isLocal) ?? false
        authRequired = c.lenientBool(.authRequired) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(nodeID, forKey: .nodeID)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encode(baseURL, forKey: .baseURL)
        try c.encode(candidateBaseURLs, forKey: .candidateBaseURLs)
        try c.encode(isLocal, forKey: .isLocal)
        try c.encode(authRequired, forKey: .authRequired)
    }

    /// 与 Dart `NodeUrls.callCandidates` 保持一致：规范化 base，必要时补 17888。
    public var callURLs: [URL] {
        var bases: [String] = []
        let configured = [baseURL] + candidateBaseURLs
        for raw in configured where !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let normalized = Self.normalize(raw)
            guard !normalized.isEmpty else { continue }
            if !bases.contains(normalized) { bases.append(normalized) }
        }
        var result: [URL] = []
        for base in bases {
            guard result.count < 2 else { break }
            guard var components = URLComponents(string: base),
                  let scheme = components.scheme?.lowercased(),
                  scheme == "https" || scheme == "http" else { continue }
            // 摘要可重放：明文 HTTP 只允许明确的回环/私网/链路本地 IP。
            // 不解析主机名来“猜测”私网，避免 DNS 变化后把授权码送往公网。
            if scheme == "http" && !Self.isLanOrLoopbackHost(components.host) { continue }
            components.path = Self.appendCallPath(to: components.path)
            if let url = components.url { result.append(url) }
            if components.port == nil,
               let host = components.host,
               !host.isEmpty {
                components.port = 17888
                if let url = components.url, url != result.last { result.append(url) }
            }
        }
        return Array(result.prefix(2))
    }

    static func normalize(_ input: String) -> String {
        var value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return "" }
        if !value.hasPrefix("http://"), !value.hasPrefix("https://") {
            value = "http://\(value)"
        }
        while value.hasSuffix("/") { value.removeLast() }
        for suffix in ["/node/call", "/health", "/node"] where value.hasSuffix(suffix) {
            value.removeLast(suffix.count)
            break
        }
        while value.hasSuffix("/") { value.removeLast() }
        return value
    }

    static func isLanOrLoopbackHost(_ rawHost: String?) -> Bool {
        guard var host = rawHost?.lowercased(), !host.isEmpty else { return false }
        if host.hasPrefix("[") && host.hasSuffix("]") {
            host = String(host.dropFirst().dropLast())
        }
        if host == "localhost" { return true }
        if host.contains(":") {
            var bytes = [UInt8](repeating: 0, count: 16)
            guard inet_pton(AF_INET6, host, &bytes) == 1 else { return false }
            if host == "::1" { return true }
            return (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) ||
                   (bytes[0] & 0xfe) == 0xfc
        }
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return false }
        let value = withUnsafeBytes(of: address.s_addr) { $0.load(as: UInt32.self).bigEndian }
        let a = UInt8((value >> 24) & 0xff)
        let b = UInt8((value >> 16) & 0xff)
        return a == 10 || a == 127 ||
               (a == 172 && b >= 16 && b <= 31) ||
               (a == 192 && b == 168) ||
               (a == 169 && b == 254)
    }

    private static func appendCallPath(to path: String) -> String {
        var value = path
        while value.hasSuffix("/") { value.removeLast() }
        if value.hasSuffix("/node/call") { return value }
        return value + "/node/call"
    }
}

public enum WidgetNodeError: String, Error, Equatable, Sendable {
    case notConfigured
    case unauthorized
    case unsupported
    case offline
    case timeout
    case invalidResponse
    case server
    case privacyBlocked

    public static func classify(status: Int, body: Data) -> WidgetNodeError {
        if status == 401 || status == 403 { return .unauthorized }
        if status == 404 || status == 405 || status == 501 { return .unsupported }
        if let text = String(data: body, encoding: .utf8)?.lowercased() {
            if text.contains("unsupported") || text.contains("unknown action") ||
                text.contains("action_not_found") || text.contains("not implemented") ||
                text.contains("不支持") || text.contains("未知 action") ||
                text.contains("未知操作") || text.contains("未知动作") {
                return .unsupported
            }
            if text.contains("unauthorized") || text.contains("auth failed") ||
                text.contains("invalid auth") {
                return .unauthorized
            }
        }
        return status >= 500 ? .server : .invalidResponse
    }

    public static func classify(transport error: Error) -> WidgetNodeError {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain {
            if nsError.code == NSURLErrorTimedOut { return .timeout }
            return .offline
        }
        return .offline
    }

    public var refreshError: WidgetRefreshError? {
        switch self {
        case .unauthorized: return .unauthorized
        case .unsupported: return .unsupported
        case .offline, .timeout, .server, .invalidResponse: return .offline
        case .notConfigured, .privacyBlocked: return nil
        }
    }
}

public final class WidgetNodeClient: Sendable {
    private let session: URLSession
    private let maxResponseBytes: Int

    public init(session: URLSession = .shared, maxResponseBytes: Int = 2_000_000) {
        self.session = session
        self.maxResponseBytes = maxResponseBytes
    }

    public static func makeRequest(
        kind: WidgetSnapshotKind,
        did: String?,
        node: WidgetNodeConfig,
        digest: String
    ) throws -> URLRequest {
        guard let url = node.callURLs.first else { throw WidgetNodeError.notConfigured }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        // 未开启节点鉴权时不能发送空摘要头，部分 HTTP 实现会将其视为非法凭据。
        if !digest.isEmpty {
            request.setValue(digest, forHTTPHeaderField: "X-SW-Auth")
        }
        var params: [String: Any] = ["kind": kind.rawValue]
        if let did, !did.isEmpty { params["did"] = did }
        let payload: [String: Any] = [
            "action": "widget_get_snapshot",
            "params": params,
        ]
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)
        return request
    }

    /// 仅请求首选 URL；候选切换由 host 更新 node 配置，避免 Widget 后台多次重试。
    public func fetchSnapshot(
        kind: WidgetSnapshotKind,
        did: String? = nil,
        node: WidgetNodeConfig,
        digest: String
    ) async throws -> WidgetSnapshot {
        let request = try Self.makeRequest(kind: kind, did: did, node: node, digest: digest)
        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await session.bytes(for: request)
        } catch {
            throw WidgetNodeError.classify(transport: error)
        }
        guard let http = response as? HTTPURLResponse else { throw WidgetNodeError.invalidResponse }

        // 边接收边累计；超过上限立即取消，避免恶意节点先把超大 body 全部
        // 写入内存后才在解码前被拒绝。错误响应也限制用于分类的字节数。
        var data = Data()
        data.reserveCapacity(min(maxResponseBytes, 16_384))
        do {
            for try await byte in bytes {
                guard data.count < maxResponseBytes else {
                    throw WidgetNodeError.invalidResponse
                }
                data.append(byte)
            }
        } catch let error as WidgetNodeError {
            throw error
        } catch {
            throw WidgetNodeError.classify(transport: error)
        }
        guard (200..<300).contains(http.statusCode) else {
            throw WidgetNodeError.classify(status: http.statusCode, body: data)
        }
        return try Self.decodeResponse(data: data, expectedKind: kind)
    }

    public static func decodeResponse(data: Data, expectedKind: WidgetSnapshotKind) throws -> WidgetSnapshot {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw WidgetNodeError.invalidResponse
        }
        if let success = object["success"] as? Bool, success == false {
            throw WidgetNodeError.classify(status: 200, body: data)
        }
        let snapshotObject: [String: Any]
        // 完整快照自身也含 `data` 指标字典；必须先识别 schema/state/kind，
        // 否则未知版本或错误 kind 会被误当成旧节点的平铺指标重新包装。
        if object["schema_version"] != nil || object["state"] != nil || object["kind"] != nil {
            snapshotObject = object
        } else if let dataObject = object["data"] as? [String: Any] {
            if let nestedSnapshot = dataObject["snapshot"] as? [String: Any] {
                snapshotObject = nestedSnapshot
            } else if dataObject["data"] is [String: Any] {
                snapshotObject = dataObject
            } else if dataObject["state"] != nil || dataObject["kind"] != nil {
                var metadata = dataObject
                metadata["data"] = dataObject
                if metadata["state"] == nil { metadata["state"] = "ok" }
                if metadata["kind"] == nil { metadata["kind"] = expectedKind.rawValue }
                snapshotObject = metadata
            } else {
                snapshotObject = [
                    "schema_version": 1,
                    "state": "ok",
                    "kind": expectedKind.rawValue,
                    "data": dataObject,
                ]
            }
        } else if object["snapshot"] as? [String: Any] != nil {
            snapshotObject = object["snapshot"] as! [String: Any]
        } else if object["state"] != nil || object["kind"] != nil {
            snapshotObject = object
        } else {
            throw WidgetNodeError.invalidResponse
        }
        let snapshotData = try JSONSerialization.data(withJSONObject: snapshotObject)
        guard let snapshot = try? JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: snapshotData),
              snapshot.schemaVersion == 1,
              snapshot.kind == nil || snapshot.kind?.rawValue == expectedKind.rawValue else {
            // 防止节点/代理把另一类快照写入当前组件的缓存。
            throw WidgetNodeError.invalidResponse
        }
        return snapshot
    }
}
