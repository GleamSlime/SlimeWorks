import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 单个页签项：文字 + 可选图标。
class AppTabItem {
  const AppTabItem({
    required this.label,
    this.icon,
    this.key,
    this.sfSymbol,
  });

  final String label;
  final StrokeIcon? icon;
  final Key? key;

  /// 原生液态玻璃底栏使用的 SF Symbol 名；null 时由外壳使用通用占位符号。
  final String? sfSymbol;
}

/// 全局统一胶囊页签条。
///
/// 选中背景是独立的跟手指示层：绑定 [controller] 或 [pageController] 时按
/// 页面滚动比例实时插值位置与宽度，拖动过程中连续移动、松手吸附到最近项；
/// 仅受控 [selectedIndex] 时点击用 [AppMotion.base] 平滑过渡。悬停/按下走
/// 圆角水洗层，长标签行横向滚动且指示块跟随内容，支持
/// `MediaQueryData.disableAnimations`。
class AppPillTabBar extends StatefulWidget {
  const AppPillTabBar({
    super.key,
    required this.items,
    this.selectedIndex,
    this.onSelected,
    this.controller,
    this.pageController,
    this.padding,
    this.dense = false,
    this.expand = false,
    this.framed = true,
    this.decoration,
    this.indicatorKey = const ValueKey<String>('app-pill-tab-indicator'),
  }) : assert(
         controller != null ||
             pageController != null ||
             (selectedIndex != null && onSelected != null),
         '必须提供 controller、pageController，或同时提供 selectedIndex 与 onSelected',
       );

  final List<AppTabItem> items;

  /// 受控选中下标；绑定 [controller]/[pageController] 时以控制器为准。
  final int? selectedIndex;

  /// 点击页签回调；使用控制器时可选。
  final ValueChanged<int>? onSelected;

  /// 与 [TabController] 绑定时跟随其动画值（含 TabBarView 拖动与点击动画）。
  final TabController? controller;

  /// 与 [PageController] 绑定时按 [PageController.page] 实时插值指示块。
  final PageController? pageController;

  final EdgeInsetsGeometry? padding;

  /// 紧凑档：用于侧栏等受限高度场景。
  final bool dense;

  /// 是否让各页签等分可用宽度（侧栏切换条使用）。
  final bool expand;

  /// 是否绘制外层胶囊底板；关闭后只保留页签项。
  final bool framed;

  /// 自定义外层底板装饰；不传时按 [framed] 使用全局玻璃胶囊。
  final BoxDecoration? decoration;

  /// 指示层键，供测试或外部定位；默认 `app-pill-tab-indicator`。
  final Key indicatorKey;

  /// 计算不裁字的推荐容器高度，供顶栏/工具栏预留空间。
  static double preferredHeight(
    BuildContext context, {
    bool dense = false,
    bool framed = true,
  }) {
    final m = AppTheme.metrics;
    final double baseFont = dense ? m.fontSize11 : m.fontSize13;
    final double lineHeight = dense ? 1.2 : 1.3;
    final double scaledFont =
        MediaQuery.maybeTextScalerOf(context)?.scale(baseFont) ?? baseFont;
    final double barPadding = framed ? (dense ? m.kSpace2 * 2 : m.kSpace4 * 2) : 0;
    final double itemPadding = dense ? m.kSpace6 * 2 : m.kSpace8 * 2;
    return barPadding + itemPadding + scaledFont * lineHeight + m.strokeHairline * 2 + 2;
  }

  @override
  State<AppPillTabBar> createState() => _AppPillTabBarState();
}

