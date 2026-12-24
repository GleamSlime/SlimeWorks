import XCTest
@testable import WidgetCore
@testable import SlimeWidgetExtension

final class WidgetCoreTests: XCTestCase {
    private let sampleJSON = """
    {
      "schema_version": 1,
      "updated_at": 1765432100,
      "privacy_hidden": false,
      "snapshots": {
        "power": {
          "schema_version": 1, "kind": "power", "generated_at": 1765432000,
          "state": "ok",
          "data": {
            "meter_name": "总表", "current_yuan": 88.6, "current_kwh": 123.4,
            "day_consumption_kwh": 12.34, "day_cost_yuan": 6.78, "days_left": 13.1,
            "buckets": [{"label": "10时", "timestamp": 1765420000, "consumption_kwh": 1.2}]
          }
        },
        "mijia": {
          "schema_version": 1, "kind": "mijia", "generated_at": 1765432000,
          "state": "ok",
          "data": {
            "scope": "all", "logged_in": true, "supported_device_count": 2,
            "current_power_w": 1234.5, "today_kwh": 5.6, "today_on_seconds": 7200,
            "devices": [
              {"did": "plug/42 中", "name": "卧室 & 插座", "model": "plug", "supported": true,
               "current_power_w": 123.4, "today_kwh": 2.3, "today_on_seconds": 3600, "has_sample": true},
              {"did": "offline", "name": "离线设备", "supported": true, "today_kwh": null}
            ],
            "trend": [{"label": "10时", "timestamp": 1765420000, "avg_power": 100.0}]
          }
        }
      }
    }
    """.data(using: .utf8)!

    func testDecodeCompleteAndMissingNullFields() throws {
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: sampleJSON)
        XCTAssertEqual(bundle.schemaVersion, 1)
        XCTAssertEqual(bundle.snapshot(for: .power)?.data.dayConsumptionKWH, 12.34)
        XCTAssertEqual(bundle.snapshot(for: .power)?.data.buckets.first?.consumptionKWH, 1.2)
        let mijia = try XCTUnwrap(bundle.snapshot(for: .mijia))
        XCTAssertEqual(mijia.data.devices.count, 2)
        XCTAssertNil(mijia.data.devices[1].currentPowerW)
        XCTAssertNil(mijia.data.devices[1].todayKWH)
        XCTAssertEqual(mijia.data.trend.first?.avgPower, 100)

