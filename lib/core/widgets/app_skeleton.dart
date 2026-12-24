import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 列表首屏骨架。所有块按真实卡片结构排布，避免用几个大灰块代替内容。
class AppSkeleton extends StatefulWidget {
  const AppSkeleton({super.key, required this.child, this.enabled = true});

  final Widget child;
  final bool enabled;

  static Animation<double>? animationOf(BuildContext context) {
    return context
        .dependOnInheritedWidgetOfExactType<_AppSkeletonScope>()
        ?.animation;
  }

  @override
  State<AppSkeleton> createState() => _AppSkeletonState();
}

class _AppSkeletonState extends State<AppSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1350),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    final animate = widget.enabled && !reduceMotion;
    if (animate && !_controller.isAnimating) _controller.repeat();
    if (!animate && _controller.isAnimating) _controller.stop();
    // 关闭时仍保留作用域壳，避免待替换骨架/内容的子树被重建而丢失交叉淡入。
    return _AppSkeletonScope(
      animation: animate ? _controller : null,
      child: widget.child,
    );
  }
}

class _AppSkeletonScope extends InheritedWidget {
  const _AppSkeletonScope({required this.animation, required super.child});

  final Animation<double>? animation;

  @override
  bool updateShouldNotify(_AppSkeletonScope oldWidget) =>
      animation != oldWidget.animation;
}

/// 只绘制骨架色块本身，避免 Shader 盖住同组真实图标、输入框和卡片。
class _SkeletonBlock extends StatelessWidget {
  const _SkeletonBlock({
    this.width,
    this.height,
    this.radius,
    this.shape = BoxShape.rectangle,
  });

  final double? width;
  final double? height;
  final BorderRadius? radius;
  final BoxShape shape;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final base = s.surfaceSunken;
    final highlight = Color.lerp(base, s.textTertiary, 0.16)!;
    final animation = AppSkeleton.animationOf(context);
    final block = Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: base,
        borderRadius: shape == BoxShape.circle ? null : radius,
        shape: shape,
      ),
    );
    if (animation == null) return block;
    return AnimatedBuilder(
      animation: animation,
      child: block,
      builder: (context, child) {
        return ShaderMask(
          blendMode: BlendMode.srcIn,
          shaderCallback: (bounds) {
            final travel = bounds.width * 1.8;
            final dx = -bounds.width + travel * animation.value;
            return LinearGradient(
              colors: [base, highlight, base],
              stops: const [0.32, 0.5, 0.68],
              transform: _SkeletonSlide(dx),
            ).createShader(Offset.zero & bounds.size);
          },
          child: child,
        );
      },
    );
  }
}

class _SkeletonSlide extends GradientTransform {
  const _SkeletonSlide(this.dx);
  final double dx;

  @override
  Matrix4? transform(Rect bounds, {TextDirection? textDirection}) =>
      Matrix4.translationValues(dx, 0, 0);
}

/// 骨架与内容之间的交叉淡入淡出。
///
/// 过渡结束前旧子树只做透明度退场，不改变布局尺寸；系统开启减少动效时
/// 直接切换，不播放淡入淡出。
class SkeletonSwitcher extends StatelessWidget {
  const SkeletonSwitcher({
    super.key,
    required this.child,
    this.duration = AppMotion.base,
  });

  final Widget child;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    final reduceMotion =
        MediaQuery.maybeOf(context)?.disableAnimations ?? false;
    if (reduceMotion || duration == Duration.zero) return child;
    return AnimatedSwitcher(
      duration: duration,
      switchInCurve: AppMotion.decelerate,
      switchOutCurve: AppMotion.accelerate,
      child: child,
    );
  }
}

/// 用不可见真实控件撑起几何，表面叠一层骨架视觉。
///
/// 用于表单行、单选列表等骨架难以只用占位线还原高度的控件，保证加载
/// 完成后卡片高度与内部行位置不漂移。
class SkeletonSlot extends StatelessWidget {
  const SkeletonSlot({
    super.key,
    required this.placeholder,
    required this.child,
  });

  final Widget placeholder;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        IgnorePointer(child: Opacity(opacity: 0, child: placeholder)),
        Positioned.fill(child: child),
      ],
    );
  }
}

/// 用真实文本/控件撑起布局，再覆盖骨架色块。
///
/// [placeholder] 必须与加载完成后的组件具有相同排版约束；通常直接放同样
/// TextStyle 的 Text，避免骨架行高靠魔法数字估算。
class SkeletonMask extends StatelessWidget {
  const SkeletonMask({
    super.key,
    required this.placeholder,
    this.widthFactor = 0.72,
    this.radius,
  });

  final Widget placeholder;
  final double widthFactor;
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    return Stack(
      alignment: Alignment.centerLeft,
      children: <Widget>[
        IgnorePointer(child: Opacity(opacity: 0, child: placeholder)),
        Positioned.fill(
          child: Align(
            alignment: Alignment.centerLeft,
            child: FractionallySizedBox(
              widthFactor: widthFactor,
              heightFactor: 1,
              child: _SkeletonBlock(radius: radius ?? BorderRadius.circular(scaleR(4))),
            ),
          ),
        ),
      ],
    );
  }
}