class _AppPillTabBarState extends State<AppPillTabBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _indicator;
  bool _reduceMotion = false;

  bool get _isControlled => widget.controller == null && widget.pageController == null;

  @override
  void initState() {
    super.initState();
    _indicator = AnimationController.unbounded(
      vsync: this,
      value: _clampIndex(widget.selectedIndex ?? 0).toDouble(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (_isControlled && _reduceMotion) {
      _indicator.stop();
      _indicator.value = _clampIndex(widget.selectedIndex ?? 0).toDouble();
    }
  }

  @override
  void didUpdateWidget(covariant AppPillTabBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isControlled) return;
    if (oldWidget.selectedIndex == widget.selectedIndex &&
        oldWidget.items.length == widget.items.length) {
      return;
    }
    final double target = _clampIndex(widget.selectedIndex ?? 0).toDouble();
    if (_reduceMotion) {
      _indicator.stop();
      _indicator.value = target;
    } else if ((_indicator.value - target).abs() > 0.0001) {
      _indicator.animateTo(
        target,
        duration: AppMotion.base,
        curve: AppMotion.standard,
      );
    }
  }

  @override
  void dispose() {
    _indicator.dispose();
    super.dispose();
  }

  int _clampIndex(int index) {
    final int length = widget.items.length;
    if (length <= 0) return 0;
    if (index < 0) return 0;
    if (index >= length) return length - 1;
    return index;
  }

  double _fractionalIndex() {
    final int length = widget.items.length;
    if (length <= 1) return 0;
    final double maxIndex = (length - 1).toDouble();
    final TabController? controller = widget.controller;
    if (controller != null) {
      final double value = controller.animation?.value ?? controller.index.toDouble();
      return value.clamp(0.0, maxIndex).toDouble();
    }
    final PageController? pageController = widget.pageController;
    if (pageController != null) {
      final double? page = _readPage(pageController);
      final double value =
          page ?? widget.selectedIndex?.toDouble() ?? pageController.initialPage.toDouble();
      return value.clamp(0.0, maxIndex).toDouble();
    }
    return _indicator.value.clamp(0.0, maxIndex).toDouble();
  }

  int _activeIndex(double fractional) {
    final int length = widget.items.length;
    if (length <= 0) return 0;
    final TabController? controller = widget.controller;
    int index;
    if (controller != null) {
      index = controller.indexIsChanging ? controller.index : fractional.round();
    } else if (widget.pageController != null) {
      index = fractional.round();
    } else {
      index = widget.selectedIndex ?? 0;
    }
    return _clampIndex(index);
  }

  double? _readPage(PageController controller) {
    if (!controller.hasClients || controller.positions.length != 1) return null;
    final ScrollPosition position = controller.positions.single;
    if (!position.hasPixels ||
        !position.hasViewportDimension ||
        !position.hasContentDimensions) {
      return null;
    }
    return controller.page;
  }

  /// 点击后回调并驱动控制器切换。
  void _handleTap(int index) {
    widget.onSelected?.call(index);
    final TabController? controller = widget.controller;
    if (controller != null) {
      if (controller.index != index) {
        controller.animateTo(
          index,
          duration: _reduceMotion ? Duration.zero : AppMotion.base,
          curve: AppMotion.standard,
        );
      }
      return;
    }
    final PageController? pageController = widget.pageController;
    if (pageController == null) return;
    if (!pageController.hasClients || pageController.positions.length != 1) return;
    final double current =
        _readPage(pageController) ?? pageController.initialPage.toDouble();
    if ((current - index).abs() < 0.001) return;
    if (_reduceMotion) {
      pageController.jumpToPage(index);
    } else {
      pageController.animateToPage(
        index,
        duration: AppMotion.base,
        curve: AppMotion.standard,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final Widget bar = _buildAnimatedBar(context);
    return widget.padding == null ? bar : Padding(padding: widget.padding!, child: bar);
  }

  /// 按绑定源选择重建频率：拖动时逐帧跟随控制器/页面滚动。
  Widget _buildAnimatedBar(BuildContext context) {
    final TabController? controller = widget.controller;
    if (controller != null) {
      final Animation<double>? animation = controller.animation;
      final Listenable merged = animation == null
          ? controller
          : Listenable.merge(<Listenable>[controller, animation]);
      return AnimatedBuilder(
        animation: merged,
        builder: (BuildContext context, _) => _buildBar(context),
      );
    }
    final PageController? pageController = widget.pageController;
    if (pageController != null) {
      return AnimatedBuilder(
        animation: pageController,
        builder: (BuildContext context, _) => _buildBar(context),
      );
    }
    return AnimatedBuilder(
      animation: _indicator,
      builder: (BuildContext context, _) => _buildBar(context),
    );
  }

  /// 组装胶囊底板、指示层与页签项。
  Widget _buildBar(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final BoxDecoration barDecoration =
        widget.decoration ??
        (widget.framed
            ? AppCard.glassDecoration(context, borderRadius: m.radiusPill)
            : const BoxDecoration());
    final EdgeInsetsGeometry barPadding = widget.framed
        ? EdgeInsets.all(widget.dense ? m.kSpace2 : m.kSpace4)
        : EdgeInsets.zero;
    final double fractional = _fractionalIndex();
    final int activeIndex = _activeIndex(fractional);
    final Widget content;
    if (widget.expand) {
      content = LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final _PillMetrics metrics = _measureItems(
            context,
            availableWidth: constraints.hasBoundedWidth ? constraints.maxWidth : null,
          );
          return _buildContent(context, s, metrics, fractional, activeIndex);
        },
      );
    } else {
      final _PillMetrics metrics = _measureItems(context, availableWidth: null);
      content = _buildContent(context, s, metrics, fractional, activeIndex);
    }
    return Container(
      decoration: barDecoration,
      padding: barPadding,
      // 高度约束宽松时按内容自然高度居中，避免指示层被父级拉高脱离页签。
      child: Align(
        alignment: Alignment.centerLeft,
        widthFactor: 1,
        heightFactor: 1,
        child: content,
      ),
    );
  }

  /// 用与文字组件一致的样式测量每项宽度，供指示层精确插值。
  _PillMetrics _measureItems(BuildContext context, {required double? availableWidth}) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final double fontSize = widget.dense ? m.fontSize11 : m.fontSize13;
    final double lineHeight = widget.dense ? 1.2 : 1.3;
    final TextStyle style = AppTextStyles.role(
      context,
      fontSize: fontSize,
      weight: FontWeight.w500,
      color: s.textSecondary,
      height: lineHeight,
    ).copyWith(decoration: TextDecoration.none);
    final TextScaler scaler =
        MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final TextDirection direction = Directionality.of(context);
    final double iconSize = widget.dense ? m.iconSize14 : m.iconSize16;
    final double horizontalPadding = widget.dense ? m.kSpace10 * 2 : m.kSpace14 * 2;
    final double borderWidth = m.strokeHairline * 2;
    final double gap = m.kSpace4;
    final List<double> widths = <double>[];
    for (final AppTabItem item in widget.items) {
      final TextPainter painter = TextPainter(
        text: TextSpan(text: item.label, style: style),
        textDirection: direction,
        textScaler: scaler,
        maxLines: 1,
      )..layout();
      final double labelWidth = painter.width;
      painter.dispose();
      widths.add(
        horizontalPadding +
            borderWidth +
            labelWidth +
            (item.icon != null ? iconSize + m.kSpace6 : 0),
      );
    }
    if (widget.expand && availableWidth != null && widths.isNotEmpty) {
      final double each = math.max(
        0.0,
        (availableWidth - gap * (widths.length - 1)) / widths.length,
      );
      for (int i = 0; i < widths.length; i++) {
        widths[i] = each;
      }
    }
    final List<double> lefts = <double>[];
    double cursor = 0;
    for (int i = 0; i < widths.length; i++) {
      lefts.add(cursor);
      cursor += widths[i] + (i < widths.length - 1 ? gap : 0);
    }
    return _PillMetrics(lefts: lefts, widths: widths);
  }

  /// 页签行与指示层叠放，指示层位于内容之下并随横向滚动一起移动。
  Widget _buildContent(
    BuildContext context,
    AppSemantic s,
    _PillMetrics metrics,
    double fractional,
    int activeIndex,
  ) {
    final m = AppTheme.metrics;
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < widget.items.length; i++) {
      if (i > 0) children.add(SizedBox(width: m.kSpace4));
      final Widget button = _AppPillTabButton(
        item: widget.items[i],
        selected: i == activeIndex,
        dense: widget.dense,
        expand: widget.expand,
        onTap: () => _handleTap(i),
      );
      children.add(
        widget.expand
            ? Expanded(child: button)
            : SizedBox(width: metrics.widths[i], child: button),
      );
    }
    final Widget row = Row(
      mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
      children: children,
    );
    final _IndicatorRect? rect = metrics.indicatorRect(fractional);
    final Widget stack = Stack(
      clipBehavior: Clip.none,
      children: <Widget>[
        if (rect != null)
          Positioned(
            left: rect.left,
            top: 0,
            bottom: 0,
            width: rect.width,
            child: IgnorePointer(
              child: DecoratedBox(
                key: widget.indicatorKey,
                decoration: BoxDecoration(
                  color: s.accentContainer,
                  borderRadius: m.radiusPill,
                  border: Border.all(
                    color: s.accentContainerBorder,
                    width: m.strokeHairline,
                  ),
                ),
              ),
            ),
          ),
        row,
      ],
    );
    if (widget.expand) return stack;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: stack,
    );
  }
}

