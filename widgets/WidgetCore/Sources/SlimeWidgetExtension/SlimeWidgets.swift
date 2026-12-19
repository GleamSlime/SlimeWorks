@preconcurrency import WidgetKit
import SwiftUI
import AppIntents
#if canImport(WidgetCore)
import WidgetCore
#endif

@available(iOS 17.0, macOS 14.0, *)
public struct WidgetDevice: AppEntity, Identifiable, Hashable, Sendable {
    public let id: String
    public let name: String
    public let model: String?

    public init(id: String, name: String, model: String?) {
        self.id = id
        self.name = name
        self.model = model
    }

    public static var typeDisplayRepresentation: TypeDisplayRepresentation {
        TypeDisplayRepresentation(name: "米家设备")
    }

    public var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(name)", subtitle: model.map { "\($0)" })
    }

    public static let defaultQuery = WidgetDeviceEntityQuery()
}

@available(iOS 17.0, macOS 14.0, *)
public struct WidgetDeviceEntityQuery: EntityQuery, Sendable {
    public init() {}

    public func entities(for identifiers: [WidgetDevice.ID]) async throws -> [WidgetDevice] {
        let devices = allDevices()
        let byID = Dictionary(uniqueKeysWithValues: devices.map { ($0.id, $0) })
        return identifiers.compactMap { byID[$0] }
    }

    public func suggestedEntities() async throws -> [WidgetDevice] {
        allDevices()
    }

    public func defaultResult() async -> WidgetDevice? {
        allDevices().first
    }

    private func allDevices() -> [WidgetDevice] {
        let bundle = WidgetSnapshotStore().loadBundle()
        return bundle.selectableMijiaDevices()
            .map { WidgetDevice(id: $0.did, name: $0.displayName, model: $0.model) }
    }
}

@available(iOS 17.0, macOS 14.0, *)
public struct MijiaDeviceIntent: WidgetConfigurationIntent {
    public static let title: LocalizedStringResource = "选择米家设备"
    public static let description = IntentDescription("显示指定设备的功率、今日用电和开启时长。")

    @Parameter(title: "设备")
    public var device: WidgetDevice?

    public init() {}

    public init(device: WidgetDevice?) {
        self.device = device
    }
}

private struct WidgetCompletionBox<T>: @unchecked Sendable {
    let value: T
}

public struct SlimeWidgetEntry: TimelineEntry, Sendable {
    public let date: Date
    public let model: WidgetTimelineEntry

    public init(date: Date, model: WidgetTimelineEntry) {
        self.date = date
        self.model = model
    }
}

public final class SlimeTimelineProvider: Sendable {
    private let store: WidgetSnapshotStore
    private let client: WidgetNodeClient
    private let stateKeyPrefix = "lastAttempt."

    public init(store: WidgetSnapshotStore = WidgetSnapshotStore(), client: WidgetNodeClient = WidgetNodeClient()) {
        self.store = store
        self.client = client
    }

