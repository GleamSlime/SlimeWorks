import 'dart:async';

import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/pages/music_player/components/music_cover_art.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 悬浮播放条是否显示：有当前曲目且正在播放。
///
/// 暂停、停止（无当前曲目）或队列为空时沿用现有播放器的隐藏口径，
/// 与「播放中」这一状态语义保持一致。
bool floatingPlayerBarActive({
  required int currentIndex,
  required int itemCount,
  required bool isPlaying,
}) {
  return isPlaying && currentIndex >= 0 && currentIndex < itemCount;
}

/// 全局「播放中」悬浮条。
///
/// 只负责呈现，不持有任何播放状态：封面、标题/作者与播放控制全部由调用方
/// 从现有 [MusicPlayerViewModel] 绑定进来。iOS 26+ 且原生容器可用时外层
/// 使用系统 `LiquidGlassContainer`，其他平台、iOS<26 或插件不可用时回退
/// [GlassFloat] 的主题玻璃；两条路径都保持内容绘制在玻璃之上。
class FloatingPlayerBar extends StatefulWidget {
  const FloatingPlayerBar({
    super.key,
    required this.title,
    this.artist,
    this.coverPath,
    required this.isPlaying,
    required this.onTogglePlayPause,
    this.onNext,
  });

  final String title;
  final String? artist;
  final String? coverPath;
  final bool isPlaying;
  final VoidCallback onTogglePlayPause;
  final VoidCallback? onNext;

  @override
  State<FloatingPlayerBar> createState() => _FloatingPlayerBarState();
}

class _FloatingPlayerBarState extends State<FloatingPlayerBar> {
  @override
  void initState() {
    super.initState();
    // 首次出现播放条时才探测，避免无播放时也创建原生探针视图。
    unawaited(NativeGlass.probeLiquidGlassContainer());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final displayTitle = widget.title.trim().isEmpty ? '正在播放' : widget.title;
    final displayArtist = widget.artist?.trim();
    final padding = EdgeInsets.symmetric(
      horizontal: m.kSpace12,
      vertical: m.kSpace8,
    );
    final content = Row(
      children: [
        MusicCoverArt(coverPath: widget.coverPath, size: m.kSpace44),
        SizedBox(width: m.kSpace12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                displayTitle,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.cardTitle(context),
              ),
              if (displayArtist != null && displayArtist.isNotEmpty) ...[
                SizedBox(height: m.kSpace2),
                Text(
                  displayArtist,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.caption(
                    context,
                  ).copyWith(color: s.textSecondary),
                ),
              ],
            ],
          ),
        ),
        SizedBox(width: m.kSpace8),
        _BarActionButton(
          key: const ValueKey('floating-player-toggle'),
          tooltip: widget.isPlaying ? '暂停' : '播放',
          icon: widget.isPlaying ? StrokeIcons.pause : StrokeIcons.playArrow,
          onPressed: widget.onTogglePlayPause,
        ),
        if (widget.onNext != null)
          _BarActionButton(
            key: const ValueKey('floating-player-next'),
            tooltip: '下一曲',
            icon: StrokeIcons.skipNext,
            onPressed: widget.onNext!,
          ),
      ],
    );

    return ValueListenableBuilder<bool>(
      valueListenable: NativeGlass.liquidGlassContainer,
      builder: (context, nativeAvailable, _) {
        final native = nativeAvailable
            ? _buildNativeSurface(
                context,
                s: s,
                m: m,
                padding: padding,
                child: content,
              )
            : null;
        if (native != null) return native;
        return GlassFloat(
          key: const ValueKey('floating-player-bar'),
          borderRadius: m.radiusOverlay,
          padding: padding,
          child: content,
        );
      },
    );
  }

  Widget? _buildNativeSurface(
    BuildContext context, {
    required AppSemantic s,
    required ThemeMetrics m,
    required EdgeInsetsGeometry padding,
    required Widget child,
  }) {
    final radius = m.radiusOverlay;
    final content = Stack(
      fit: StackFit.passthrough,
      children: [
        Padding(padding: padding, child: child),
        // 原生材质已经提供底色与模糊，这里只叠加主题描边/高光与投影，
        // 不再包一层 GlassSurface/BackdropFilter，避免双层背景或重复模糊。
        Positioned.fill(
          child: IgnorePointer(
            child: DecoratedBox(
              key: const ValueKey('floating-player-bar-border'),
              decoration: BoxDecoration(
                borderRadius: radius,
                border: Border.all(color: s.glassBorder, width: scaleW(1)),
              ),
            ),
          ),
        ),
        AppCard.edgeHighlight(context, radius),
      ],
    );
    final container = NativeGlass.buildLiquidGlassContainer(
      cornerRadius: radius.topLeft.x,
      tint: s.glassPanelTint,
      child: content,
    );
    if (container == null) return null;
    return DecoratedBox(
      key: const ValueKey('floating-player-bar'),
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: s.elevation(Elevation.floating),
      ),
      child: container,
    );
  }
}

