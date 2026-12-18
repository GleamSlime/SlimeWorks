import Foundation

public struct WidgetSnapshotKind: RawRepresentable, Hashable, Codable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let power = WidgetSnapshotKind(rawValue: "power")
    public static let mijia = WidgetSnapshotKind(rawValue: "mijia")
    public static let library = WidgetSnapshotKind(rawValue: "library")
}

public enum WidgetKind: String, Codable, CaseIterable, Sendable {
    case power = "PowerWidget"
    case mijiaOverview = "MijiaOverviewWidget"
    case mijiaDevice = "MijiaDeviceWidget"
    case libraryFavorites = "LibraryFavoritesWidget"
    case libraryLongest = "LibraryLongestWidget"
    case libraryRecent = "LibraryRecentWidget"
    case libraryContinue = "LibraryContinueWidget"
    case libraryRecentImports = "LibraryRecentImportsWidget"

    public var snapshotKind: WidgetSnapshotKind {
        switch self {
        case .power: return .power
        case .mijiaOverview, .mijiaDevice: return .mijia
        case .libraryFavorites, .libraryLongest, .libraryRecent, .libraryContinue, .libraryRecentImports:
            return .library
        }
    }
}

public struct WidgetState: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let ok = WidgetState(rawValue: "ok")
    public static let noData = WidgetState(rawValue: "no_data")
    public static let notConfigured = WidgetState(rawValue: "not_configured")
    public static let noDevices = WidgetState(rawValue: "no_devices")
    public static let loggedOut = WidgetState(rawValue: "logged_out")
    public static let deviceUnavailable = WidgetState(rawValue: "device_unavailable")
}

public struct WidgetRefreshError: RawRepresentable, Hashable, Sendable {
    public let rawValue: String
    public init(rawValue: String) { self.rawValue = rawValue }

    public static let offline = WidgetRefreshError(rawValue: "offline")
    public static let unauthorized = WidgetRefreshError(rawValue: "unauthorized")
    public static let unsupported = WidgetRefreshError(rawValue: "unsupported")
    public static let stale = WidgetRefreshError(rawValue: "stale")
}

private struct DynamicCodingKey: CodingKey {
    let stringValue: String
    let intValue: Int?
    init?(stringValue: String) {
        self.stringValue = stringValue
        intValue = nil
    }
    init?(intValue: Int) {
        stringValue = String(intValue)
        self.intValue = intValue
    }
}

extension KeyedDecodingContainer {
    func lenientString(_ key: Key) -> String? {
        if let value = try? decode(String.self, forKey: key) { return value }
        if let value = try? decode(Int64.self, forKey: key) { return String(value) }
        if let value = try? decode(Double.self, forKey: key) { return String(value) }
        return nil
    }

