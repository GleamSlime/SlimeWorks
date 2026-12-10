import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

void main() {
  test('全部 Dart 概览组件 id 都在节点布局白名单中', () {
    final rustFile = File(
      'rust/src/node_server/dashboard_layout.rs',
    ).readAsStringSync();
    final whitelist = RegExp(
      r'const KNOWN_WIDGET_IDS[^=]*=\s*&?\s*\[(.*?)\];',
      dotAll: true,
    ).firstMatch(rustFile)?.group(1);

    expect(whitelist, isNotNull, reason: '未找到 Rust KNOWN_WIDGET_IDS');
    final rustIds = RegExp(
      '"([^"]+)"',
    ).allMatches(whitelist!).map((match) => match.group(1)!).toSet();
    final dartIds = DashboardWidgetCatalog.all
        .map((definition) => definition.id)
        .toSet();

    expect(
      rustIds,
      containsAll(dartIds),
      reason: '新增 Dart 组件后必须同步 Rust KNOWN_WIDGET_IDS，否则远程布局无法保存',
    );
  });

  test('默认组件 id 均存在于目录且不重复', () {
    final ids = DashboardWidgetCatalog.defaultIds.toSet();
    expect(ids.length, DashboardWidgetCatalog.defaultIds.length);
    expect(ids, everyElement(isIn(DashboardWidgetCatalog.byId.keys)));
  });
}
