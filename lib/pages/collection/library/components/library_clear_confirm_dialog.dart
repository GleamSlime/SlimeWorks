import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

class ClearLibraryDialogResult {
  const ClearLibraryDialogResult({required this.clearAiCache});

  /// 勾选时连同按内容 MD5 保存的 AI 标签缓存一起清掉
  final bool clearAiCache;
}

/// 清空书库的二次确认弹窗，返回 null 表示用户取消。
///
/// 勾选项默认不选中：AI 解析结论按书籍文件内容 MD5 缓存在库里，保留缓存时
/// 清空后重新导入同一份文件能直接复用标签，不必再让大模型重跑一遍。
Future<ClearLibraryDialogResult?> showClearLibraryConfirmDialog(
  BuildContext context,
) async {
  var clearAiCache = false;
  return showDialog<ClearLibraryDialogResult>(
    context: context,
    useRootNavigator: true,
    builder: (dlgCtx) => StatefulBuilder(
      builder: (ctx, setState) => AlertDialog(
        title: const Text('清空书籍？'),
        content: SizedBox(
          width: scaleW(420),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '确定要清空所有书籍吗？此操作不可撤销，所有书籍、文件夹、阅读记录及后台 AI 解析任务都将被删除或停止。',
                style: AppTextStyles.body(ctx),
              ),
              SizedBox(height: AppTheme.metrics.kSpace8),
              CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                controlAffinity: ListTileControlAffinity.leading,
                title: Text('清空 AI 解析标签缓存', style: AppTextStyles.body(ctx)),
                subtitle: Text(
                  '不勾选则保留缓存：重新导入同一本书时按文件内容指纹直接复用已解析的标签，不再重复调用大模型。',
                  style: AppTextStyles.caption(ctx),
                ),
                value: clearAiCache,
                onChanged: (value) =>
                    setState(() => clearAiCache = value ?? false),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dlgCtx, rootNavigator: true).pop(),
            child: const Text('取消'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: AppSemantic.of(dlgCtx).danger.color,
              foregroundColor: AppSemantic.of(dlgCtx).onStatusBadge,
            ),
            onPressed: () => Navigator.of(
              dlgCtx,
              rootNavigator: true,
            ).pop(ClearLibraryDialogResult(clearAiCache: clearAiCache)),
            child: const Text('确认清空'),
          ),
        ],
      ),
    ),
  );
}
