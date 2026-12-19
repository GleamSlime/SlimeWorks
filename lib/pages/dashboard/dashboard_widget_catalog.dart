import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/routes/app_routes.dart';

/// 概览组件 id。布局持久化只保存这里的稳定 id，不保存标题或路由对象。
abstract final class DashboardWidgets {
  static const cpu = 'metric_cpu';
  static const memory = 'metric_memory';
  static const rx = 'metric_rx';
  static const tx = 'metric_tx';
  static const nodeRequests = 'metric_node_requests';

  static const ledgerInsight = 'insight_ledger';
  static const powerInsight = 'insight_power';
  static const mijiaInsight = 'insight_mijia';

  // 书库 App 内小组件：与书库首页小组件共用同一组 snapshot 分类。
  static const libraryFavorites = 'library_favorites';
  static const libraryLongest = 'library_longest';
  static const libraryRecent = 'library_recent';
  static const libraryContinue = 'library_continue';
  static const libraryRecentImports = 'library_recent_imports';

  static const Set<String> libraryWidgetIds = {
    libraryFavorites,
    libraryLongest,
    libraryRecent,
    libraryContinue,
    libraryRecentImports,
  };

  static const capture = 'feature_capture';
  static const ledger = 'feature_ledger';
  static const markdown = 'feature_markdown';
  static const aliyun = 'feature_aliyun';
  static const tools = 'feature_tools';
  static const media = 'feature_media';
  static const lanTransfer = 'feature_lan_transfer';

  static const powerStats = 'feature_power_stats';
  static const mijia = 'feature_mijia';
  static const game = 'feature_game';
  static const manga = 'feature_manga';
  static const music = 'feature_music';
  static const library = 'feature_library';
  static const novel = 'feature_novel';
  static const deviceWake = 'feature_device_wake';
  static const sentryLog = 'feature_sentry_log';

  // 环境信息卡片：仅登记进组件库，不加入老用户默认布局。
  static const clock = 'ambient_clock';
  static const weather = 'ambient_weather';
  static const temperature = 'ambient_temperature';
}

enum DashboardWidgetKind { metric, insight, feature }

class DashboardWidgetDefinition {
  final String id;

  /// 仅在概览需要保留既有别名时填写，默认使用路由名称。
  final String? title;
  final String description;
  final StrokeIcon icon;
  final DashboardWidgetKind kind;

  /// 功能入口的唯一路由来源；指标和业务概览为空。
  final AppRouteData? route;

  const DashboardWidgetDefinition({
    required this.id,
    this.title,
    required this.description,
    required this.icon,
    required this.kind,
    this.route,
  });

  String get displayTitle => title ?? route?.sidebarLabel ?? route?.title ?? '';

  StrokeIcon get displayIcon =>
      kind == DashboardWidgetKind.feature && route != null
      ? route!.sidebarIcon ?? icon
      : icon;

  String get location => route?.location ?? '';
}

