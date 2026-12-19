import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 流水账单页内的页签；id 同时兼容旧路由末段与 `?tab=` 参数。
enum LedgerTab {
  overview('overview', '概览', StrokeIcons.chartLine),
  records('records', '明细', StrokeIcons.list),
  stats('stats', '统计', StrokeIcons.chartPie),
  pending('pending', '待确认', StrokeIcons.inbox),
  accounts('accounts', '账户', StrokeIcons.accountBalanceWallet),
  organize('organize', '分类与标签', StrokeIcons.category),
  templates('templates', '模板与定时', StrokeIcons.eventRepeat),
  data('data', '导入导出', StrokeIcons.assetLibraryImport),
  settings('settings', '设置', StrokeIcons.settings);

  const LedgerTab(this.id, this.label, this.icon);

  final String id;
  final String label;
  final StrokeIcon icon;

  /// 按 id 查找页签，空值或未知值回落到概览。
  static LedgerTab fromId(String? id) {
    for (final tab in LedgerTab.values) {
      if (tab.id == id) return tab;
    }
    return LedgerTab.overview;
  }
}

/// 把页签切换能力传给嵌入的旧子页面，避免它们再走独立路由。
class LedgerTabScope extends InheritedWidget {
  const LedgerTabScope({super.key, required this.selectTab, required super.child});

  final ValueChanged<LedgerTab> selectTab;

  static LedgerTabScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<LedgerTabScope>();

  @override
  bool updateShouldNotify(LedgerTabScope oldWidget) => selectTab != oldWidget.selectTab;
}

/// 在单页内切到指定页签；独立使用旧页面时回落到原路由跳转。
void openLedgerTab(BuildContext context, LedgerTab tab, VoidCallback fallback) {
  final scope = LedgerTabScope.maybeOf(context);
  if (scope != null) {
    scope.selectTab(tab);
    return;
  }
  fallback();
}
