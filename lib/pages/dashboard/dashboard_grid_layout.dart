import 'dart:math' as math;

import 'dashboard_layout_document.dart' show DashboardWidgetSize;

/// 参与网格布局的一个概览组件。
///
/// [defaultColumns] 与 [defaultHeight] 只用于 [DashboardWidgetSize.defaultSize]；
/// 显式字段优先于布局引擎中按 widgetId 提供的映射。
class DashboardGridSpec {
  const DashboardGridSpec({
    required this.widgetId,
    this.size = DashboardWidgetSize.defaultSize,
    this.defaultColumns,
    this.defaultHeight,
  });

  final String widgetId;
  final DashboardWidgetSize size;
  final int? defaultColumns;
  final int? defaultHeight;
}

/// 组件在网格中的整数矩形位置，坐标单位为列和行。
class DashboardGridCell {
  const DashboardGridCell({
    required this.widgetId,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
  });

  final String widgetId;
  final int x;
  final int y;
  final int width;
  final int height;

  int get right => x + width;
  int get bottom => y + height;

  bool contains(int gridX, int gridY) {
    return gridX >= x && gridX < right && gridY >= y && gridY < bottom;
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is DashboardGridCell &&
            widgetId == other.widgetId &&
            x == other.x &&
            y == other.y &&
            width == other.width &&
            height == other.height;
  }

  @override
  int get hashCode => Object.hash(widgetId, x, y, width, height);

  @override
  String toString() {
    return 'DashboardGridCell('
        'widgetId: $widgetId, x: $x, y: $y, '
        'width: $width, height: $height)';
  }
}

/// 一次布局的全部单元格及实际占用行数。
class DashboardGridLayoutResult {
  DashboardGridLayoutResult({
    required List<DashboardGridCell> cells,
    required this.totalRows,
  }) : cells = List<DashboardGridCell>.unmodifiable(cells);

  final List<DashboardGridCell> cells;
  final int totalRows;

  DashboardGridCell? cellFor(String widgetId) {
    for (final cell in cells) {
      if (cell.widgetId == widgetId) return cell;
    }
    return null;
  }
}

/// 桌面与窄屏的列数切换阈值；600 像素本身仍属于窄屏。
int dashboardGridColumnsForWidth(double width) {
  return width <= DashboardGridLayoutEngine.compactBreakpoint
      ? DashboardGridLayoutEngine.compactColumns
      : DashboardGridLayoutEngine.desktopColumns;
}

/// 返回预设尺寸在指定列数下的原始占位，调用方仍需按实际列数 clamp。
///
/// 4 列及以下使用窄屏映射，其余列数使用桌面映射；任意中间列数由布局引擎
/// 统一收敛，避免出现宽度超过网格的单元格。
(int, int) dashboardGridSpanForSize(
  DashboardWidgetSize size, {
  required int columns,
}) {
  final compact = columns <= DashboardGridLayoutEngine.compactColumns;
  switch (size) {
    case DashboardWidgetSize.defaultSize:
      return (DashboardGridLayoutEngine.fallbackDefaultColumns, 1);
    case DashboardWidgetSize.small:
      return compact ? (2, 1) : (3, 1);
    case DashboardWidgetSize.medium:
      return compact ? (2, 1) : (6, 1);
    case DashboardWidgetSize.large:
      return compact ? (4, 2) : (6, 2);
    case DashboardWidgetSize.long:
      return compact ? (3, 1) : (9, 1);
    case DashboardWidgetSize.wide:
      return compact ? (4, 1) : (12, 1);
    case DashboardWidgetSize.tall:
      return compact ? (2, 2) : (3, 2);
  }
}

/// 纯二维网格布局引擎，不依赖组件目录、状态管理或 UI。
abstract final class DashboardGridLayoutEngine {
  static const int desktopColumns = 12;
  static const int compactColumns = 4;
  static const double compactBreakpoint = 600;
  static const int fallbackDefaultColumns = 6;
  static const int fallbackDefaultHeight = 1;

  /// 按输入顺序寻找每个组件的第一个可放置矩形。
  ///
  /// 每个组件都从 `(0, 0)` 开始逐行扫描，因此较高组件留下的第二行空位
  /// 可以被后续较矮组件复用。只支持自动补位，不保留用户指定的空白区域。
  static DashboardGridLayoutResult layout(
    List<DashboardGridSpec> widgets, {
    required int columns,
    Map<String, int>? defaultColumns,
    Map<String, int>? defaultHeights,
  }) {
    if (columns <= 0) {
      throw ArgumentError.value(columns, 'columns', '必须为正整数');
    }

    final cells = <DashboardGridCell>[];
    final occupiedRows = <Set<int>>[];
    var totalRows = 0;

    for (final widget in widgets) {
      final span = _resolveSpan(
        widget,
        columns: columns,
        defaultColumns: defaultColumns,
        defaultHeights: defaultHeights,
      );
      final width = span.$1;
      final height = span.$2;
      var placed = false;

      for (var y = 0; !placed; y++) {
        final maxX = columns - width;
        for (var x = 0; x <= maxX; x++) {
          if (!_canPlace(
            occupiedRows,
            x: x,
            y: y,
            width: width,
            height: height,
          )) {
            continue;
          }

          _markOccupied(occupiedRows, x: x, y: y, width: width, height: height);
          final cell = DashboardGridCell(
            widgetId: widget.widgetId,
            x: x,
            y: y,
            width: width,
            height: height,
          );
          cells.add(cell);
          totalRows = math.max(totalRows, cell.bottom);
          placed = true;
          break;
        }
      }
    }

    return DashboardGridLayoutResult(cells: cells, totalRows: totalRows);
  }