class _BarActionButton extends StatelessWidget {
  const _BarActionButton({
    super.key,
    required this.tooltip,
    required this.icon,
    required this.onPressed,
  });

  final String tooltip;
  final StrokeIcon icon;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      padding: EdgeInsets.zero,
      constraints: BoxConstraints(
        minWidth: m.kSpace40,
        minHeight: m.kSpace40,
      ),
      style: IconButton.styleFrom(
        foregroundColor: s.textPrimary,
        shape: const CircleBorder(),
      ),
      icon: DrawIcon(icon, size: m.iconSize20, color: s.textPrimary),
    );
  }
}

/// 把 [FloatingPlayerBar] 绑定到全局 [MusicPlayerViewModel] 的宿主。
///
/// 外壳只负责传入自己的避让参数（宽度上限、外边距、路由/沉浸可见性），
/// 播放逻辑与显隐判据共用上面的唯一实现。控制器按需查找：初始化前或
/// 位于不支持播放的页面时不加载 media_kit；路由切换时重新检查注册状态。
class FloatingPlayerBarHost extends StatefulWidget {
  const FloatingPlayerBarHost({
    super.key,
    this.controller,
    this.visible = true,
    this.allowLocation,
    this.maxWidth,
    this.margin,
  });

  /// 显式控制器（测试或特殊宿主注入）；为空时从 GetX 查找全局实例。
  final MusicPlayerViewModel? controller;

  /// 外层沉浸/全屏等额外显隐条件。
  final bool visible;

  /// 按当前路由决定是否允许显示；为空时不限制。
  final bool Function(String location, Object? extra)? allowLocation;

  /// 宽屏下限制条宽，避免拉成整行。
  final double? maxWidth;

  /// 仅在有内容时应用的外边距，隐藏时不占高度。
  final EdgeInsetsGeometry? margin;

  @override
  State<FloatingPlayerBarHost> createState() => _FloatingPlayerBarHostState();
}

class _FloatingPlayerBarHostState extends State<FloatingPlayerBarHost> {
  GoRouter? _router;
  String _location = '';
  Object? _extra;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final router = GoRouter.maybeOf(context);
    if (identical(router, _router)) return;
    _router?.routerDelegate.removeListener(_handleRouteChanged);
    _router = router;
    _router?.routerDelegate.addListener(_handleRouteChanged);
    _readConfiguration();
  }

  @override
  void dispose() {
    _router?.routerDelegate.removeListener(_handleRouteChanged);
    super.dispose();
  }

  void _readConfiguration() {
    final configuration = _router?.routerDelegate.currentConfiguration;
    _location = configuration != null && configuration.isNotEmpty
        ? configuration.uri.path
        : '';
    _extra = configuration?.extra;
  }

  void _handleRouteChanged() {
    if (!mounted) return;
    setState(_readConfiguration);
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.visible) return const SizedBox.shrink();

    final allowLocation = widget.allowLocation;
    if (allowLocation != null && !allowLocation(_location, _extra)) {
      return const SizedBox.shrink();
    }

    final controller =
        widget.controller ??
        (Get.isRegistered<MusicPlayerViewModel>()
            ? Get.find<MusicPlayerViewModel>()
            : null);
    if (controller == null) return const SizedBox.shrink();

    return Obx(() {
      final active = floatingPlayerBarActive(
        currentIndex: controller.currentIndex.value,
        itemCount: controller.currentItems.length,
        isPlaying: controller.isPlaying.value,
      );
      return AnimatedSize(
        duration: AppMotion.base,
        curve: AppMotion.decelerate,
        alignment: Alignment.bottomCenter,
        // 展开/收起动画不裁剪悬浮播放条的投影。
        clipBehavior: Clip.none,
        child: active ? _buildBar(controller) : const SizedBox(height: 0),
      );
    });
  }

  Widget _buildBar(MusicPlayerViewModel controller) {
    Widget bar = FloatingPlayerBar(
      title: controller.currentTitle.value,
      artist: controller.currentArtist.value,
      coverPath: controller.currentCoverPath.value,
      isPlaying: controller.isPlaying.value,
      onTogglePlayPause: controller.togglePlayPause,
      onNext: controller.playNext,
    );
    final maxWidth = widget.maxWidth;
    if (maxWidth != null) {
      bar = Align(
        alignment: Alignment.bottomCenter,
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: maxWidth),
          child: bar,
        ),
      );
    }
    final margin = widget.margin;
    if (margin != null) {
      bar = Padding(padding: margin, child: bar);
    }
    return bar;
  }
}