    func lenientDouble(_ key: Key) -> Double? {
        if let value = try? decode(Double.self, forKey: key) {
            return value.isFinite ? value : nil
        }
        if let value = try? decode(String.self, forKey: key) {
            return Double(value.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return nil
    }

    func lenientInt(_ key: Key) -> Int? {
        if let value = try? decode(Int.self, forKey: key) { return value }
        if let value = lenientDouble(key) { return Int(value) }
        return nil
    }

    func lenientBool(_ key: Key) -> Bool? {
        if let value = try? decode(Bool.self, forKey: key) { return value }
        if let value = try? decode(Int.self, forKey: key) { return value != 0 }
        if let value = try? decode(String.self, forKey: key) {
            switch value.lowercased() {
            case "true", "1", "yes": return true
            case "false", "0", "no": return false
            default: return nil
            }
        }
        return nil
    }

    func lenientDate(_ key: Key) -> Date? {
        if let seconds = lenientDouble(key), seconds > 0 {
            if seconds > 100_000_000_000 {
                return Date(timeIntervalSince1970: seconds / 1000)
            }
            return Date(timeIntervalSince1970: seconds)
        }
        if let value = try? decode(String.self, forKey: key) {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            if let date = formatter.date(from: value) { return date }
            formatter.formatOptions = [.withInternetDateTime]
            return formatter.date(from: value)
        }
        return nil
    }

    func lenientArray<T: Decodable>(_ type: T.Type, forKey key: Key) -> [T] {
        (try? decode([T].self, forKey: key)) ?? []
    }
}

public struct WidgetPowerBucket: Codable, Equatable, Sendable {
    public let label: String?
    public let timestamp: Date?
    public let consumptionKWH: Double?
    public let costYuan: Double?
    public let balanceYuan: Double?
    public let balanceKWH: Double?

    enum CodingKeys: String, CodingKey {
        case label, timestamp
        case consumptionKWH = "consumption_kwh"
        case costYuan = "cost_yuan"
        case balanceYuan = "balance_yuan"
        case balanceKWH = "balance_kwh"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = c.lenientString(.label)
        timestamp = c.lenientDate(.timestamp)
        consumptionKWH = c.lenientDouble(.consumptionKWH)
        costYuan = c.lenientDouble(.costYuan)
        balanceYuan = c.lenientDouble(.balanceYuan)
        balanceKWH = c.lenientDouble(.balanceKWH)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(timestamp?.timeIntervalSince1970, forKey: .timestamp)
        try c.encodeIfPresent(consumptionKWH, forKey: .consumptionKWH)
        try c.encodeIfPresent(costYuan, forKey: .costYuan)
        try c.encodeIfPresent(balanceYuan, forKey: .balanceYuan)
        try c.encodeIfPresent(balanceKWH, forKey: .balanceKWH)
    }
}

public struct WidgetMijiaDevice: Codable, Equatable, Identifiable, Sendable {
    public let did: String
    public let name: String?
    public let model: String?
    public let supported: Bool
    public let currentPowerW: Double?
    public let lastPowerW: Double?
    public let powerStale: Bool?
    public let todayKWH: Double?
    public let todayOnSeconds: Double?
    public let hasSample: Bool
    public let lastSampleAt: Date?

    public var id: String { did }
    public var displayName: String {
        let trimmed = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return trimmed.isEmpty ? did : trimmed
    }

    enum CodingKeys: String, CodingKey {
        case did, name, model, supported
        case isSupported = "is_supported"
        case currentPowerW = "current_power_w"
        case lastPowerW = "last_power_w"
        case powerStale = "power_stale"
        case todayKWH = "today_kwh"
        case todayOnSeconds = "today_on_seconds"
        case hasSample = "has_sample"
        case lastSampleAt = "last_sample_at"
    }

    public init(
        did: String,
        name: String?,
        model: String?,
        supported: Bool,
        currentPowerW: Double?,
        lastPowerW: Double? = nil,
        powerStale: Bool? = nil,
        todayKWH: Double?,
        todayOnSeconds: Double?,
        hasSample: Bool? = nil,
        lastSampleAt: Date? = nil
    ) {
        self.did = did
        self.name = name
        self.model = model
        self.supported = supported
        self.currentPowerW = currentPowerW
        self.lastPowerW = lastPowerW
        self.powerStale = powerStale
        self.todayKWH = todayKWH
        self.todayOnSeconds = todayOnSeconds
        self.hasSample = hasSample ?? (currentPowerW != nil)
        self.lastSampleAt = lastSampleAt
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        did = c.lenientString(.did) ?? ""
        name = c.lenientString(.name)
        model = c.lenientString(.model)
        supported = c.lenientBool(.supported) ?? c.lenientBool(.isSupported) ?? true
        currentPowerW = c.lenientDouble(.currentPowerW)
        lastPowerW = c.lenientDouble(.lastPowerW)
        powerStale = c.lenientBool(.powerStale)
        todayKWH = c.lenientDouble(.todayKWH)
        todayOnSeconds = c.lenientDouble(.todayOnSeconds)
        hasSample = c.lenientBool(.hasSample) ?? (currentPowerW != nil)
        lastSampleAt = c.lenientDate(.lastSampleAt)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(did, forKey: .did)
        try c.encodeIfPresent(name, forKey: .name)
        try c.encodeIfPresent(model, forKey: .model)
        try c.encode(supported, forKey: .supported)
        try c.encodeIfPresent(currentPowerW, forKey: .currentPowerW)
        try c.encodeIfPresent(lastPowerW, forKey: .lastPowerW)
        try c.encodeIfPresent(powerStale, forKey: .powerStale)
        try c.encodeIfPresent(todayKWH, forKey: .todayKWH)
        try c.encodeIfPresent(todayOnSeconds, forKey: .todayOnSeconds)
        try c.encode(hasSample, forKey: .hasSample)
        try c.encodeIfPresent(lastSampleAt?.timeIntervalSince1970, forKey: .lastSampleAt)
    }
}

public struct WidgetMijiaTrendPoint: Codable, Equatable, Sendable {
    public let label: String?
    public let timestamp: Date?
    public let averagePowerW: Double?
    public let maxPowerW: Double?
    public let minPowerW: Double?
    public let energyKWH: Double?
    public let did: String?

    public var avgPower: Double? { averagePowerW }

    enum CodingKeys: String, CodingKey {
        case label, timestamp, did
        case averagePowerW = "avg_power"
        case averagePowerWCompat = "avg_power_w"
        case maxPowerW = "max_power"
        case minPowerW = "min_power"
        case energyKWH = "energy_kwh"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        label = c.lenientString(.label)
        timestamp = c.lenientDate(.timestamp)
        averagePowerW = c.lenientDouble(.averagePowerW) ?? c.lenientDouble(.averagePowerWCompat)
        maxPowerW = c.lenientDouble(.maxPowerW)
        minPowerW = c.lenientDouble(.minPowerW)
        energyKWH = c.lenientDouble(.energyKWH)
        did = c.lenientString(.did)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(label, forKey: .label)
        try c.encodeIfPresent(timestamp?.timeIntervalSince1970, forKey: .timestamp)
        try c.encodeIfPresent(averagePowerW, forKey: .averagePowerW)
        try c.encodeIfPresent(maxPowerW, forKey: .maxPowerW)
        try c.encodeIfPresent(minPowerW, forKey: .minPowerW)
        try c.encodeIfPresent(energyKWH, forKey: .energyKWH)
        try c.encodeIfPresent(did, forKey: .did)
    }
}

public struct WidgetSelectedDevice: Codable, Equatable, Sendable {
    public let did: String
    public let name: String?
    public let model: String?

    enum CodingKeys: String, CodingKey { case did, name, model }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        did = c.lenientString(.did) ?? ""
        name = c.lenientString(.name)
        model = c.lenientString(.model)
    }
}

public struct WidgetSnapshotData: Codable, Equatable, Sendable {
    public let meterName: String?
    public let currentYuan: Double?
    public let currentKWH: Double?
    public let dayConsumptionKWH: Double?
    public let dayCostYuan: Double?
    public let daysLeft: Double?
    public let lastUpdate: Date?
    public let sampleCount: Int?
    public let buckets: [WidgetPowerBucket]

