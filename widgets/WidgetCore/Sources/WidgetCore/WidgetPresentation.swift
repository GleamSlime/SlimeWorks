import Foundation

public enum WidgetFormat {
    private static let decimal: NumberFormatter = {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.numberStyle = .decimal
        return formatter
    }()

    public static func number(_ value: Double?, digits: Int = 2) -> String? {
        guard let value, value.isFinite else { return nil }
        decimal.minimumFractionDigits = digits
        decimal.maximumFractionDigits = digits
        return decimal.string(from: NSNumber(value: value))
    }

    public static func power(_ watts: Double?) -> String {
        guard let watts, watts.isFinite else { return "—" }
        if abs(watts) >= 1000 {
            return "\(number(watts / 1000, digits: 1) ?? "—") kW"
        }
        return "\(number(watts, digits: 0) ?? "—") W"
    }

    public static func energy(_ kwh: Double?, digits: Int = 2) -> String {
        guard let text = number(kwh, digits: digits) else { return "—" }
        return "\(text) kWh"
    }

    public static func currency(_ yuan: Double?) -> String {
        guard let text = number(yuan, digits: 2) else { return "—" }
        return "¥\(text)"
    }

    public static func daysLeft(_ days: Double?) -> String {
        guard let days, days.isFinite, days >= 0 else { return "—" }
        if days < 1 { return "不足1天" }
        return "\(number(days, digits: days >= 10 ? 0 : 1) ?? "—")天"
    }

    public static func duration(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let hours = Int((seconds / 3600).rounded())
        if hours > 0 { return "\(hours)小时" }
        let minutes = max(0, Int((seconds / 60).rounded()))
        return "\(minutes)分钟"
    }

