import SwiftUI
import WidgetKit
#if canImport(WidgetCore)
import WidgetCore
#endif

/// 书库五类小组件共用视图：类别只决定标题、图标与字段口径。
struct LibraryWidgetView: View {
    let entry: SlimeWidgetEntry
    let medium: Bool

    private var category: LibraryWidgetCategory {
        entry.model.kind.libraryCategory ?? .favorites
    }

    private var data: WidgetLibraryData {
        entry.model.snapshot.data.library
    }

    private var books: [WidgetLibraryBook] {
        data.books(for: category)
    }

    /// 可见行数：小组件固定 3 行；大组件按是否带进度条区分，避免最后一行溢出。
    private var maxRows: Int {
        guard medium else { return 3 }
        switch category {
        case .continueReading, .recent:
            return 4
        default:
            return 5
        }
    }

    var body: some View {
        let state = entry.model.snapshot.status
        let hasBlockingState = entry.model.blockingMessage != nil
            && state != .noData
            && state.rawValue != "unavailable"
        if hasBlockingState, let message = entry.model.blockingMessage {
            StateView(entry: entry, message: message)
        } else if state.rawValue == "unavailable" && books.isEmpty {
            StateView(entry: entry, message: "暂无数据，请打开 App 刷新。")
        } else if books.isEmpty {
            LibraryWidgetPlaceholder(
                entry: entry,
                category: category,
                message: data.isEmpty ? "书库还是空的，打开 App 导入书籍。" : category.emptyMessage
            )
        } else {
            VStack(alignment: .leading, spacing: medium ? 4 : 5) {
                WidgetHeader(
                    title: category.title,
                    symbol: category.symbolName,
                    detail: data.count > 0 ? "\(data.count) 本" : nil
                )
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(books.prefix(maxRows))) { book in
                        LibraryBookRow(book: book, category: category)
                    }
                }
                Spacer(minLength: 0)
                WidgetFooter(entry: entry)
            }
        }
    }
}

private struct LibraryWidgetPlaceholder: View {
    let entry: SlimeWidgetEntry
    let category: LibraryWidgetCategory
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: category.title, symbol: category.symbolName)
            Spacer(minLength: 0)
            Text(message)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            WidgetFooter(entry: entry)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

private struct LibraryBookRow: View {
    let book: WidgetLibraryBook
    let category: LibraryWidgetCategory

    private var title: String {
        let trimmed = book.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "未命名书籍" : trimmed
    }

    private var detail: String {
        let percent = Int((min(max(book.progress, 0), 1) * 100).rounded())
        switch category {
        case .favorites:
            if let author = book.author?.trimmingCharacters(in: .whitespacesAndNewlines), !author.isEmpty {
                return "\(author) · \(percent)%"
            }
            return "\(percent)%"
        case .longest:
            return "读了 \(WidgetFormat.duration(book.readingSeconds))"
        case .recent:
            return Self.relative(book.lastReadAt, fallback: "尚未阅读")
        case .continueReading:
            return "已读 \(percent)%"
        case .recentImports:
            return Self.relative(book.addedAt, fallback: "最近导入")
        }
    }

    private static func relative(_ date: Date?, fallback: String) -> String {
        guard let date else { return fallback }
        let age = max(0, Date().timeIntervalSince(date))
        if age < 120 { return "刚刚" }
        if age < 3600 { return "\(Int(age / 60))分钟前" }
        if age < 86_400 { return "\(Int(age / 3600))小时前" }
        if age < 2_592_000 { return "\(Int(age / 86_400))天前" }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "M/d"
        return formatter.string(from: date)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text(title)
                    .font(.system(size: 11, weight: .medium))
                    .lineLimit(1)
                Spacer(minLength: 2)
                Text(detail)
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if category == .continueReading || (category == .recent && book.progress > 0) {
                LibraryProgressBar(progress: book.progress)
                    .frame(height: 3)
            }
        }
    }
}

private struct LibraryProgressBar: View {
    let progress: Double

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: proxy.size.width * CGFloat(min(max(progress, 0), 1)))
            }
        }
    }
}

public struct LibraryFavoritesWidget: Widget {
    public static let kind = WidgetKind.libraryFavorites.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LibraryTimelineProvider(kind: .libraryFavorites)) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("我的收藏")
        .description("展示书库中收藏的书籍与阅读进度。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct LibraryLongestWidget: Widget {
    public static let kind = WidgetKind.libraryLongest.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LibraryTimelineProvider(kind: .libraryLongest)) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("阅读时间最长")
        .description("按累计阅读时长展示最常读的书籍。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct LibraryRecentWidget: Widget {
    public static let kind = WidgetKind.libraryRecent.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LibraryTimelineProvider(kind: .libraryRecent)) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("最近阅读")
        .description("展示最近打开阅读过的书籍。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct LibraryContinueWidget: Widget {
    public static let kind = WidgetKind.libraryContinue.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LibraryTimelineProvider(kind: .libraryContinue)) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("继续阅读")
        .description("展示读到一半、可以接着读的书籍。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct LibraryRecentImportsWidget: Widget {
    public static let kind = WidgetKind.libraryRecentImports.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: LibraryTimelineProvider(kind: .libraryRecentImports)) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("最近导入")
        .description("展示最近加入书库的书籍。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}