    public let scope: String?
    public let loggedIn: Bool?
    public let supportedDeviceCount: Int?
    public let sampledDeviceCount: Int?
    public let noDataDeviceCount: Int?
    public let currentPowerW: Double?
    public let currentPowerComplete: Bool?
    public let stalePowerDeviceCount: Int?
    public let todayKWH: Double?
    public let todayOnSeconds: Double?
    public let lastSampleAt: Date?
    public let devices: [WidgetMijiaDevice]
    public let topDevices: [WidgetMijiaDevice]
    public let trend: [WidgetMijiaTrendPoint]
    public let selectedDevice: WidgetSelectedDevice?
    /// 书库五类小组件共享的快照数据。
    public let library: WidgetLibraryData

    enum CodingKeys: String, CodingKey {
        case meterName = "meter_name"
        case currentYuan = "current_yuan"
        case currentKWH = "current_kwh"
        case dayConsumptionKWH = "day_consumption_kwh"
        case dayCostYuan = "day_cost_yuan"
        case daysLeft = "days_left"
        case lastUpdate = "last_update"
        case lastUpdateEpoch = "last_update_epoch"
        case sampleCount = "sample_count"
        case buckets
        case scope
        case loggedIn = "logged_in"
        case supportedDeviceCount = "supported_device_count"
        case sampledDeviceCount = "sampled_device_count"
        case noDataDeviceCount = "no_data_device_count"
        case currentPowerW = "current_power_w"
        case currentPowerComplete = "current_power_complete"
        case stalePowerDeviceCount = "stale_power_device_count"
        case todayKWH = "today_kwh"
        case todayOnSeconds = "today_on_seconds"
        case lastSampleAt = "last_sample_at"
        case devices, trend
        case topDevices = "top_devices"
        case selectedDevice = "selected_device"
        case library
    }