  /// 返回覆盖指定网格坐标的组件 id；空白或越界坐标返回 null。
  static String? hitTest(List<DashboardGridCell> cells, int x, int y) {
    for (final cell in cells) {
      if (cell.contains(x, y)) return cell.widgetId;
    }
    return null;
  }

  /// 解析并收敛单个组件的宽高，宽度范围为 1..columns，高度至少为 1。
  static (int, int) _resolveSpan(
    DashboardGridSpec widget, {
    required int columns,
    Map<String, int>? defaultColumns,
    Map<String, int>? defaultHeights,
  }) {
    var requestedWidth = 0;
    var requestedHeight = 1;

    if (widget.size == DashboardWidgetSize.defaultSize) {
      requestedWidth =
          widget.defaultColumns ??
          defaultColumns?[widget.widgetId] ??
          fallbackDefaultColumns;
      requestedHeight =
          widget.defaultHeight ??
          defaultHeights?[widget.widgetId] ??
          fallbackDefaultHeight;
    } else {
      final span = dashboardGridSpanForSize(widget.size, columns: columns);
      requestedWidth = span.$1;
      requestedHeight = span.$2;
    }

    return (
      math.max(1, math.min(columns, requestedWidth)),
      math.max(1, requestedHeight),
    );
  }

  static bool _canPlace(
    List<Set<int>> occupiedRows, {
    required int x,
    required int y,
    required int width,
    required int height,
  }) {
    for (var row = y; row < y + height; row++) {
      if (row >= occupiedRows.length) continue;
      final occupied = occupiedRows[row];
      for (var column = x; column < x + width; column++) {
        if (occupied.contains(column)) return false;
      }
    }
    return true;
  }

  static void _markOccupied(
    List<Set<int>> occupiedRows, {
    required int x,
    required int y,
    required int width,
    required int height,
  }) {
    while (occupiedRows.length < y + height) {
      occupiedRows.add(<int>{});
    }
    for (var row = y; row < y + height; row++) {
      for (var column = x; column < x + width; column++) {
        occupiedRows[row].add(column);
      }
    }
  }
}

/// 按命中卡片的位置计算拖拽后的完整 id 顺序。
///
/// 先移除被拖拽项，再在剩余列表中寻找目标，避免向前移动时目标索引偏移。
/// 不修改 [currentIds]；拖拽项、目标缺失或二者相同时返回等值副本。
List<String> reorderedWidgetIds(
  List<String> currentIds,
  String draggedId,
  String targetWidgetId, {
  required bool insertAfter,
}) {
  final result = List<String>.of(currentIds);
  final draggedIndex = result.indexOf(draggedId);
  if (draggedIndex < 0 || draggedId == targetWidgetId) return result;

  result.removeAt(draggedIndex);
  final targetIndex = result.indexOf(targetWidgetId);
  if (targetIndex < 0) return List<String>.of(currentIds);

  final insertionIndex = insertAfter ? targetIndex + 1 : targetIndex;
  result.insert(insertionIndex, draggedId);
  return result;
}

/// 宽度变化后按原 id 顺序重新流式归一化。
///
/// 不重排、不删除组件，也不保留旧像素坐标；返回的新单元格已按目标列数
/// 收敛宽度并消除重叠。可传 [width] 自动选择列数，或直接指定 [columns]；
/// 两者同时提供时以 [columns] 为准。
DashboardGridLayoutResult normalizeOrderForWidth(
  List<DashboardGridSpec> widgets, {
  double? width,
  int? columns,
  Map<String, int>? defaultColumns,
  Map<String, int>? defaultHeights,
}) {
  final resolvedColumns =
      columns ?? dashboardGridColumnsForWidth(width ?? double.infinity);
  return DashboardGridLayoutEngine.layout(
    widgets,
    columns: resolvedColumns,
    defaultColumns: defaultColumns,
    defaultHeights: defaultHeights,
  );
}

/// 计算扣除列间距后的单列像素宽度。
double gridColumnWidth(double containerWidth, int columns, double spacing) {
  if (columns <= 0) {
    throw ArgumentError.value(columns, 'columns', '必须为正整数');
  }
  return (containerWidth - (columns - 1) * spacing) / columns;
}

/// 计算跨 [heightUnits] 行的卡片高度，行间距只计入行与行之间。
double cellHeight(double rowHeight, int heightUnits, double spacing) {
  if (heightUnits <= 0) {
    throw ArgumentError.value(heightUnits, 'heightUnits', '必须为正整数');
  }
  return rowHeight * heightUnits + spacing * (heightUnits - 1);
}
