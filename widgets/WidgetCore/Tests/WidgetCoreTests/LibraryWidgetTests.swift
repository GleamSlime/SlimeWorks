import XCTest
@testable import WidgetCore
@testable import SlimeWidgetExtension

final class LibraryWidgetTests: XCTestCase {
    private let libraryBundleJSON = """
    {
      "schema_version": 1,
      "updated_at": 1765432200,
      "privacy_hidden": false,
      "snapshots": {
        "library": {
          "schema_version": 1,
          "kind": "library",
          "generated_at": 1765432200,
          "state": "ok",
          "data": {
            "library": {
              "count": 12,
              "favorites": [
                {"id": "b1", "title": "星海旅人", "author": "作者甲", "format": "txt",
                 "progress": 0.42, "last_read_at": 1765432100, "added_at": 1765000000,
                 "reading_seconds": 3600, "is_favorite": true}
              ],
              "longest_reading": [
                {"id": "b2", "title": "长读者", "progress": 0.8, "reading_seconds": 7200}
              ],
              "recent_reading": [
                {"id": "b3", "title": "最近读", "progress": 0.3, "last_read_at": 1765432000}
              ],
              "continue_reading": [
                {"id": "b4", "title": "继续读", "progress": 0.5, "last_read_at": 1765432000}
              ],
              "recent_imports": [
                {"id": "b5", "title": "刚导入", "progress": 0, "added_at": 1765432000}
              ]
            }
          }
        }
      }
    }
    """.data(using: .utf8)!

    func testLibrarySnapshotDecodesAllCategories() throws {
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: libraryBundleJSON)
        let snapshot = try XCTUnwrap(bundle.snapshot(for: .library))
        XCTAssertEqual(snapshot.status, .ok)
        XCTAssertEqual(snapshot.data.library.count, 12)
        let favorite = try XCTUnwrap(snapshot.data.library.favorites.first)
        XCTAssertEqual(favorite.title, "星海旅人")
        XCTAssertEqual(favorite.author, "作者甲")
        XCTAssertEqual(favorite.progress, 0.42, accuracy: 0.0001)
        XCTAssertEqual(favorite.readingSeconds, 3600)
        XCTAssertTrue(favorite.isFavorite)
        XCTAssertNotNil(favorite.lastReadAt)
        XCTAssertEqual(snapshot.data.library.longestReading.first?.title, "长读者")
        XCTAssertEqual(snapshot.data.library.recentReading.first?.title, "最近读")
        XCTAssertEqual(snapshot.data.library.continueReading.first?.title, "继续读")
        XCTAssertEqual(snapshot.data.library.recentImports.first?.title, "刚导入")

        for category in LibraryWidgetCategory.allCases {
            XCTAssertEqual(category.widgetKind.libraryCategory, category)
            XCTAssertEqual(category.widgetKind.snapshotKind, .library)
            XCTAssertEqual(snapshot.data.library.books(for: category).count, 1)
        }
        XCTAssertEqual(
            WidgetKind.allCases.filter { $0.snapshotKind == .library }.count,
            5
        )
    }

    func testPrivacyRedactionRemovesLibraryBooks() throws {
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: libraryBundleJSON)
        let redacted = bundle.redacted()
        let library = redacted.snapshot(for: .library)
        XCTAssertTrue(redacted.privacyHidden(for: .library))
        XCTAssertTrue(library?.data.library.favorites.isEmpty == true)
        XCTAssertEqual(library?.data.library.count, 0)
        let encoded = try JSONEncoder.widgetSnapshots.encode(redacted)
        let text = String(decoding: encoded, as: UTF8.self)
        XCTAssertFalse(text.contains("星海旅人"))
        XCTAssertFalse(text.contains("作者甲"))
    }

    func testLibraryDeepLinksUseWhitelistedSections() {
        for category in LibraryWidgetCategory.allCases {
            let entry = WidgetTimelineEntry(
                kind: category.widgetKind,
                bundle: WidgetSnapshotBundle(),
                generatedAt: Date(timeIntervalSince1970: 100)
            )
            XCTAssertEqual(
                entry.deepLink.absoluteString,
                "\(WidgetDeepLink.scheme)://widget/library/\(category.rawValue)"
            )
        }
        XCTAssertEqual(LibraryWidgetCategory.continueReading.rawValue, "continue")
        XCTAssertEqual(LibraryWidgetCategory.recentImports.rawValue, "imports")
    }

    func testLibraryEmptyStateUsesNoDataStatus() throws {
        let json = #"{"schema_version":1,"snapshots":{"library":{"kind":"library","state":"no_data","data":{"library":{"count":0}}}}}"#.data(using: .utf8)!
        let bundle = try JSONDecoder.widgetSnapshots.decode(WidgetSnapshotBundle.self, from: json)
        let snapshot = try XCTUnwrap(bundle.snapshot(for: .library))
        XCTAssertEqual(snapshot.status, .noData)
        XCTAssertTrue(snapshot.data.library.isEmpty)
    }
}
