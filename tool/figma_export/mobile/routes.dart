// 移动端正式页面清单（390×844）。
//
// 只列手机上有实际意义的页面；桌面专属系统工具仍保留在桌面清单。
// 路由 path 与桌面共用，extraKey 的依赖构造统一放在 export_pages_test.dart。

import '../routes.dart';

const kMobileExportRoutes = <ExportRoute>[
  ExportRoute('/dashboard', '移动 · 概览', slug: 'm_dashboard', waitMs: 3000),
  ExportRoute(
    '/collection/library',
    '移动 · 书库',
    slug: 'm_library',
    waitMs: 3500,
    extraKey: 'novel-ready',
  ),
  ExportRoute('/collection/picture', '移动 · 媒体库', slug: 'm_media', waitMs: 3500),
  ExportRoute('/manga', '移动 · 漫画首页', slug: 'm_manga_home', waitMs: 3500),
  ExportRoute(
    '/manga/search?keyword=星海',
    '移动 · 漫画搜索',
    slug: 'm_manga_search',
    waitMs: 3500,
  ),
  ExportRoute(
    '/manga/comic/mc-1',
    '移动 · 漫画详情',
    slug: 'm_manga_detail',
    waitMs: 3500,
  ),
  ExportRoute(
    '/manga/read/mc-1/1',
    '移动 · 漫画阅读',
    slug: 'm_manga_reader',
    waitMs: 4000,
  ),
  ExportRoute(
    '/novel-library',
    '移动 · 小说书库',
    slug: 'm_novel_library',
    waitMs: 3500,
  ),
  ExportRoute(
    '/novel-reader',
    '移动 · 小说阅读',
    slug: 'm_novel_reader',
    waitMs: 3500,
    extraKey: 'novel-mock',
  ),
  ExportRoute(
    '/music',
    '移动 · 音乐',
    slug: 'm_music',
    waitMs: 3000,
    extraKey: 'music-no-mpv',
  ),
  ExportRoute('/ledger', '移动 · 流水账', slug: 'm_ledger', waitMs: 3000),
  ExportRoute(
    '/ledger/records',
    '移动 · 流水明细',
    slug: 'm_ledger_records',
    waitMs: 3000,
  ),
  ExportRoute(
    '/ledger/stats',
    '移动 · 记账统计',
    slug: 'm_ledger_stats',
    waitMs: 3000,
  ),
  ExportRoute(
    '/ledger/pending',
    '移动 · 待确认',
    slug: 'm_ledger_pending',
    waitMs: 3000,
  ),
  ExportRoute('/lan-transfer', '移动 · 互传', slug: 'm_lan_transfer', waitMs: 3000),
  ExportRoute(
    '/lan-chat?peer-id=mock-peer&peer-name=演示设备',
    '移动 · 传输聊天',
    slug: 'm_lan_chat',
    waitMs: 2500,
    extraKey: 'lan-chat-vm',
  ),
  ExportRoute('/mijia', '移动 · 米家', slug: 'm_mijia', waitMs: 3000),
  ExportRoute(
    '/mijia/device/1234567890',
    '移动 · 米家设备',
    slug: 'm_mijia_device',
    waitMs: 3000,
  ),
  ExportRoute('/device-wake', '移动 · 设备唤醒', slug: 'm_device_wake', waitMs: 2500),
  ExportRoute('/location', '移动 · 虚拟定位', slug: 'm_location', waitMs: 2500),
  ExportRoute('/settings', '移动 · 设置', slug: 'm_settings', waitMs: 3000),
  ExportRoute('/about', '移动 · 关于', slug: 'm_about', waitMs: 2000),
];
