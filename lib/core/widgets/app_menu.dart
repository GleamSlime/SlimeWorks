import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_menu_style.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 统一菜单项：保留 [PopupMenuItem] 的全部语义，并把悬停水洗层裁剪成圆角。
class AppMenuItem<T> extends PopupMenuItem<T> {
  const AppMenuItem({
    super.key,
    super.value,
    super.onTap,
    super.enabled = true,
    super.height = kMinInteractiveDimension,
    super.padding,
    super.textStyle,
    super.labelTextStyle,
    super.mouseCursor,
    required super.child,
  });

  @override
  PopupMenuItemState<T, AppMenuItem<T>> createState() =>
      _AppMenuItemState<T>();
}

class _AppMenuItemState<T> extends PopupMenuItemState<T, AppMenuItem<T>> {
  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final popupTheme = PopupMenuTheme.of(context);
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final states = <WidgetState>{if (!widget.enabled) WidgetState.disabled};

    final TextStyle baseStyle = theme.useMaterial3
        ? (widget.labelTextStyle?.resolve(states) ??
              popupTheme.labelTextStyle?.resolve(states) ??
              theme.textTheme.labelLarge ??
              const TextStyle())
        : (widget.textStyle ??
              popupTheme.textStyle ??
              theme.textTheme.titleMedium ??
              const TextStyle());
    final TextStyle style = widget.enabled || theme.useMaterial3
        ? baseStyle
        : baseStyle.copyWith(color: theme.disabledColor);
    final EdgeInsetsGeometry padding =
        widget.padding ??
        EdgeInsets.symmetric(horizontal: theme.useMaterial3 ? m.kSpace12 : m.kSpace16);

    // 与框架默认结构保持一致，只在 InkWell 上补圆角与统一悬停色，
    // 让水洗层贴合菜单面板圆角而不是铺成越界方块。
    Widget item = AnimatedDefaultTextStyle(
      style: style,
      duration: kThemeChangeDuration,
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: widget.height),
        child: Padding(
          padding: padding,
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: buildChild(),
          ),
        ),
      ),
    );

    if (!widget.enabled) {
      final isDark = theme.brightness == Brightness.dark;
      item = IconTheme.merge(
        data: IconThemeData(opacity: isDark ? 0.5 : 0.38),
        child: item,
      );
    }

    return MergeSemantics(
      child: buildSemantics(
        child: InkWell(
          onTap: widget.enabled ? handleTap : null,
          canRequestFocus: widget.enabled,
          mouseCursor:
              widget.mouseCursor ??
              popupTheme.mouseCursor?.resolve(states) ??
              SystemMouseCursors.click,
          hoverColor: AppMenuStyle.itemHoverColor(s),
          borderRadius: AppMenuStyle.itemRadius(m.radiusControl),
          child: ListTileTheme.merge(
            contentPadding: EdgeInsets.zero,
            titleTextStyle: style,
            child: item,
          ),
        ),
      ),
    );
  }
}

/// 统一弹出菜单按钮：默认不裁剪面板阴影，菜单项水洗层自带胶囊圆角。
class AppPopupMenuButton<T> extends StatelessWidget {
  const AppPopupMenuButton({
    super.key,
    required this.itemBuilder,
    this.initialValue,
    this.onOpened,
    this.onSelected,
    this.onCanceled,
    this.tooltip,
    this.elevation,
    this.shadowColor,
    this.surfaceTintColor,
    this.padding = const EdgeInsets.all(8.0),
    this.menuPadding,
    this.child,
    this.borderRadius,
    this.splashRadius,
    this.icon,
    this.iconSize,
    this.offset = Offset.zero,
    this.enabled = true,
    this.shape,
    this.color,
    this.iconColor,
    this.enableFeedback,
    this.constraints,
    this.position,
    this.clipBehavior = AppMenuStyle.clipBehavior,
    this.useRootNavigator = false,
    this.popUpAnimationStyle,
    this.routeSettings,
    this.style,
    this.requestFocus,
  });

  final PopupMenuItemBuilder<T> itemBuilder;
  final T? initialValue;
  final VoidCallback? onOpened;
  final PopupMenuItemSelected<T>? onSelected;
  final PopupMenuCanceled? onCanceled;
  final String? tooltip;
  final double? elevation;
  final Color? shadowColor;
  final Color? surfaceTintColor;
  final EdgeInsetsGeometry padding;
  final EdgeInsetsGeometry? menuPadding;
  final Widget? child;
  final BorderRadius? borderRadius;
  final double? splashRadius;
  final Widget? icon;
  final double? iconSize;
  final Offset offset;
  final bool enabled;
  final ShapeBorder? shape;
  final Color? color;
  final Color? iconColor;
  final bool? enableFeedback;
  final BoxConstraints? constraints;
  final PopupMenuPosition? position;
  final Clip clipBehavior;
  final bool useRootNavigator;
  final AnimationStyle? popUpAnimationStyle;
  final RouteSettings? routeSettings;
  final ButtonStyle? style;
  final bool? requestFocus;

  @override
  Widget build(BuildContext context) {
    return PopupMenuButton<T>(
      itemBuilder: itemBuilder,
      initialValue: initialValue,
      onOpened: onOpened,
      onSelected: onSelected,
      onCanceled: onCanceled,
      tooltip: tooltip,
      elevation: elevation,
      shadowColor: shadowColor,
      surfaceTintColor: surfaceTintColor,
      padding: padding,
      menuPadding: menuPadding,
      borderRadius: borderRadius,
      splashRadius: splashRadius,
      icon: icon,
      iconSize: iconSize,
      offset: offset,
      enabled: enabled,
      shape: shape,
      color: color,
      iconColor: iconColor,
      enableFeedback: enableFeedback,
      constraints: constraints,
      position: position,
      clipBehavior: clipBehavior,
      useRootNavigator: useRootNavigator,
      popUpAnimationStyle: popUpAnimationStyle,
      routeSettings: routeSettings,
      style: style,
      requestFocus: requestFocus,
      child: child,
    );
  }
}

/// 统一右键/下拉菜单入口：补齐全局形状、颜色、内边距与圆角投影。
Future<T?> showAppMenu<T>({
  required BuildContext context,
  required RelativeRect position,
  required List<PopupMenuEntry<T>> items,
  T? initialValue,
  double? elevation,
  String? semanticLabel,
  ShapeBorder? shape,
  Color? color,
  EdgeInsetsGeometry? menuPadding,
  bool useRootNavigator = false,
  BoxConstraints? constraints,
  Clip clipBehavior = AppMenuStyle.clipBehavior,
  RouteSettings? routeSettings,
  AnimationStyle? popUpAnimationStyle,
  bool? requestFocus,
}) {
  final s = AppSemantic.of(context);
  final m = AppTheme.metrics;
  return showMenu<T>(
    context: context,
    position: position,
    items: items,
    initialValue: initialValue,
    elevation: elevation,
    semanticLabel: semanticLabel,
    shape:
        shape ??
        AppMenuStyle.panelShape(
          s: s,
          radius: m.radiusPanel,
          hairline: m.strokeHairline,
        ),
    color: color ?? AppMenuStyle.panelColor(s),
    menuPadding: menuPadding ?? EdgeInsets.all(m.kSpace4),
    useRootNavigator: useRootNavigator,
    constraints: constraints,
    clipBehavior: clipBehavior,
    routeSettings: routeSettings,
    popUpAnimationStyle: popUpAnimationStyle,
    requestFocus: requestFocus,
  );
}