class SkeletonLine extends StatelessWidget {
  const SkeletonLine({super.key, this.width, this.height = 12, this.radius});

  final double? width;
  final double height;
  final BorderRadius? radius;

  @override
  Widget build(BuildContext context) {
    return _SkeletonBlock(
      width: width,
      height: height,
      radius: radius ?? BorderRadius.circular(height * 0.32),
    );
  }
}

class SkeletonCircle extends StatelessWidget {
  const SkeletonCircle({super.key, this.size = 40});
  final double size;

  @override
  Widget build(BuildContext context) {
    return _SkeletonBlock(width: size, height: size, shape: BoxShape.circle);
  }
}

class SkeletonCard extends StatelessWidget {
  const SkeletonCard({super.key, this.height = 112, this.child});
  final double height;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      height: height,
      padding: EdgeInsets.all(m.kSpace12),
      decoration: BoxDecoration(
        color: s.surface.withValues(alpha: 0.55),
        borderRadius: m.radiusCard,
        border: Border.all(color: s.hairline),
      ),
      child: child,
    );
  }
}

/// 通用列表：图标/封面 + 标题行 + 两行元信息 + 可选尾部队列。
class ListSkeleton extends StatelessWidget {
  const ListSkeleton({
    super.key,
    this.itemCount = 8,
    this.hasLeading = true,
    this.leadingSize = 48,
    this.hasTrailing = false,
    this.compact = false,
    this.padding,
  });

