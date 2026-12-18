import Foundation

/// 书库系统组件五类分类，snapshotKey 与 Rust/Dart 保持一一对应。
public enum LibraryWidgetCategory: String, CaseIterable, Sendable {
    case favorites
    case longest
    case recent
    case continueReading = "continue"
    case recentImports = "imports"

    public var snapshotKey: String {
        switch self {
        case .favorites: return "favorites"
        case .longest: return "longest_reading"
        case .recent: return "recent_reading"
        case .continueReading: return "continue_reading"
        case .recentImports: return "recent_imports"
        }
    }

    public var title: String {
        switch self {
        case .favorites: return "我的收藏"
        case .longest: return "阅读时间最长"
        case .recent: return "最近阅读"
        case .continueReading: return "继续阅读"
        case .recentImports: return "最近导入"
        }
    }

    public var symbolName: String {
        switch self {
        case .favorites: return "star.fill"
        case .longest: return "clock.fill"
        case .recent: return "clock.arrow.circlepath"
        case .continueReading: return "book.fill"
        case .recentImports: return "tray.and.arrow.down.fill"
        }
    }

    public var emptyMessage: String {
        switch self {
        case .favorites: return "还没有收藏的书籍。"
        case .longest: return "开始阅读后会按累计时长排名。"
        case .recent: return "还没有阅读记录，打开一本书开始阅读吧。"
        case .continueReading: return "没有读到一半的书籍。"
        case .recentImports: return "还没有导入记录，打开 App 导入书籍。"
        }
    }

    public var widgetKind: WidgetKind {
        switch self {
        case .favorites: return .libraryFavorites
        case .longest: return .libraryLongest
        case .recent: return .libraryRecent
        case .continueReading: return .libraryContinue
        case .recentImports: return .libraryRecentImports
        }
    }

    public static func category(for kind: WidgetKind) -> LibraryWidgetCategory? {
        switch kind {
        case .libraryFavorites: return .favorites
        case .libraryLongest: return .longest
        case .libraryRecent: return .recent
        case .libraryContinue: return .continueReading
        case .libraryRecentImports: return .recentImports
        default: return nil
        }
    }
}

/// 单本书的轻量摘要；原生组件不展示文件路径与封面对应关系。
public struct WidgetLibraryBook: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let author: String?
    public let format: String?
    public let progress: Double
    public let lastReadAt: Date?
    public let addedAt: Date?
    public let readingSeconds: Double?
    public let isFavorite: Bool

    enum CodingKeys: String, CodingKey {
        case id, title, author, format, progress
        case lastReadAt = "last_read_at"
        case addedAt = "added_at"
        case readingSeconds = "reading_seconds"
        case isFavorite = "is_favorite"
    }

    public init(
        id: String,
        title: String,
        author: String? = nil,
        format: String? = nil,
        progress: Double = 0,
        lastReadAt: Date? = nil,
        addedAt: Date? = nil,
        readingSeconds: Double? = nil,
        isFavorite: Bool = false
    ) {
        self.id = id
        self.title = title
        self.author = author
        self.format = format
        self.progress = progress
        self.lastReadAt = lastReadAt
        self.addedAt = addedAt
        self.readingSeconds = readingSeconds
        self.isFavorite = isFavorite
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.lenientString(.id) ?? ""
        title = c.lenientString(.title) ?? ""
        author = c.lenientString(.author)
        format = c.lenientString(.format)
        progress = min(max(c.lenientDouble(.progress) ?? 0, 0), 1)
        lastReadAt = c.lenientDate(.lastReadAt)
        addedAt = c.lenientDate(.addedAt)
        readingSeconds = c.lenientDouble(.readingSeconds)
        isFavorite = c.lenientBool(.isFavorite) ?? false
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(title, forKey: .title)
        try c.encodeIfPresent(author, forKey: .author)
        try c.encodeIfPresent(format, forKey: .format)
        try c.encode(progress, forKey: .progress)
        try c.encodeIfPresent(lastReadAt?.timeIntervalSince1970, forKey: .lastReadAt)
        try c.encodeIfPresent(addedAt?.timeIntervalSince1970, forKey: .addedAt)
        try c.encodeIfPresent(readingSeconds, forKey: .readingSeconds)
        try c.encode(isFavorite, forKey: .isFavorite)
    }
}

public extension WidgetKind {
    var libraryCategory: LibraryWidgetCategory? {
        LibraryWidgetCategory.category(for: self)
    }

    var displayName: String {
        switch self {
        case .power: return "电力"
        case .mijiaOverview: return "米家总览"
        case .mijiaDevice: return "米家设备"
        case .libraryFavorites, .libraryLongest, .libraryRecent, .libraryContinue, .libraryRecentImports:
            return libraryCategory?.title ?? "书库"
        }
    }

    var symbolName: String {
        if let category = libraryCategory { return category.symbolName }
        return self == .power ? "bolt.fill" : "plug.fill"
    }
}

/// 五类书库小组件数据，由同一个 `library` 快照下发。
public struct WidgetLibraryData: Codable, Equatable, Sendable {
    public let count: Int
    public let favorites: [WidgetLibraryBook]
    public let longestReading: [WidgetLibraryBook]
    public let recentReading: [WidgetLibraryBook]
    public let continueReading: [WidgetLibraryBook]
    public let recentImports: [WidgetLibraryBook]

    enum CodingKeys: String, CodingKey {
        case count
        case favorites
        case longestReading = "longest_reading"
        case recentReading = "recent_reading"
        case continueReading = "continue_reading"
        case recentImports = "recent_imports"
    }

    public init(
        count: Int = 0,
        favorites: [WidgetLibraryBook] = [],
        longestReading: [WidgetLibraryBook] = [],
        recentReading: [WidgetLibraryBook] = [],
        continueReading: [WidgetLibraryBook] = [],
        recentImports: [WidgetLibraryBook] = []
    ) {
        self.count = count
        self.favorites = favorites
        self.longestReading = longestReading
        self.recentReading = recentReading
        self.continueReading = continueReading
        self.recentImports = recentImports
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        count = c.lenientInt(.count) ?? 0
        favorites = c.lenientArray(WidgetLibraryBook.self, forKey: .favorites)
        longestReading = c.lenientArray(WidgetLibraryBook.self, forKey: .longestReading)
        recentReading = c.lenientArray(WidgetLibraryBook.self, forKey: .recentReading)
        continueReading = c.lenientArray(WidgetLibraryBook.self, forKey: .continueReading)
        recentImports = c.lenientArray(WidgetLibraryBook.self, forKey: .recentImports)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(count, forKey: .count)
        try c.encode(favorites, forKey: .favorites)
        try c.encode(longestReading, forKey: .longestReading)
        try c.encode(recentReading, forKey: .recentReading)
        try c.encode(continueReading, forKey: .continueReading)
        try c.encode(recentImports, forKey: .recentImports)
    }

    public func books(for category: LibraryWidgetCategory) -> [WidgetLibraryBook] {
        switch category {
        case .favorites: return favorites
        case .longest: return longestReading
        case .recent: return recentReading
        case .continueReading: return continueReading
        case .recentImports: return recentImports
        }
    }

    public var isEmpty: Bool { count == 0 }
}
