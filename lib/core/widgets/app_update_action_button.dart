import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

enum AppUpdateActionStage { idle, downloading, installing }

/// 更新弹窗主按钮：下载与安装状态直接显示在按钮内。
class AppUpdateActionButton extends StatelessWidget {
  const AppUpdateActionButton({
    super.key,
    required this.idleLabel,
    required this.stage,
    this.progress,
    this.onPressed,
  });

  final String idleLabel;
  final AppUpdateActionStage stage;
  final double? progress;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final downloading = stage == AppUpdateActionStage.downloading;
    final fraction = progress?.clamp(0.0, 1.0).toDouble();
    final label = switch (stage) {
      AppUpdateActionStage.idle => idleLabel,
      AppUpdateActionStage.downloading =>
        fraction == null ? '' : '${(fraction * 100).round()}%',
      AppUpdateActionStage.installing => '安装中……',
    };
    // 下载进度只让百分比数字滚动，前缀保持静止。
    final labelPrefix = downloading ? '下载中……' : null;

    return AnimatedButton(
      onTap: onPressed,
      label: label,
      labelPrefix: labelPrefix,
      height: m.kSpace44,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace18,
        vertical: m.kSpace10,
      ),
      keepColorsWhenDisabled: true,
      background: downloading && fraction != null
          ? Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                key: const ValueKey('app-update-download-fill'),
                widthFactor: fraction,
                heightFactor: 1,
                child: ColoredBox(color: s.scrim.withValues(alpha: 0.18)),
              ),
            )
          : null,
    );
  }
}