    public static func deviceHours(_ seconds: Double?) -> String {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return "—" }
        let hours = seconds / 3600
        let digits = abs((hours * 10).rounded() / 10 - hours) < 0.0001 ? 1 : 2
        return "\(number(hours, digits: hours >= 10 ? 1 : digits) ?? "—") 设备时"
    }

    public static func updatedAt(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let age = max(0, now.timeIntervalSince(date))
        if age < 120 { return "刚刚更新" }
        if age < 3600 { return "\(Int(age / 60))分钟前" }
        if age < 86_400 { return "\(Int(age / 3600))小时前" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d HH:mm"
        return formatter.string(from: date)
    }

    /// 与 15–30 分钟的常规刷新目标对应；超过 30 分钟明确提示，而不隐藏旧数据。
    public static func isDataPossiblyStale(_ date: Date?, now: Date = Date(), threshold: TimeInterval = 1_800) -> Bool {
        guard let date else { return false }
        return now.timeIntervalSince(date) > threshold
    }

    public static func shortTime(_ date: Date?) -> String? {
        guard let date else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

public enum WidgetDeepLink {
    case power
    case mijiaOverview
    case mijiaDevice(did: String)
    case library(LibraryWidgetCategory)

    public static func device(did: String) -> WidgetDeepLink {
        .mijiaDevice(did: did)
    }

    /// macOS 使用独立 scheme 与 iOS 的 `slimeworks` 区分，便于本机同时安装两端 App
    /// 时由系统选择正确宿主。该隔离不改变桌面小组件的归属：点击 iPhone 小组件时，
    /// 系统在派发 URL 前即决定打开 iPhone 镜像，详见平台集成 PRD 3.6。
    public static let scheme: String = {
        #if os(macOS)
        return "slimeworks-macos"
        #else
        return "slimeworks"
        #endif
    }()

    public var absoluteString: String { url.absoluteString }

    public var url: URL {
        switch self {
        case .power:
            return URL(string: "\(Self.scheme)://widget/power")!
        case .mijiaOverview:
            return URL(string: "\(Self.scheme)://widget/mijia/overview")!
        case let .mijiaDevice(did):
            // 非法 did 不生成可点击的设备链接，避免把外部输入带到路由层。
            guard WidgetSnapshotBundle.isSafeDID(did) else {
                return WidgetDeepLink.mijiaOverview.url
            }
            let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
            let encodedDID = did.addingPercentEncoding(withAllowedCharacters: allowed) ?? ""
            return URL(string: "\(Self.scheme)://widget/mijia/device?did=\(encodedDID)")!
        case let .library(category):
            return URL(string: "\(Self.scheme)://widget/library/\(category.rawValue)")!
        }
    }
}

public enum WidgetRefreshPolicy {
    /// WidgetKit 只按预算决定实际刷新频率；5 分钟是目标下限，不保证严格定时。
    public static let minimumInterval: TimeInterval = 5 * 60

    public static func shouldRefresh(
        privacyHidden: Bool,
        hasNode: Bool,
        lastAttempt: Date?,
        now: Date = Date(),
        minimumInterval: TimeInterval = minimumInterval
    ) -> Bool {
        if privacyHidden || !hasNode { return false }
        guard let lastAttempt else { return true }
        return now.timeIntervalSince(lastAttempt) >= minimumInterval
    }

    public static func nextRefresh(after date: Date = Date()) -> Date {
        date.addingTimeInterval(minimumInterval)
    }
}

public struct WidgetTimelineEntry: Equatable, Sendable {
    public let kind: WidgetKind
    public let bundle: WidgetSnapshotBundle
    public let selectedDID: String?
    public let generatedAt: Date
    public let isStale: Bool
    public let failure: WidgetNodeError?

    public init(
        kind: WidgetKind,
        bundle: WidgetSnapshotBundle,
        selectedDID: String? = nil,
        generatedAt: Date = Date(),
        isStale: Bool = false,
        failure: WidgetNodeError? = nil
    ) {
        self.kind = kind
        self.bundle = bundle
        self.selectedDID = selectedDID
        self.generatedAt = generatedAt
        self.isStale = isStale || failure != nil
        self.failure = failure
    }

    public var dataUpdatedAt: Date? {
        if kind == .power { return snapshot.data.lastUpdate }
        return device?.lastSampleAt ?? snapshot.data.lastSampleAt
    }

    /// 与 Rust CURRENT_POWER_MAX_AGE_SECS 保持一致；旧节点缺少 power_stale 时兜底。
    public static let currentPowerMaxAge: TimeInterval = 30 * 60

    public func isPowerStale(_ device: WidgetMijiaDevice, at now: Date = Date()) -> Bool {
        if device.powerStale == true { return true }
        guard device.lastPowerW ?? device.currentPowerW != nil else { return false }
        if let sampleAt = device.lastSampleAt {
            return now.timeIntervalSince(sampleAt) > Self.currentPowerMaxAge
        }
        // 节点明确说新鲜但没给时间时只能信任；完全没有标记则按未知/过期处理。
        return device.powerStale != false
    }

    public func currentPowerW(at now: Date = Date()) -> Double? {
        if kind == .mijiaDevice, let device {
            return isPowerStale(device, at: now) ? nil : device.currentPowerW
        }
        let devices = snapshot.data.devices.filter(\.supported)
        guard !devices.isEmpty else {
            // 旧节点可能不返回 devices；此时只能展示它给出的总览值。
            return snapshot.data.currentPowerW
        }
        let powers = devices
            .filter { !isPowerStale($0, at: now) }
            .compactMap(\.currentPowerW)
        // 节点返回的是生成时的总和；缓存继续展示时必须按当前时间剔除刚过期的设备。
        if powers.isEmpty { return nil }
        return powers.reduce(0, +)
    }

    public var hasStalePowerDevices: Bool {
        hasStalePowerDevices(at: Date())
    }

    public func hasStalePowerDevices(at now: Date = Date()) -> Bool {
        let devices = snapshot.data.devices.filter(\.supported)
        if kind == .mijiaDevice, let device { return isPowerStale(device, at: now) }
        if !devices.isEmpty {
            return devices.contains { isPowerStale($0, at: now) }
        }
        if let count = snapshot.data.stalePowerDeviceCount { return count > 0 }
        return false
    }

    public func isCurrentPowerComplete(at now: Date = Date()) -> Bool {
        let devices = snapshot.data.devices.filter(\.supported)
        guard !devices.isEmpty else {
            return snapshot.data.currentPowerComplete ?? true
        }
        return devices.allSatisfy { !isPowerStale($0, at: now) && $0.currentPowerW != nil }
    }

    public func devicePowerLabel(_ device: WidgetMijiaDevice, at now: Date = Date()) -> String {
        if isPowerStale(device, at: now) { return "采样已过期" }
        return WidgetFormat.power(device.currentPowerW)
    }

    public var isPrivacyHidden: Bool { bundle.privacyHidden(for: kind.snapshotKind) }

    private var rawSnapshot: WidgetSnapshot? { bundle.snapshot(for: kind, did: selectedDID) }

    public var snapshot: WidgetSnapshot {
        if isPrivacyHidden { return rawSnapshot?.redacted() ?? WidgetSnapshot(kind: kind.snapshotKind, privacyHidden: true) }
        guard let rawSnapshot else {
            return WidgetSnapshot(kind: kind.snapshotKind, status: .notConfigured)
        }
        if kind == .mijiaDevice, isDeviceUnavailable {
            return WidgetSnapshot(
                schemaVersion: rawSnapshot.schemaVersion,
                kind: .mijia,
                generatedAt: rawSnapshot.generatedAt,
                status: .deviceUnavailable,
                refreshError: rawSnapshot.refreshError,
                data: WidgetSnapshotData()
            )
        }
        return rawSnapshot
    }

    public var device: WidgetMijiaDevice? {
        guard kind == .mijiaDevice, let selectedDID, !selectedDID.isEmpty else { return nil }
        if let complete = rawSnapshot?.data.devices.first(where: {
            $0.did == selectedDID && $0.supported
        }) {
            return complete
        }
        guard let selected = rawSnapshot?.data.selectedDevice, selected.did == selectedDID else {
            return nil
        }
        // 兼容只给 selected_device 摘要和顶层指标的旧节点。
        return WidgetMijiaDevice(
            did: selected.did,
            name: selected.name,
            model: selected.model,
            supported: true,
            currentPowerW: rawSnapshot?.data.currentPowerW,
            todayKWH: rawSnapshot?.data.todayKWH,
            todayOnSeconds: rawSnapshot?.data.todayOnSeconds,
            lastSampleAt: rawSnapshot?.data.lastSampleAt
        )
    }

    public var trend: [WidgetMijiaTrendPoint] {
        guard kind == .mijiaDevice, let selectedDID, device != nil else { return [] }
        let all = rawSnapshot?.data.trend ?? []
        let matching = all.filter { $0.did == selectedDID }
        return matching.isEmpty && all.allSatisfy({ $0.did == nil }) ? all : matching
    }

    public var isDeviceUnavailable: Bool {
        guard kind == .mijiaDevice else { return false }
        if isPrivacyHidden { return false }
        guard let selectedDID, !selectedDID.isEmpty else { return true }
        return device == nil
    }

    public var deepLink: URL {
        switch kind {
        case .power: return WidgetDeepLink.power.url
        case .mijiaOverview: return WidgetDeepLink.mijiaOverview.url
        case .mijiaDevice:
            if isPrivacyHidden { return WidgetDeepLink.mijiaOverview.url }
            return WidgetDeepLink.mijiaDevice(did: selectedDID ?? "").url
        case .libraryFavorites, .libraryLongest, .libraryRecent, .libraryContinue, .libraryRecentImports:
            return WidgetDeepLink.library(kind.libraryCategory ?? .favorites).url
        }
    }
}
