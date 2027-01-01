import 'dart:ui';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/index.dart';

class StateTransitionAnimation extends StatefulWidget {
  final StrokeIcon? icon;
  final String? label;

  /// 标签中保持静止的前缀。前缀不变而仅 [label] 变化时，只让变化的后缀做滚动换字动画。
  final String? labelPrefix;
  final StrokeIcon? hoverIcon;
  final bool enableScaleAnimation;
  final Duration animationDuration;

  // 样式参数
  final double? height;
  final EdgeInsetsGeometry? padding;
  final BoxDecoration? decoration;
  final TextStyle? textStyle;
  final double? iconSize;
  final Color? iconColor;
  final double? spacing;
  final bool? loading;

  /// 按钮底层的附加内容（如下载进度填充），铺满整个胶囊并绘制在文字下方。
  final Widget? background;

  /// 内容的水平/垂直对齐；整行拉满宽度时传 [Alignment.center]。
  final AlignmentGeometry contentAlignment;

  const StateTransitionAnimation({
    super.key,
    this.icon,
    this.label,
    this.labelPrefix,
    this.hoverIcon,
    this.enableScaleAnimation = true,
    // 默认档取 emphasis：一次「图标+文字」整体换态属于强调级，读秒要沉稳些
    this.animationDuration = AppMotion.emphasis,
    this.height,
    this.padding,
    this.decoration,
    this.textStyle,
    this.iconSize,
    this.spacing,
    this.iconColor,
    this.loading = false,
    this.background,
    this.contentAlignment = Alignment.centerLeft,
  });

  @override
  State<StateTransitionAnimation> createState() =>
      _StateTransitionAnimationState();
}

