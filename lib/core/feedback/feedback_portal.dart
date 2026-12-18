import 'package:material_ui/material_ui.dart';

import 'package:go_router/go_router.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/glass_surface.dart';

import 'feedback_animated_list.dart';
import 'feedback_cards.dart';
import 'feedback_center.dart';
import 'feedback_overlay_layer.dart';
import 'feedback_store.dart';
import 'task_center.dart';
import 'task_dock.dart';

/// 全局反馈的唯一根级承载层，必须包在 MaterialApp.builder 中。
///
/// Message / Toast 均为 Positioned 浮层，不插入任何 Scaffold body，
/// 因此消息出现或消失不会改变页面内容的位置与可用高度。
class FeedbackPortal extends StatefulWidget {
  const FeedbackPortal({
    super.key,
    required this.child,
    this.taskCenter,
    this.onTaskCancel,
    this.taskDockRouter,
  });

  final Widget child;
  final TaskCenter? taskCenter;
  final ValueChanged<String>? onTaskCancel;

  /// 测试或多 Router 场景显式指定任务坞路由，默认回退全局 GoRouter。
  final GoRouter? taskDockRouter;

  @override
  State<FeedbackPortal> createState() => _FeedbackPortalState();
}

class _FeedbackPortalState extends State<FeedbackPortal> {
  FeedbackCenter? _center;
  late final OverlayEntry _portalEntry = OverlayEntry(
    builder: (_) => _buildPortalContent(),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final next = FeedbackStore.instance;
    if (!identical(_center, next)) {
      _center?.removeListener(_onChanged);
      _center = next..addListener(_onChanged);
    }
  }

  void _onChanged() {
    if (!mounted) return;
    _portalEntry.markNeedsBuild();
  }

  @override
  void didUpdateWidget(covariant FeedbackPortal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _portalEntry.markNeedsBuild();
  }

  @override
  void dispose() {
    // 与 SDK _WrappingOverlay 一致：先从 Overlay 移除，再释放 entry。
    _portalEntry
      ..remove()
      ..dispose();
    _center?.removeListener(_onChanged);
    super.dispose();
  }

  Widget _buildPortalContent() {
    final center = _center!;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!center.modalOpen) GlobalFeedbackOverlay(center: center),
        if (widget.taskCenter != null)
          TaskDock(
            center: widget.taskCenter!,
            onCancel: widget.onTaskCancel,
            onOpenNotifications: () => center.setNotificationOpen(true),
            router: widget.taskDockRouter,
            hidden: center.modalOpen,
          ),
        if (center.notificationOpen) _NotificationPanel(center: center),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    // Portal 可能位于 MaterialApp.builder、Navigator 之上。整个反馈 Stack
    // 都放在同一个 Overlay 下，Toast/通知 Tooltip 才有可用的 Overlay 祖先；
    // 这个 Overlay 不创建 Navigator，也不引入额外路由。
    return Overlay(initialEntries: [_portalEntry]);
  }
}

/// 顶栏铃铛。接入现有 ScreenTopBar actions，全局唯一。
class FeedbackBell extends StatelessWidget {
  const FeedbackBell({super.key});

