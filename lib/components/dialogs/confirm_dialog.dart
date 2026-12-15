import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/feedback/app_dialog.dart';

/// 统一二次确认弹窗的兼容入口。
///
/// 新代码直接使用 `AppDialog.confirm`。保留本类与 [showConfirmDialog]
/// 是为了避免一次性改动全部历史调用；两者共用同一个 Dialog 外壳，
/// X / Esc / 遮罩返回 false，Enter 等同于确认。
class ConfirmDialog extends StatelessWidget {
  const ConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.confirmLabel = '确认',
    this.cancelLabel = '取消',
    this.confirmColor,
  });

  final String title;
  final String? message;
  final String confirmLabel;
  final String cancelLabel;
  final Color? confirmColor;

  @override
  Widget build(BuildContext context) {
    return AppConfirmDialog(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      cancelLabel: cancelLabel,
      confirmColor: confirmColor,
    );
  }
}

/// 显示统一二次确认弹窗，返回 `true` 表示用户确认。
Future<bool> showConfirmDialog(
  BuildContext context, {
  required String title,
  String? message,
  String confirmLabel = '确认',
  String cancelLabel = '取消',
  Color? confirmColor,
}) {
  return AppDialog.confirm(
    context,
    title: title,
    message: message,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
    confirmColor: confirmColor,
  );
}
