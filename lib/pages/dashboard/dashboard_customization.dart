import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 编辑态卡片的手势与操作层。普通模式不覆盖任何按钮，避免影响卡片点击。
class DashboardEditableItem extends StatelessWidget {
  final String widgetId;
  final String title;
  final bool editing;
  final VoidCallback onLongPress;
  final VoidCallback onRemove;
  final ValueChanged<String> onReorder;
  final Widget child;

  const DashboardEditableItem({
    super.key,
    required this.widgetId,
    required this.title,
    required this.editing,
    required this.onLongPress,
    required this.onRemove,
    required this.onReorder,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final content = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onLongPress: editing ? null : onLongPress,
      child: Stack(
        children: [
          child,
          if (editing) ...[
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: AppTheme.metrics.radiusCard,
                    border: Border.all(
                      color: AppSemantic.of(
                        context,
                      ).accent.withValues(alpha: 0.55),
                      width: AppTheme.metrics.strokeRegular,
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: AppTheme.metrics.kSpace8,
              right: AppTheme.metrics.kSpace8,
              child: _EditControls(
                widgetId: widgetId,
                title: title,
                onRemove: onRemove,
              ),
            ),
          ],
        ],
      ),
    );

    if (!editing) {
      return KeyedSubtree(
        key: ValueKey('dashboard-widget-$widgetId'),
        child: content,
      );
    }

    return KeyedSubtree(
      key: ValueKey('dashboard-widget-$widgetId'),
      child: DragTarget<String>(
        onWillAcceptWithDetails: (details) => details.data != widgetId,
        onAcceptWithDetails: (details) => onReorder(details.data),
        builder: (context, candidateData, rejectedData) {
          final highlighted = candidateData.isNotEmpty;
          return AnimatedScale(
            scale: highlighted ? 0.97 : 1,
            duration: AppMotion.fast,
            child: content,
          );
        },
      ),
    );
  }
}

class _EditControls extends StatelessWidget {
  final String widgetId;
  final String title;
  final VoidCallback onRemove;

