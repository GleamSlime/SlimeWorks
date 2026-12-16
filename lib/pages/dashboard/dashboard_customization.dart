import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

/// 组件库底部面板。已添加项仍保留在列表中，方便确认当前布局。
Future<void> showDashboardWidgetCatalog({
  required BuildContext context,
  required DashboardLayoutService layout,
  required bool remoteMode,
  required bool localNodeEnabled,
  String? sectionId,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (context) => _DashboardCatalogSheet(
      layout: layout,
      remoteMode: remoteMode,
      localNodeEnabled: localNodeEnabled,
      initialSectionId: sectionId,
    ),
  );
}

class _DashboardCatalogSheet extends StatefulWidget {
  final DashboardLayoutService layout;
  final bool remoteMode;
  final bool localNodeEnabled;
  final String? initialSectionId;

  const _DashboardCatalogSheet({
    required this.layout,
    required this.remoteMode,
    required this.localNodeEnabled,
    required this.initialSectionId,
  });

  @override
  State<_DashboardCatalogSheet> createState() => _DashboardCatalogSheetState();
}

class _DashboardCatalogSheetState extends State<_DashboardCatalogSheet> {
  String? _targetSectionId;

  @override
  void initState() {
    super.initState();
    final document = widget.layout.document;
    _targetSectionId =
        document?.sectionById(widget.initialSectionId ?? '')?.id ??
        document?.sections.firstOrNull?.id;
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Obx(() {
      final layout = widget.layout;
      final groups = <DashboardWidgetKind, List<DashboardWidgetDefinition>>{};
      for (final definition in DashboardWidgetCatalog.all) {
        if (!DashboardLayoutService.isRenderable(
          definition,
          remoteMode: widget.remoteMode,
          localNodeEnabled: widget.localNodeEnabled,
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
      final document = layout.document;
      final sections = document?.sections ?? const <DashboardSection>[];
      if (!sections.any((section) => section.id == _targetSectionId)) {
        _targetSectionId = sections.firstOrNull?.id;
      }
      final targetTitle = document == null || _targetSectionId == null
          ? null
          : document.sectionById(_targetSectionId!)?.title;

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
                              targetTitle == null
                                  ? '添加状态监控、业务概览或功能入口'
                                  : '将组件添加到“$targetTitle”',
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
                if (sections.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      m.kSpace20,
                      0,
                      m.kSpace20,
                      m.kSpace8,
                    ),
                    child: Row(
                      children: [
                        Text('添加到分区', style: AppTextStyles.caption(context)),
                        SizedBox(width: m.kSpace12),
                        Expanded(
                          child: DropdownButtonHideUnderline(
                            child: AppDropdownButton<String>(
                              key: const ValueKey(
                                'dashboard-catalog-target-section',
                              ),
                              isExpanded: true,
                              value: _targetSectionId,
                              items: [
                                for (final section in sections)
                                  DropdownMenuItem(
                                    value: section.id,
                                    child: Text(
                                      section.title,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                              ],
                              onChanged: (value) {
                                if (value == null) return;
                                setState(() => _targetSectionId = value);
                              },
                            ),
                          ),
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
                              onAdd: () {
                                final target = _targetSectionId;
                                if (target == null) return;
                                final current = layout.document;
                                final source = layout.mutationContext;
                                if (current == null || source == null) return;
                                final next = current.addWidget(
                                  target,
                                  DashboardWidgetItem(widgetId: definition.id),
                                );
                                unawaited(
                                  layout.updateDocument(next, source: source),
                                );
                              },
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
    });
  }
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