/// 概览组件目录：新增组件时只在这里登记元数据，渲染分支在 widget factory。
abstract final class DashboardWidgetCatalog {
  static const List<DashboardWidgetDefinition> all = [
    DashboardWidgetDefinition(
      id: DashboardWidgets.cpu,
      title: 'CPU',
      description: '处理器占用与近期峰值',
      icon: StrokeIcons.memory,
      kind: DashboardWidgetKind.metric,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.memory,
      title: '内存',
      description: '已用内存与变化趋势',
      icon: StrokeIcons.storage,
      kind: DashboardWidgetKind.metric,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.rx,
      title: '下行',
      description: '当前节点 /node/call 响应速率',
      icon: StrokeIcons.download,
      kind: DashboardWidgetKind.metric,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.tx,
      title: '上行',
      description: '当前节点 /node/call 请求速率',
      icon: StrokeIcons.upload,
      kind: DashboardWidgetKind.metric,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.nodeRequests,
      title: '节点请求',
      description: '当前节点已完成的 /node/call 请求量',
      icon: StrokeIcons.hub,
      kind: DashboardWidgetKind.metric,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.ledgerInsight,
      title: '本月收支',
      description: '流水账本月收入、支出与结余',
      icon: StrokeIcons.accountBalanceWallet,
      kind: DashboardWidgetKind.insight,
      route: LedgerRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.powerInsight,
      title: '电力余额',
      description: '剩余电量、电费与今日消耗',
      icon: StrokeIcons.bolt,
      kind: DashboardWidgetKind.insight,
      route: PowerStatsRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.mijiaInsight,
      title: '米家设备',
      description: '在线设备数量与当前总功率',
      icon: StrokeIcons.devices,
      kind: DashboardWidgetKind.insight,
      route: MijiaRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.libraryFavorites,
      title: '我的收藏',
      description: '书库中收藏的书籍',
      icon: StrokeIcons.star,
      kind: DashboardWidgetKind.insight,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.libraryLongest,
      title: '阅读时间最长',
      description: '按累计阅读时长排行的书籍',
      icon: StrokeIcons.schedule,
      kind: DashboardWidgetKind.insight,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.libraryRecent,
      title: '最近阅读',
      description: '最近打开并阅读过的书籍',
      icon: StrokeIcons.history,
      kind: DashboardWidgetKind.insight,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.libraryContinue,
      title: '继续阅读',
      description: '读到一半、可以接着读的书籍',
      icon: StrokeIcons.book,
      kind: DashboardWidgetKind.insight,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.libraryRecentImports,
      title: '最近导入',
      description: '最近加入书库的书籍',
      icon: StrokeIcons.fileDownload,
      kind: DashboardWidgetKind.insight,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.capture,
      title: '数据捕获',
      route: CaptureRoute(),
      description: '强大的数据采集和流量处理中心',
      icon: StrokeIcons.accountTree,
      kind: DashboardWidgetKind.feature,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.ledger,
      description: '智能账单与资产收支流水概览',
      icon: StrokeIcons.waterDrop,
      kind: DashboardWidgetKind.feature,
      route: LedgerRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.markdown,
      description: '多级文件夹、自动保存与图片笔记',
      icon: StrokeIcons.description,
      kind: DashboardWidgetKind.feature,
      route: MarkdownRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.aliyun,
      description: '动态域名解析与云服务状态监控',
      icon: StrokeIcons.cloud,
      kind: DashboardWidgetKind.feature,
      route: AliyunDdnsRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.tools,
      title: '工具箱',
      description: '压缩解压与多格式解密实用工具',
      icon: StrokeIcons.buildCircle,
      kind: DashboardWidgetKind.feature,
      route: ToolsRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.media,
      description: '本地及远程媒体资产分类归档',
      icon: StrokeIcons.videoLibrary,
      kind: DashboardWidgetKind.feature,
      route: CollectionPictureRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.lanTransfer,
      title: '局域网传输',
      route: LanTransferRoute(),
      description: '多端近场极速发现与双向流转',
      icon: StrokeIcons.lan,
      kind: DashboardWidgetKind.feature,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.powerStats,
      description: '用电趋势、费用与电表余额',
      icon: StrokeIcons.chartLine,
      kind: DashboardWidgetKind.feature,
      route: PowerStatsRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.mijia,
      description: '智能插座与设备用电状态',
      icon: StrokeIcons.bolt,
      kind: DashboardWidgetKind.feature,
      route: MijiaRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.game,
      title: '游戏库',
      route: GameLibraryRoute(),
      description: '游戏收藏、分类与游玩时长',
      icon: StrokeIcons.game,
      kind: DashboardWidgetKind.feature,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.manga,
      description: '漫画收藏、搜索与阅读历史',
      icon: StrokeIcons.menuBook,
      kind: DashboardWidgetKind.feature,
      route: MangaHomeRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.music,
      description: '本地音乐、歌单与播放队列',
      icon: StrokeIcons.musicNote,
      kind: DashboardWidgetKind.feature,
      route: MusicPlayerRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.library,
      description: '小说与阅读进度管理',
      icon: StrokeIcons.autoStories,
      kind: DashboardWidgetKind.feature,
      route: CollectionLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.novel,
      title: '独立书库',
      description: 'TXT / EPUB 小说导入与阅读',
      icon: StrokeIcons.book,
      kind: DashboardWidgetKind.feature,
      route: NovelLibraryRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.deviceWake,
      description: '通过节点或本机发送唤醒包',
      icon: StrokeIcons.deviceDesktop,
      kind: DashboardWidgetKind.feature,
      route: DeviceWakeRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.sentryLog,
      title: '日志中心',
      description: '应用日志与异常事件查询',
      icon: StrokeIcons.article,
      kind: DashboardWidgetKind.feature,
      route: SentryLogRoute(),
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.clock,
      title: '时钟',
      description: '本地时间、日期与星期',
      icon: StrokeIcons.accessTime,
      kind: DashboardWidgetKind.insight,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.weather,
      title: '天气',
      description: '当前天气与当日气温范围',
      icon: StrokeIcons.cloud,
      kind: DashboardWidgetKind.insight,
    ),
    DashboardWidgetDefinition(
      id: DashboardWidgets.temperature,
      title: '气温',
      description: '当前温度与体感温度',
      icon: StrokeIcons.waterDrop,
      kind: DashboardWidgetKind.insight,
    ),
  ];

  static final Map<String, DashboardWidgetDefinition> byId = {
    for (final definition in all) definition.id: definition,
  };

  /// 老版本写死的顺序。新增业务组件只进组件库，不自动改变老用户首屏。
  static const List<String> defaultIds = [
    DashboardWidgets.cpu,
    DashboardWidgets.memory,
    DashboardWidgets.rx,
    DashboardWidgets.tx,
    DashboardWidgets.nodeRequests,
    DashboardWidgets.capture,
    DashboardWidgets.ledger,
    DashboardWidgets.aliyun,
    DashboardWidgets.tools,
    DashboardWidgets.media,
    DashboardWidgets.lanTransfer,
  ];
}
