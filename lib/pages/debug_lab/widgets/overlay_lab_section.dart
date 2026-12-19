import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/app_sheet.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 弹窗与面板演示：AppDialog、AppSheet、菜单、下拉与输入弹窗。
class OverlayLabSection extends StatefulWidget {
  const OverlayLabSection({super.key});

  @override
  State<OverlayLabSection> createState() => _OverlayLabSectionState();
}

class _OverlayLabSectionState extends State<OverlayLabSection> {
  String _dropdownValue = 'a';

  Future<void> _showGenericDialog() async {
    final result = await AppDialog.show<String>(
      context,
      title: '全局 Dialog',
      message: 'AppDialog.show 示例内容，可返回操作结果。',
      icon: StrokeIcons.infoOutline,
      actions: [
        Builder(
          builder: (dialogContext) => TextButton(
            onPressed: () => Navigator.of(dialogContext).pop('cancel'),
            child: const Text('取消'),
          ),
        ),
        Builder(
          builder: (dialogContext) => FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop('ok'),
            child: const Text('确定'),
          ),
        ),
      ],
    );
    if (!mounted || result == null) return;
    if (result == 'ok') {
      AppFeedback.success('已确认 Dialog');
    } else {
      AppFeedback.info('已取消 Dialog');
    }
  }

  Future<void> _showConfirm({required bool destructive}) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: destructive ? '危险确认框' : '确认操作',
      message: destructive ? '此操作会删除示例数据，确认继续？' : '确认执行当前示例操作？',
      confirmLabel: destructive ? '删除' : '确认',
      destructive: destructive,
    );
    if (!mounted) return;
    if (destructive) {
      if (confirmed) {
        AppFeedback.warning('已确认危险操作（模拟）');
      } else {
        AppFeedback.info('已取消危险操作');
      }
      return;
    }
    if (confirmed) {
      AppFeedback.success('已确认操作');
    } else {
      AppFeedback.info('已取消操作');
    }
  }

  Future<void> _showDetailsDialog() async {
    await AppDialog.details<void>(
      context,
      title: '错误详情',
      message: '用于展示可复制的长错误信息。',
      details: '模拟异常：请求超时\n位置：自测实验室\n建议：检查节点连接后重试',
    );
  }

  Future<void> _showInputDialog() async {
    var input = '';
    final result = await AppDialog.show<String>(
      context,
      title: '输入类弹窗',
      message: '输入内容后点击确定返回结果。',
      body: Padding(
        padding: EdgeInsets.only(top: AppTheme.metrics.kSpace4),
        child: AppTextField(
          key: const ValueKey('lab-dialog-input-field'),
          autofocus: true,
          decoration: const InputDecoration(hintText: '请输入内容'),
          onChanged: (value) => input = value,
        ),
      ),
      actions: [
        Builder(
          builder: (dialogContext) => TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('取消'),
          ),
        ),
        Builder(
          builder: (dialogContext) => FilledButton(
            key: const ValueKey('lab-input-confirm'),
            onPressed: () => Navigator.of(dialogContext).pop(input),
            child: const Text('确定'),
          ),
        ),
      ],
    );
    if (!mounted || result == null) return;
    AppFeedback.info('输入内容：$result');
  }

  Future<void> _showSheet() async {
    final result = await AppSheet.show<bool>(
      context,
      title: '底部 Sheet',
      subtitle: 'AppSheet.show 示例面板',
      builder: (sheetContext) {
        final m = AppTheme.metrics;
        return Padding(
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace16,
            vertical: m.kSpace8,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '底部面板内容区由 builder 提供，操作区由 actionsBuilder 统一生成。',
                style: AppTextStyles.body(context),
              ),
            ],
          ),
        );
      },
      actionsBuilder: (sheetContext) => [
        TextButton(
          onPressed: () => Navigator.of(sheetContext).pop(false),
          child: const Text('关闭'),
        ),
        FilledButton(
          key: const ValueKey('lab-sheet-confirm'),
          onPressed: () => Navigator.of(sheetContext).pop(true),
          child: const Text('确认'),
        ),
      ],
    );
    if (!mounted || result == null) return;
    AppFeedback.info(result ? 'Sheet 已确认' : 'Sheet 已关闭');
  }

  Future<void> _showPopupMenu(BuildContext anchorContext) async {
    final box = anchorContext.findRenderObject() as RenderBox?;
    final overlayBox =
        Overlay.of(anchorContext).context.findRenderObject() as RenderBox?;
    if (box == null || overlayBox == null) return;
    final topLeft = box.localToGlobal(Offset.zero, ancestor: overlayBox);
    final bottomRight = box.localToGlobal(
      box.size.bottomRight(Offset.zero),
      ancestor: overlayBox,
    );
    final value = await showAppMenu<String>(
      context: anchorContext,
      position: RelativeRect.fromRect(
        Rect.fromPoints(topLeft, bottomRight),
        Offset.zero & overlayBox.size,
      ),
      items: const <PopupMenuEntry<String>>[
        AppMenuItem<String>(value: 'copy', child: Text('复制')),
        AppMenuItem<String>(value: 'share', child: Text('分享')),
        AppMenuItem<String>(value: 'delete', child: Text('删除')),
      ],
    );
    if (!mounted || value == null) return;
    AppFeedback.info('菜单选择：$value');
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return LabPageBody(
      children: [
        LabCard(
          title: 'Dialog 与确认框',
          subtitle: 'AppDialog.show / confirm / details',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-dialog-generic'),
                  label: '全局 Dialog',
                  method: 'AppDialog.show',
                  onPressed: _showGenericDialog,
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-dialog-confirm'),
                  label: '确认框',
                  method: 'AppDialog.confirm',
                  onPressed: () => _showConfirm(destructive: false),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-dialog-destructive'),
                  label: '危险确认框',
                  method: 'AppDialog.confirm(destructive: true)',
                  onPressed: () => _showConfirm(destructive: true),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-dialog-details'),
                  label: '详情弹窗',
                  method: 'AppDialog.details',
                  onPressed: _showDetailsDialog,
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-dialog-input'),
                  label: '输入类弹窗',
                  method: 'AppDialog.show(body: AppTextField)',
                  onPressed: _showInputDialog,
                ),
              ],
            ),
          ],
        ),
        LabCard(
          title: '面板与菜单',
          subtitle: 'AppSheet.show / showAppMenu / AppDropdownButton',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-sheet'),
                  label: '底部 Sheet',
                  method: 'AppSheet.show',
                  onPressed: _showSheet,
                ),
                Builder(
                  builder: (anchorContext) => LabAction(
                    buttonKey: const ValueKey('lab-popup-menu'),
                    label: '弹出菜单',
                    method: 'showAppMenu / AppMenuItem',
                    onPressed: () => _showPopupMenu(anchorContext),
                  ),
                ),
                Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(
                      width: scaleW(168),
                      child: AppDropdownButton<String>(
                        key: const ValueKey('lab-dropdown'),
                        value: _dropdownValue,
                        isExpanded: true,
                        underline: const SizedBox.shrink(),
                        items: const <DropdownMenuItem<String>>[
                          DropdownMenuItem<String>(
                            value: 'a',
                            child: Text('选项 A'),
                          ),
                          DropdownMenuItem<String>(
                            value: 'b',
                            child: Text('选项 B'),
                          ),
                          DropdownMenuItem<String>(
                            value: 'c',
                            child: Text('选项 C'),
                          ),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() => _dropdownValue = value);
                          AppFeedback.info('下拉选择：$value');
                        },
                      ),
                    ),
                    SizedBox(height: m.kSpace2),
                    Text(
                      'AppDropdownButton',
                      style: AppTextStyles.caption(context).copyWith(
                        color: s.textTertiary,
                        fontSize: m.fontSize10,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
