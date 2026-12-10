import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart' show kLongPressTimeout;
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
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
  });

  final String sectionId;
  final String widgetId;
  final bool insertAfter;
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
    required this.onDragUpdate,
    required this.onDragEnd,
    this.dragAnchor,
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
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;

  /// 当前拖拽源卡片内的指针锚点；所有目标共用，不能读目标自身的按下位置。
  final Offset? dragAnchor;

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
    var height = 150.0;
    for (final item in items) {
      final kind = DashboardWidgetCatalog.byId[item.widgetId]?.kind;
      height = switch (kind) {
        DashboardWidgetKind.insight => height < 184 ? 184 : height,
        DashboardWidgetKind.feature => height < 168 ? 168 : height,
        DashboardWidgetKind.metric => height,
        null => height,
      };
    }
    return height;
  }

  @override
  Widget build(BuildContext context) {
    if (items.isEmpty) {
      if (!editing) return const SizedBox(height: 12);
      return _DropZone(
        sectionId: section.id,
        targetIndex: 0,
        height: 82,
        onHover: onSectionHover,
        child: InkWell(
          key: ValueKey('dashboard-empty-add-${section.id}'),
          borderRadius: AppTheme.metrics.radiusCard,
          onTap: onAddWidgets,
          child: CustomPaint(
            painter: _DashedRectPainter(
              color: AppSemantic.of(context).accentContainerBorder,
              radius: 12,
            ),
            child: Center(
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.add, size: 18),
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
                          onDragUpdate: onDragUpdate,
                          onDragEnd: onDragEnd,
                          dragAnchor: dragAnchor,
                        ),
                      ),
                ],
              ),
            ),
            if (editing)
              _DropZone(
                sectionId: section.id,
                targetIndex: items.length,
                height: 30,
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
          margin: const EdgeInsets.only(top: 4),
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
    required this.onDragUpdate,
    required this.onDragEnd,
    required this.dragAnchor,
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
  final ValueChanged<Offset> onDragUpdate;
  final ValueChanged<bool> onDragEnd;
  final Offset? dragAnchor;

  @override
  State<_GridCard> createState() => _GridCardState();
}

class _GridCardState extends State<_GridCard> {
  bool _menuOpen = false;
  Offset? _pointerDownAnchor;

  void _handleDragStarted() {
    widget.onDragStarted(widget.item.widgetId, _pointerDownAnchor);
  }

  void _handleDragUpdate(DragUpdateDetails details) {
    widget.onDragUpdate(details.globalPosition);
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
    Widget card = displayCard;

    if (widget.editing) {
      card = DragTarget<String>(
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
                onDragEnd: (details) => widget.onDragEnd(details.wasAccepted),
                child: displayCard,
              ),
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
              // 操作按钮位于 Draggable 子树之外，长按删除/菜单不会启动拖拽。
              if (!_menuOpen)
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
    }

    return DashboardCardMenuAnchor(
      items: widget.menuItems,
      gestureActivation: !widget.editing,
      onOpenChanged: (open) {
        if (!widget.editing || !mounted || open == _menuOpen) return;
        setState(() => _menuOpen = open);
      },
      child: Listener(
        onPointerDown: (event) => _pointerDownAnchor = event.localPosition,
        child: card,
      ),
    );
  }

  void _handleTargetMove(DragTargetDetails<String> details) {
    final box = context.findRenderObject() as RenderBox?;
    if (box == null) return;
    // details.offset 是浮层左上角，不是指针；childDragAnchorStrategy 下需加回
    // 拖拽起点在原卡片内的 anchor，才能得到真实指针的全局坐标。
    final anchor = widget.dragAnchor ?? Offset.zero;
    final local = box.globalToLocal(details.offset + anchor);
    final dx = (local.dx - box.size.width / 2).abs() / box.size.width;
    final dy = (local.dy - box.size.height / 2).abs() / box.size.height;
    final after = dx >= dy
        ? local.dx > box.size.width / 2
        : local.dy > box.size.height / 2;
    widget.onCardHover(
      DashboardCardHover(
        sectionId: widget.sectionId,
        widgetId: widget.item.widgetId,
        insertAfter: after,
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