class _StateTransitionAnimationState extends State<StateTransitionAnimation>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  late final Animation<double> _inOpacity;
  late final Animation<double> _outOpacity;

  late final Animation<double> _inOffset;
  late final Animation<double> _outOffset;

  late final Animation<double> _inBlur;
  late final Animation<double> _outBlur;

  late final Animation<double> _scale;

  bool _hasAnimated = false;
  bool _hovering = false;

  late StrokeIcon? _currentIcon;
  late String _currentLabel;
  late String _currentPrefix;

  StrokeIcon? _prevIcon;
  String? _prevLabel;
  String _prevPrefix = '';

  /// 当前是否为「仅后缀滚动」动画：前缀、图标保持静止，只替换后缀文本。
  bool _animatingSuffixOnly = false;

  @override
  void initState() {
    super.initState();

    _currentIcon = widget.icon;
    _currentLabel = widget.label ?? '';
    _currentPrefix = widget.labelPrefix ?? '';

    _controller = AnimationController(
      duration: widget.animationDuration,
      vsync: this,
    );
    // 退出动画结束后移除旧内容层，避免旧文案长期留在树里与当前文案重复出现。
    _controller.addStatusListener((status) {
      if (status == AnimationStatus.completed &&
          mounted &&
          _prevLabel != null) {
        setState(() {
          _prevIcon = null;
          _prevLabel = null;
          _animatingSuffixOnly = false;
        });
      }
    });

    const customCurve = _CustomCubicCurve();

    // 位移要吃掉整格高度：胶囊默认高 40，只挪 travelLarge(30) 的话旧内容会
    // 半截留在框里和新内容叠在一起，这一档 travel* 没覆盖到，保持宽度族等值。
    final travel = scaleW(50);

    // 新内容从顶部（按钮外）进入到中间
    _inOffset = Tween<double>(begin: -travel, end: 0).animate(
      CurvedAnimation(parent: _controller, curve: AppMotion.decelerate),
    );

    // 旧内容向下移出按钮
    _outOffset = Tween<double>(begin: 0, end: travel).animate(
      CurvedAnimation(parent: _controller, curve: AppMotion.accelerate),
    );

    _inOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0.25, 1, curve: AppMotion.decelerate),
    );

    _outOpacity = CurvedAnimation(
      parent: _controller,
      curve: const Interval(0, 0.75, curve: AppMotion.accelerate),
    );

    _inBlur = Tween<double>(
      begin: AppMotion.blurContent,
      end: 0,
    ).animate(_controller);
    _outBlur = Tween<double>(
      begin: 0,
      end: AppMotion.blurContent,
    ).animate(_controller);

    // 缩放动画：使用 cubic-bezier(0.4, 0, 0.2, 1) 曲线
    _scale = TweenSequence<double>([
      TweenSequenceItem(tween: Tween<double>(begin: 1.0, end: 1.0), weight: 55),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.0,
          end: 1.08,
        ).chain(CurveTween(curve: customCurve)),
        weight: 30,
      ),
      TweenSequenceItem(
        tween: Tween<double>(
          begin: 1.08,
          end: 1.0,
        ).chain(CurveTween(curve: customCurve)),
        weight: 15,
      ),
    ]).animate(_controller);
  }

  @override
  void didUpdateWidget(StateTransitionAnimation oldWidget) {
    super.didUpdateWidget(oldWidget);

    final labelChanged = oldWidget.label != widget.label;
    final prefixChanged = oldWidget.labelPrefix != widget.labelPrefix;
    final iconChanged = oldWidget.icon != widget.icon;
    final hoverChanged = oldWidget.hoverIcon != widget.hoverIcon;

    // 检测图标或 label 是否发生变化
    if (labelChanged || prefixChanged || hoverChanged || iconChanged) {
      final canAnimateSuffixOnly =
          labelChanged &&
          !prefixChanged &&
          !iconChanged &&
          !hoverChanged &&
          (widget.labelPrefix ?? '').isNotEmpty;
      if (canAnimateSuffixOnly) {
        _triggerSuffixAnimation();
      } else {
        _triggerAnimation();
      }
    }
  }

  void _triggerAnimation() {
    if (!mounted) return;

    setState(() {
      _hasAnimated = true;
      _animatingSuffixOnly = false;
      _prevIcon = _currentIcon;
      _prevPrefix = _currentPrefix;
      _prevLabel = _currentLabel;

      _currentIcon = widget.icon;
      _currentPrefix = widget.labelPrefix ?? '';
      _currentLabel = widget.label ?? '';
    });

    _controller
      ..reset()
      ..forward();
  }

  /// 仅后缀变化：前缀保持静止，只让后缀做滚动换字。
  void _triggerSuffixAnimation() {
    if (!mounted) return;

    setState(() {
      _hasAnimated = true;
      _animatingSuffixOnly = true;
      _prevIcon = _currentIcon;
      _prevPrefix = _currentPrefix;
      _prevLabel = _currentLabel;

      _currentIcon = widget.icon;
      _currentPrefix = widget.labelPrefix ?? '';
      _currentLabel = widget.label ?? '';
    });

    _controller
      ..reset()
      ..forward();
  }

  void _handleHoverEnter() {
    if (widget.hoverIcon != null && widget.icon != null && !_hovering) {
      setState(() {
        _hovering = true;
        _hasAnimated = true;
        _animatingSuffixOnly = false;
        _prevIcon = _currentIcon;
        _prevPrefix = _currentPrefix;
        _prevLabel = _currentLabel;

        _currentIcon = widget.hoverIcon!;
        _currentPrefix = widget.labelPrefix ?? '';
        _currentLabel = widget.label ?? '';
      });

      _controller
        ..reset()
        ..forward();
    }
  }

  void _handleHoverExit() {
    if (widget.hoverIcon != null && widget.icon != null && _hovering) {
      setState(() {
        _hovering = false;
        _hasAnimated = true;
        _animatingSuffixOnly = false;
        _prevIcon = _currentIcon;
        _prevPrefix = _currentPrefix;
        _prevLabel = _currentLabel;

        _currentIcon = widget.icon!;
        _currentPrefix = widget.labelPrefix ?? '';
        _currentLabel = widget.label ?? '';
      });

      _controller
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Widget _buildPlainLabel(String prefix, String suffix, TextStyle textStyle) {
    return Text(
      '$prefix$suffix',
      style: textStyle.copyWith(decoration: TextDecoration.none),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
    );
  }

  /// 前缀保持静止，只让变化的后缀做上下滚动换字。
  Widget _buildRollingLabel({
    required String prefix,
    required String suffix,
    required String prevSuffix,
    required TextStyle textStyle,
  }) {
    Widget buildText(String value) {
      return Text(
        value,
        style: textStyle.copyWith(decoration: TextDecoration.none),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (prefix.isNotEmpty) buildText(prefix),
        Flexible(
          fit: FlexFit.loose,
          child: ClipRect(
            child: Stack(
              alignment: Alignment.centerLeft,
              clipBehavior: Clip.hardEdge,
              children: [
                // 新后缀自上方滚入
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    if (!_hasAnimated) return child!;
                    return Transform.translate(
                      offset: Offset(0, _inOffset.value),
                      child: Opacity(
                        opacity: _inOpacity.value,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: _inBlur.value,
                            sigmaY: _inBlur.value,
                          ),
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: buildText(suffix),
                ),
                // 旧后缀向下滚出
                AnimatedBuilder(
                  animation: _controller,
                  builder: (context, child) {
                    if (!_hasAnimated) return child!;
                    return Transform.translate(
                      offset: Offset(0, _outOffset.value),
                      child: Opacity(
                        opacity: 1 - _outOpacity.value,
                        child: ImageFiltered(
                          imageFilter: ImageFilter.blur(
                            sigmaX: _outBlur.value,
                            sigmaY: _outBlur.value,
                          ),
                          child: child,
                        ),
                      ),
                    );
                  },
                  child: buildText(prevSuffix),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    // 胶囊整体（高/内距/图标/图标与文字的间隔）都走宽度族：它的外框高度是定值，
    // 一旦图标改用随字号缩放的那一族，用户把字号拉到 2.0 就会把这一排顶破。
    final height = widget.height ?? scaleW(40);
    final padding =
        widget.padding ?? EdgeInsets.symmetric(horizontal: m.kSpace12);
    final decoration =
        widget.decoration ??
        BoxDecoration(
          borderRadius: m.radiusPill,
          border: Border.all(color: s.border),
        );
    // 如果调用方没有显式传入 textStyle，则从环境中继承 DefaultTextStyle，
    // 并与默认大小/粗细合并。这允许外层的 DefaultTextStyle（例如 overlay 中强制设置的样式）生效。
    final textStyle = widget.textStyle != null
        ? widget.textStyle!
        : DefaultTextStyle.of(context).style.merge(
            // 只借角色档的字号/字重/字体族，颜色留给外层那条样式决定
            AppTextStyles.rowTitle(
              context,
            ).copyWith(color: DefaultTextStyle.of(context).style.color),
          );
    final iconSize = widget.iconSize ?? scaleW(20);
    final spacing = widget.spacing ?? m.kSpace10;
    final iconColor = widget.iconColor ?? s.textSecondary;
    final suffixOnly = _animatingSuffixOnly && _prevLabel != null;

    final currentLabelBuilder = _currentPrefix.isEmpty && _currentLabel.isEmpty
        ? null
        : (TextStyle style) => suffixOnly
              ? _buildRollingLabel(
                  prefix: _currentPrefix,
                  suffix: _currentLabel,
                  prevSuffix: _prevLabel!,
                  textStyle: style,
                )
              : _buildPlainLabel(_currentPrefix, _currentLabel, style);

    final prevLabelBuilder =
        _prevLabel == null || (_prevPrefix.isEmpty && _prevLabel!.isEmpty)
        ? null
        : (TextStyle style) =>
              _buildPlainLabel(_prevPrefix, _prevLabel!, style);

    return MouseRegion(
      // cursor: widget.loading == true ? SystemMouseCursors.noDrop : SystemMouseCursors.click,
      onEnter: (_) => _handleHoverEnter(),
      onExit: (_) => _handleHoverExit(),
      child: AnimatedBuilder(
        animation: widget.enableScaleAnimation
            ? _scale
            : kAlwaysCompleteAnimation,
        builder: (context, child) {
          return Transform.scale(
            scale: widget.enableScaleAnimation ? _scale.value : 1.0,
            child: child,
          );
        },
        child: Container(
          height: height,
          decoration: decoration,
          clipBehavior: Clip.antiAlias,
          child: Stack(
            alignment: widget.contentAlignment,
            clipBehavior: Clip.hardEdge,
            children: [
              if (widget.background != null)
                Positioned.fill(child: widget.background!),
              Padding(
                padding: padding,
                // 当前内容既作为可见层也承担布局尺寸基准，不再额外渲染隐藏副本，
                // 避免同一按钮在树里出现两份同名文本。
                child: Stack(
                  alignment: widget.contentAlignment,
                  clipBehavior: Clip.hardEdge,
                  children: [
                    AnimatedBuilder(
                      animation: _controller,
                      builder: (context, child) {
                        // 仅后缀滚动时前缀必须保持静止，整块内容不做位移/模糊。
                        if (!_hasAnimated || suffixOnly) return child!;
                        return Transform.translate(
                          offset: Offset(0, _inOffset.value),
                          child: Opacity(
                            opacity: _inOpacity.value,
                            child: ImageFiltered(
                              imageFilter: ImageFilter.blur(
                                sigmaX: _inBlur.value,
                                sigmaY: _inBlur.value,
                              ),
                              child: child,
                            ),
                          ),
                        );
                      },
                      child: _Content(
                        icon: _currentIcon,
                        labelBuilder: currentLabelBuilder,
                        textStyle: textStyle,
                        iconSize: iconSize,
                        iconColor: iconColor,
                        spacing: spacing,
                        loading: widget.loading,
                      ),
                    ),

                    // 已退出（之前）的内容：只在整块换脸动画进行中叠加，结束后移除
                    if (_hasAnimated && _prevLabel != null && !suffixOnly)
                      Positioned.fill(
                        child: AnimatedBuilder(
                          animation: _controller,
                          builder: (_, _) {
                            // 旧文案可能比新文案更长：用 OverflowBox 让它按自然宽度排版，
                            // 超出按钮的部分交给外层 Stack 裁掉，避免换脸期间报 RenderFlex 溢出。
                            return OverflowBox(
                              alignment: widget.contentAlignment,
                              maxWidth: double.infinity,
                              maxHeight: double.infinity,
                              child: Transform.translate(
                                offset: Offset(0, _outOffset.value),
                                child: Opacity(
                                  opacity: 1 - _outOpacity.value,
                                  child: ImageFiltered(
                                    imageFilter: ImageFilter.blur(
                                      sigmaX: _outBlur.value,
                                      sigmaY: _outBlur.value,
                                    ),
                                    child: _Content(
                                      icon: _prevIcon,
                                      labelBuilder: prevLabelBuilder,
                                      textStyle: textStyle,
                                      iconSize: iconSize,
                                      iconColor: iconColor,
                                      spacing: spacing,
                                      loading: widget.loading,
                                    ),
                                  ),
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Content extends StatelessWidget {
  final StrokeIcon? icon;

  /// 无标签时为 null；否则按解析后的文字样式构建标签内容。
  final Widget Function(TextStyle textStyle)? labelBuilder;
  final TextStyle textStyle;
  final double iconSize;
  final double spacing;
  final Color? iconColor;
  final bool? loading;

  const _Content({
    required this.icon,
    required this.labelBuilder,
    required this.textStyle,
    required this.iconSize,
    required this.iconColor,
    required this.spacing,
    this.loading,
  });

  @override
  Widget build(BuildContext context) {
    TextStyle textStyle = this.textStyle;

    if (loading == true) {
      // 载入中就是"暂时点不动"，直接用禁用文字角色，不再手压一层 alpha
      textStyle = textStyle.copyWith(
        color: AppSemantic.of(context).textDisabled,
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (icon != null && loading != true)
          // 这里不叠描边动画：切换本身已经有位移 + 模糊 + 淡入三层，
          // 再让图标自己描一遍会糊成一团，动效只能留一个主角。
          DrawIcon(
            icon!,
            size: iconSize,
            color: iconColor,
            trigger: StrokeTrigger.none,
          ),
        if (loading == true)
          SizedBox(
            width: iconSize,
            height: iconSize,
            child: CircularProgressIndicator(
              strokeWidth: AppTheme.metrics.strokeUltraThin,
              valueColor: AlwaysStoppedAnimation<Color>(
                iconColor ?? AppSemantic.of(context).textSecondary,
              ),
            ),
          ),
        if (labelBuilder != null) ...[
          // 载入态即使没有传入图标，转圈与文字之间同样留出间距
          if (icon != null || loading == true) SizedBox(width: spacing),
          Flexible(fit: FlexFit.loose, child: labelBuilder!(textStyle)),
        ],
      ],
    );
  }
}

/// 自定义 Cubic Bezier 曲线 (0.4, 0, 0.2, 1) - 类似 CSS 的 ease-in-out
class _CustomCubicCurve extends Curve {
  const _CustomCubicCurve();

  @override
  double transformInternal(double t) {
    // cubic-bezier(0.4, 0, 0.2, 1) 的近似实现
    final t2 = t * t;
    final t3 = t2 * t;
    return 3 * (1 - t) * (1 - t) * t * 0.4 + 3 * (1 - t) * t2 * 0.2 + t3;
  }
}
