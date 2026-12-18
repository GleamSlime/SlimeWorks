import 'dart:convert';

import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 与节点端 `dashboard_layout.rs` 保持一致的导入限制。
const int dashboardLayoutMaxDocumentBytes = 256 * 1024;
const int dashboardLayoutMaxConfigBytes = 8 * 1024;
const int dashboardLayoutMaxSectionIdChars = 80;
const int dashboardLayoutMaxWidgetIdChars = 100;

/// 将当前布局导出为格式化 JSON 文本。
String encodeDashboardLayoutTransfer(DashboardLayoutDocument document) {
  return const JsonEncoder.withIndent('  ').convert(document.toJson());
}

/// 解析并严格校验导入的布局 JSON，避免把非法文档写入当前节点。
DashboardLayoutDocument decodeDashboardLayoutTransfer(String content) {
  final normalized = content.startsWith('\uFEFF') ? content.substring(1) : content;
  final Object? decoded;
  try {
    decoded = jsonDecode(normalized);
  } on FormatException {
    throw const FormatException('布局文件不是有效的 JSON');
  }
  final document = DashboardLayoutDocument.fromJson(
    decoded,
    isKnownWidget: (widgetId) => DashboardWidgetCatalog.byId.containsKey(widgetId),
  );
  for (final section in document.sections) {
    final id = section.id.trim();
    if (id.isEmpty) {
      throw const FormatException('分区 id 不能为空');
    }
    if (id.runes.length > dashboardLayoutMaxSectionIdChars) {
      throw const FormatException('分区 id 不能超过 $dashboardLayoutMaxSectionIdChars 个字符');
    }
    for (final item in section.items) {
      if (item.widgetId.runes.length > dashboardLayoutMaxWidgetIdChars) {
        throw const FormatException(
          '组件 widgetId 不能超过 $dashboardLayoutMaxWidgetIdChars 个字符',
        );
      }
      final configBytes = utf8.encode(jsonEncode(item.config)).length;
      if (configBytes > dashboardLayoutMaxConfigBytes) {
        throw FormatException('组件 ${item.widgetId} 的配置超过 8KB 上限');
      }
    }
  }
  if (utf8.encode(jsonEncode(document.toJson())).length >
      dashboardLayoutMaxDocumentBytes) {
    throw const FormatException('布局文档超过 256KB 上限');
  }
  return document;
}
