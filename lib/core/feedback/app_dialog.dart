import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;

/// 公共 Dialog 的返回约定：X、Esc、遮罩与取消均返回 null。
class AppDialog {
  AppDialog._();

  static Future<T?> show<T>(
    BuildContext context, {
    required String title,
    String? message,
    Widget? body,
    StrokeIcon? icon,
    List<Widget>? actions,
    bool barrierDismissible = true,
    bool showClose = true,
    double? maxWidth,
  }) {
    return showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (dialogContext) => AppDialogShell<T>(
        title: title,
        message: message,
        body: body,
        icon: icon,
        actions: actions,
        showClose: showClose,
        maxWidth: maxWidth,
      ),
    );
  }

  /// 危险 / 普通确认。返回 false 表示取消；[onConfirm] 执行期间禁止重复提交。
  static Future<bool> confirm(
    BuildContext context, {
    required String title,
    String? message,
    String confirmLabel = '确认',
    String cancelLabel = '取消',
    bool destructive = false,
    Color? confirmColor,
    Future<void> Function()? onConfirm,
    String? errorMessage,
    bool barrierDismissible = true,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (dialogContext) => AppConfirmDialog(
        title: title,
        message: message,
        confirmLabel: confirmLabel,
        cancelLabel: cancelLabel,
        destructive: destructive,
        confirmColor: confirmColor,
        onConfirm: onConfirm,
        errorMessage: errorMessage,
      ),
    );
    return result ?? false;
  }

  /// 三选一删除确认：取消/X/Esc/遮罩返回 null，次要操作返回 false，
  /// 危险的级联删除返回 true。调用方必须先区分 null，不能把取消当成 false。
  static Future<bool?> confirmDestructiveChoice(
    BuildContext context, {
    required String title,
    required String message,
    required String secondaryLabel,
    required String destructiveLabel,
    String cancelLabel = '取消',
  }) {
    final semantic = AppSemantic.of(context);
    final danger = semantic.danger.color;
    return show<bool>(
      context,
      title: title,
      message: message,
      actions: [
        Builder(
          builder: (dialogContext) => TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: Text(cancelLabel),
          ),
        ),
        Builder(
          builder: (dialogContext) => TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(secondaryLabel),
          ),
        ),
        Builder(
          builder: (dialogContext) => FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: danger,
              foregroundColor: semantic.onStatusBadge,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(destructiveLabel),
          ),
        ),
      ],
    );
  }

  /// 错误详情等需要复制 / 自定义内容的弹窗。
  static Future<T?> details<T>(
    BuildContext context, {
    required String title,
    required String details,
    String? message,
    String confirmLabel = '知道了',
  }) {
    return show<T>(
      context,
      title: title,
      message: message,
      icon: StrokeIcons.errorOutline,
      body: _ErrorDetailsText(details: details),
      actions: [
        Builder(
          builder: (context) => FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(confirmLabel),
          ),
        ),
      ],
    );
  }
}

class AppDialogShell<T> extends StatelessWidget {
  const AppDialogShell({
    super.key,
    required this.title,
    this.message,
    this.body,
    this.icon,
    this.actions,
    this.showClose = true,
    this.maxWidth,
  });