  final int itemCount;
  final bool hasLeading;
  final double leadingSize;
  final bool hasTrailing;
  final bool compact;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: ListView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? EdgeInsets.all(m.kSpace16),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return Padding(
            padding: EdgeInsets.only(bottom: m.kSpace10),
            child: SkeletonCard(
              height: compact ? scaleW(76) : scaleW(96),
              child: Row(
                children: [
                  if (hasLeading) ...[
                    SkeletonLine(
                      width: leadingSize,
                      height: leadingSize,
                      radius: m.radiusControl,
                    ),
                    SizedBox(width: m.kSpace12),
                  ],
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonLine(
                          width: scaleW(120) + (index % 3) * m.kSpace24,
                          height: m.fontSize13,
                        ),
                        SizedBox(height: m.kSpace10),
                        SkeletonLine(width: double.infinity, height: m.fontSize9),
                        SizedBox(height: m.kSpace8),
                        SkeletonLine(
                          width: scaleW(72) + (index % 4) * m.kSpace18,
                          height: m.fontSize9,
                        ),
                      ],
                    ),
                  ),
                  if (hasTrailing) ...[
                    SizedBox(width: m.kSpace12),
                    SkeletonCircle(size: m.iconSize24),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 封面网格：保持真实宽高比与列间距，首屏不会在数据回来后跳动。
class GridSkeleton extends StatelessWidget {
  const GridSkeleton({
    super.key,
    this.itemCount = 12,
    this.crossAxisCount = 4,
    this.childAspectRatio = 0.72,
    this.padding,
    this.spacing,
    this.showSubtitle = true,
  });

  final int itemCount;
  final int crossAxisCount;
  final double childAspectRatio;
  final EdgeInsetsGeometry? padding;
  final double? spacing;
  final bool showSubtitle;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final gap = spacing ?? m.kSpace12;
    return AppSkeleton(
      child: GridView.builder(
        physics: const NeverScrollableScrollPhysics(),
        padding: padding ?? EdgeInsets.all(m.kSpace16),
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: crossAxisCount,
          crossAxisSpacing: gap,
          mainAxisSpacing: gap,
          childAspectRatio: childAspectRatio,
        ),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: SkeletonLine(
                  width: double.infinity,
                  height: double.infinity,
                  radius: m.radiusCard,
                ),
              ),
              if (showSubtitle) ...[
                SizedBox(height: m.kSpace8),
                SkeletonLine(
                  width: scaleW(96) + (index % 3) * m.kSpace16,
                  height: m.fontSize11,
                ),
                SizedBox(height: m.kSpace6),
                SkeletonLine(
                  width: scaleW(56) + (index % 2) * m.kSpace20,
                  height: m.kSpace8,
                ),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 概览页首屏骨架：与真实 DashboardScreen 对齐。
///
/// 头部标题/副标题、三个分区标题与默认组件网格保持同样的顺序和行高：
/// 系统状态（2 列 150 高）、业务概览（整行 184 高）、功能模块（桌面 2/3 宽、
/// 窄屏 2 列，196 高）。自定义布局加载完成后会替换为真实卡片，但骨架阶段
/// 不再出现与真实结构无关的柱状图/列表大块。
class DashboardSkeleton extends StatelessWidget {
  const DashboardSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: SingleChildScrollView(
        key: const ValueKey('dashboard-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace12,
          vertical: m.kSpace16,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 头部：工坊系统 + 副标题
            SkeletonLine(
              width: scaleW(156),
              height: m.fontSize32 * 1.25,
              radius: m.radius4,
            ),
            SizedBox(height: m.kSpace6),
            SkeletonLine(width: scaleW(220), height: m.fontSize13),
            SizedBox(height: m.kSpace24),
            _DashboardSectionSkeleton(
              titleWidth: m.kSpace64,
              children: const [
                _DashboardMetricGrid(count: 5),
              ],
            ),
            SizedBox(height: m.kSpace24),
            _DashboardSectionSkeleton(
              titleWidth: m.kSpace64,
              children: [
                for (var i = 0; i < 3; i++) ...[
                  _DashboardCardSkeleton(
                    key: ValueKey('dashboard-skeleton-insight-$i'),
                    height: scaleW(184),
                    lines: 3,
                  ),
                  if (i < 2) SizedBox(height: m.kSpace12),
                ],
              ],
            ),
            SizedBox(height: m.kSpace24),
            _DashboardSectionSkeleton(
              titleWidth: m.kSpace64,
              children: const [
                _DashboardFeatureGrid(count: 6),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _DashboardSectionSkeleton extends StatelessWidget {
  const _DashboardSectionSkeleton({
    required this.titleWidth,
    required this.children,
  });

  final double titleWidth;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            SkeletonLine(
              width: scaleW(3),
              height: scaleW(16),
              radius: m.radius4,
            ),
            SizedBox(width: m.kSpace8),
            SkeletonLine(width: titleWidth, height: m.fontSize15),
          ],
        ),
        SizedBox(height: m.kSpace12),
        ...children,
      ],
    );
  }
}

/// 系统状态默认 5 张指标卡：桌面 6 列网格中每张占 3 列，窄屏 4 列中占 2 列，
/// 两种断点下都是每行 2 张、行高 150。
class _DashboardMetricGrid extends StatelessWidget {
  const _DashboardMetricGrid({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final rows = <Widget>[];
    for (var i = 0; i < count; i += 2) {
      final hasSecond = i + 1 < count;
      rows.add(
        Padding(
          padding: EdgeInsets.only(bottom: i + 2 < count ? m.kSpace12 : 0),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: _DashboardCardSkeleton(
                  key: const ValueKey('dashboard-skeleton-metric-0'),
                  height: scaleW(150),
                  lines: 3,
                ),
              ),
              SizedBox(width: m.kSpace12),
              Expanded(
                child: hasSecond
                    ? _DashboardCardSkeleton(
                        key: const ValueKey('dashboard-skeleton-metric-1'),
                        height: scaleW(150),
                        lines: 3,
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          ),
        ),
      );
    }
    return Column(children: rows);
  }
}

/// 功能模块默认 6 张卡：窄屏（≤600）每行 2 张；桌面 6 列网格中占 4 列，
/// 即每行 1 张、宽 2/3，行高 196。
class _DashboardFeatureGrid extends StatelessWidget {
  const _DashboardFeatureGrid({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return LayoutBuilder(
      builder: (context, constraints) {
        final compact = constraints.maxWidth <= 600;
        if (compact) {
          final rows = <Widget>[];
          for (var i = 0; i < count; i += 2) {
            rows.add(
              Padding(
                padding: EdgeInsets.only(
                  bottom: i + 2 < count ? m.kSpace12 : 0.0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _DashboardCardSkeleton(
                        height: scaleW(196),
                        lines: 2,
                      ),
                    ),
                    SizedBox(width: m.kSpace12),
                    Expanded(
                      child: i + 1 < count
                          ? _DashboardCardSkeleton(
                              height: scaleW(196),
                              lines: 2,
                            )
                          : const SizedBox.shrink(),
                    ),
                  ],
                ),
              ),
            );
          }
          return Column(children: rows);
        }
        return Column(
          children: [
            for (var i = 0; i < count; i++)
              Padding(
                padding: EdgeInsets.only(
                  bottom: i + 1 < count ? m.kSpace12 : 0.0,
                ),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: FractionallySizedBox(
                    widthFactor: 2 / 3,
                    child: _DashboardCardSkeleton(
                      height: scaleW(196),
                      lines: 2,
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }
}

class _DashboardCardSkeleton extends StatelessWidget {
  const _DashboardCardSkeleton({
    super.key,
    required this.height,
    required this.lines,
  });

  final double height;
  final int lines;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return SkeletonCard(
      height: height,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SkeletonLine(width: m.kSpace64, height: m.kSpace10),
          SizedBox(height: m.kSpace8),
          SkeletonLine(width: scaleW(88), height: m.fontSize22),
          SizedBox(height: m.kSpace8),
          for (var i = 0; i < lines; i++) ...[
            FractionallySizedBox(
              widthFactor: i == 0 ? 1 : (i == 1 ? 0.78 : 0.56),
              child: SkeletonLine(height: m.fontSize11),
            ),
            if (i + 1 < lines) SizedBox(height: m.kSpace6),
          ],
        ],
      ),
    );
  }
}
