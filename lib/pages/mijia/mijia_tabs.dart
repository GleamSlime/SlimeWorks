import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 米家单页页签；id 同时兼容旧路由与 `?tab=` 参数。
enum MijiaTab {
  devices('devices', '设备', StrokeIcons.devices, 'house'),
  stats('stats', '统计', StrokeIcons.chartPie, 'chart.pie'),
  logs('logs', '日志', StrokeIcons.history, 'list.bullet.rectangle');

  const MijiaTab(this.id, this.label, this.icon, this.sfSymbol);

  final String id;
  final String label;
  final StrokeIcon icon;
  final String sfSymbol;

  /// 按 id 查找页签，空值或未知值回落到设备页。
  static MijiaTab fromId(String? id) {
    for (final tab in MijiaTab.values) {
      if (tab.id == id) return tab;
    }
    return MijiaTab.devices;
  }
}

/// 把页签切换能力传给嵌入的统计等子页面。
class MijiaTabScope extends InheritedWidget {
  const MijiaTabScope({super.key, required this.selectTab, required super.child});

  final ValueChanged<MijiaTab> selectTab;

  static MijiaTabScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MijiaTabScope>();

  @override
  bool updateShouldNotify(MijiaTabScope oldWidget) => selectTab != oldWidget.selectTab;
}

/// 在单页内切到指定页签；独立使用旧页面时回落到原路由跳转。
void openMijiaTab(BuildContext context, MijiaTab tab, VoidCallback fallback) {
  final scope = MijiaTabScope.maybeOf(context);
  if (scope != null) {
    scope.selectTab(tab);
    return;
  }
  fallback();
}