    public init(
        meterName: String? = nil,
        currentYuan: Double? = nil,
        currentKWH: Double? = nil,
        dayConsumptionKWH: Double? = nil,
        dayCostYuan: Double? = nil,
        daysLeft: Double? = nil,
        lastUpdate: Date? = nil,
        sampleCount: Int? = nil,
        buckets: [WidgetPowerBucket] = [],
        scope: String? = nil,
        loggedIn: Bool? = nil,
        supportedDeviceCount: Int? = nil,
        sampledDeviceCount: Int? = nil,
        noDataDeviceCount: Int? = nil,
        currentPowerW: Double? = nil,
        currentPowerComplete: Bool? = nil,
        stalePowerDeviceCount: Int? = nil,
        todayKWH: Double? = nil,
        todayOnSeconds: Double? = nil,
        lastSampleAt: Date? = nil,
        devices: [WidgetMijiaDevice] = [],
        topDevices: [WidgetMijiaDevice] = [],
        trend: [WidgetMijiaTrendPoint] = [],
        selectedDevice: WidgetSelectedDevice? = nil,
        library: WidgetLibraryData = WidgetLibraryData()
    ) {
        self.meterName = meterName
        self.currentYuan = currentYuan
        self.currentKWH = currentKWH
        self.dayConsumptionKWH = dayConsumptionKWH
        self.dayCostYuan = dayCostYuan
        self.daysLeft = daysLeft
        self.lastUpdate = lastUpdate
        self.sampleCount = sampleCount
        self.buckets = buckets
        self.scope = scope
        self.loggedIn = loggedIn
        self.supportedDeviceCount = supportedDeviceCount
        self.sampledDeviceCount = sampledDeviceCount
        self.noDataDeviceCount = noDataDeviceCount
        self.currentPowerW = currentPowerW
        self.currentPowerComplete = currentPowerComplete
        self.stalePowerDeviceCount = stalePowerDeviceCount
        self.todayKWH = todayKWH
        self.todayOnSeconds = todayOnSeconds
        self.lastSampleAt = lastSampleAt
        self.devices = devices
        self.topDevices = topDevices
        self.trend = trend
        self.selectedDevice = selectedDevice
        self.library = library
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        meterName = c.lenientString(.meterName)
        currentYuan = c.lenientDouble(.currentYuan)
        currentKWH = c.lenientDouble(.currentKWH)
        dayConsumptionKWH = c.lenientDouble(.dayConsumptionKWH)
        dayCostYuan = c.lenientDouble(.dayCostYuan)
        daysLeft = c.lenientDouble(.daysLeft)
        // Rust 的 last_update 是本地自然时间字符串，优先使用明确的 epoch，
        // 避免 Widget 与 App 对时区/格式各写一套解析。
        lastUpdate = c.lenientDate(.lastUpdateEpoch) ?? c.lenientDate(.lastUpdate)
        sampleCount = c.lenientInt(.sampleCount)
        buckets = c.lenientArray(WidgetPowerBucket.self, forKey: .buckets)
        scope = c.lenientString(.scope)
        loggedIn = c.lenientBool(.loggedIn)
        supportedDeviceCount = c.lenientInt(.supportedDeviceCount)
        sampledDeviceCount = c.lenientInt(.sampledDeviceCount)
        noDataDeviceCount = c.lenientInt(.noDataDeviceCount)
        currentPowerW = c.lenientDouble(.currentPowerW)
        currentPowerComplete = c.lenientBool(.currentPowerComplete)
        stalePowerDeviceCount = c.lenientInt(.stalePowerDeviceCount)
        todayKWH = c.lenientDouble(.todayKWH)
        todayOnSeconds = c.lenientDouble(.todayOnSeconds)
        lastSampleAt = c.lenientDate(.lastSampleAt)
        devices = c.lenientArray(WidgetMijiaDevice.self, forKey: .devices)
        topDevices = c.lenientArray(WidgetMijiaDevice.self, forKey: .topDevices)
        trend = c.lenientArray(WidgetMijiaTrendPoint.self, forKey: .trend)
        selectedDevice = try? c.decodeIfPresent(WidgetSelectedDevice.self, forKey: .selectedDevice)
        library = (try? c.decodeIfPresent(WidgetLibraryData.self, forKey: .library)) ?? WidgetLibraryData()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(meterName, forKey: .meterName)
        try c.encodeIfPresent(currentYuan, forKey: .currentYuan)
        try c.encodeIfPresent(currentKWH, forKey: .currentKWH)
        try c.encodeIfPresent(dayConsumptionKWH, forKey: .dayConsumptionKWH)
        try c.encodeIfPresent(dayCostYuan, forKey: .dayCostYuan)
        try c.encodeIfPresent(daysLeft, forKey: .daysLeft)
        try c.encodeIfPresent(lastUpdate?.timeIntervalSince1970, forKey: .lastUpdate)
        try c.encodeIfPresent(sampleCount, forKey: .sampleCount)
        try c.encode(buckets, forKey: .buckets)
        try c.encodeIfPresent(scope, forKey: .scope)
        try c.encodeIfPresent(loggedIn, forKey: .loggedIn)
        try c.encodeIfPresent(supportedDeviceCount, forKey: .supportedDeviceCount)
        try c.encodeIfPresent(sampledDeviceCount, forKey: .sampledDeviceCount)
        try c.encodeIfPresent(noDataDeviceCount, forKey: .noDataDeviceCount)
        try c.encodeIfPresent(currentPowerW, forKey: .currentPowerW)
        try c.encodeIfPresent(currentPowerComplete, forKey: .currentPowerComplete)
        try c.encodeIfPresent(stalePowerDeviceCount, forKey: .stalePowerDeviceCount)
        try c.encodeIfPresent(todayKWH, forKey: .todayKWH)
        try c.encodeIfPresent(todayOnSeconds, forKey: .todayOnSeconds)
        try c.encodeIfPresent(lastSampleAt?.timeIntervalSince1970, forKey: .lastSampleAt)
        try c.encode(devices, forKey: .devices)
        try c.encode(topDevices, forKey: .topDevices)
        try c.encode(trend, forKey: .trend)
        try c.encodeIfPresent(selectedDevice, forKey: .selectedDevice)
        try c.encode(library, forKey: .library)
    }