  const _EditControls({
    required this.widgetId,
    required this.title,
    required this.onRemove,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      decoration: BoxDecoration(
        color: s.surface.withValues(alpha: 0.94),
        borderRadius: m.radiusPill,
        border: Border.all(color: s.accentContainerBorder),
        boxShadow: [BoxShadow(color: s.shadowKey, blurRadius: m.kSpace8)],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Draggable<String>(
            key: ValueKey('dashboard-drag-$widgetId'),
            data: widgetId,
            feedback: Material(
              color: Colors.transparent,
              child: Container(
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace12,
                  vertical: m.kSpace8,
                ),
                decoration: BoxDecoration(
                  color: s.accentContainer,
                  borderRadius: m.radiusPill,
                  border: Border.all(color: s.accentContainerBorder),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DrawIcon(
                      StrokeIcons.sort,
                      size: m.iconSize16,
                      color: s.accentText,
                    ),
                    SizedBox(width: m.kSpace6),
                    Text(title, style: AppTextStyles.rowTitle(context)),
                  ],
                ),
              ),
            ),
            child: Tooltip(
              message: '拖动排序',
              child: Padding(
                padding: EdgeInsets.all(m.kSpace6),
                child: DrawIcon(
                  StrokeIcons.sort,
                  size: m.iconSize16,
                  color: s.textSecondary,
                ),
              ),
            ),
          ),
          GestureDetector(
            key: ValueKey('dashboard-remove-$widgetId'),
            behavior: HitTestBehavior.opaque,
            onTap: onRemove,
            child: Tooltip(
              message: '移除$title',
              child: Padding(
                padding: EdgeInsets.all(m.kSpace6),
                child: DrawIcon(
                  StrokeIcons.close,
                  size: m.iconSize16,
                  color: s.danger.color,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 组件库底部面板。已添加项仍保留在列表中，方便确认当前布局。
Future<void> showDashboardWidgetCatalog({
  required BuildContext context,
  required DashboardLayoutService layout,
  required bool remoteMode,
  required bool localNodeEnabled,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) {
      final s = AppSemantic.of(context);
      final m = AppTheme.metrics;
      final groups = <DashboardWidgetKind, List<DashboardWidgetDefinition>>{};
      for (final definition in DashboardWidgetCatalog.all) {
        if (!DashboardLayoutService.isRenderable(
          definition,
          remoteMode: remoteMode,
          localNodeEnabled: localNodeEnabled,
        )) {
          continue;
        }
        groups.putIfAbsent(definition.kind, () => []).add(definition);
      }
      final groupLabels = {
        DashboardWidgetKind.metric: '系统状态',
        DashboardWidgetKind.insight: '业务概览',
        DashboardWidgetKind.feature: '功能入口',
      };

      return SizedBox(
        height: MediaQuery.sizeOf(context).height * 0.76,
        child: SafeArea(
          top: false,
          child: Container(
            decoration: AppCard.glassDecoration(
              context,
              borderRadius: m.radiusOverlay,
              color: s.surface,
            ),
            child: Column(
              children: [
                SizedBox(height: m.kSpace10),
                Container(
                  width: m.kSpace40,
                  height: m.kSpace4,
                  decoration: BoxDecoration(
                    color: s.hairline,
                    borderRadius: m.radiusPill,
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    m.kSpace20,
                    m.kSpace12,
                    m.kSpace12,
                    m.kSpace8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '组件库',
                              style: AppTextStyles.sectionTitle(context),
                            ),
                            SizedBox(height: m.kSpace2),
                            Text(
                              '添加状态监控、业务概览或功能入口',
                              style: AppTextStyles.caption(context),
                            ),
                          ],
                        ),
                      ),
                      TextButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: Obx(
                    () => ListView(
                      padding: EdgeInsets.fromLTRB(
                        m.kSpace20,
                        m.kSpace8,
                        m.kSpace20,
                        m.kSpace24,
                      ),
                      children: [
                        for (final entry in groups.entries) ...[
                          Padding(
                            padding: EdgeInsets.only(
                              top: m.kSpace12,
                              bottom: m.kSpace8,
                            ),
                            child: Text(
                              groupLabels[entry.key]!,
                              style: AppTextStyles.overline(context),
                            ),
                          ),
                          for (final definition in entry.value)
                            _CatalogTile(
                              definition: definition,
                              added: layout.contains(definition.id),
                              onAdd: () => layout.add(definition.id),
                            ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}

class _CatalogTile extends StatelessWidget {
  final DashboardWidgetDefinition definition;
  final bool added;
  final VoidCallback onAdd;

  const _CatalogTile({
    required this.definition,
    required this.added,
    required this.onAdd,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace8),
      child: Material(
        color: s.surfaceSunken,
        borderRadius: m.radiusCard,
        child: InkWell(
          borderRadius: m.radiusCard,
          onTap: added ? null : onAdd,
          child: Padding(
            padding: EdgeInsets.all(m.kSpace12),
            child: Row(
              children: [
                Container(
                  width: m.kSpace40,
                  height: m.kSpace40,
                  decoration: BoxDecoration(
                    color: s.accentContainer,
                    borderRadius: m.radiusControl,
                  ),
                  child: Center(
                    child: DrawIcon(
                      definition.displayIcon,
                      size: m.iconSize20,
                      color: s.accentText,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        definition.displayTitle,
                        style: AppTextStyles.rowTitle(context),
                      ),
                      SizedBox(height: m.kSpace2),
                      Text(
                        definition.description,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                ),
                SizedBox(width: m.kSpace8),
                if (added)
                  const StatusChip(
                    label: '已添加',
                    tone: Tone.success,
                    dense: true,
                  )
                else
                  IconButton(
                    key: ValueKey('dashboard-add-${definition.id}'),
                    onPressed: onAdd,
                    tooltip: '添加${definition.displayTitle}',
                    icon: DrawIcon(
                      StrokeIcons.addCircle,
                      size: m.iconSize22,
                      color: s.accentText,
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