        let partial = #"{"schema_version":1,"snapshots":{"power":{"kind":"power","state":"no_data","data":{}}}}"#.data(using: .utf8)!
        let decoded = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: partial)
        XCTAssertEqual(decoded.snapshot(for: .power)?.status, .noData)
        XCTAssertTrue(decoded.snapshot(for: .power)?.data.buckets.isEmpty == true)
    }

    func testBadCacheReturnsEmptyBundle() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = WidgetSnapshotStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{not json".utf8).write(to: store.snapshotsURL)
        let bundle = store.loadBundle()
        XCTAssertTrue(bundle.snapshots.isEmpty)
        XCTAssertEqual(bundle.schemaVersion, 1)
        try? FileManager.default.removeItem(at: directory)
    }

    func testHostRawJSONWriteRejectsInvalidSnapshot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let store = WidgetSnapshotStore(directory: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let raw = #"{"schema_version":1,"updated_at":1,"privacy_hidden":true,"snapshots":{}}"#.data(using: .utf8)!
        try store.saveRawSnapshotData(raw)
        XCTAssertTrue(store.loadBundle().privacyHidden)
        XCTAssertThrowsError(try store.saveRawSnapshotData(Data("{bad".utf8)))
        XCTAssertTrue(store.loadBundle().privacyHidden)
        try? FileManager.default.removeItem(at: directory)
    }

    func testPrivacyRedactsAndBlocksRefresh() {
        let bundle = try! JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: sampleJSON)
        let now = Date(timeIntervalSince1970: 1765432100)
        XCTAssertTrue(WidgetRefreshPolicy.shouldRefresh(privacyHidden: bundle.privacyHidden, hasNode: true, lastAttempt: nil, now: now))
        let privateBundle = WidgetSnapshotBundle(schemaVersion: 1, updatedAt: now, privacyHidden: true, snapshots: bundle.snapshots)
        let entry = WidgetTimelineEntry(kind: .mijiaOverview, bundle: privateBundle, selectedDID: nil)
        XCTAssertTrue(entry.isPrivacyHidden)
        XCTAssertTrue(entry.snapshot.data.devices.isEmpty)
        XCTAssertTrue(entry.snapshot.data.trend.isEmpty)
        XCTAssertNil(entry.snapshot.data.currentPowerW)
        let encoded = String(data: try! JSONEncoder().encode(entry.snapshot), encoding: .utf8)!
        XCTAssertFalse(encoded.contains("卧室"))
        XCTAssertFalse(encoded.contains("plug/42"))
        XCTAssertFalse(encoded.contains("1234.5"))
        let privateDevice = WidgetTimelineEntry(kind: .mijiaDevice, bundle: privateBundle, selectedDID: "plug/42 中")
        XCTAssertFalse(privateDevice.deepLink.absoluteString.contains("did="))
        XCTAssertFalse(WidgetRefreshPolicy.shouldRefresh(privacyHidden: true, hasNode: true, lastAttempt: nil, now: now))
        XCTAssertFalse(WidgetRefreshPolicy.shouldRefresh(privacyHidden: false, hasNode: true, lastAttempt: now.addingTimeInterval(-120), now: now))
        XCTAssertTrue(WidgetRefreshPolicy.shouldRefresh(privacyHidden: false, hasNode: true, lastAttempt: now.addingTimeInterval(-301), now: now))
        XCTAssertEqual(WidgetRefreshPolicy.minimumInterval, 5 * 60)
    }

    func testDeviceSelectionAndMissingDID() throws {
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: sampleJSON)
        let selected = WidgetTimelineEntry(kind: .mijiaDevice, bundle: bundle, selectedDID: "plug/42 中")
        XCTAssertEqual(selected.device?.name, "卧室 & 插座")
        XCTAssertEqual(selected.trend.count, 1)
        let missing = WidgetTimelineEntry(kind: .mijiaDevice, bundle: bundle, selectedDID: "removed")
        XCTAssertTrue(missing.isDeviceUnavailable)
        XCTAssertNil(missing.device)
        XCTAssertTrue(missing.trend.isEmpty)
    }

    func testFormattingDoesNotTurnMissingIntoZero() {
        XCTAssertEqual(WidgetFormat.power(nil), "—")
        XCTAssertEqual(WidgetFormat.power(0), "0 W")
        XCTAssertEqual(WidgetFormat.power(12_345), "12.3 kW")
        XCTAssertEqual(WidgetFormat.energy(nil), "—")
        XCTAssertEqual(WidgetFormat.energy(5.678), "5.68 kWh")
        XCTAssertEqual(WidgetFormat.currency(8.8), "¥8.80")
        XCTAssertEqual(WidgetFormat.daysLeft(nil), "—")
        XCTAssertEqual(WidgetFormat.duration(7200), "2小时")
        XCTAssertEqual(WidgetFormat.deviceHours(5400), "1.5 设备时")
    }

    func testDeviceDeepLinkQueryEncoding() throws {
        let prefix = "\(WidgetDeepLink.scheme)://widget"
        let url = try XCTUnwrap(WidgetDeepLink.device(did: "plug/42 中&#?%").url)
        XCTAssertEqual(url.absoluteString, "\(prefix)/mijia/device?did=plug%2F42%20%E4%B8%AD%26%23%3F%25")
        XCTAssertEqual(WidgetDeepLink.power.absoluteString, "\(prefix)/power")
        XCTAssertEqual(WidgetDeepLink.mijiaOverview.absoluteString, "\(prefix)/mijia/overview")
        #if os(macOS)
        XCTAssertEqual(WidgetDeepLink.scheme, "slimeworks-macos")
        #else
        XCTAssertEqual(WidgetDeepLink.scheme, "slimeworks")
        #endif
    }

    func testNodeURLsMatchDartCandidatesAndRequestContract() throws {
        let node = WidgetNodeConfig(nodeID: "n1", name: "节点", baseURL: "192.168.1.5", candidateBaseURLs: [], isLocal: true)
        XCTAssertEqual(node.callURLs.map(\.absoluteString), [
            "http://192.168.1.5/node/call",
            "http://192.168.1.5:17888/node/call",
        ])
        let request = try WidgetNodeClient.makeRequest(kind: .mijia, did: "a b", node: node, digest: "secret-digest")
        XCTAssertEqual(request.url?.absoluteString, "http://192.168.1.5/node/call")
        XCTAssertEqual(request.timeoutInterval, 10)
        XCTAssertEqual(request.value(forHTTPHeaderField: "X-SW-Auth"), "secret-digest")
        let body = try XCTUnwrap(request.httpBody)
        let object = try JSONSerialization.jsonObject(with: body) as? [String: Any]
        XCTAssertEqual(object?["action"] as? String, "widget_get_snapshot")
        let params = object?["params"] as? [String: Any]
        XCTAssertEqual(params?["kind"] as? String, "mijia")
        XCTAssertEqual(params?["did"] as? String, "a b")
    }

    func testHTTPErrorClassificationAndSnapshotEnvelope() throws {
        XCTAssertEqual(WidgetNodeError.classify(status: 401, body: Data()), .unauthorized)
        XCTAssertEqual(WidgetNodeError.classify(status: 404, body: Data()), .unsupported)
        let unsupported = Data(#"{"success":false,"error":"unsupported action widget_get_snapshot"}"#.utf8)
        XCTAssertEqual(WidgetNodeError.classify(status: 200, body: unsupported), .unsupported)
        let chineseUnsupported = Data(#"{"success":false,"error":"不支持的动作：widget_get_snapshot"}"#.utf8)
        XCTAssertEqual(WidgetNodeError.classify(status: 200, body: chineseUnsupported), .unsupported)
        let unknown = Data(#"{"success":false,"error":"数据库损坏"}"#.utf8)
        XCTAssertNotEqual(WidgetNodeError.classify(status: 200, body: unknown), .unsupported)
        let offline = URLError(.notConnectedToInternet)
        XCTAssertEqual(WidgetNodeError.classify(transport: offline), .offline)
    }

    func testNodeResponseEnvelopes() throws {
        let nested = Data(#"{"success":true,"data":{"snapshot":{"schema_version":1,"kind":"power","state":"ok","data":{"current_yuan":12}}}}"#.utf8)
        let decoded = try WidgetNodeClient.decodeResponse(data: nested, expectedKind: .power)
        XCTAssertEqual(decoded.data.currentYuan, 12)
        let flat = Data(#"{"success":true,"data":{"current_power_w":42}}"#.utf8)
        let flatDecoded = try WidgetNodeClient.decodeResponse(data: flat, expectedKind: .mijia)
        XCTAssertEqual(flatDecoded.status, .ok)
        XCTAssertEqual(flatDecoded.kind, .mijia)
        XCTAssertEqual(flatDecoded.data.currentPowerW, 42)
    }

    func testPerKindNodesAndPerDeviceCachesDoNotOverwrite() throws {
        let json = #"{"schema_version":1,"privacy_hidden":false,"nodes":{"power":{"id":"local","base_url":"http://127.0.0.1:17888","auth_required":true},"mijia":{"id":"node-b","base_url":"https://b.example","auth_required":true}},"snapshots":{"power":{"kind":"power","state":"ok","data":{}},"mijia":{"kind":"mijia","state":"ok","data":{}}}}"#.data(using: .utf8)!
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: json)
        XCTAssertEqual(bundle.nodes["power"]?.nodeID, "local")
        XCTAssertEqual(bundle.nodes["mijia"]?.nodeID, "node-b")
        let first = WidgetSnapshot(kind: .mijia, status: .ok, data: WidgetSnapshotData(todayKWH: 1.5))
        let second = WidgetSnapshot(kind: .mijia, status: .ok, data: WidgetSnapshotData(todayKWH: 9.9))
        var snapshots = bundle.snapshots
        snapshots[bundle.cacheKey(for: .mijiaDevice, did: "a")] = first
        snapshots[bundle.cacheKey(for: .mijiaDevice, did: "b")] = second
        let merged = WidgetSnapshotBundle(schemaVersion: 1, privacyHidden: false, snapshots: snapshots, nodes: bundle.nodes)
        XCTAssertEqual(merged.snapshot(for: .mijiaDevice, did: "a")?.data.todayKWH, 1.5)
        XCTAssertEqual(merged.snapshot(for: .mijiaDevice, did: "b")?.data.todayKWH, 9.9)
        XCTAssertEqual(bundle.snapshot(for: .mijia)?.status, .ok)
    }

    func testAppIntentDeviceCatalogUsesSupportedDirectoryAndPrivacy() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-intent-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WidgetSnapshotStore(appGroup: "test.group", directory: directory)
        let json = #"{"schema_version":1,"kind":"mijia","state":"ok","data":{"devices":[{"did":"a","name":"客厅","supported":true},{"did":"old","name":"已删除","supported":false}]}}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: json)
        let bundle = WidgetSnapshotBundle(schemaVersion: 1, snapshots: [.mijia: snapshot])
        try store.saveBundle(bundle)
        // EntityQuery 与渲染共用 selectableMijiaDevices，避免目录规则复制。
        let devices = bundle.selectableMijiaDevices()
        XCTAssertEqual(devices.map(\.did), ["a"])
        XCTAssertEqual(devices.first?.displayName, "客厅")
        let renamed = WidgetMijiaDevice(
            did: "a", name: "新名字", model: nil, supported: true,
            currentPowerW: nil, todayKWH: nil, todayOnSeconds: nil
        )
        XCTAssertEqual(renamed.id, "a")
        XCTAssertEqual(renamed.displayName, "新名字")
        let privateBundle = WidgetSnapshotBundle(privacyHidden: true, snapshots: [.mijia: snapshot])
        XCTAssertTrue(privateBundle.privacyHidden(for: .mijia))
        XCTAssertTrue(privateBundle.selectableMijiaDevices().isEmpty)
        XCTAssertTrue(bundle.selectableMijiaDevices(privacyHidden: true).isEmpty)
    }

    func testTopDevicesUseRustOrderingWhenProvided() throws {
        let json = #"{"schema_version":1,"kind":"mijia","state":"ok","data":{"devices":[{"did":"a","name":"A","supported":true,"today_kwh":9},{"did":"b","name":"B","supported":true,"today_kwh":1}],"top_devices":[{"did":"b","name":"B","supported":true,"today_kwh":1}]}}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: json)
        XCTAssertEqual(snapshot.data.topDevicesByTodayEnergy().map(\.did), ["b"])
    }

    func testMijiaTrendDecodesExistingAvgPowerContract() throws {
        let json = #"{"schema_version":1,"kind":"mijia","state":"ok","data":{"trend":[{"timestamp":1765429200,"avg_power":123.4,"max_power":200,"energy_kwh":0.8}]}}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: json)
        XCTAssertEqual(snapshot.data.trend.first?.averagePowerW, 123.4)
        XCTAssertEqual(snapshot.data.trend.first?.maxPowerW, 200)
    }

    func testPowerNaturalDateUsesExplicitEpoch() throws {
        let json = #"{"schema_version":1,"kind":"power","state":"ok","data":{"last_update":"2026-12-11 10:00:00","last_update_epoch":1765429200}}"#.data(using: .utf8)!
        let snapshot = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: json)
        XCTAssertEqual(snapshot.data.lastUpdate, Date(timeIntervalSince1970: 1765429200))
    }

    func testUnauthenticatedRequestOmitsAuthHeader() throws {
        let node = WidgetNodeConfig(nodeID: "open", baseURL: "http://192.168.1.10", authRequired: false)
        let request = try WidgetNodeClient.makeRequest(kind: .power, did: nil, node: node, digest: "")
        XCTAssertNil(request.value(forHTTPHeaderField: "X-SW-Auth"))
    }

    func testUnsupportedSchemaAndBadResponseDoNotRenderAsValidData() throws {
        let futureBundle = #"{"schema_version":99,"snapshots":{"power":{"schema_version":1,"kind":"power","state":"ok","data":{"current_yuan":88}}}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: futureBundle))
        let futureSnapshot = #"{"schema_version":99,"kind":"power","state":"ok","data":{"current_yuan":88}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: futureSnapshot))
        XCTAssertThrowsError(try WidgetNodeClient.decodeResponse(data: futureSnapshot, expectedKind: .power))
        let badJSON = Data("not json".utf8)
        XCTAssertThrowsError(try WidgetNodeClient.decodeResponse(data: badJSON, expectedKind: .power))
        let wrongKind = #"{"success":true,"data":{"kind":"mijia","state":"ok","data":{}}}"#.data(using: .utf8)!
        XCTAssertThrowsError(try WidgetNodeClient.decodeResponse(data: wrongKind, expectedKind: .power))
    }

    func testHTTPStatusAndTransportClassificationCoversWidgetFailures() {
        XCTAssertEqual(WidgetNodeError.classify(status: 500, body: Data()), .server)
        XCTAssertEqual(WidgetNodeError.classify(status: 429, body: Data()), .invalidResponse)
        let timeout = NSError(domain: NSURLErrorDomain, code: NSURLErrorTimedOut)
        XCTAssertEqual(WidgetNodeError.classify(transport: timeout), .timeout)
        let offline = NSError(domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet)
        XCTAssertEqual(WidgetNodeError.classify(transport: offline), .offline)
    }

    func testResponseSizeLimit() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WidgetStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer { session.invalidateAndCancel() }
        let client = WidgetNodeClient(session: session, maxResponseBytes: 64)
        WidgetStubURLProtocol.handler = { _ in
            let response = HTTPURLResponse(
                url: URL(string: "http://192.168.1.10/node/call")!,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(repeating: 120, count: 128))
        }
        let node = WidgetNodeConfig(nodeID: "n1", baseURL: "http://192.168.1.10", authRequired: false)
        do {
            _ = try await client.fetchSnapshot(kind: .power, node: node, digest: "")
            XCTFail("超大响应必须拒绝")
        } catch let error as WidgetNodeError {
            XCTAssertEqual(error, .invalidResponse)
        }
        WidgetStubURLProtocol.handler = nil
    }

    @MainActor
    func testFailedRefreshRechecksPrivacyBeforeShowingCachedData() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-race-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let suiteName = "widget-race-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let store = WidgetSnapshotStore(
            appGroup: suiteName,
            directory: directory,
            refreshDefaults: defaults
        )
        let node = WidgetNodeConfig(
            nodeID: "n1", baseURL: "http://192.168.1.10", authRequired: false
        )
        let old = WidgetSnapshot(
            kind: .power,
            status: .ok,
            data: WidgetSnapshotData(currentYuan: 88)
        )
        try store.saveBundle(WidgetSnapshotBundle(
            privacyHidden: false,
            snapshots: [.power: old],
            nodes: ["power": node]
        ))

        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [WidgetStubURLProtocol.self]
        let session = URLSession(configuration: configuration)
        defer {
            session.invalidateAndCancel()
            WidgetStubURLProtocol.handler = nil
            defaults.removePersistentDomain(forName: suiteName)
        }
        let client = WidgetNodeClient(session: session)
        let provider = SlimeTimelineProvider(store: store, client: client)
        WidgetStubURLProtocol.handler = { _ in
            // 模拟请求期间用户开启隐私；旧缓存仍在磁盘，但失败回退不得使用。
            try store.saveBundle(WidgetSnapshotBundle(
                privacyHidden: true,
                snapshots: [.power: old],
                nodes: ["power": node]
            ))
            throw URLError(.notConnectedToInternet)
        }

        let entry = await provider.entry(
            kind: .power,
            now: Date(timeIntervalSince1970: 20_000)
        )
        XCTAssertTrue(entry.model.isPrivacyHidden)
        XCTAssertNil(entry.model.snapshot.data.currentYuan)
    }

    func testHTTP200ChineseUnsupportedActionIsClassifiedAsUnsupported() throws {
        let data = Data(#"{"success":false,"error":"不支持的动作：widget_get_snapshot"}"#.utf8)
        XCTAssertThrowsError(try WidgetNodeClient.decodeResponse(data: data, expectedKind: .power)) { error in
            XCTAssertEqual(error as? WidgetNodeError, .unsupported)
        }
    }

    func testRemoteSnapshotCannotOverridePrivacyOrAnotherNode() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("widget-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = WidgetSnapshotStore(appGroup: "test.group", directory: directory)
        let oldNode = WidgetNodeConfig(nodeID: "old", baseURL: "https://old.example", authRequired: true)
        let newNode = WidgetNodeConfig(nodeID: "new", baseURL: "https://new.example", authRequired: true)
        let oldSnapshot = WidgetSnapshot(kind: .mijia, status: .ok)
        let key = WidgetSnapshotKind(rawValue: "mijia.device.did/1")
        try store.saveRemoteSnapshot(oldSnapshot, nodeID: "old", cacheKey: key)
        try store.saveBundle(WidgetSnapshotBundle(nodes: ["mijia": newNode]))
        XCTAssertNil(store.remoteSnapshot(for: .mijiaDevice, did: "did/1", nodeID: "old"))
        XCTAssertNotNil(store.loadRemoteSnapshot(nodeID: "old", cacheKey: key))

        try store.saveBundle(WidgetSnapshotBundle(privacyHidden: true, nodes: ["mijia": newNode]))
        XCTAssertNil(store.remoteSnapshot(for: .mijiaDevice, did: "did/1", nodeID: "new"))
        XCTAssertTrue(store.loadMergedBundle().snapshots.isEmpty)
        store.clear()
        XCTAssertNil(store.loadRemoteSnapshot(nodeID: "old", cacheKey: key))
    }

    func testInsecureHTTPOnlyAllowsExplicitLocalAddresses() {
        XCTAssertTrue(WidgetNodeConfig.isLanOrLoopbackHost("127.0.0.1"))
        XCTAssertTrue(WidgetNodeConfig.isLanOrLoopbackHost("192.168.1.20"))
        XCTAssertTrue(WidgetNodeConfig.isLanOrLoopbackHost("10.0.0.2"))
        XCTAssertTrue(WidgetNodeConfig.isLanOrLoopbackHost("172.16.4.8"))
        XCTAssertTrue(WidgetNodeConfig.isLanOrLoopbackHost("::1"))
        XCTAssertFalse(WidgetNodeConfig.isLanOrLoopbackHost("172.32.0.1"))
        XCTAssertFalse(WidgetNodeConfig.isLanOrLoopbackHost("8.8.8.8"))
        XCTAssertFalse(WidgetNodeConfig.isLanOrLoopbackHost("node.example.com"))
        let node = WidgetNodeConfig(
            nodeID: "n1",
            baseURL: "http://node.example.com",
            candidateBaseURLs: ["http://8.8.8.8", "https://node.example.com"],
            authRequired: true
        )
        let urls = node.callURLs
        XCTAssertEqual(urls.count, 2, "HTTPS 默认地址与显式 17888 端口是同一节点的两个候选")
        XCTAssertTrue(urls.allSatisfy { $0.scheme == "https" })
    }

    func testCurrentPowerRejectsStaleDeviceSample() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let fresh = WidgetMijiaDevice(
            did: "fresh", name: "新鲜", model: nil, supported: true,
            currentPowerW: 60, todayKWH: 1, todayOnSeconds: 60,
            lastSampleAt: now.addingTimeInterval(-60)
        )
        let stale = WidgetMijiaDevice(
            did: "stale", name: "过期", model: nil, supported: true,
            currentPowerW: 440, todayKWH: 2, todayOnSeconds: 60,
            lastSampleAt: now.addingTimeInterval(-10 * 3_600)
        )
        let data = WidgetSnapshotData(
            currentPowerW: 500,
            lastSampleAt: now.addingTimeInterval(-60),
            devices: [fresh, stale]
        )
        let snapshot = WidgetSnapshot(kind: .mijia, generatedAt: now, data: data)
        let bundle = WidgetSnapshotBundle(schemaVersion: 1, snapshots: [.mijia: snapshot])
        let entry = WidgetTimelineEntry(kind: .mijiaOverview, bundle: bundle, generatedAt: now)

        XCTAssertEqual(entry.currentPowerW(at: now), 60)
        XCTAssertTrue(entry.hasStalePowerDevices(at: now))
        XCTAssertEqual(entry.devicePowerLabel(fresh, at: now), "60 W")
        XCTAssertEqual(entry.devicePowerLabel(stale, at: now), "采样已过期")
    }

    func testLegacyNodeWithoutPowerFlagsStillRejectsOldPower() {
        let now = Date(timeIntervalSince1970: 100_000)
        let device = WidgetMijiaDevice(
            did: "legacy", name: "旧节点", model: nil, supported: true,
            currentPowerW: 500, todayKWH: 1, todayOnSeconds: 60,
            hasSample: true, lastSampleAt: now.addingTimeInterval(-10 * 3_600)
        )
        let data = WidgetSnapshotData(currentPowerW: 500, devices: [device])
        let snapshot = WidgetSnapshot(kind: .mijia, generatedAt: now, data: data)
        let bundle = WidgetSnapshotBundle(schemaVersion: 1, snapshots: [.mijia: snapshot])
        let entry = WidgetTimelineEntry(kind: .mijiaOverview, bundle: bundle, generatedAt: now)

        XCTAssertNil(entry.currentPowerW(at: now))
        XCTAssertFalse(entry.isCurrentPowerComplete(at: now))
    }

    func testCachedFreshResponseBecomesStaleAsTimePasses() {
        let generatedAt = Date(timeIntervalSince1970: 100_000)
        let viewingTime = generatedAt.addingTimeInterval(10 * 3_600)
        let device = WidgetMijiaDevice(
            did: "cached", name: "缓存设备", model: nil, supported: true,
            currentPowerW: 500, powerStale: false,
            todayKWH: 1, todayOnSeconds: 60,
            hasSample: true, lastSampleAt: generatedAt.addingTimeInterval(-60)
        )
        let data = WidgetSnapshotData(
            currentPowerW: 500,
            currentPowerComplete: true,
            stalePowerDeviceCount: 0,
            devices: [device]
        )
        let snapshot = WidgetSnapshot(kind: .mijia, generatedAt: generatedAt, data: data)
        let bundle = WidgetSnapshotBundle(schemaVersion: 1, snapshots: [.mijia: snapshot])
        let entry = WidgetTimelineEntry(kind: .mijiaOverview, bundle: bundle, generatedAt: viewingTime)

        XCTAssertTrue(entry.isPowerStale(device, at: viewingTime))
        XCTAssertNil(entry.currentPowerW(at: viewingTime))
        XCTAssertTrue(entry.hasStalePowerDevices(at: viewingTime))
        XCTAssertFalse(entry.isCurrentPowerComplete(at: viewingTime))
    }

    func testSelectedDevicePrefersCompleteRowOverSummary() throws {
        let now = Date(timeIntervalSince1970: 10_000)
        let json = """
        {
          "schema_version": 1,
          "kind": "mijia",
          "state": "ok",
          "data": {
            "scope": "device",
            "current_power_w": null,
            "today_kwh": 1.2,
            "last_sample_at": 1000,
            "devices": [{
              "did": "plug-1", "name": "插座", "supported": true,
              "current_power_w": null, "last_power_w": 500,
              "power_stale": true, "today_kwh": 1.2,
              "has_sample": true, "last_sample_at": 1000
            }],
            "selected_device": {"did": "plug-1", "name": "插座"}
          }
        }
        """
        let snapshot = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshot.self, from: Data(json.utf8))
        let bundle = WidgetSnapshotBundle(schemaVersion: 1, snapshots: [.mijia: snapshot])
        let entry = WidgetTimelineEntry(
            kind: .mijiaDevice,
            bundle: bundle,
            selectedDID: "plug-1",
            generatedAt: now
        )

        XCTAssertEqual(entry.device?.lastPowerW, 500)
        XCTAssertEqual(entry.devicePowerLabel(entry.device!, at: now), "采样已过期")
        XCTAssertNil(entry.currentPowerW(at: now))
    }

    func testStaleDataUsesExplicitThreshold() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertFalse(WidgetFormat.isDataPossiblyStale(Date(timeIntervalSince1970: 9_000), now: now))
        XCTAssertTrue(WidgetFormat.isDataPossiblyStale(Date(timeIntervalSince1970: 7_000), now: now))
    }

    func testKeychainHostAPIUsesDigestOnly() {
        XCTAssertEqual(WidgetKeychain.service, "com.gleamslime.works.widgets")
        XCTAssertEqual(WidgetKeychain.defaultAccessGroup, "768STVFH48.com.gleamslime.works.shared")
        XCTAssertNotNil(WidgetKeychain.sha256Hex(" auth-code "))
        XCTAssertEqual(WidgetKeychain.sha256Hex("auth-code"), WidgetKeychain.sha256Hex(" auth-code "))
    }
}

private final class WidgetStubURLProtocol: URLProtocol {
    nonisolated(unsafe) static var handler: ((URLRequest) throws -> (HTTPURLResponse, Data))?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {}
}