    public var supportedDevices: [WidgetMijiaDevice] {
        devices.filter(\.supported).filter { !$0.did.isEmpty }
    }

    public func topDevicesByTodayEnergy(limit: Int = 5) -> [WidgetMijiaDevice] {
        // schema v1 的新节点直接给出唯一 Top 口径；旧节点没有该字段时
        // 才回退客户端排序，最低支持节点升级后可删除此分支。
        if !topDevices.isEmpty {
            return Array(topDevices.filter(\.supported).prefix(limit))
        }
        return devices
            .filter { $0.supported && $0.todayKWH != nil }
            .sorted { ($0.todayKWH ?? 0) > ($1.todayKWH ?? 0) }
            .prefix(limit)
            .map { $0 }
    }
}

public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let kind: WidgetSnapshotKind?
    public let generatedAt: Date?
    public let status: WidgetState
    public let privacyHidden: Bool
    public let refreshError: WidgetRefreshError?
    public let data: WidgetSnapshotData

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case kind
        case generatedAt = "generated_at"
        case status = "state"
        case privacyHidden = "privacy_hidden"
        case refreshError = "refresh_error"
        case data
    }

    public init(
        schemaVersion: Int = 1,
        kind: WidgetSnapshotKind? = nil,
        generatedAt: Date? = nil,
        status: WidgetState = .noData,
        privacyHidden: Bool = false,
        refreshError: WidgetRefreshError? = nil,
        data: WidgetSnapshotData = WidgetSnapshotData()
    ) {
        self.schemaVersion = schemaVersion
        self.kind = kind
        self.generatedAt = generatedAt
        self.status = status
        self.privacyHidden = privacyHidden
        self.refreshError = refreshError
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.lenientInt(.schemaVersion) ?? 1
        // 未知 schema 不能按 v1 容错展示，避免新字段语义被误读成旧指标。
        guard schemaVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: c,
                debugDescription: "不支持的 Widget snapshot schema: \(schemaVersion)"
            )
        }
        if let rawKind = c.lenientString(.kind) {
            kind = WidgetSnapshotKind(rawValue: rawKind)
        } else {
            kind = nil
        }
        generatedAt = c.lenientDate(.generatedAt)
        status = WidgetState(rawValue: c.lenientString(.status) ?? WidgetState.noData.rawValue)
        privacyHidden = c.lenientBool(.privacyHidden) ?? false
        if let error = c.lenientString(.refreshError) {
            refreshError = WidgetRefreshError(rawValue: error)
        } else {
            refreshError = nil
        }
        data = (try? c.decode(WidgetSnapshotData.self, forKey: .data)) ?? WidgetSnapshotData()
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encodeIfPresent(kind?.rawValue, forKey: .kind)
        try c.encodeIfPresent(generatedAt?.timeIntervalSince1970, forKey: .generatedAt)
        try c.encode(status.rawValue, forKey: .status)
        try c.encode(privacyHidden, forKey: .privacyHidden)
        try c.encodeIfPresent(refreshError?.rawValue, forKey: .refreshError)
        try c.encode(data, forKey: .data)
    }

    public func redacted() -> WidgetSnapshot {
        WidgetSnapshot(
            schemaVersion: schemaVersion,
            kind: kind,
            generatedAt: generatedAt,
            status: status,
            privacyHidden: true,
            refreshError: refreshError,
            data: WidgetSnapshotData()
        )
    }
}

