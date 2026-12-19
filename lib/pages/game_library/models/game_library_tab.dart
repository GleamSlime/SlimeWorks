import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 统一游戏页的五个页签：概览 / 游戏库 / 分类 / 统计 / 设置。
enum GameLibraryTab {
  overview('overview', '概览', StrokeIcons.sportsEsports),
  library('library', '游戏库', StrokeIcons.libraryBooks),
  categories('categories', '分类', StrokeIcons.folderCopy),
  stats('stats', '统计', StrokeIcons.queryStats),
  settings('settings', '设置', StrokeIcons.tune);

  const GameLibraryTab(this.queryValue, this.label, this.icon);

  final String queryValue;
  final String label;
  final StrokeIcon icon;

  /// 从地址栏 `?tab=` 解析页签；未知值回落到游戏库列表。
  static GameLibraryTab fromQuery(String? raw) {
    final String value = (raw ?? '').trim().toLowerCase();
    switch (value) {
      case 'home':
      case 'overview':
        return GameLibraryTab.overview;
      case 'library':
      case 'games':
        return GameLibraryTab.library;
      case 'categories':
      case 'category':
        return GameLibraryTab.categories;
      case 'stats':
        return GameLibraryTab.stats;
      case 'settings':
        return GameLibraryTab.settings;
      default:
        return GameLibraryTab.library;
    }
  }
}
