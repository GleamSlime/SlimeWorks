import SwiftUI
import WidgetKit
#if canImport(WidgetCore)
import WidgetCore
#endif

struct SlimeWidgetRoot: View {
    let entry: SlimeWidgetEntry
    /// 仅用于脱离 WidgetKit 的快照预览；正式扩展保持 nil，读取系统 family。
    var familyOverride: WidgetFamily?
    /// 仅用于独立 renderer；正式扩展保持 nil，由系统读取颜色方案。
    var colorSchemeOverride: ColorScheme?
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme

    private var model: WidgetTimelineEntry { entry.model }
    private var isMedium: Bool { (familyOverride ?? family) == .systemMedium }

    /// 组件自身边距；配置侧已关闭系统默认内容边距，避免两层 padding 叠加。
    private var contentPadding: EdgeInsets {
        if isMedium {
            // 大组件上下留白稍大，避免标题和底部署名贴边。
            return EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 14)
        }
        // 小组件收窄左右留白，给两列指标留出更多宽度，避免数值截断。
        return EdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
    }

    var body: some View {
        Group {
            if model.isPrivacyHidden {
                PrivacyView()
            } else {
                switch model.kind {
                case .power: PowerWidgetView(entry: entry, medium: isMedium)
                case .mijiaOverview: MijiaOverviewWidgetView(entry: entry, medium: isMedium)
                case .mijiaDevice: MijiaDeviceWidgetView(entry: entry, medium: isMedium)
                case .libraryFavorites, .libraryLongest, .libraryRecent, .libraryContinue, .libraryRecentImports:
                    LibraryWidgetView(entry: entry, medium: isMedium)
                }
            }
        }
        .environment(\.colorScheme, colorSchemeOverride ?? colorScheme)
        .padding(contentPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .widgetBackground(background)
        .widgetURL(model.deepLink)
        .accessibilityElement(children: .combine)
    }

    private var background: some View {
        WidgetSurfaceBackground(dark: (colorSchemeOverride ?? colorScheme) == .dark)
    }
}



private struct WidgetSurfaceBackground: View {
    let dark: Bool

    var body: some View {
        LinearGradient(
            colors: dark
                ? [Color(red: 0.09, green: 0.12, blue: 0.13), Color(red: 0.05, green: 0.07, blue: 0.08)]
                : [Color(red: 0.96, green: 0.98, blue: 0.96), Color(red: 0.89, green: 0.94, blue: 0.92)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .ignoresSafeArea()
    }
}

private extension View {
    @ViewBuilder
    func widgetBackground(_ view: some View) -> some View {
        if #available(iOS 17.0, macOS 14.0, *) {
            containerBackground(for: .widget) { view }
        } else {
            background(view)
        }
    }
}

struct WidgetHeader: View {
    let title: String
    let symbol: String
    var detail: String? = nil

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
            Text(title)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
            Spacer(minLength: 2)
            if let detail {
                Text(detail)
                    .font(.system(size: 9))
                    .lineLimit(1)
                    .foregroundStyle(.secondary)
            }
        }
        .foregroundStyle(.secondary)
    }
}

private struct Metric: View {
    let label: String
    let value: String
    var prominent: Bool = false
    var tint: Color = .primary
    var labelSize: CGFloat = 10
    var valueSize: CGFloat? = nil

    private var resolvedValueSize: CGFloat { valueSize ?? (prominent ? 25 : 16) }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label)
                .font(.system(size: labelSize))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(value)
                .font(.system(size: resolvedValueSize, weight: prominent ? .bold : .semibold, design: .rounded))
                .foregroundStyle(tint)
                .minimumScaleFactor(0.62)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct WidgetFooter: View {
    let entry: SlimeWidgetEntry

    var body: some View {
        HStack(alignment: .center, spacing: 4) {
            if let failure = entry.model.failure {
                Text(failure == .unauthorized ? "鉴权失效，显示缓存" : "离线，显示缓存")
            } else if entry.model.snapshot.refreshError == .unsupported {
                Text("节点能力不完整")
            } else {
                let dataDate = entry.model.dataUpdatedAt ?? entry.model.snapshot.generatedAt ?? entry.model.bundle.updatedAt
                if WidgetFormat.isDataPossiblyStale(dataDate, now: entry.date) {
                    Text("可能不是最新·\(WidgetFormat.updatedAt(dataDate, now: entry.date) ?? "")")
                } else if let updated = WidgetFormat.updatedAt(dataDate, now: entry.date) {
                    Text("数据·\(updated)")
                }
            }
            Spacer()
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .frame(width: 10, height: 10)
        }
        .frame(height: 12)
        .font(.system(size: 9))
        .foregroundStyle(.secondary)
        .lineLimit(1)
    }
}