public struct WidgetSnapshotBundle: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let updatedAt: Date?
    public let privacyHidden: Bool
    public let snapshots: [WidgetSnapshotKind: WidgetSnapshot]
    public let nodes: [String: WidgetNodeConfig]

    enum CodingKeys: String, CodingKey {
        case schemaVersion = "schema_version"
        case updatedAt = "updated_at"
        case privacyHidden = "privacy_hidden"
        case snapshots
        case nodes
    }

    public init(
        schemaVersion: Int = 1,
        updatedAt: Date? = nil,
        privacyHidden: Bool = false,
        snapshots: [WidgetSnapshotKind: WidgetSnapshot] = [:],
        nodes: [String: WidgetNodeConfig] = [:]
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.privacyHidden = privacyHidden
        self.snapshots = snapshots
        self.nodes = nodes
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = c.lenientInt(.schemaVersion) ?? 1
        guard schemaVersion == 1 else {
            throw DecodingError.dataCorruptedError(
                forKey: .schemaVersion,
                in: c,
                debugDescription: "不支持的 Widget bundle schema: \(schemaVersion)"
            )
        }
        updatedAt = c.lenientDate(.updatedAt)
        privacyHidden = c.lenientBool(.privacyHidden) ?? false
        nodes = (try? c.decodeIfPresent([String: WidgetNodeConfig].self, forKey: .nodes)) ?? [:]
        var result: [WidgetSnapshotKind: WidgetSnapshot] = [:]
        if let nested = try? c.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: .snapshots) {
            for key in nested.allKeys {
                guard let snapshot = try? nested.decode(WidgetSnapshot.self, forKey: key) else {
                    continue
                }
                // 保留 mijia.device.<did> 等扩展缓存键，不能只接受两个固定枚举。
                result[WidgetSnapshotKind(rawValue: key.stringValue)] = snapshot
            }
        }
        snapshots = result
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(schemaVersion, forKey: .schemaVersion)
        try c.encodeIfPresent(updatedAt?.timeIntervalSince1970, forKey: .updatedAt)
        try c.encode(privacyHidden, forKey: .privacyHidden)
        try c.encode(nodes, forKey: .nodes)
        var nested = c.nestedContainer(keyedBy: DynamicCodingKey.self, forKey: .snapshots)
        for (kind, snapshot) in snapshots {
            let key = DynamicCodingKey(stringValue: kind.rawValue)!
            try nested.encode(snapshot, forKey: key)
        }
    }

    public func snapshot(for kind: WidgetSnapshotKind) -> WidgetSnapshot? {
        snapshots[kind]
    }

    /// 隐私模式下保留快照键与节点配置，但清空所有业务数据，避免书库/米家内容落盘或展示。
    public func redacted() -> WidgetSnapshotBundle {
        WidgetSnapshotBundle(
            schemaVersion: schemaVersion,
            updatedAt: updatedAt,
            privacyHidden: true,
            snapshots: snapshots.mapValues { $0.redacted() },
            nodes: nodes
        )
    }

    public func privacyHidden(for kind: WidgetSnapshotKind) -> Bool {
        privacyHidden || snapshots[kind]?.privacyHidden == true
    }

    /// 单设备使用独立缓存键，避免刷新某一台时覆盖总览或另一台设备。
    public func cacheKey(for kind: WidgetKind, did: String?) -> WidgetSnapshotKind {
        guard kind == .mijiaDevice, let did, Self.isSafeDID(did) else {
            return kind.snapshotKind
        }
        return WidgetSnapshotKind(rawValue: "mijia.device.\(did)")
    }

    /// did 只作为 JSON 字典键和 URL query，不拼接文件路径；允许真实设备 ID
    /// 中的普通标点，但拒绝控制字符和超长键，Deep Link 会再次百分号编码。
    public static func isSafeDID(_ did: String) -> Bool {
        guard !did.isEmpty, did.count <= 256 else { return false }
        return did.unicodeScalars.allSatisfy { $0.value >= 0x20 && $0.value != 0x7f }
    }

    /// App Intent 与渲染共用同一目录门控；隐私态不向系统选择器暴露设备名/did。
    public func selectableMijiaDevices(privacyHidden: Bool? = nil) -> [WidgetMijiaDevice] {
        if privacyHidden ?? self.privacyHidden(for: .mijia) { return [] }
        return snapshot(for: .mijia)?.data.supportedDevices ?? []
    }

    public func snapshot(for kind: WidgetKind, did: String?) -> WidgetSnapshot? {
        snapshots[cacheKey(for: kind, did: did)] ?? (kind == .mijiaDevice ? snapshots[.mijia] : nil)
    }
}

public extension JSONDecoder {
    static var widgetSnapshots: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return decoder
    }
}

public extension JSONEncoder {
    static var widgetSnapshots: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }
}

public let widgetPrivacyMessage = "隐私内容，打开 App 查看"