class _PillMetrics {
  const _PillMetrics({required this.lefts, required this.widths});

  final List<double> lefts;
  final List<double> widths;

  /// 按小数下标插值指示块位置与宽度；拖动中与点击动画共用同一套几何。
  _IndicatorRect? indicatorRect(double fractional) {
    if (lefts.isEmpty) return null;
    final double maxIndex = (lefts.length - 1).toDouble();
    final double clamped = fractional.clamp(0.0, maxIndex).toDouble();
    final int lower = clamped.floor();
    final int upper = clamped.ceil();
    final double t = clamped - lower;
    final double left =
        lower == upper ? lefts[lower] : lefts[lower] + (lefts[upper] - lefts[lower]) * t;
    final double width =
        lower == upper ? widths[lower] : widths[lower] + (widths[upper] - widths[lower]) * t;
    return _IndicatorRect(left: left, width: width);
  }
}

class _IndicatorRect {
  const _IndicatorRect({required this.left, required this.width});

  final double left;
  final double width;
}

class _AppPillTabButton extends StatefulWidget {
  const _AppPillTabButton({
    required this.item,
    required this.selected,
    required this.dense,
    required this.expand,
    required this.onTap,
  });

  final AppTabItem item;
  final bool selected;
  final bool dense;
  final bool expand;
  final VoidCallback onTap;