private struct PrivacyView: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            WidgetHeader(title: "SlimeWorks", symbol: "lock.fill")
            Spacer()
            Text(widgetPrivacyMessage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.leading)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

struct StateView: View {
    let entry: SlimeWidgetEntry
    let message: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            WidgetHeader(title: entry.model.kind.displayName, symbol: entry.model.kind.symbolName)
            Spacer()
            Text(message)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("打开 App 查看")
                .font(.system(size: 10))
                .foregroundStyle(.tertiary)
            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

extension WidgetTimelineEntry {
    var blockingMessage: String? {
        if isDeviceUnavailable { return "设备不可用：已删除或不再支持，请重新选择设备。" }
        if let failure, snapshot.generatedAt == nil {
            switch failure {
            case .unauthorized: return "节点鉴权失效，请打开 App 重新连接。"
            case .unsupported: return "当前节点不支持组件数据，请升级节点。"
            case .offline, .timeout: return "节点离线，请打开 App 检查连接。"
            default: return "暂时无法获取数据，请打开 App 重试。"
            }
        }
        if snapshot.refreshError == .unsupported, snapshot.generatedAt == nil {
            return "当前节点不支持组件数据，请升级节点。"
        }
        switch snapshot.status {
        case .notConfigured: return "尚未配置节点，请打开 App 设置。"
        case .loggedOut: return "米家未登录，请打开 App 登录。"
        case .noDevices: return "暂无可用米家设备。"
        case .deviceUnavailable: return "设备不可用，请重新选择设备。"
        case .noData: return "暂无数据，请打开 App 刷新。"
        default: return nil
        }
    }
}

private struct PowerWidgetView: View {
    let entry: SlimeWidgetEntry
    let medium: Bool
    private var data: WidgetSnapshotData { entry.model.snapshot.data }

    var body: some View {
        if let message = entry.model.blockingMessage, data.currentYuan == nil && data.dayConsumptionKWH == nil {
            StateView(entry: entry, message: message)
        } else {
            VStack(alignment: .leading, spacing: medium ? 4 : 5) {
                WidgetHeader(
                    title: "电力",
                    symbol: "bolt.fill"
                )
                if medium {
                    HStack(alignment: .top, spacing: 12) {
                        metrics
                            .frame(maxWidth: .infinity)
                        EnergyBars(values: data.buckets.suffix(24).map(\.consumptionKWH), tint: .green)
                            .frame(width: 142, height: 58)
                    }
                } else {
                    HStack(alignment: .top, spacing: 8) {
                        Metric(
                            label: "余额",
                            value: WidgetFormat.currency(data.currentYuan),
                            prominent: true,
                            tint: balanceColor,
                            valueSize: 22
                        )
                        Metric(
                            label: "24小时用电",
                            value: WidgetFormat.energy(data.dayConsumptionKWH, digits: 1),
                            valueSize: 15
                        )
                    }
                    EnergyBars(values: data.buckets.suffix(24).map(\.consumptionKWH), tint: .green, caption: "近24小时", unit: "kWh")
                        .frame(height: 46)
                }
                Spacer(minLength: 0)
                WidgetFooter(entry: entry)
            }
        }
    }

