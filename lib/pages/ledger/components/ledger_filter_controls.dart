import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 账本筛选胶囊的真实外观。菜单和选中状态由调用方提供，骨架复用同一布局。
class LedgerFilterPill extends StatelessWidget {
  const LedgerFilterPill({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    required this.items,
    required this.onSelected,
  });

  final String label;
  final StrokeIcon icon;
  final bool active;
  final List<PopupMenuEntry<String>> items;
  final ValueChanged<String> onSelected;

  @override
  Widget build(BuildContext context) {
    return AppPopupMenuButton<String>(
      tooltip: label,
      color: AppSemantic.of(context).surfaceRaised,
      onSelected: onSelected,
      itemBuilder: (context) => items,
      child: LedgerFilterPillContent(label: label, icon: icon, active: active),
    );
  }
}

/// 首屏筛选胶囊：保留真实描边、底色、图标和尺寸，只把文字换成微光色块。
class LedgerFilterPillPlaceholder extends StatelessWidget {
  const LedgerFilterPillPlaceholder({
    super.key,
    required this.label,
    required this.icon,
  });

  final String label;
  final StrokeIcon icon;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: LedgerFilterPillContent(
        label: label,
        icon: icon,
        active: false,
        placeholder: true,
      ),
    );
  }
}

@visibleForTesting
class LedgerFilterPillContent extends StatelessWidget {
  const LedgerFilterPillContent({
    super.key,
    required this.label,
    required this.icon,
    required this.active,
    this.placeholder = false,
  });

  final String label;
  final StrokeIcon icon;
  final bool active;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final textStyle = AppTextStyles.caption(
      context,
    ).copyWith(color: active ? s.accentText : s.textSecondary);
    return Container(
      height: m.kSpace32,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace10),
      decoration: BoxDecoration(
        color: active ? s.accentContainer : s.surfaceSunken,
        borderRadius: m.radiusPill,
        border: Border.all(
          color: active ? s.accentContainerBorder : s.hairline,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          DrawIcon(
            icon,
            size: m.iconSize14,
            color: active ? s.accentText : s.textSecondary,
          ),
          SizedBox(width: m.kSpace4),
          if (placeholder)
            SkeletonMask(
              widthFactor: 1,
              radius: m.radius2,
              placeholder: Text(label, style: textStyle),
            )
          else
            Text(label, style: textStyle),
        ],
      ),
    );
  }
}

/// 账本搜索框与首屏占位共用输入框约束，避免加载后高度和圆角跳变。
class LedgerRecordSearchField extends StatelessWidget {
  const LedgerRecordSearchField({
    super.key,
    this.controller,
    this.onSubmitted,
    this.placeholder = false,
  });

  final TextEditingController? controller;
  final ValueChanged<String>? onSubmitted;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final hintStyle = AppTheme.fieldTextStyle.apply(color: s.textTertiary);
    final decoration = InputDecoration(
      isDense: true,
      hintText: placeholder ? null : '搜商户/备注',
      hint: placeholder
          ? SkeletonMask(
              widthFactor: 0.72,
              radius: m.radius2,
              placeholder: Text('搜商户/备注', style: hintStyle),
            )
          : null,
      prefixIcon: DrawIcon(
        StrokeIcons.search,
        size: m.iconSize16,
        color: s.textTertiary,
      ),
      prefixIconConstraints: BoxConstraints(minWidth: m.kSpace32),
      contentPadding: EdgeInsets.zero,
    );
    return IgnorePointer(
      ignoring: placeholder,
      child: AppTextField(
        controller: controller,
        onSubmitted: onSubmitted,
        decoration: decoration,
        readOnly: placeholder,
        canRequestFocus: !placeholder,
        showCursor: !placeholder,
        enableInteractiveSelection: !placeholder,
      ),
    );
  }
}
