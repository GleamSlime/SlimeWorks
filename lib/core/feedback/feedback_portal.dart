import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/glass_surface.dart';

import 'feedback_center.dart';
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
    this.router,
  });

  final Widget child;
  final TaskCenter? taskCenter;
  final ValueChanged<String>? onTaskCancel;

  /// 用于读取当前路由以控制任务坞在阅读器内隐藏；为空时尝试取最近的
  /// GoRouter，仍为空则任务坞按原有逻辑常显（兼容无路由的测试/浮窗）。
  final GoRouter? router;

  @override
  State<FeedbackPortal> createState() => _FeedbackPortalState();
}

class _FeedbackPortalState extends State<FeedbackPortal> {
  FeedbackCenter? _center;
  GoRouter? _router;
  String _location = '';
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
    _bindRouter();
  }

  void _bindRouter() {
    final next = widget.router ?? GoRouter.maybeOf(context);
    if (identical(next, _router)) return;
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _router = next;
    _router?.routerDelegate.addListener(_onRouteChanged);
    _readLocation();
  }

  void _readLocation() {
    final configuration = _router?.routerDelegate.currentConfiguration;
    _location = configuration != null && configuration.isNotEmpty
        ? configuration.uri.path
        : '';
  }

  void _onRouteChanged() {
    if (!mounted) return;
    final previous = _location;
    _readLocation();
    if (previous != _location) _portalEntry.markNeedsBuild();
  }

  void _onChanged() {
    if (!mounted) return;
    _portalEntry.markNeedsBuild();
  }

  @override
  void didUpdateWidget(covariant FeedbackPortal oldWidget) {
    super.didUpdateWidget(oldWidget);
    _bindRouter();
    _portalEntry.markNeedsBuild();
  }

  @override
  void dispose() {
    // 与 SDK _WrappingOverlay 一致：先从 Overlay 移除，再释放 entry。
    _router?.routerDelegate.removeListener(_onRouteChanged);
    _portalEntry
      ..remove()
      ..dispose();
    _center?.removeListener(_onChanged);
    super.dispose();
  }

  Widget _buildPortalContent() {
    final center = _center!;
    final showTaskDock =
        widget.taskCenter != null && taskDockVisibleForLocation(_location);
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        if (!center.modalOpen) ...[
          _TopFeedbackStack(center: center),
          if (showTaskDock)
            TaskDock(
              center: widget.taskCenter!,
              onCancel: widget.onTaskCancel,
              onOpenNotifications: () => center.setNotificationOpen(true),
            ),
        ],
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

class _FeedbackPalette {
  const _FeedbackPalette(this.color, this.icon);

  final Color color;
  final StrokeIcon icon;

  static _FeedbackPalette of(BuildContext context, FeedbackTone tone) {
    final s = AppSemantic.of(context);
    switch (tone) {
      case FeedbackTone.success:
        return _FeedbackPalette(s.success.color, StrokeIcons.checkCircle);
      case FeedbackTone.error:
        return _FeedbackPalette(s.danger.color, StrokeIcons.errorOutline);
      case FeedbackTone.warning:
        return _FeedbackPalette(s.warning.color, StrokeIcons.warning);
      case FeedbackTone.info:
        return _FeedbackPalette(s.info.color, StrokeIcons.infoOutline);
      case FeedbackTone.neutral:
        return _FeedbackPalette(s.neutral.color, StrokeIcons.assetTopBarNotice);
    }
  }
}

/// 顶部同一列：Message 覆盖 AppBar，Toast 自然排在 Message 下方。
class _TopFeedbackStack extends StatelessWidget {
  const _TopFeedbackStack({required this.center});

  final FeedbackCenter center;

  @override
  Widget build(BuildContext context) {
    final desktopLayout = isDesktop;
    final media = MediaQuery.of(context);
    final sidebar = desktopLayout ? const _SidebarInset() : SizedBox.shrink();
    final top = desktopLayout ? scaleW(10) : media.padding.top + scaleW(4);
    final right = desktopLayout ? scaleW(112) : scaleW(58);

    return Positioned(
      top: top,
      left: desktopLayout ? 0 : scaleW(12),
      right: right,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (isDesktop) sidebar,
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: scaleW(720)),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final message in center.messages)
                      Padding(
                        padding: EdgeInsets.only(bottom: scaleW(6)),
                        child: _MessageCard(
                          key: ValueKey('global-message-${message.key}'),
                          message: message,
                          global: true,
                          onClose: () => center.clearMessage(message.key),
                        ),
                      ),
                    if (center.globalFoldedMessageCount > 0)
                      _FoldedButton(
                        count: center.globalFoldedMessageCount,
                        label: '条消息已折叠',
                        onTap: () => center.setNotificationOpen(true),
                      ),
                    if (center.messages.isNotEmpty) SizedBox(height: scaleW(2)),
                    // 无 Message 时用 AppBar 高度把 Toast 带到导航栏下方。
                    if (center.messages.isEmpty)
                      SizedBox(height: desktopLayout ? scaleW(56) : scaleW(40)),
                    for (final toast in center.toasts)
                      Padding(
                        padding: EdgeInsets.only(bottom: scaleW(8)),
                        child: _ToastCard(toast: toast, center: center),
                      ),
                    if (center.foldedToastCount > 0)
                      _FoldedButton(
                        count: center.foldedToastCount,
                        label: '条提示已折叠',
                        onTap: () => center.setNotificationOpen(true),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SidebarInset extends StatelessWidget {
  const _SidebarInset();

  @override
  Widget build(BuildContext context) {
    if (!Get.isRegistered<SidebarController>()) {
      return SizedBox(width: scaleW(0));
    }
    final controller = Get.find<SidebarController>();
    return Obx(() {
      final width = MediaQuery.sizeOf(context).width;
      final maxWidth = width * .45;
      final following = controller.following.value;
      final hidden = controller.isHidden.value;
      final expanded = controller.isExpanded.value;
      final target = following
          ? controller.followWidth.value
          : hidden
          ? 0.0
          : expanded
          ? controller.expandedWidth.value
          : SidebarController.kCollapsedWidth;
      return SizedBox(width: scaleW(target).clamp(0.0, maxWidth));
    });
  }
}

class _ToastCard extends StatefulWidget {
  const _ToastCard({required this.toast, required this.center});

  final FeedbackToast toast;
  final FeedbackCenter center;

  @override
  State<_ToastCard> createState() => _ToastCardState();
}

class _ToastCardState extends State<_ToastCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final palette = _FeedbackPalette.of(context, widget.toast.tone);
    final toast = widget.toast;

    return MouseRegion(
      onEnter: (_) {
        if (!mounted) return;
        setState(() => _hovered = true);
        widget.center.pauseToast(toast.id);
      },
      onExit: (_) {
        if (!mounted) return;
        setState(() => _hovered = false);
        widget.center.resumeToast(toast.id);
      },
      child: Focus(
        onFocusChange: (focused) {
          if (focused) {
            widget.center.pauseToast(toast.id);
          } else if (!_hovered) {
            widget.center.resumeToast(toast.id);
          }
        },
        child: GlassSurface(
          borderRadius: m.radiusCard,
          padding: EdgeInsets.fromLTRB(
            m.kSpace12,
            m.kSpace10,
            m.kSpace8,
            m.kSpace10,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _StatusIcon(palette: palette),
              SizedBox(width: m.kSpace8),
              Flexible(
                child: Padding(
                  padding: EdgeInsets.only(top: scaleW(1)),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text.rich(
                        TextSpan(
                          text: toast.title,
                          children: [
                            if (toast.repeatCount > 1)
                              TextSpan(
                                text: '  ×${toast.repeatCount}',
                                style: AppTextStyles.caption(context),
                              ),
                          ],
                        ),
                        style: AppTextStyles.rowTitle(
                          context,
                        ).copyWith(fontSize: m.fontSize12),
                      ),
                      if (toast.body != null) ...[
                        SizedBox(height: m.kSpace2),
                        Text(
                          toast.body!,
                          style: AppTextStyles.caption(
                            context,
                          ).copyWith(color: s.textSecondary),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              if (toast.action != null)
                _CompactAction(
                  label: toast.action!.label,
                  onTap: () async {
                    widget.center.dismissToast(toast.id);
                    await toast.action!.onPressed?.call();
                  },
                ),
              _IconButton(
                keyValue: 'toast-close-${toast.id}',
                tooltip: '关闭提示',
                icon: StrokeIcons.close,
                onTap: () => widget.center.dismissToast(toast.id),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _MessageCard extends StatelessWidget {
  const _MessageCard({
    super.key,
    required this.message,
    required this.global,
    required this.onClose,
  });

  final FeedbackMessage message;
  final bool global;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final palette = _FeedbackPalette.of(context, message.tone);

    return GlassSurface(
      borderRadius: m.radiusCard,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace12,
        vertical: m.kSpace8,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _StatusIcon(palette: palette),
          SizedBox(width: m.kSpace8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(
                      child: Text(
                        message.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.rowTitle(
                          context,
                        ).copyWith(fontSize: m.fontSize12),
                      ),
                    ),
                    if (global && message.body != null) ...[
                      SizedBox(width: m.kSpace8),
                      Flexible(
                        child: Text(
                          message.body!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption(
                            context,
                          ).copyWith(color: s.textSecondary),
                        ),
                      ),
                    ],
                  ],
                ),
                if (!global && message.body != null)
                  Padding(
                    padding: EdgeInsets.only(top: m.kSpace2),
                    child: Text(
                      message.body!,
                      style: AppTextStyles.caption(context),
                    ),
                  ),
              ],
            ),
          ),
          for (final action in message.actions)
            _CompactAction(
              label: action.label,
              onTap: () => action.onPressed?.call(),
            ),
          if (message.dismissible)
            _IconButton(
              keyValue: 'message-close-${message.key}',
              tooltip: '关闭消息',
              icon: StrokeIcons.close,
              onTap: onClose,
            ),
        ],
      ),
    );
  }
}

class _StatusIcon extends StatelessWidget {
  const _StatusIcon({required this.palette});

  final _FeedbackPalette palette;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      width: scaleW(24),
      height: scaleW(24),
      decoration: BoxDecoration(
        color: palette.color.withValues(alpha: .12),
        shape: BoxShape.circle,
      ),
      alignment: Alignment.center,
      child: DrawIcon(
        palette.icon,
        size: m.iconSize14,
        color: palette.color,
        trigger: StrokeTrigger.appear,
      ),
    );
  }
}

class _CompactAction extends StatelessWidget {
  const _CompactAction({required this.label, required this.onTap});

  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.only(left: m.kSpace6),
      child: Material(
        color: s.accentContainer,
        borderRadius: m.radiusPill,
        child: InkWell(
          borderRadius: m.radiusPill,
          onTap: onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace8,
              vertical: m.kSpace4,
            ),
            child: Text(
              label,
              style: AppTextStyles.caption(
                context,
              ).copyWith(color: s.accentText, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}

class _IconButton extends StatelessWidget {
  const _IconButton({
    required this.keyValue,
    required this.tooltip,
    required this.icon,
    required this.onTap,
  });

  final String keyValue;
  final String tooltip;
  final StrokeIcon icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: ValueKey(keyValue),
      tooltip: tooltip,
      onPressed: onTap,
      icon: DrawIcon(
        icon,
        size: AppTheme.metrics.iconSize13,
        trigger: StrokeTrigger.press,
      ),
      visualDensity: VisualDensity.compact,
      constraints: BoxConstraints.tightFor(
        width: scaleW(26),
        height: scaleW(26),
      ),
      padding: EdgeInsets.zero,
    );
  }
}

class _FoldedButton extends StatelessWidget {
  const _FoldedButton({
    required this.count,
    required this.label,
    required this.onTap,
  });

  final int count;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return TextButton(
      onPressed: onTap,
      style: TextButton.styleFrom(
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.symmetric(
          horizontal: scaleW(10),
          vertical: scaleW(4),
        ),
        backgroundColor: s.glassTint,
        shape: RoundedRectangleBorder(
          borderRadius: AppTheme.metrics.radiusPill,
        ),
      ),
      child: Text('+$count $label', style: AppTextStyles.caption(context)),
    );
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
                          _IconButton(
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
                                final palette = _FeedbackPalette.of(
                                  context,
                                  item.tone,
                                );
                                return Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    _StatusIcon(palette: palette),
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
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final message in messages)
              Padding(
                padding: EdgeInsets.only(bottom: AppTheme.metrics.kSpace6),
                child: _MessageCard(
                  message: message,
                  global: false,
                  onClose: () => center.clearMessage(
                    message.key,
                    scope: FeedbackScope.local,
                    localOwner: owner,
                  ),
                ),
              ),
            for (final toast in toasts)
              Padding(
                padding: EdgeInsets.only(bottom: AppTheme.metrics.kSpace6),
                child: _ToastCard(toast: toast, center: center),
              ),
          ],
        );
      },
    );
  }
}
