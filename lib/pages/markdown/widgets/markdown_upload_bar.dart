import 'package:material_ui/material_ui.dart';

import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/utils/size_utils.dart';

/// 文档页上传附件进度条：显示真实百分比并允许取消当前上传。
class MarkdownUploadBar extends StatelessWidget {
  const MarkdownUploadBar({
    super.key,
    required this.fileName,
    required this.progress,
    required this.cancelling,
    required this.onCancel,
  });

  final String fileName;
  final double progress;
  final bool cancelling;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final ratio = progress.clamp(0.0, 1.0);
    final percent = (ratio * 100).round();
    return Container(
      key: const ValueKey('markdown-image-uploading'),
      margin: EdgeInsets.only(top: AppTheme.metrics.kSpace8),
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              SizedBox(
                width: scaleW(14),
                height: scaleW(14),
                child: CircularProgressIndicator(
                  strokeWidth: AppTheme.metrics.strokeRegular,
                ),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              Expanded(
                child: Text(
                  '正在上传附件${fileName.isEmpty ? '' : '：$fileName'}',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              Text(
                '$percent%',
                key: const ValueKey('markdown-upload-percent'),
                style: Theme.of(context).textTheme.labelMedium,
              ),
              TextButton(
                key: const ValueKey('markdown-upload-cancel'),
                onPressed: cancelling ? null : onCancel,
                child: Text(cancelling ? '正在取消…' : '取消'),
              ),
            ],
          ),
          SizedBox(height: AppTheme.metrics.kSpace6),
          TweenAnimationBuilder<double>(
            tween: Tween(begin: 0, end: ratio),
            duration: const Duration(milliseconds: 160),
            builder: (context, value, _) => LinearProgressIndicator(
              key: const ValueKey('markdown-upload-progress'),
              value: value,
              minHeight: AppTheme.metrics.kSpace4,
            ),
          ),
        ],
      ),
    );
  }
}
