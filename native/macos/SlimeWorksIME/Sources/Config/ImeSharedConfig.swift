import Foundation

/// 输入法运行配置（只读 `ime_config.json`，schema 见 `lib/core/services/ime/ime_shared_contract.dart`）。
///
/// 共享文件只包含非敏感字段；缺失、损坏或 schema 版本不兼容时回退默认值：
/// 皮肤 `slime_works`、节点联想开启（但 macOS 壳 P0 尚未接入在线联想）、吉祥物开启。
struct ImeSharedConfig: Equatable {
    var schemaVersion: Int = 1
    var nodeMode: String = "local"
    var nodeId: String = "local"
    var nodeEndpoint: String = ""
    var nodePredictEnabled: Bool = true
    var predictTimeoutMs: Int = 160
    var skinId: String = "slime_works"
    var mascotEnabled: Bool = true
    var reduceMotion: Bool = false
    var dictVersion: String = "0.0.0"
    var dictTier: String = "full"
    var updatedAtMs: Int = 0

    static let `default` = ImeSharedConfig()
    static let supportedSchemaVersion = 1
    static let defaultPredictTimeoutMs = 160
    static let minPredictTimeoutMs = 80
    static let maxPredictTimeoutMs = 500

    /// 从候选路径中读取第一个存在且合法的配置；全部缺失/损坏时返回默认值。
    /// 返回的 `sourcePath` 仅用于诊断展示，不含敏感信息。
    static func load() -> (config: ImeSharedConfig, sourcePath: String?, warning: String?) {
        let fm = FileManager.default
        var firstWarning: String?
        for url in ImePaths.configCandidates {
            guard fm.fileExists(atPath: url.path) else { continue }
            guard let data = try? Data(contentsOf: url) else {
                firstWarning = firstWarning ?? "配置不可读，已使用默认配置"
                continue
            }
            if let config = parse(data) {
                return (config, url.path, firstWarning)
            }
            firstWarning = firstWarning ?? "配置损坏或版本不兼容，已使用默认配置"
        }
        return (ImeSharedConfig.default, nil, firstWarning)
    }

    /// 宽松解析：必填字段缺失/类型错误时使用默认；schema_version 不匹配视为不兼容。
    static func parse(_ data: Data) -> ImeSharedConfig? {
        guard let obj = try? JSONSerialization.jsonObject(with: data),
              let json = obj as? [String: Any] else { return nil }
        if let version = json["schema_version"] as? Int, version != supportedSchemaVersion {
            return nil
        }
        guard let version = json["schema_version"] as? Int else { return nil }
        var config = ImeSharedConfig()
        config.schemaVersion = version
        if let v = json["node_mode"] as? String { config.nodeMode = v == "remote" ? "remote" : "local" }
        if let v = json["node_id"] as? String, !v.trimmingCharacters(in: .whitespaces).isEmpty { config.nodeId = v }
        if let v = json["node_endpoint"] as? String { config.nodeEndpoint = v }
        if let v = json["node_predict_enabled"] as? Bool { config.nodePredictEnabled = v }
        if let v = json["predict_timeout_ms"] as? Int {
            config.predictTimeoutMs = min(max(v, minPredictTimeoutMs), maxPredictTimeoutMs)
        }
        switch json["skin_id"] as? String {
        case "black_cat_pink": config.skinId = "black_cat_pink"
        case "slime_works": config.skinId = "slime_works"
        default: break
        }
        if let v = json["mascot_enabled"] as? Bool { config.mascotEnabled = v }
        if let v = json["reduce_motion"] as? Bool { config.reduceMotion = v }
        if let v = json["dict_version"] as? String, !v.isEmpty { config.dictVersion = v }
        if let v = json["dict_tier"] as? String, !v.isEmpty { config.dictTier = v }
        if let v = json["updated_at_ms"] as? Int, v >= 0 { config.updatedAtMs = v }
        return config
    }

    /// 节点切换后是否需要重载词库/个人模型（P0 仅保留判断，词库重载由后续节点词库包接入）。
    func needsNodeReload(comparedTo previous: ImeSharedConfig) -> Bool {
        previous.nodeId != nodeId || previous.nodeMode != nodeMode
    }
}
