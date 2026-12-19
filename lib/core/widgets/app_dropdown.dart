import 'package:material_ui/material_ui.dart';

import '../theme/app_menu_style.dart';
import '../theme/app_motion.dart';
import '../theme/app_semantics.dart';
import '../theme/app_theme.dart';

/// 项目统一的下拉滚动区域最大高度。
double get _defaultMenuMaxHeight => AppTheme.metrics.kSpace40 * 9;

/// 把下拉项包进统一圆角高亮层，并保留原条目元数据。
///
/// 选中态与悬停态共用同一个 [_DropdownHoverItem]，仅背景色不同，
/// 避免 Flutter 默认 focusColor 选中层铺满整行而与内缩胶囊错位。
List<DropdownMenuItem<T>>? _styledDropdownItems<T>(
  List<DropdownMenuItem<T>>? items,
  double itemHeight, {
  T? selectedValue,
}) {
  if (items == null) return null;
  final int selectedIndex = items.indexWhere(
    (DropdownMenuItem<T> item) => item.value == selectedValue,
  );
  return [
    for (int i = 0; i < items.length; i++)
      DropdownMenuItem<T>(
        key: items[i].key,
        value: items[i].value,
        onTap: items[i].onTap,
        enabled: items[i].enabled,
        alignment: items[i].alignment,
        child: _DropdownHoverItem(
          height: itemHeight,
          enabled: items[i].enabled,
          selected: i == selectedIndex,
          child: items[i].child,
        ),
      ),
  ];
}

/// 未显式提供 selectedItemBuilder 时用原始 child 渲染按钮选中态，
/// 避免选中态也套上菜单项的悬停层。
DropdownButtonBuilder? _selectedItemBuilderOrFallback<T>(
  List<DropdownMenuItem<T>>? items,
  DropdownButtonBuilder? selectedItemBuilder,
) {
  if (selectedItemBuilder != null) return selectedItemBuilder;
  if (items == null) return null;
  final children = <Widget>[for (final item in items) item.child];
  return (_) => children;
}

/// 下拉菜单项的圆角高亮层：选中与悬停共用同一尺寸和圆角，只切换底色。
class _DropdownHoverItem extends StatefulWidget {
  const _DropdownHoverItem({
    required this.height,
    required this.enabled,
    required this.selected,
    required this.child,
  });

  final double height;
  final bool enabled;
  final bool selected;
  final Widget child;

  @override
  State<_DropdownHoverItem> createState() => _DropdownHoverItemState();
}

class _DropdownHoverItemState extends State<_DropdownHoverItem> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final Color background = widget.selected
        ? s.accentContainer
        : _hovered
        ? AppMenuStyle.itemHoverColor(s)
        : Colors.transparent;
    return MouseRegion(
      onEnter: (_) {
        if (widget.enabled) setState(() => _hovered = true);
      },
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: AnimatedContainer(
        duration: AppMotion.fast,
        curve: AppMotion.standard,
        width: double.infinity,
        height: widget.height,
        alignment: AlignmentDirectional.centerStart,
        decoration: BoxDecoration(
          color: background,
          borderRadius: AppMenuStyle.itemRadius(m.radiusControl),
        ),
        child: widget.child,
      ),
    );
  }
}

/// 旧版 [DropdownButton] 的统一样式入口。
///
/// 旧版按钮不读取 DropdownMenuTheme，且菜单默认使用透明的 canvasColor。
/// 这里在拥有 context 的 build 阶段注入不透明浮层色、圆角和最大高度；
/// 长列表仍由 DropdownButton 内部的可滚动区域承载。
class AppDropdownButton<T> extends StatelessWidget {
  const AppDropdownButton({
    super.key,
    required this.items,
    this.selectedItemBuilder,
    this.value,
    this.hint,
    this.disabledHint,
    required this.onChanged,
    this.onTap,
    this.elevation = 8,
    this.style,
    this.underline,
    this.icon,
    this.iconDisabledColor,
    this.iconEnabledColor,
    this.iconSize = 24,
    this.isDense = false,
    this.isExpanded = false,
    this.itemHeight = kMinInteractiveDimension,
    this.menuWidth,
    this.focusColor,
    this.focusNode,
    this.autofocus = false,
    this.dropdownColor,
    this.menuMaxHeight,
    this.enableFeedback,
    this.alignment = AlignmentDirectional.centerStart,
    this.borderRadius,
    this.padding,
    this.barrierDismissible = true,
    this.mouseCursor,
    this.dropdownMenuItemMouseCursor,
  });

