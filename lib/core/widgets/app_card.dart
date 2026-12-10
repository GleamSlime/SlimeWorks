import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_zone.dart';
import 'package:slime_works/core/theme/app_atmosphere.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 统一可交互容器：悬停时改变**状态层**而非缩放。
///
/// 为什么不用缩放做 hover 反馈：`CuePressable` 的 1.04 放大适合图标这类
/// 小面积元素；用在卡片上会让整排内容抖动、相邻卡片互相重叠，是"廉价感"
/// 的主要来源。工具类界面通行做法是底色 + 描边提亮，位移只留给按压瞬间。
///
/// 水洗画在内容**之上**（Stack 顶层），不是之下：画在下面的话，子节点那层
/// 不透明卡片底色会把它整个盖掉，hover 永远看不见——这正是原来的 bug。
class Hoverable extends StatefulWidget {
  const Hoverable({
    super.key,
    required this.child,
    this.onTap,
    this.onDoubleTap,
    this.borderRadius,
    this.hoverColor,
    this.pressColor,
    this.defaultColor = Colors.transparent,
    this.enabled = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onDoubleTap;

  /// 悬停高亮的圆角，需与外层卡片一致，否则会出现方角光斑
  final BorderRadius? borderRadius;
  final Color? hoverColor;
  final Color? pressColor;
  final Color defaultColor;
  final bool enabled;

  @override
  State<Hoverable> createState() => _HoverableState();
}

class _HoverableState extends State<Hoverable> {
  bool _hovered = false;
  bool _pressed = false;

  bool get _interactive => widget.enabled && widget.onTap != null;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    // 状态层：悬停用中性水洗，按压用强调色水洗。两者都必须是**半透明**的，
    // 因为它画在内容之上——实心色会把卡片里的文字整个盖掉。
    final Color wash = !_interactive
        ? Colors.transparent
        : _pressed
        ? (widget.pressColor ?? s.accent.withValues(alpha: 0.12))
        : _hovered
        ? (widget.hoverColor ?? s.surfaceHover)
        : Colors.transparent;

    final surface = MouseRegion(
      cursor: _interactive ? SystemMouseCursors.click : MouseCursor.defer,
      onEnter: _interactive ? (_) => setState(() => _hovered = true) : null,
      onExit: _interactive ? (_) => setState(() => _hovered = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onDoubleTap: widget.onDoubleTap,
        onTapDown: _interactive ? (_) => setState(() => _pressed = true) : null,
        onTapUp: _interactive ? (_) => setState(() => _pressed = false) : null,
        onTapCancel: _interactive ? () => setState(() => _pressed = false) : null,
        child: Stack(
          children: [
            // 底色在内容之下
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: widget.defaultColor,
                  borderRadius: widget.borderRadius,
                ),
              ),
            ),
            widget.child,
            // 状态层在内容之上；不吃事件，点击仍然落到下面的内容
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedContainer(
                  duration: AppMotion.fast,
                  curve: AppMotion.standard,
                  decoration: BoxDecoration(
                    color: wash,
                    borderRadius: widget.borderRadius,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );

    // 事件源放在 Hoverable 上：卡片/列表行里图标往往只占 16px，点在文字上时
    // 也该让整行的图标一起描一次，否则读起来像"按了没反应"。
    return StrokeZone(enabled: _interactive, child: surface);
  }
}

/// 标准卡片容器
///
/// 收敛点：项目原本有 95 处手写 `BoxShadow`、三套卡片圆角。统一为
/// 「玻璃材质：着色 + 发丝描边 + 顶缘高光 + 同色相投影」，并让投影跟随明暗主题。
///
/// **这里故意不挂 `BackdropFilter`**：AppCard 是全站最密的容器（一屏几十张），
/// 真磨砂的预算（同屏 ≤8，§7.4）会被它一个组件花光。它透出背后氛围层靠的是
/// 着色本身半透明，不是模糊——需要真磨砂的那几张 Hero 卡另走 [GlassSurface]。
class AppCard extends StatelessWidget {
  const AppCard({
    super.key,
    required this.child,
    this.padding,
    this.onTap,
    this.elevated = false,
    this.selected = false,
    this.hoverable = true,
    this.borderRadius,
    this.borderColor,
    this.color,
    this.clipBehavior = Clip.antiAlias,
    this.fullWidth = false,
  });

  final Widget child;
  final EdgeInsetsGeometry? padding;
  final VoidCallback? onTap;

  /// true 时铺满父级宽度。设置页那种「整行一张卡」原本靠
  /// `Container(width: double.infinity)` 撑开，换成 AppCard 后必须显式声明，
  /// 否则在 `CrossAxisAlignment.start` 的列里会缩成内容宽。
  final bool fullWidth;

  /// true 时投影抬一档（用于浮在列表之上的强调块）
  final bool elevated;
  final bool selected;
  final bool hoverable;
  final BorderRadius? borderRadius;
  final Color? borderColor;
  final Color? color;
  final Clip clipBehavior;

  /// 玻璃材质配方：着色 + 发丝描边 + 顶缘高光 + 同色相投影。
  ///
  /// 页面里那些自己写了 `Container(decoration:)` 的卡不必换成 [AppCard]——
  /// 只把 `decoration` 换成这个，材质（含顶缘高光）就并进同一条口径了。
  /// 高光直接画在 Decoration 内，避免每个调用点再手工包一层 Stack。
  static BoxDecoration glassDecoration(
    BuildContext context, {
    BorderRadius? borderRadius,
    Color? color,
    Color? borderColor,
    bool selected = false,
    bool lifted = false,
  }) {
    final s = AppSemantic.of(context);
    final a = AppAtmosphere.of(context);
    final radius = borderRadius ?? AppTheme.metrics.radiusCard;
    return GlassDecoration(
      color: color ?? (selected ? s.accentContainer : s.glassTint),
      borderRadius: radius,
      border: Border.all(
        color: selected
            ? s.accentContainerBorder
            : (borderColor ?? s.glassBorder),
        width: scaleW(selected ? 1.4 : 1),
      ),
      boxShadow: a.cardShadow(lifted: lifted),
      highlightColor: a.glassHighlight,
      highlightThickness: AppTheme.metrics.strokeUltraThin,
    );
  }

  /// 顶缘高光：两端 alpha 收到 0、左右各内缩半个圆角，否则高光会戳出圆角外成一截直线。
  static Widget edgeHighlight(BuildContext context, BorderRadius radius) {
    final a = AppAtmosphere.of(context);
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: _EdgeHighlightPainter(
            radius: radius,
            color: a.glassHighlight,
            thickness: AppTheme.metrics.strokeUltraThin,
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final radius = borderRadius ?? m.radiusCard;

    final decoration = glassDecoration(
      context,
      borderRadius: radius,
      color: color,
      borderColor: borderColor,
      selected: selected,
      lifted: elevated,
    );

    final content = Padding(
      padding: padding ?? EdgeInsets.all(m.kSpace16),
      child: child,
    );

    Widget card;
    if (!hoverable && onTap == null) {
      card = DecoratedBox(decoration: decoration, child: content);
    } else {
      card = Hoverable(
        onTap: onTap,
        borderRadius: radius,
        hoverColor: s.surfaceHover,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          decoration: decoration,
          child: content,
        ),
      );
    }

    // 顶缘高光已经由 GlassDecoration 绘制，这里不再额外叠一层 Positioned。
    return fullWidth ? SizedBox(width: double.infinity, child: card) : card;
  }
}

/// 带顶缘高光的玻璃盒装饰。
///
/// 继承 [BoxDecoration] 是为了保留 `Container(decoration:) as BoxDecoration`
/// 这一既有诊断与测试口径；高光由同一个 painter 绘制，调用点无需再包 Stack。
class GlassDecoration extends BoxDecoration {
  const GlassDecoration({
    super.color,
    super.image,
    super.border,
    super.borderRadius,
    super.boxShadow,
    super.gradient,
    super.backgroundBlendMode,
    super.shape,
    required this.highlightColor,
    this.highlightThickness = 0.5,
  });

  /// 顶缘线颜色；两端在 painter 内收到透明。
  final Color highlightColor;

  /// 与描边同一套超细发丝宽度，不随字号放大。
  final double highlightThickness;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) {
    return _GlassDecorationPainter(this, onChanged);
  }

  @override
  GlassDecoration scale(double factor) {
    final scaled = super.scale(factor);
    return GlassDecoration(
      color: scaled.color,
      image: scaled.image,
      border: scaled.border,
      borderRadius: scaled.borderRadius,
      boxShadow: scaled.boxShadow,
      gradient: scaled.gradient,
      backgroundBlendMode: scaled.backgroundBlendMode,
      shape: scaled.shape,
      highlightColor: highlightColor.withValues(
        alpha: highlightColor.a * factor,
      ),
      highlightThickness: highlightThickness,
    );
  }

  static GlassDecoration? lerp(
    GlassDecoration? a,
    GlassDecoration? b,
    double t,
  ) {
    if (a == null && b == null) return null;
    if (a == null) return b!.scale(t);
    if (b == null) return a.scale(1 - t);
    if (t == 0) return a;
    if (t == 1) return b;
    final base = BoxDecoration.lerp(a, b, t)!;
    return GlassDecoration(
      color: base.color,
      image: base.image,
      border: base.border,
      borderRadius: base.borderRadius,
      boxShadow: base.boxShadow,
      gradient: base.gradient,
      backgroundBlendMode: base.backgroundBlendMode,
      shape: base.shape,
      highlightColor: Color.lerp(a.highlightColor, b.highlightColor, t)!,
      highlightThickness:
          a.highlightThickness +
          (b.highlightThickness - a.highlightThickness) * t,
    );
  }

  @override
  BoxDecoration? lerpFrom(Decoration? a, double t) {
    if (a is GlassDecoration) return GlassDecoration.lerp(a, this, t);
    return super.lerpFrom(a, t);
  }

  @override
  BoxDecoration? lerpTo(Decoration? b, double t) {
    if (b is GlassDecoration) return GlassDecoration.lerp(this, b, t);
    return super.lerpTo(b, t);
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        other is GlassDecoration &&
            other.highlightColor == highlightColor &&
            other.highlightThickness == highlightThickness &&
            super == other;
  }

  @override
  int get hashCode =>
      Object.hash(super.hashCode, highlightColor, highlightThickness);
}

class _GlassDecorationPainter extends BoxPainter {
  _GlassDecorationPainter(this._decoration, VoidCallback? onChanged)
    : super(onChanged) {
    _base = _decoration._asBoxDecoration().createBoxPainter(onChanged);
  }

  final GlassDecoration _decoration;
  late final BoxPainter _base;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    _base.paint(canvas, offset, configuration);

    final size = configuration.size;
    if (size == null) return;
    paintGlassTopEdge(
      canvas,
      offset & size,
      _decoration.borderRadius?.resolve(configuration.textDirection) ??
          BorderRadius.zero,
      _decoration.highlightColor,
      _decoration.highlightThickness,
    );
  }

  @override
  void dispose() {
    _base.dispose();
    super.dispose();
  }
}

extension on GlassDecoration {
  BoxDecoration _asBoxDecoration() => BoxDecoration(
    color: color,
    image: image,
    border: border,
    borderRadius: borderRadius,
    boxShadow: boxShadow,
    gradient: gradient,
    backgroundBlendMode: backgroundBlendMode,
    shape: shape,
  );
}

/// 顶缘高光的唯一绘制口径：玻璃 Decoration 与 [GlassSurface] 的 Stack 共用。
void paintGlassTopEdge(
  Canvas canvas,
  Rect rect,
  BorderRadius radius,
  Color color,
  double thickness,
) {
  if (rect.width <= 0) return;
  // 左右各内缩半个圆角，避免高光戳出圆角外成一截直线。
  final left = rect.left + radius.topLeft.x * 0.6;
  final right = rect.right - radius.topRight.x * 0.6;
  if (right <= left) return;

  final y = rect.top + thickness / 2;
  final paint = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = thickness
    ..shader = LinearGradient(
      colors: [color.withAlpha(0), color, color.withAlpha(0)],
    ).createShader(Rect.fromLTRB(left, y - thickness, right, y + thickness));
  canvas.drawLine(Offset(left, y), Offset(right, y), paint);
}

class _EdgeHighlightPainter extends CustomPainter {
  const _EdgeHighlightPainter({
    required this.radius,
    required this.color,
    required this.thickness,
  });

