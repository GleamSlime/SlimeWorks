import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 大章节分片分页时的进度占位。本机与远程阅读器共用。
class ReaderPaginationLoading extends StatelessWidget {
  const ReaderPaginationLoading({
    super.key,
    required this.progress,
    this.fontSize = 13,
  });

  final ValueListenable<double> progress;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Center(
      child: ValueListenableBuilder<double>(
        valueListenable: progress,
        builder: (context, value, _) {
          final percent = (value * 100).clamp(0, 100).round();
          return Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              SizedBox(
                width: m.kSpace24,
                height: m.kSpace24,
                child: CircularProgressIndicator(
                  strokeWidth: m.strokeRegular,
                  color: semantic.accent,
                  value: percent >= 100 ? 1 : null,
                ),
              ),
              SizedBox(height: m.kSpace12),
              Text(
                '正在分页 $percent%',
                style: AppTextStyles.role(
                  context,
                  fontSize: fontSize,
                  color: semantic.textSecondary,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