  final List<DropdownMenuItem<T>>? items;
  final DropdownButtonBuilder? selectedItemBuilder;
  final T? value;
  final Widget? hint;
  final Widget? disabledHint;
  final ValueChanged<T?>? onChanged;
  final VoidCallback? onTap;
  final int elevation;
  final TextStyle? style;
  final Widget? underline;
  final Widget? icon;
  final Color? iconDisabledColor;
  final Color? iconEnabledColor;
  final double iconSize;
  final bool isDense;
  final bool isExpanded;
  final double? itemHeight;
  final double? menuWidth;
  final Color? focusColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final Color? dropdownColor;
  final double? menuMaxHeight;
  final bool? enableFeedback;
  final AlignmentGeometry alignment;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool barrierDismissible;
  final MouseCursor? mouseCursor;
  final MouseCursor? dropdownMenuItemMouseCursor;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final theme = Theme.of(context);
    final effectiveItemHeight = itemHeight ?? kMinInteractiveDimension;
    // 菜单路由继承此处 Theme：置空默认方形 hoverColor 与 focusColor，
    // 选中/悬停统一由内缩圆角高亮层绘制。
    return Theme(
      data: theme.copyWith(
        hoverColor: Colors.transparent,
        focusColor: Colors.transparent,
      ),
      child: DropdownButton<T>(
        items: _styledDropdownItems(
          items,
          effectiveItemHeight,
          selectedValue: value,
        ),
        selectedItemBuilder: _selectedItemBuilderOrFallback(
          items,
          selectedItemBuilder,
        ),
        value: value,
        hint: hint,
        disabledHint: disabledHint,
        onChanged: onChanged,
        onTap: onTap,
        elevation: elevation,
        style: style,
        underline: underline,
        icon: icon,
        iconDisabledColor: iconDisabledColor,
        iconEnabledColor: iconEnabledColor,
        iconSize: iconSize,
        isDense: isDense,
        isExpanded: isExpanded,
        itemHeight: itemHeight,
        menuWidth: menuWidth,
        focusColor: focusColor,
        focusNode: focusNode,
        autofocus: autofocus,
        dropdownColor: dropdownColor ?? AppMenuStyle.panelColor(s),
        menuMaxHeight: menuMaxHeight ?? _defaultMenuMaxHeight,
        enableFeedback: enableFeedback,
        alignment: alignment,
        borderRadius: borderRadius ?? AppTheme.metrics.radiusOverlay,
        padding: padding,
        barrierDismissible: barrierDismissible,
        mouseCursor: mouseCursor,
        dropdownMenuItemMouseCursor: dropdownMenuItemMouseCursor,
      ),
    );
  }
}

/// 表单版统一入口。validator、onSaved、initialValue 和 Form 集成本身不变。
class AppDropdownFormField<T> extends StatelessWidget {
  const AppDropdownFormField({
    super.key,
    required this.items,
    this.selectedItemBuilder,
    this.initialValue,
    this.hint,
    this.disabledHint,
    this.onChanged,
    this.onTap,
    this.elevation = 8,
    this.style,
    this.icon,
    this.iconDisabledColor,
    this.iconEnabledColor,
    this.iconSize = 24,
    this.isDense = true,
    this.isExpanded = false,
    this.itemHeight,
    this.focusColor,
    this.focusNode,
    this.autofocus = false,
    this.dropdownColor,
    this.decoration,
    this.onSaved,
    this.validator,
    this.errorBuilder,
    this.forceErrorText,
    this.enabled,
    this.autovalidateMode,
    this.menuMaxHeight,
    this.enableFeedback,
    this.alignment = AlignmentDirectional.centerStart,
    this.borderRadius,
    this.padding,
    this.barrierDismissible = true,
    this.mouseCursor,
    this.dropdownMenuItemMouseCursor,
    this.isVerticallyExpanded = false,
  });