  @override
  Widget build(BuildContext context) {
    final center = FeedbackStore.instance;
    return AnimatedBuilder(
      animation: center,
      builder: (context, _) {
        final count = center.unreadCount;
        return Tooltip(
          message: '通知中心',
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              IconButton(
                onPressed: () =>
                    center.setNotificationOpen(!center.notificationOpen),
                icon: DrawIcon(
                  StrokeIcons.assetTopBarNotice,
                  size: AppTheme.metrics.iconSize18,
                ),
                visualDensity: VisualDensity.compact,
              ),
              if (count > 0)
                Positioned(
                  right: 0,
                  top: 0,
                  child: IgnorePointer(
                    child: Container(
                      constraints: BoxConstraints(
                        minWidth: scaleW(15),
                        minHeight: scaleW(15),
                      ),
                      padding: EdgeInsets.symmetric(horizontal: scaleW(4)),
                      decoration: BoxDecoration(
                        color: AppSemantic.of(context).danger.color,
                        borderRadius: AppTheme.metrics.radiusPill,
                        border: Border.all(
                          color: AppSemantic.of(context).surface,
                          width: scaleW(2),
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        count > 99 ? '99+' : '$count',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: scaleW(8),
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _NotificationPanel extends StatelessWidget {
  const _NotificationPanel({required this.center});

  final FeedbackCenter center;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final desktopLayout = isDesktop;
    final top = desktopLayout
        ? scaleW(56)
        : MediaQuery.paddingOf(context).top + kToolbarHeight;
    final width = scaleW(
      340,
    ).clamp(scaleW(260), MediaQuery.sizeOf(context).width - scaleW(24));

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: () => center.setNotificationOpen(false),
          ),
        ),
        Positioned(
          top: top,
          right: scaleW(16),
          width: width,
          child: Material(
            color: Colors.transparent,
            child: GlassSurface(
              borderRadius: m.radiusOverlay,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(context).height * .62,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        m.kSpace16,
                        m.kSpace14,
                        m.kSpace8,
                        m.kSpace8,
                      ),
                      child: Row(
                        children: [
                          Text(
                            '通知中心',
                            style: AppTextStyles.sectionTitle(context),
                          ),
                          const Spacer(),
                          TextButton(
                            onPressed: center.history.isEmpty
                                ? null
                                : center.clearHistory,
                            child: const Text('清空'),
                          ),
                          FeedbackIconButton(
                            keyValue: 'notification-close',
                            tooltip: '关闭通知中心',
                            icon: StrokeIcons.close,
                            onTap: () => center.setNotificationOpen(false),
                          ),
                        ],
                      ),
                    ),
                    Flexible(
                      child: center.history.isEmpty
                          ? Padding(
                              padding: EdgeInsets.all(m.kSpace32),
                              child: Text(
                                '暂无通知',
                                style: AppTextStyles.caption(context),
                              ),
                            )
                          : ListView.separated(
                              shrinkWrap: true,
                              padding: EdgeInsets.fromLTRB(
                                m.kSpace12,
                                0,
                                m.kSpace12,
                                m.kSpace12,
                              ),
                              itemCount: center.history.length,
                              separatorBuilder: (_, _) => Divider(
                                height: m.kSpace12,
                                color: s.hairline,
                              ),
                              itemBuilder: (context, index) {
                                final item = center.history[index];
                                final palette = FeedbackPalette.of(
                                  context,
                                  item.tone,
                                );
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FeedbackStatusIcon(palette: palette),
                                    SizedBox(width: m.kSpace8),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            item.title,
                                            style: AppTextStyles.rowTitle(
                                              context,
                                            ),
                                          ),
                                          if (item.body != null)
                                            Text(
                                              item.body!,
                                              style: AppTextStyles.caption(
                                                context,
                                              ),
                                            ),
                                        ],
                                      ),
                                    ),
                                  ],
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 局部反馈宿主：在卡片 / 表单 / Dialog 内插入，自动使用最近的 owner。
class LocalFeedbackHost extends StatelessWidget {
  const LocalFeedbackHost({super.key, required this.owner});

  final Object owner;

  @override
  Widget build(BuildContext context) {
    final center = FeedbackStore.instance;
    return AnimatedBuilder(
      animation: center,
      builder: (context, _) {
        final messages = center.messagesForOwner(owner);
        final toasts = center.toastsForOwner(owner);
        final ids = <String>[];
        final children = <String, Widget>{};
        final revisions = <String, Object?>{};

        for (final message in messages) {
          final id = 'message:${message.key}';
          ids.add(id);
          children[id] = FeedbackMessageCard(
            key: ValueKey('local-message-${message.key}'),
            message: message,
            global: false,
            onClose: () => center.clearMessage(
              message.key,
              scope: FeedbackScope.local,
              localOwner: owner,
            ),
          );
          revisions[id] = feedbackMessageRevision(message);
        }
        for (final toast in toasts) {
          final id = 'toast:${toast.id}';
          ids.add(id);
          children[id] = FeedbackToastCard(
            key: ValueKey('local-toast-card-${toast.id}'),
            toast: toast,
            center: center,
          );
          revisions[id] = feedbackToastRevision(toast);
        }

        return FeedbackAnimatedList(
          ids: ids,
          children: children,
          revisions: revisions,
          spacing: AppTheme.metrics.kSpace6,
        );
      },
    );
  }
}
