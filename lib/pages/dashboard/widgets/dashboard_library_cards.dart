import 'dart:async';

import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/widget/library_widget_snapshot.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/collection/library/components/library_widget_card.dart';
import 'package:slime_works/pages/dashboard/widgets/dashboard_insight_cards.dart';

/// 概览布局中的书库小组件卡片：与书库首页组件共用同一份数据服务。
class DashboardLibraryCard extends StatefulWidget {
  const DashboardLibraryCard({
    super.key,
    required this.widgetId,
    required this.onTap,
    this.refreshController,
  });

  final String widgetId;
  final VoidCallback onTap;
  final DashboardRefreshController? refreshController;

  @override
  State<DashboardLibraryCard> createState() => _DashboardLibraryCardState();
}

class _DashboardLibraryCardState extends State<DashboardLibraryCard>
    implements DashboardRefreshable {
  LibraryWidgetService? get _service {
    if (!GetIt.I.isRegistered<LibraryWidgetService>()) return null;
    return GetIt.I<LibraryWidgetService>();
  }

  @override
  void initState() {
    super.initState();
    widget.refreshController?.add(this);
    final service = _service;
    if (service != null) unawaited(service.refresh());
  }

  @override
  void dispose() {
    widget.refreshController?.remove(this);
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant DashboardLibraryCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.refreshController != widget.refreshController) {
      oldWidget.refreshController?.remove(this);
      widget.refreshController?.add(this);
    }
  }

  @override
  Future<void> refresh() async {
    await _service?.refresh(force: true);
  }

  @override
  Widget build(BuildContext context) {
    final category = LibraryWidgetCategory.fromDashboardWidgetId(
      widget.widgetId,
    );
    if (category == null) return const SizedBox.shrink();
    final service = _service;
    final m = AppTheme.metrics;
    final content = Container(
      padding: EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radiusCard),
      child: service == null
          ? LibraryWidgetContent(
              category: category,
              snapshot: null,
              loading: false,
              failed: false,
              onRetry: () {},
              maxItems: 4,
              compact: true,
            )
          : Obx(() {
              return LibraryWidgetContent(
                category: category,
                snapshot: service.snapshot.value,
                loading: service.loading.value,
                failed: service.failed.value,
                errorCode: service.errorCode.value,
                onRetry: () => unawaited(service.refresh(force: true)),
                maxItems: 4,
                compact: true,
              );
            }),
    );
    return GestureDetector(
      key: ValueKey('dashboard-library-card-${category.name}'),
      behavior: HitTestBehavior.opaque,
      onTap: widget.onTap,
      child: content,
    );
  }
}