  final String title;
  final String? message;
  final Widget? body;
  final StrokeIcon? icon;
  final List<Widget>? actions;
  final bool showClose;
  final double? maxWidth;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final iconData = icon;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): () {
          if (Navigator.of(context).canPop()) Navigator.of(context).pop();
        },
      },
      child: Focus(
        autofocus: true,
        child: Dialog(
          backgroundColor: s.surfaceRaised,
          surfaceTintColor: Colors.transparent,
          shape: RoundedRectangleBorder(borderRadius: m.radiusOverlay),
          insetPadding: EdgeInsets.all(m.kSpace24),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth ?? scaleW(440),
              maxHeight: MediaQuery.sizeOf(context).height * .86,
            ),
            child: SingleChildScrollView(
              padding: EdgeInsets.all(m.kSpace24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (showClose)
                    Align(
                      alignment: Alignment.topRight,
                      child: IconButton(
                        key: const ValueKey('app-dialog-close'),
                        tooltip: '关闭',
                        onPressed: () => Navigator.of(context).pop(),
                        icon: DrawIcon(StrokeIcons.close, size: m.iconSize16),
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  if (iconData != null) ...[
                    Container(
                      width: scaleW(40),
                      height: scaleW(40),
                      decoration: BoxDecoration(
                        color: s.danger.color.withValues(alpha: .1),
                        borderRadius: m.radiusCard,
                      ),
                      alignment: Alignment.center,
                      child: DrawIcon(
                        iconData,
                        size: m.iconSize20,
                        color: s.danger.color,
                      ),
                    ),
                    SizedBox(height: m.kSpace14),
                  ],
                  Text(title, style: AppTextStyles.sectionTitle(context)),
                  if (message != null) ...[
                    SizedBox(height: m.kSpace8),
                    Text(
                      message!,
                      style: AppTextStyles.body(
                        context,
                      ).copyWith(color: s.textSecondary),
                    ),
                  ],
                  if (body != null) ...[SizedBox(height: m.kSpace16), body!],
                  if (actions != null && actions!.isNotEmpty) ...[
                    SizedBox(height: m.kSpace20),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: m.kSpace8,
                      runSpacing: m.kSpace8,
                      children: actions!,
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class AppConfirmDialog extends StatefulWidget {
  const AppConfirmDialog({
    super.key,
    required this.title,
    this.message,
    this.confirmLabel = '确认',
    this.cancelLabel = '取消',
    this.destructive = false,
    this.confirmColor,
    this.onConfirm,
    this.errorMessage,
  });

  final String title;
  final String? message;
  final String confirmLabel;
  final String cancelLabel;
  final bool destructive;
  final Color? confirmColor;
  final Future<void> Function()? onConfirm;

  /// 提交失败时在 Dialog 内显示的安全文案，不暴露原始异常。
  final String? errorMessage;

  @override
  State<AppConfirmDialog> createState() => _AppConfirmDialogState();
}

class _AppConfirmDialogState extends State<AppConfirmDialog> {
  bool _submitting = false;
  late final FocusNode _enterFocus;
  final Object _feedbackOwner = Object();

  @override
  void initState() {
    super.initState();
    _enterFocus = FocusNode();
  }

  @override
  void dispose() {
    FeedbackStore.instance.clearOwner(_feedbackOwner);
    _enterFocus.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    if (_submitting) return;
    if (widget.onConfirm == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() => _submitting = true);
    try {
      await widget.onConfirm!();
      if (mounted) Navigator.of(context).pop(true);
    } catch (error, stackTrace) {
      // 原始异常只进日志；用户可见文案由调用方映射，避免泄露路径或敏感正文。
      logger.e('Dialog 确认操作失败', error);
      logger.d('$stackTrace');
      if (mounted) {
        FeedbackStore.instance.showMessage(
          FeedbackMessage(
            key: 'dialog-confirm-error',
            scope: FeedbackScope.local,
            localOwner: _feedbackOwner,
            tone: FeedbackTone.error,
            title: widget.errorMessage ?? '操作未完成，请重试',
            duration: Duration.zero,
          ),
        );
        setState(() => _submitting = false);
      }
    }
  }

  void _cancel() {
    if (_submitting) return;
    Navigator.of(context).pop(false);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final color =
        widget.confirmColor ?? (widget.destructive ? s.danger.color : null);

    return PopScope(
      canPop: !_submitting,
      child: CallbackShortcuts(
        bindings: {
          const SingleActivator(LogicalKeyboardKey.escape): _cancel,
          const SingleActivator(LogicalKeyboardKey.enter): _confirm,
        },
        child: Focus(
          focusNode: _enterFocus,
          autofocus: true,
          child: FeedbackScopeHost(
            owner: _feedbackOwner,
            child: AppDialogShell<bool>(
              title: widget.title,
              message: widget.message,
              icon: widget.destructive ? StrokeIcons.warning : null,
              showClose: !_submitting,
              body: LocalFeedbackHost(owner: _feedbackOwner),
              actions: [
                TextButton(
                  onPressed: _submitting ? null : _cancel,
                  child: Text(widget.cancelLabel),
                ),
                FilledButton(
                  key: const ValueKey('app-dialog-confirm'),
                  onPressed: _submitting ? null : _confirm,
                  style: color == null
                      ? null
                      : FilledButton.styleFrom(
                          backgroundColor: color,
                          foregroundColor: s.onStatusBadge,
                        ),
                  child: _submitting
                      ? SizedBox(
                          width: m.iconSize16,
                          height: m.iconSize16,
                          child: CircularProgressIndicator(
                            strokeWidth: scaleW(2),
                          ),
                        )
                      : Text(widget.confirmLabel),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _ErrorDetailsText extends StatelessWidget {
  const _ErrorDetailsText({required this.details});

  final String details;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      constraints: BoxConstraints(maxHeight: scaleW(160)),
      width: double.infinity,
      padding: EdgeInsets.all(AppTheme.metrics.kSpace12),
      decoration: BoxDecoration(
        color: s.surfaceSunken,
        borderRadius: AppTheme.metrics.radiusCard,
        border: Border.all(color: s.hairline),
      ),
      child: SingleChildScrollView(
        child: SelectableText(
          details,
          style: AppTextStyles.mono(context, size: AppTheme.metrics.fontSize11),
        ),
      ),
    );
  }
}
