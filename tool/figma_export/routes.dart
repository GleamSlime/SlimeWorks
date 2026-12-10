// 正式页面导出清单：排除实验室、Demo、测试页、主题/组件展示。
// 参数化详情页使用各模块的演示数据 id；占位页保留并在名称中标注。

class ExportRoute {
  const ExportRoute(
    this.path,
    this.name, {
    required this.slug,
    this.waitMs = 2000,
    this.extraKey,
  });

  final String path;
  final String name;
  final String slug;
  final int waitMs;

  /// 无法通过 URL 表达的路由参数，由导出测试转换成真实对象。
  final String? extraKey;
}

const kExportRoutes = <ExportRoute>[
  // 总览与采集
  ExportRoute('/dashboard', '概览', slug: 'dashboard'),
  ExportRoute('/capture', '屏幕捕获', slug: 'capture', waitMs: 3500),
  ExportRoute(
    '/collection/library',
    '书库',
    slug: 'collection_library',
    waitMs: 3500,
    extraKey: 'novel-ready',
  ),
  ExportRoute(
    '/collection/picture',
    '媒体库',
    slug: 'collection_picture',
    waitMs: 3500,
  ),

  // 游戏库
  ExportRoute('/game/home', '游戏中心', slug: 'game_home', waitMs: 3000),
  ExportRoute('/game/library', '游戏库', slug: 'game_library', waitMs: 3000),
  ExportRoute(
    '/game/categories',
    '游戏分类',
    slug: 'game_categories',
    waitMs: 3000,
  ),
  ExportRoute('/game/stats', '游戏统计', slug: 'game_stats', waitMs: 3000),
  ExportRoute('/game/settings', '游戏设置', slug: 'game_settings', waitMs: 2500),
  ExportRoute('/game/detail/game-1', '游戏详情', slug: 'game_detail', waitMs: 3000),
  ExportRoute(
    '/game/category/cat-action',
    '游戏分类详情',
    slug: 'game_category_detail',
    waitMs: 3000,
  ),

  // 漫画
  ExportRoute('/manga', '漫画首页', slug: 'manga_home', waitMs: 3500),
  ExportRoute(
    '/manga/downloads',
    '漫画下载管理',
    slug: 'manga_downloads',
    waitMs: 3000,
  ),
  ExportRoute(
    '/manga/search?keyword=星海',
    '漫画搜索结果',
    slug: 'manga_search',
    waitMs: 3500,
  ),
  ExportRoute('/manga/history', '漫画观看记录', slug: 'manga_history', waitMs: 3000),
  ExportRoute('/manga/comic/mc-1', '漫画详情', slug: 'manga_detail', waitMs: 3500),
  ExportRoute(
    '/manga/read/mc-1/1',
    '漫画阅读器',
    slug: 'manga_reader',
    waitMs: 4000,
  ),

  // 音乐与账本
  ExportRoute(
    '/music',
    '音乐播放器（空播放列表）',
    slug: 'music',
    waitMs: 3000,
    extraKey: 'music-no-mpv',
  ),
  ExportRoute('/ledger', '流水账', slug: 'ledger', waitMs: 3000),
  ExportRoute('/ledger/records', '流水明细', slug: 'ledger_records', waitMs: 3000),
  ExportRoute('/ledger/stats', '记账统计', slug: 'ledger_stats', waitMs: 3000),
  ExportRoute('/ledger/pending', '待确认账单', slug: 'ledger_pending', waitMs: 3000),
  ExportRoute(
    '/ledger/settings',
    '账单邮箱',
    slug: 'ledger_settings',
    waitMs: 2500,
  ),
  ExportRoute(
    '/ledger/accounts',
    '账户管理',
    slug: 'ledger_accounts',
    waitMs: 3000,
  ),
  ExportRoute(
    '/ledger/organize',
    '分类与标签',
    slug: 'ledger_organize',
    waitMs: 3000,
  ),
  ExportRoute(
    '/ledger/templates',
    '模板与定时',
    slug: 'ledger_templates',
    waitMs: 3000,
  ),
  ExportRoute('/ledger/data', '导入与导出', slug: 'ledger_data', waitMs: 2500),

  // 传输、工具与设备
  ExportRoute('/lan-transfer', '局域网传输', slug: 'lan_transfer', waitMs: 3000),
  ExportRoute('/tools', '工具箱', slug: 'tools', waitMs: 2000),
  ExportRoute('/sentry-log', '日志与上报', slug: 'sentry_log', waitMs: 3000),
  ExportRoute('/aliyun', '阿里云 DDNS', slug: 'aliyun', waitMs: 2500),
  ExportRoute('/ncm-decrypt', 'NCM 解密', slug: 'ncm_decrypt', waitMs: 2000),
  ExportRoute('/power-stats', '电力统计', slug: 'power_stats', waitMs: 3000),
  ExportRoute('/device-wake', '设备唤醒', slug: 'device_wake', waitMs: 2500),
  ExportRoute('/location', '虚拟定位', slug: 'location', waitMs: 3000),
  ExportRoute('/mijia', '米家设备', slug: 'mijia', waitMs: 3000),
  ExportRoute('/mijia/stats', '米家电量统计', slug: 'mijia_stats', waitMs: 3000),
  ExportRoute(
    '/mijia/device/1234567890',
    '米家设备详情',
    slug: 'mijia_device',
    waitMs: 3000,
  ),

  // 书库与系统
  ExportRoute('/novel-library', '小说书库', slug: 'novel_library', waitMs: 3500),
  ExportRoute(
    '/novel-reader',
    '小说阅读器',
    slug: 'novel_reader',
    waitMs: 3500,
    extraKey: 'novel-mock',
  ),
  ExportRoute(
    '/module-management',
    '模块管理',
    slug: 'module_management',
    waitMs: 3000,
  ),
  ExportRoute('/image-tools', '图片工具（占位）', slug: 'image_tools', waitMs: 1800),
  ExportRoute(
    '/image-toolbox',
    '图片工具盒（占位）',
    slug: 'image_toolbox',
    waitMs: 1800,
  ),
  ExportRoute(
    '/media-library',
    '媒体库（路由别名）',
    slug: 'media_library',
    waitMs: 3000,
  ),
  ExportRoute('/datasource', '数据源（占位）', slug: 'datasource', waitMs: 1800),
  ExportRoute(
    '/clearwater',
    'Clearwater（占位）',
    slug: 'clearwater',
    waitMs: 1800,
  ),
  ExportRoute('/cloud-word', '云词（占位）', slug: 'cloud_word', waitMs: 1800),
  ExportRoute('/distributed', '分布式（占位）', slug: 'distributed', waitMs: 1800),
  ExportRoute('/request-host', '请求主机（占位）', slug: 'request_host', waitMs: 1800),
  ExportRoute(
    '/lan-chat?peer-id=mock-peer&peer-name=演示设备',
    '局域网聊天',
    slug: 'lan_chat',
    waitMs: 2500,
    extraKey: 'lan-chat-vm',
  ),
  ExportRoute('/settings', '设置', slug: 'settings', waitMs: 3000),
  ExportRoute('/about', '关于', slug: 'about', waitMs: 2000),
];