    public func entry(kind: WidgetKind, selectedDID: String? = nil, now: Date = Date()) async -> SlimeWidgetEntry {
        // 每次读取都以宿主最新配置为准；网络响应只写独立缓存文件。
        let host = store.loadBundle()
        let privacyHidden = host.privacyHidden(for: kind.snapshotKind)
        let node = host.nodes[kind.snapshotKind.rawValue] ?? store.loadNode(for: kind.snapshotKind)
        let nodeID = node?.nodeID ?? "missing"
        let defaults = store.refreshDefaults ?? UserDefaults(suiteName: store.appGroup)
        let key = stateKeyPrefix + nodeID + "." + kind.rawValue + "." + (selectedDID ?? "overview")
        var cached = store.loadMergedBundle()
        if kind == .mijiaDevice, let node {
            let cacheKey = host.cacheKey(for: kind, did: selectedDID)
            if let remote = store.loadRemoteSnapshot(nodeID: node.nodeID, cacheKey: cacheKey) {
                var snapshots = cached.snapshots
                snapshots[cacheKey] = remote
                cached = WidgetSnapshotBundle(
                    schemaVersion: 1,
                    privacyHidden: host.privacyHidden,
                    snapshots: snapshots,
                    nodes: host.nodes
                )
            }
        }
        let lastAttempt = defaults?.object(forKey: key) as? Date

        guard WidgetRefreshPolicy.shouldRefresh(
            privacyHidden: privacyHidden,
            hasNode: node != nil,
            lastAttempt: lastAttempt,
            now: now
        ), let node else {
            return entry(kind: kind, bundle: cached, did: selectedDID, now: now, failure: nil)
        }

        defaults?.set(now, forKey: key)
        let digest = node.authRequired
            ? WidgetKeychain.readDigest(nodeID: node.nodeID)
            : ""
        if node.authRequired && digest == nil {
            return entry(kind: kind, bundle: cached, did: selectedDID, now: now, failure: .unauthorized)
        }
        do {
            let fresh = try await client.fetchSnapshot(
                kind: kind.snapshotKind,
                did: kind == .mijiaDevice ? selectedDID : nil,
                node: node,
                digest: digest ?? ""
            )
            // 等待网络期间 App 可能开启隐私或切换节点。重新读取宿主配置：
            // 已隐私则丢弃响应；节点变化则不写旧节点、不展示到新节点。
            let latestHost = store.loadBundle()
            guard !latestHost.privacyHidden,
                  latestHost.nodes[kind.snapshotKind.rawValue]?.nodeID == node.nodeID else {
                return entry(kind: kind, bundle: latestHost, did: selectedDID, now: now, failure: nil)
            }
            let cacheKey = latestHost.cacheKey(for: kind, did: selectedDID)
            if let hostSnapshot = latestHost.snapshots[cacheKey],
               let hostDate = hostSnapshot.generatedAt,
               let freshDate = fresh.generatedAt,
               freshDate < hostDate {
                // App 在请求期间写入了更新快照；旧响应既不落盘也不展示。
                return entry(kind: kind, bundle: latestHost, did: selectedDID, now: now, failure: nil)
            }
            try? store.saveRemoteSnapshot(fresh, nodeID: node.nodeID, cacheKey: cacheKey)
            var snapshots = latestHost.snapshots
            snapshots[cacheKey] = fresh
            let merged = WidgetSnapshotBundle(
                schemaVersion: 1,
                updatedAt: latestHost.updatedAt,
                privacyHidden: false,
                snapshots: snapshots,
                nodes: latestHost.nodes
            )
            return entry(kind: kind, bundle: merged, did: selectedDID, now: now, failure: nil)
        } catch let error as WidgetNodeError {
            return failedEntry(kind: kind, selectedDID: selectedDID, nodeID: node.nodeID, now: now, error: error)
        } catch {
            return failedEntry(kind: kind, selectedDID: selectedDID, nodeID: node.nodeID, now: now, error: .offline)
        }
    }

    private func failedEntry(
        kind: WidgetKind,
        selectedDID: String?,
        nodeID: String,
        now: Date,
        error: WidgetNodeError
    ) -> SlimeWidgetEntry {
        // 失败回退同样要重新读取宿主配置。等待网络期间开启隐私、切换或删除
        // 节点后，不得继续展示请求前缓存的旧节点/隐私前数据。
        let latestHost = store.loadBundle()
        guard !latestHost.privacyHidden,
              latestHost.nodes[kind.snapshotKind.rawValue]?.nodeID == nodeID else {
            return entry(kind: kind, bundle: latestHost, did: selectedDID, now: now, failure: nil)
        }
        let latest = store.loadMergedBundle()
        if kind == .mijiaDevice,
           let remote = store.loadRemoteSnapshot(
               nodeID: nodeID,
               cacheKey: latestHost.cacheKey(for: kind, did: selectedDID)
           ) {
            var snapshots = latest.snapshots
            snapshots[latestHost.cacheKey(for: kind, did: selectedDID)] = remote
            let merged = WidgetSnapshotBundle(
                schemaVersion: 1,
                updatedAt: latest.updatedAt,
                privacyHidden: false,
                snapshots: snapshots,
                nodes: latest.nodes
            )
            return entry(kind: kind, bundle: merged, did: selectedDID, now: now, failure: error)
        }
        return entry(kind: kind, bundle: latest, did: selectedDID, now: now, failure: error)
    }

