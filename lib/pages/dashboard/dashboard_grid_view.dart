import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/dashboard/dashboard_card_shell.dart';
import 'package:slime_works/pages/dashboard/dashboard_grid_layout.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 卡片内容构建器。网格只负责尺寸、位置与手势，不关心指标或业务数据。
typedef DashboardCardContentBuilder =
    Widget Function(
      BuildContext context,
      DashboardWidgetItem item,
      DashboardCardPlacement placement,
    );

/// 拖拽经过某张卡片时的插入位置。
class DashboardCardHover {
  const DashboardCardHover({
    required this.sectionId,
    required this.widgetId,
    required this.insertAfter,
    required this.horizontal,
  });

  final String sectionId;
  final String widgetId;
  final bool insertAfter;

  /// true 表示按左右插入，指示线为竖线；false 表示按上下插入。
  final bool horizontal;
}

/// 一个分区的响应式网格。
///
/// 不同种类组件可以混排，因此行高取该区所需的最大值，避免任何卡片溢出。
class DashboardSectionGrid extends StatelessWidget {
  const DashboardSectionGrid({
    super.key,
    required this.section,
    required this.items,
    required this.editing,
    required this.cardBuilder,
    required this.menuBuilder,
    required this.onRemove,
    required this.onAddWidgets,
    required this.onCardHover,
    required this.onCardLeave,
    required this.onSectionHover,
    required this.onDragStarted,
    required this.onActivateEditing,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.dragAnchor,
    this.hoverCardId,
    this.hoverInsertAfter = false,
    this.hoverHorizontal = true,
  });

  final DashboardSection section;
  final List<DashboardWidgetItem> items;
  final bool editing;
  final DashboardCardContentBuilder cardBuilder;
  final List<SmartContextMenuItem> Function(DashboardWidgetItem item)
  menuBuilder;
  final ValueChanged<String> onRemove;
  final VoidCallback onAddWidgets;
  final ValueChanged<DashboardCardHover> onCardHover;
  final ValueChanged<String> onCardLeave;
  final void Function(String sectionId, int targetIndex) onSectionHover;
  final void Function(String widgetId, Offset? anchor) onDragStarted;

  /// 非编辑态长按并移动超过阈值时，先进入编辑再启动同一次拖拽。
  final VoidCallback onActivateEditing;
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;

  /// 当前拖拽源卡片内的指针锚点；所有目标共用，不能读目标自身的按下位置。
  final Offset? dragAnchor;

  /// 只在目标卡片边缘绘制插入线，不移动网格中的任何卡片。
  final String? hoverCardId;
  final bool hoverInsertAfter;
  final bool hoverHorizontal;

  static const Map<String, int> _defaultColumns = {
    DashboardWidgets.cpu: 3,
    DashboardWidgets.memory: 3,
    DashboardWidgets.rx: 3,
    DashboardWidgets.tx: 3,
    DashboardWidgets.nodeRequests: 3,
    DashboardWidgets.ledgerInsight: 6,
    DashboardWidgets.powerInsight: 6,
    DashboardWidgets.mijiaInsight: 6,
    DashboardWidgets.clock: 6,
    DashboardWidgets.weather: 6,
    DashboardWidgets.temperature: 3,
  };

