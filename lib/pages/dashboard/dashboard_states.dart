import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';

/// 布局尚未就绪时的统一错误页，保留下拉刷新和重试入口。
class DashboardInitError extends StatelessWidget {
  const DashboardInitError({
    super.key,
    required this.error,
    required this.onRetry,
  });

  final Object error;
  final Future<void> Function() onRetry;

  @override
  Widget build(BuildContext context) {
    return AppPullRefresh(
      onRefresh: onRetry,
      child: RefreshableEmptyView(
        onRefresh: onRetry,
        child: AsyncErrorView(error: error, onRetry: onRetry),
      ),
    );
  }
}

/// 当前分区没有可显示卡片时的布局引导。
class DashboardEmptyLayout extends StatelessWidget {
  const DashboardEmptyLayout({
    super.key,
    required this.configured,
    required this.onOpenCatalog,
    required this.onEnableEditing,
  });

  final bool configured;
  final Future<void> Function() onOpenCatalog;
  final VoidCallback onEnableEditing;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onLongPress: onEnableEditing,
      child: AppCard(
        fullWidth: true,
        onTap: onOpenCatalog,
        child: EmptyState(
          compact: true,
          icon: StrokeIcons.gridView,
          title: configured ? '当前没有可显示的组件' : '还没有添加组件',
          description: configured
              ? '布局已保留；切换回本机、开启节点服务或恢复访问权限后会自动显示。'
              : '从组件库选择系统状态、业务概览或常用功能入口。',
          action: AnimatedButton(
            onTap: onOpenCatalog,
            icon: StrokeIcons.add,
            label: configured ? '打开组件库' : '添加第一个组件',
          ),
        ),
      ),
    );
  }
}

/// 节点布局同步状态；订阅仍收敛在布局服务上。
class DashboardSyncStatusView extends StatelessWidget {
  const DashboardSyncStatusView({super.key, required this.layout});

  final DashboardLayoutService layout;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final status = layout.syncStatus.value;
      if (status == DashboardSyncStatus.local) {
        return const SizedBox.shrink();
      }
      final label = switch (status) {
        DashboardSyncStatus.loading => '正在读取节点布局',
        DashboardSyncStatus.synced => '布局已同步',
        DashboardSyncStatus.saving => '正在保存布局',
        DashboardSyncStatus.dirty => '有未同步的修改',
        DashboardSyncStatus.error => '同步失败，修改已保留',
        DashboardSyncStatus.unsupported => '当前节点不支持布局同步',
        DashboardSyncStatus.local => '',
      };
      final issue =
          status == DashboardSyncStatus.error ||
          status == DashboardSyncStatus.unsupported;
      final s = AppSemantic.of(context);
      return Align(
        alignment: Alignment.centerLeft,
        child: Tooltip(
          message: layout.syncError.value,
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                label,
                key: const ValueKey('dashboard-sync-status'),
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: issue ? s.danger.color : s.textTertiary),
              ),
              if (issue)
                TextButton(
                  key: const ValueKey('dashboard-sync-retry'),
                  onPressed: () => unawaited(layout.retrySync()),
                  child: const Text('重试'),
                ),
            ],
          ),
        ),
      );
    });
  }
}