  final List<DropdownMenuItem<T>>? items;
  final DropdownButtonBuilder? selectedItemBuilder;
  final T? initialValue;
  final Widget? hint;
  final Widget? disabledHint;
  final ValueChanged<T?>? onChanged;
  final VoidCallback? onTap;
  final int elevation;
  final TextStyle? style;
  final Widget? icon;
  final Color? iconDisabledColor;
  final Color? iconEnabledColor;
  final double iconSize;
  final bool isDense;
  final bool isExpanded;
  final double? itemHeight;
  final Color? focusColor;
  final FocusNode? focusNode;
  final bool autofocus;
  final Color? dropdownColor;
  final InputDecoration? decoration;
  final FormFieldSetter<T>? onSaved;
  final FormFieldValidator<T>? validator;
  final FormFieldErrorBuilder? errorBuilder;
  final String? forceErrorText;
  final bool? enabled;
  final AutovalidateMode? autovalidateMode;
  final double? menuMaxHeight;
  final bool? enableFeedback;
  final AlignmentGeometry alignment;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool barrierDismissible;
  final MouseCursor? mouseCursor;
  final MouseCursor? dropdownMenuItemMouseCursor;
  final bool isVerticallyExpanded;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final theme = Theme.of(context);
    final effectiveItemHeight = itemHeight ?? kMinInteractiveDimension;
    // 与 AppDropdownButton 共用同一套圆角高亮与面板样式。
    return _DropdownFormFieldHost<T>(
      initialValue: initialValue,
      onChanged: onChanged,
      builder: (
        BuildContext context,
        T? currentValue,
        ValueChanged<T?> handleChanged,
      ) {
        return Theme(
          data: theme.copyWith(
            hoverColor: Colors.transparent,
            focusColor: Colors.transparent,
          ),
          child: DropdownButtonFormField<T>(
            items: _styledDropdownItems(
              items,
              effectiveItemHeight,
              selectedValue: currentValue,
            ),
            selectedItemBuilder: _selectedItemBuilderOrFallback(
              items,
              selectedItemBuilder,
            ),
            initialValue: initialValue,
            hint: hint,
            disabledHint: disabledHint,
            onChanged: handleChanged,
            onTap: onTap,
            elevation: elevation,
            style: style,
            icon: icon,
            iconDisabledColor: iconDisabledColor,
            iconEnabledColor: iconEnabledColor,
            iconSize: iconSize,
            isDense: isDense,
            isExpanded: isExpanded,
            itemHeight: itemHeight,
            focusColor: focusColor,
            focusNode: focusNode,
            autofocus: autofocus,
            dropdownColor: dropdownColor ?? AppMenuStyle.panelColor(s),
            decoration: decoration,
            onSaved: onSaved,
            validator: validator,
            errorBuilder: errorBuilder,
            forceErrorText: forceErrorText,
            enabled: enabled,
            autovalidateMode: autovalidateMode,
            menuMaxHeight: menuMaxHeight ?? _defaultMenuMaxHeight,
            enableFeedback: enableFeedback,
            alignment: alignment,
            borderRadius: borderRadius ?? AppTheme.metrics.radiusOverlay,
            padding: padding,
            barrierDismissible: barrierDismissible,
            mouseCursor: mouseCursor,
            dropdownMenuItemMouseCursor: dropdownMenuItemMouseCursor,
            isVerticallyExpanded: isVerticallyExpanded,
          ),
        );
      },
    );
  }
}

/// 跟踪表单下拉当前值，让选中项高亮跟随表单内部状态变化。
class _DropdownFormFieldHost<T> extends StatefulWidget {
  const _DropdownFormFieldHost({
    required this.initialValue,
    required this.onChanged,
    required this.builder,
  });

  final T? initialValue;
  final ValueChanged<T?>? onChanged;
  final Widget Function(BuildContext, T?, ValueChanged<T?>) builder;

  @override
  State<_DropdownFormFieldHost<T>> createState() => _DropdownFormFieldHostState<T>();
}

class _DropdownFormFieldHostState<T> extends State<_DropdownFormFieldHost<T>> {
  late T? _value;

  @override
  void initState() {
    super.initState();
    _value = widget.initialValue;
  }

  @override
  void didUpdateWidget(covariant _DropdownFormFieldHost<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialValue != oldWidget.initialValue) {
      _value = widget.initialValue;
    }
  }

  @override
  Widget build(BuildContext context) {
    return widget.builder(context, _value, (T? value) {
      setState(() => _value = value);
      widget.onChanged?.call(value);
    });
  }
}