  static double rowHeightForItems(Iterable<DashboardWidgetItem> items) {
    var height = scaleW(150);
    for (final item in items) {
      final kind = DashboardWidgetCatalog.byId[item.widgetId]?.kind;
      height = switch (kind) {
        DashboardWidgetKind.insight => height < scaleW(184) ? scaleW(184) : height,
        // 功能卡默认要保留两行说明和「进入」，不能再按 168 的压缩行高排版。
        DashboardWidgetKind.feature => height < scaleW(196) ? scaleW(196) : height,
        DashboardWidgetKind.metric => height,
        null => height,
      };
    }
    return height;
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      if (!editing) return SizedBox(height: AppTheme.metrics.kSpace12);
      return _DropZone(
        sectionId: section.id,
        targetIndex: 0,
        height: scaleW(82),
        onHover: onSectionHover,
        child: InkWell(
          key: ValueKey('dashboard-empty-add-${section.id}'),
          borderRadius: AppTheme.metrics.radiusCard,
          onTap: onAddWidgets,
          child: CustomPaint(
            painter: _DashedRectPainter(
              color: AppSemantic.of(context).accentContainerBorder,
              radius: scaleR(12),
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.add, size: AppTheme.metrics.iconSize18),
                  SizedBox(width: AppTheme.metrics.kSpace6),
                  const Text('添加组件到此分区'),
                ],
              ),
            ),
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final columns = dashboardGridColumnsForWidth(width);
        final compact = columns <= DashboardGridLayoutEngine.compactColumns;
        final spacing = AppTheme.metrics.kSpace12;
        final rowHeight = rowHeightForItems(items);
        final defaultColumns = <String, int>{
          for (final entry in _defaultColumns.entries)
            entry.key: compact && entry.value == 3 ? 2 : entry.value,
          for (final definition in DashboardWidgetCatalog.all)
            if (definition.kind == DashboardWidgetKind.feature)
              definition.id: compact ? 2 : 4,
        };
        final specs = [
          for (final item in items)
            DashboardGridSpec(
              widgetId: item.widgetId,
              size: item.size,
              defaultColumns: defaultColumns[item.widgetId],
            ),
        ];
        final result = DashboardGridLayoutEngine.layout(
          specs,
          columns: columns,
          defaultColumns: defaultColumns,
        );
        final columnWidth = gridColumnWidth(width, columns, spacing);
        final gridHeight = result.totalRows == 0
            ? 0.0
            : cellHeight(rowHeight, result.totalRows, spacing);

        return Column(
          children: [
            SizedBox(
              width: width,
              height: gridHeight,
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  for (final item in items)
                    if (result.cellFor(item.widgetId) case final cell?)
                      Positioned(
                        key: ValueKey('dashboard-position-${item.widgetId}'),
                        left: cell.x * (columnWidth + spacing),
                        top: cell.y * (rowHeight + spacing),
                        width:
                            cell.width * columnWidth +
                            (cell.width - 1) * spacing,
                        height: cellHeight(rowHeight, cell.height, spacing),
                        child: _GridCard(
                          item: item,
                          sectionId: section.id,
                          width:
                              cell.width * columnWidth +
                              (cell.width - 1) * spacing,
                          height: cellHeight(rowHeight, cell.height, spacing),
                          compact: compact,
                          editing: editing,
                          cardBuilder: cardBuilder,
                          menuItems: menuBuilder(item),
                          onRemove: () => onRemove(item.widgetId),
                          onCardHover: onCardHover,
                          onCardLeave: onCardLeave,
                          onDragStarted: onDragStarted,
                          onActivateEditing: onActivateEditing,
                          onDragUpdate: onDragUpdate,
                          onDragEnd: onDragEnd,
                          dragAnchor: dragAnchor,
                          showInsertIndicator:
                              hoverCardId == item.widgetId,
                          insertAfter: hoverInsertAfter,
                          horizontal: hoverHorizontal,
                        ),
                      ),
                ],
              ),
            ),
            if (editing)
              _DropZone(
                sectionId: section.id,
                targetIndex: items.length,
                height: scaleW(30),
                onHover: onSectionHover,
                child: Center(
                  child: Text(
                    '拖到此处放到分区末尾',
                    style: AppTextStyles.caption(context),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// 空分区或分区末尾的放置区。只有命中这里时才使用“追加”目标，
/// 不会与卡片自身的左右/上下插入位竞争。
class _DropZone extends StatelessWidget {
  const _DropZone({
    required this.sectionId,
    required this.targetIndex,
    required this.height,
    required this.onHover,
    required this.child,
  });

  final String sectionId;
  final int targetIndex;
  final double height;
  final void Function(String sectionId, int targetIndex) onHover;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onMove: (_) => onHover(sectionId, targetIndex),
      builder: (context, candidateData, rejectedData) {
        final active = candidateData.isNotEmpty;
        return AnimatedContainer(
          duration: AppMotion.fast,
          height: height,
          margin: EdgeInsets.only(top: AppTheme.metrics.kSpace4),
          decoration: BoxDecoration(
            color: active
                ? AppSemantic.of(
                    context,
                  ).accentContainer.withValues(alpha: 0.45)
                : Colors.transparent,
            borderRadius: AppTheme.metrics.radiusControl,
            border: active
                ? Border.all(color: AppSemantic.of(context).accent)
                : null,
          ),
          child: child,
        );
      },
    );
  }
}

class _GridCard extends StatefulWidget {
  const _GridCard({
    required this.item,
    required this.sectionId,
    required this.width,
    required this.height,
    required this.compact,
    required this.editing,
    required this.cardBuilder,
    required this.menuItems,
    required this.onRemove,
    required this.onCardHover,
    required this.onCardLeave,
    required this.onDragStarted,
    required this.onActivateEditing,
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.dragAnchor,
    required this.showInsertIndicator,
    required this.insertAfter,
    required this.horizontal,
  });

  final DashboardWidgetItem item;
  final String sectionId;
  final double width;
  final double height;
  final bool compact;
  final bool editing;
  final DashboardCardContentBuilder cardBuilder;
  final List<SmartContextMenuItem> menuItems;
  final VoidCallback onRemove;
  final ValueChanged<DashboardCardHover> onCardHover;
  final ValueChanged<String> onCardLeave;
  final void Function(String widgetId, Offset? anchor) onDragStarted;

  /// 长按后的位移超过 20px 时触发一次，非编辑态借此自动进入编辑。
  final VoidCallback onActivateEditing;
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;
  final Offset? dragAnchor;
  final bool showInsertIndicator;
  final bool insertAfter;
  final bool horizontal;

  @override
  State<_GridCard> createState() => _GridCardState();
}

class _GridCardState extends State<_GridCard> {
  bool _menuOpen = false;
  Offset? _pointerDownAnchor;
  Offset? _pointerDownPosition;
  Offset? _latestPointerPosition;

  /// 本次拖拽是否已越过 20px 激活阈值；编辑态下开始拖拽即视为已激活。
  bool _dragActivated = false;
  final GlobalKey<DashboardCardMenuAnchorState> _menuAnchorKey =
      GlobalKey<DashboardCardMenuAnchorState>();

  void _handlePointerDown(PointerDownEvent event) {
    _pointerDownAnchor = event.localPosition;
    _pointerDownPosition = event.position;
    _latestPointerPosition = event.position;
    if (event.buttons == kSecondaryButton) _openContextMenu();
  }

  void _handlePointerMove(PointerMoveEvent event) {
    _latestPointerPosition = event.position;
  }

  void _handleDragStarted() {
    _dragActivated = widget.editing;
    widget.onDragStarted(widget.item.widgetId, _pointerDownAnchor);
  }

  void _openContextMenu() {
    unawaited(_menuAnchorKey.currentState?.open());
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    final down = _pointerDownPosition;
    final pointer = _latestPointerPosition ?? details.globalPosition;
    if (!_dragActivated &&
        down != null &&
        (pointer - down).distance > 20) {
      _dragActivated = true;
      widget.onActivateEditing();
    }
    widget.onDragUpdate(pointer);
  }

  void _handleDragEnd(DraggableDetails details) {
    final activated = _dragActivated;
    widget.onDragEnd(details.wasAccepted && activated);
    if (!activated) {
      // 长按后没有移动：等拖拽浮层移除、原卡恢复后的下一帧再截图开菜单。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _openContextMenu();
      });
    }
    _dragActivated = false;
    _pointerDownPosition = null;
    _latestPointerPosition = null;
  }

  Offset _cardDragAnchorStrategy(
    Draggable<Object> draggable,
    BuildContext context,
    Offset position,
  ) {
    return _pointerDownAnchor ??
        childDragAnchorStrategy(draggable, context, position);
  }

  @override
  Widget build(BuildContext context) {
    final placement = DashboardCardPlacement(
      width: widget.width,
      height: widget.height,
      size: widget.item.size,
      compact: widget.compact,
    );
    final content = widget.cardBuilder(context, widget.item, placement);
    final s = AppSemantic.of(context);

    final Widget displayCard = KeyedSubtree(
      key: ValueKey('dashboard-widget-${widget.item.widgetId}'),
      child: content,
    );
    // 拖拽识别器与 DragTarget 在编辑切换时保持同一棵树，避免长按后进入
    // 编辑态导致识别器重建、本次拖拽被取消。
    final Widget card = DragTarget<String>(
      onWillAcceptWithDetails: (_) => true,
      onMove: _handleTargetMove,
      onLeave: (_) => widget.onCardLeave(widget.item.widgetId),
      builder: (context, candidateData, rejectedData) {
        return Stack(
          clipBehavior: Clip.none,
          children: [
            LongPressDraggable<String>(
              data: widget.item.widgetId,
              delay: kLongPressTimeout,
              dragAnchorStrategy: _cardDragAnchorStrategy,
              feedback: _buildFeedback(context, placement),
              childWhenDragging: const _DashboardDropPlaceholder(),
              onDragStarted: _handleDragStarted,
              onDragUpdate: _handleDragUpdate,
              onDragEnd: _handleDragEnd,
              child: displayCard,
            ),
            if (widget.editing)
              Positioned.fill(
                child: IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: AppTheme.metrics.radiusCard,
                      border: Border.all(
                        color: s.accent.withValues(alpha: 0.55),
                        width: AppTheme.metrics.strokeRegular,
                      ),
                    ),
                  ),
                ),
              ),
            if (widget.showInsertIndicator)
              Positioned.fill(
                child: IgnorePointer(
                  child: _buildInsertIndicator(s),
                ),
              ),
            // 操作按钮位于 Draggable 子树之外，点击删除/菜单不会启动拖拽。
            if (widget.editing && !_menuOpen)
              Positioned(
                top: AppTheme.metrics.kSpace8,
                right: AppTheme.metrics.kSpace8,
                child: DashboardEditControls(
                  widgetId: widget.item.widgetId,
                  title:
                      DashboardWidgetCatalog
                          .byId[widget.item.widgetId]
                          ?.displayTitle ??
                      widget.item.widgetId,
                  onRemove: widget.onRemove,
                ),
              ),
          ],
        );
      },
    );

    return DashboardCardMenuAnchor(
      key: _menuAnchorKey,
      items: widget.menuItems,
      onOpenChanged: (open) {
        if (!mounted || open == _menuOpen) return;
        setState(() => _menuOpen = open);
      },
      child: Listener(
        onPointerDown: _handlePointerDown,
        onPointerMove: _handlePointerMove,
        child: card,
      ),
    );
  }

  Widget _buildInsertIndicator(AppSemantic s) {
    final accent = s.accent;
    final m = AppTheme.metrics;
    final radius = BorderRadius.circular(scaleR(2));
    final vertical = !widget.horizontal;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: vertical ? 10 : (widget.insertAfter ? null : -7),
          right: vertical ? 10 : (widget.insertAfter ? -7 : null),
          top: vertical ? (widget.insertAfter ? null : -7) : 8,
          bottom: vertical ? (widget.insertAfter ? -7 : null) : 8,
          child: Container(
            key: ValueKey(
              'dashboard-drop-indicator-${widget.item.widgetId}',
            ),
            width: vertical ? null : m.kSpace4,
            height: vertical ? m.kSpace4 : null,
            decoration: BoxDecoration(color: accent, borderRadius: radius),
          ),
        ),
      ],
    );
  }

  void _handleTargetMove(DragTargetDetails<String> details) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    // details.offset 是反馈浮层左上角，不是指针；加回源卡片内的按下锚点，
    // 才能得到真实指针在目标卡片中的位置。
    final anchor = widget.dragAnchor ?? Offset.zero;
    final local = box.globalToLocal(details.offset + anchor);
    final dx = (local.dx - box.size.width / 2).abs() / box.size.width;
    final dy = (local.dy - box.size.height / 2).abs() / box.size.height;
    final after = dx >= dy
        ? local.dx > box.size.width / 2
        : local.dy > box.size.height / 2;
    // 指示线方向与前后判定使用同一根轴，避免宽卡下半部被判定为
    // 上下插入、却在右侧画竖线。
    final horizontal = dx >= dy;
    widget.onCardHover(
      DashboardCardHover(
        sectionId: widget.sectionId,
        widgetId: widget.item.widgetId,
        insertAfter: after,
        horizontal: horizontal,
      ),
    );
  }

  Widget _buildFeedback(
    BuildContext context,
    DashboardCardPlacement placement,
  ) {
    return Material(
      color: Colors.transparent,
      child: Transform.scale(
        scale: 1.02,
        child: SizedBox(
          key: ValueKey('dashboard-drag-feedback-${widget.item.widgetId}'),
          width: widget.width,
          height: widget.height,
          child: Opacity(
            opacity: 0.94,
            child: widget.cardBuilder(context, widget.item, placement),
          ),
        ),
      ),
    );
  }
}

class _DashboardDropPlaceholder extends StatelessWidget {
  const _DashboardDropPlaceholder();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: s.accentContainer.withValues(alpha: 0.38),
        borderRadius: AppTheme.metrics.radiusCard,
        border: Border.all(
          color: s.accent.withValues(alpha: 0.65),
          width: AppTheme.metrics.strokeRegular,
        ),
      ),
    );
  }
}

class _DashedRectPainter extends CustomPainter {
  const _DashedRectPainter({required this.color, required this.radius});

  final Color color;
  final double radius;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      // 空分区虚线框的描边宽度不属于六档描边，随几何保留
      ..strokeWidth = 1.2;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(radius),
    );
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = (distance + 6).clamp(0.0, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance += 11;
      }
    }
  }

  @override
  bool shouldRepaint(covariant _DashedRectPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.radius != radius;
}