  @override
  State<_AppPillTabButton> createState() => _AppPillTabButtonState();
}

class _AppPillTabButtonState extends State<_AppPillTabButton> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final bool selected = widget.selected;
    final bool reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    // 选中底色由独立指示层绘制，这里只保留悬停/按下水洗层。
    final Color background = selected
        ? Colors.transparent
        : _pressed
        ? s.surfaceActive
        : _hovered
        ? s.surfaceHover
        : Colors.transparent;
    final Color foreground = selected
        ? s.accentText
        : (_hovered || _pressed)
        ? s.textPrimary
        : s.textSecondary;
    final double iconSize = widget.dense ? m.iconSize14 : m.iconSize16;
    final double fontSize = widget.dense ? m.fontSize11 : m.fontSize13;
    final double lineHeight = widget.dense ? 1.2 : 1.3;
    final EdgeInsetsGeometry itemPadding = widget.dense
        ? EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace6)
        : EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace8);

    // 字重不随选中态变化，保证选中与悬停的高亮层尺寸、位置完全一致。
    final TextStyle textStyle = AppTextStyles.role(
      context,
      fontSize: fontSize,
      weight: FontWeight.w500,
      color: foreground,
      height: lineHeight,
    ).copyWith(decoration: TextDecoration.none);

    final Widget label = Text(
      widget.item.label,
      maxLines: 1,
      softWrap: false,
      overflow: TextOverflow.ellipsis,
      style: textStyle,
    );

    return Semantics(
      button: true,
      selected: selected,
      label: widget.item.label,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: GestureDetector(
          key: widget.item.key ?? ValueKey('app-pill-tab-${widget.item.label}'),
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => setState(() => _pressed = true),
          onTapUp: (_) => setState(() => _pressed = false),
          onTapCancel: () => setState(() => _pressed = false),
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: reduceMotion ? Duration.zero : AppMotion.fast,
            curve: AppMotion.standard,
            padding: itemPadding,
            decoration: BoxDecoration(
              color: background,
              borderRadius: m.radiusPill,
              border: Border.all(
                color: Colors.transparent,
                width: m.strokeHairline,
              ),
            ),
            child: Row(
              mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
              mainAxisAlignment:
                  widget.expand ? MainAxisAlignment.center : MainAxisAlignment.start,
              children: <Widget>[
                if (widget.item.icon != null) ...<Widget>[
                  DrawIcon(
                    widget.item.icon!,
                    size: iconSize,
                    color: foreground,
                  ),
                  SizedBox(width: m.kSpace6),
                ],
                if (widget.expand) Flexible(child: label) else label,
              ],
            ),
          ),
        ),
      ),
    );
  }
}
