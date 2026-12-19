import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 通用的名称输入弹窗，复用于新建/重命名。
void showPlaylistNameDialog(
  BuildContext context, {
  required String title,
  required String initialName,
  required String hintText,
  required String confirmText,
  required void Function(String name) onSubmit,
}) {
  final nameController = TextEditingController(text: initialName);
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(title),
      content: AppTextField(
        controller: nameController,
        decoration: InputDecoration(hintText: hintText, isDense: true),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        ElevatedButton(
          onPressed: () {
            final name = nameController.text.trim();
            if (name.isNotEmpty) onSubmit(name);
            Navigator.of(ctx).pop();
          },
          child: Text(confirmText),
        ),
      ],
    ),
  ).whenComplete(nameController.dispose);
}

/// 面包屑导航项（选中态使用全局胶囊强调色）。
class PlaylistBreadcrumbChip extends StatelessWidget {
  final String label;
  final VoidCallback onTap;
  final bool isActive;

  const PlaylistBreadcrumbChip({
    super.key,
    required this.label,
    required this.onTap,
    this.isActive = false,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: AppMotion.fast,
          curve: AppMotion.standard,
          padding: EdgeInsets.symmetric(horizontal: m.kSpace8, vertical: m.kSpace4),
          decoration: BoxDecoration(
            color: isActive ? s.accentContainer : Colors.transparent,
            borderRadius: m.radiusControl,
          ),
          child: Text(
            label,
            style: AppTextStyles.caption(context).copyWith(
              color: isActive ? s.accentText : s.textTertiary,
              fontWeight: isActive ? FontWeight.w600 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
  }
}

/// 紧凑的更多操作按钮，统一弹出菜单触发区尺寸。
class PlaylistPopupActionButton extends StatelessWidget {
  final String tooltip;
  final List<PopupMenuEntry<String>> Function(BuildContext context) itemBuilder;
  final ValueChanged<String> onSelected;

  const PlaylistPopupActionButton({
    super.key,
    required this.tooltip,
    required this.itemBuilder,
    required this.onSelected,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppPopupMenuButton<String>(
      tooltip: tooltip,
      padding: EdgeInsets.zero,
      icon: DrawIcon(StrokeIcons.moreVert, size: m.iconSize16, color: s.textTertiary),
      constraints: BoxConstraints(minWidth: m.kSpace24, minHeight: m.kSpace24),
      onSelected: onSelected,
      itemBuilder: itemBuilder,
    );
  }
}