    private var metrics: some View {
        VStack(alignment: .leading, spacing: 3) {
            Metric(
                label: "余额",
                value: WidgetFormat.currency(data.currentYuan),
                prominent: true,
                tint: balanceColor,
                labelSize: 9,
                valueSize: 21
            )
            HStack(spacing: 8) {
                Metric(
                    label: "24小时用电",
                    value: WidgetFormat.energy(data.dayConsumptionKWH, digits: 1),
                    labelSize: 9,
                    valueSize: 13
                )
                Metric(
                    label: "24小时电费",
                    value: WidgetFormat.currency(data.dayCostYuan),
                    labelSize: 9,
                    valueSize: 13
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Text("预计可用")
                    .font(.system(size: 9))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Text(WidgetFormat.daysLeft(data.daysLeft))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var balanceColor: Color {
        guard let balance = data.currentYuan else { return .primary }
        return balance < 20 ? .orange : .green
    }
}

private struct MijiaOverviewWidgetView: View {
    let entry: SlimeWidgetEntry
    let medium: Bool
    private var data: WidgetSnapshotData { entry.model.snapshot.data }
    private var currentPower: Double? { entry.model.currentPowerW() }

    var body: some View {
        if let message = entry.model.blockingMessage, currentPower == nil && data.todayKWH == nil {
            StateView(entry: entry, message: message)
        } else {
            VStack(alignment: .leading, spacing: medium ? 4 : 5) {
                WidgetHeader(
                    title: "米家总览",
                    symbol: "plug.fill",
                    detail: data.loggedIn == false ? "未登录" : nil
                )
                HStack(spacing: 8) {
                    Metric(
                        label: entry.model.isCurrentPowerComplete() ? "总功率" : "已知功率",
                        value: WidgetFormat.power(currentPower),
                        prominent: true,
                        tint: .cyan,
                        valueSize: medium ? 21 : 25
                    )
                    Metric(
                        label: "今日用电",
                        value: WidgetFormat.energy(data.todayKWH, digits: 1),
                        valueSize: medium ? 13 : 16
                    )
                }
                if medium {
                    HStack(alignment: .bottom, spacing: 10) {
                        Metric(
                            label: "今日开启",
                            value: WidgetFormat.duration(data.todayOnSeconds),
                            labelSize: 9,
                            valueSize: 13
                        )
                        DeviceEnergyBars(devices: Array(data.topDevicesByTodayEnergy().prefix(5)))
                            .frame(height: 46)
                    }
                } else {
                    DeviceEnergyBars(devices: Array(data.topDevicesByTodayEnergy().prefix(5)))
                        .frame(height: 46)
                }
                Spacer(minLength: 0)
                WidgetFooter(entry: entry)
            }
        }
    }
}

private struct MijiaDeviceWidgetView: View {
    let entry: SlimeWidgetEntry
    let medium: Bool
    private var data: WidgetSnapshotData { entry.model.snapshot.data }
    private var device: WidgetMijiaDevice? { entry.model.device }

    var body: some View {
        if let message = entry.model.blockingMessage, device == nil {
            StateView(entry: entry, message: message)
        } else if let device {
            VStack(alignment: .leading, spacing: medium ? 4 : 5) {
                WidgetHeader(title: device.displayName, symbol: "powerplug.fill")
                HStack(spacing: 8) {
                    Metric(
                        label: entry.model.isPowerStale(device) ? "功率已过期" : "当前功率",
                        value: entry.model.isPowerStale(device) ? "—" : WidgetFormat.power(device.currentPowerW),
                        prominent: true,
                        tint: .cyan,
                        valueSize: medium ? 21 : 25
                    )
                    Metric(
                        label: "今日用电",
                        value: WidgetFormat.energy(device.todayKWH, digits: 1),
                        valueSize: medium ? 13 : 16
                    )
                }
                if medium {
                    HStack(alignment: .bottom, spacing: 10) {
                        Metric(
                            label: "今日开启",
                            value: WidgetFormat.duration(device.todayOnSeconds),
                            labelSize: 9,
                            valueSize: 13
                        )
                        PowerBars(points: Array(entry.model.trend.suffix(24)))
                            .frame(height: 46)
                    }
                } else {
                    PowerBars(points: Array(entry.model.trend.suffix(24)))
                        .frame(height: 46)
                }
                Spacer(minLength: 0)
                WidgetFooter(entry: entry)
            }
        } else {
            StateView(entry: entry, message: "请选择一个米家设备。")
        }
    }
}

private struct EnergyBars: View {
    let values: [Double?]
    var tint: Color = .green
    var caption: String = "24小时"
    var unit: String = "用电 kWh"

    private var maximum: Double {
        values.compactMap { $0 }.filter { $0.isFinite }.max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let count = max(values.count, 1)
                let barWidth = max(2, proxy.size.width / CGFloat(count) * 0.62)
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach(Array(values.enumerated()), id: \.offset) { _, value in
                        VStack {
                            Spacer(minLength: 0)
                            if let value, maximum > 0 {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(tint.opacity(0.82))
                                    .frame(width: barWidth, height: max(2, proxy.size.height * CGFloat(min(value / maximum, 1))))
                            } else {
                                RoundedRectangle(cornerRadius: 1)
                                    .fill(Color.secondary.opacity(0.16))
                                    .frame(width: barWidth, height: 2)
                            }
                        }
                    }
                }
            }
            HStack {
                Text(caption)
                Spacer()
                Text(unit)
            }
            .font(.system(size: 8))
            .foregroundStyle(.secondary)
        }
    }
}

private struct PowerBars: View {
    let points: [WidgetMijiaTrendPoint]