    private func entry(
        kind: WidgetKind,
        bundle: WidgetSnapshotBundle,
        did: String?,
        now: Date,
        failure: WidgetNodeError?
    ) -> SlimeWidgetEntry {
        SlimeWidgetEntry(
            date: now,
            model: WidgetTimelineEntry(
                kind: kind,
                bundle: bundle,
                selectedDID: did,
                generatedAt: now,
                failure: failure
            )
        )
    }
}

public struct PowerTimelineProvider: TimelineProvider {
    public typealias Entry = SlimeWidgetEntry
    private let loader = SlimeTimelineProvider()

    public init() {}

    public func placeholder(in context: Context) -> Entry {
        staticEntry(.power)
    }

    public func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let loader = self.loader
        let box = WidgetCompletionBox(value: completion)
        Task { box.value(await loader.entry(kind: .power)) }
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let loader = self.loader
        let box = WidgetCompletionBox(value: completion)
        Task {
            let now = Date()
            let entry = await loader.entry(kind: .power, now: now)
            box.value(Timeline(entries: [entry], policy: .after(WidgetRefreshPolicy.nextRefresh(after: now))))
        }
    }
}

public struct MijiaOverviewTimelineProvider: TimelineProvider {
    public typealias Entry = SlimeWidgetEntry
    private let loader = SlimeTimelineProvider()

    public init() {}

    public func placeholder(in context: Context) -> Entry { staticEntry(.mijiaOverview) }

    public func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let loader = self.loader
        let box = WidgetCompletionBox(value: completion)
        Task { box.value(await loader.entry(kind: .mijiaOverview)) }
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let loader = self.loader
        let box = WidgetCompletionBox(value: completion)
        Task {
            let now = Date()
            let entry = await loader.entry(kind: .mijiaOverview, now: now)
            box.value(Timeline(entries: [entry], policy: .after(WidgetRefreshPolicy.nextRefresh(after: now))))
        }
    }
}

/// 五类书库组件共用同一个 library 快照与刷新策略。
public struct LibraryTimelineProvider: TimelineProvider {
    public typealias Entry = SlimeWidgetEntry
    private let kind: WidgetKind
    private let loader = SlimeTimelineProvider()

    public init(kind: WidgetKind) {
        self.kind = kind
    }

    public func placeholder(in context: Context) -> Entry { staticEntry(kind) }

    public func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let loader = self.loader
        let kind = self.kind
        let box = WidgetCompletionBox(value: completion)
        Task { box.value(await loader.entry(kind: kind)) }
    }

    public func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        let loader = self.loader
        let kind = self.kind
        let box = WidgetCompletionBox(value: completion)
        Task {
            let now = Date()
            let entry = await loader.entry(kind: kind, now: now)
            box.value(Timeline(entries: [entry], policy: .after(WidgetRefreshPolicy.nextRefresh(after: now))))
        }
    }
}

@available(iOS 17.0, macOS 14.0, *)
public struct MijiaDeviceTimelineProvider: AppIntentTimelineProvider {
    public typealias Entry = SlimeWidgetEntry
    public typealias Intent = MijiaDeviceIntent
    private let loader = SlimeTimelineProvider()

    public init() {}

    public func placeholder(in context: Context) -> Entry { staticEntry(.mijiaDevice, did: nil) }

    public func snapshot(for configuration: MijiaDeviceIntent, in context: Context) async -> Entry {
        await loader.entry(kind: .mijiaDevice, selectedDID: configuration.device?.id)
    }

    public func timeline(for configuration: MijiaDeviceIntent, in context: Context) async -> Timeline<Entry> {
        let now = Date()
        let entry = await loader.entry(kind: .mijiaDevice, selectedDID: configuration.device?.id, now: now)
        return Timeline(entries: [entry], policy: .after(WidgetRefreshPolicy.nextRefresh(after: now)))
    }
}

private func staticEntry(_ kind: WidgetKind, did: String? = nil) -> SlimeWidgetEntry {
    SlimeWidgetEntry(
        date: Date(),
        model: WidgetTimelineEntry(
            kind: kind,
            bundle: WidgetSnapshotBundle(),
            selectedDID: did
        )
    )
}