  final BorderRadius radius;
  final Color color;
  final double thickness;

  @override
  void paint(Canvas canvas, Size size) {
    paintGlassTopEdge(canvas, Offset.zero & size, radius, color, thickness);
  }

  @override
  bool shouldRepaint(covariant _EdgeHighlightPainter oldDelegate) {
    return oldDelegate.radius != radius ||
        oldDelegate.color != color ||
        oldDelegate.thickness != thickness;
  }
}

/// 统计数字卡（原 `_StatCardHover` / `_StatChip` / `StatCard` 等 6 种实现的统一体）
class StatCard extends StatelessWidget {
  const StatCard({
    super.key,
    required this.label,
    required this.value,
    this.hint,
    this.icon,
    this.tone,
    this.onTap,
  });

  final String label;
  final String value;

  /// 数值下方的一行补充说明
  final String? hint;
  final StrokeIcon? icon;

  /// 语义着色（成功/警告/危险…）；为 null 时用中性色
  final AppStatusRole? tone;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final accent = tone?.color ?? s.textPrimary;

    return AppCard(
      onTap: onTap,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace16,
        vertical: m.kSpace14,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (icon != null) ...[
            Container(
              width: m.kSpace32,
              height: m.kSpace32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                // 无色调时用"浮起"而不是"下沉"：暗色下 surfaceSunken 与画布同色，
                // 落在卡片上会像一个挖空的黑洞。
                color: (tone?.container ?? s.surfaceHover),
                borderRadius: m.radius8,
              ),
              child: DrawIcon(icon!, size: m.iconSize16, color: accent),
            ),
            SizedBox(width: m.kSpace12),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize18,
                    weight: FontWeight.w600,
                    color: s.textPrimary,
                    height: 1.2,
                    letterSpacing: -0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  hint ?? label,
                  style: AppTextStyles.caption(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 统一分割线：比 Material 默认更克制（发丝线 + 可选左右缩进）
class AppDivider extends StatelessWidget {
  const AppDivider({super.key, this.indent = 0, this.endIndent = 0, this.spacing});

  final double indent;
  final double endIndent;
  final double? spacing;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Divider(
      height: spacing ?? scaleW(1),
      thickness: AppTheme.metrics.strokeHairline,
      indent: indent,
      endIndent: endIndent,
      color: s.hairline,
    );
  }
}