    var body: some View {
        EnergyBars(
            values: points.map(\.averagePowerW),
            tint: .cyan,
            caption: "24小时平均",
            unit: "功率 W"
        )
    }
}

private struct DeviceEnergyBars: View {
    let devices: [WidgetMijiaDevice]
    private var maximum: Double { devices.compactMap(\.todayKWH).max() ?? 0 }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if devices.isEmpty {
                Text("暂无设备用电数据")
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                GeometryReader { proxy in
                    HStack(alignment: .bottom, spacing: 3) {
                        ForEach(devices.prefix(5)) { device in
                            VStack(spacing: 2) {
                                RoundedRectangle(cornerRadius: 1.5)
                                    .fill(Color.cyan.opacity(0.82))
                                    .frame(
                                        width: 12,
                                        height: max(
                                            2,
                                            proxy.size.height * 0.72
                                                * CGFloat((device.todayKWH ?? 0) / max(maximum, 0.001))
                                        )
                                    )
                                Text(String(device.displayName.prefix(1)))
                                    .font(.system(size: 7))
                                    .lineLimit(1)
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                }
            }
            HStack {
                Text("今日设备用电")
                Spacer()
                Text("kWh")
            }
            .font(.system(size: 8))
            .foregroundStyle(.secondary)
        }
    }
}

public struct PowerWidget: Widget {
    public static let kind = WidgetKind.power.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: PowerTimelineProvider()) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("电力状态")
        .description("余额、近 24 小时用电与电费。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct MijiaOverviewWidget: Widget {
    public static let kind = WidgetKind.mijiaOverview.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        StaticConfiguration(kind: Self.kind, provider: MijiaOverviewTimelineProvider()) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("米家总览")
        .description("全部设备功率、今日用电和设备时长。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

@available(iOS 17.0, macOS 14.0, *)
public struct MijiaDeviceWidget: Widget {
    public static let kind = WidgetKind.mijiaDevice.rawValue
    public init() {}

    public var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: Self.kind, intent: MijiaDeviceIntent.self, provider: MijiaDeviceTimelineProvider()) { entry in
            SlimeWidgetRoot(entry: entry)
        }
        .configurationDisplayName("米家设备")
        .description("指定设备的功率、今日统计与 24 小时功率。")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

public struct SlimeWidgetsBundle: WidgetBundle {
    public init() {}

    @WidgetBundleBuilder
    public var body: some Widget {
        PowerWidget()
        MijiaOverviewWidget()
        if #available(iOS 17.0, macOS 14.0, *) {
            MijiaDeviceWidget()
        }
        LibraryFavoritesWidget()
        LibraryLongestWidget()
        LibraryRecentWidget()
        LibraryContinueWidget()
        LibraryRecentImportsWidget()
    }
}
