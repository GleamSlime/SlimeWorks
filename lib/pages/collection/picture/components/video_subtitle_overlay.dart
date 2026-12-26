import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/asr/subtitle_parser.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 播放器底部的字幕覆盖层。
///
/// 位置走 [ValueListenable]，高频播放进度只重建这块字幕，不惊动整个预览页。
class VideoSubtitleOverlay extends StatelessWidget {
  const VideoSubtitleOverlay({
    super.key,
    required this.cues,
    required this.positionMs,
  });

  final List<SubtitleCue> cues;
  final ValueListenable<int> positionMs;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: positionMs,
      builder: (context, pos, _) {
        final text = subtitleTextAt(cues, pos);
        if (text.isEmpty) return const SizedBox.shrink();
        final s = AppSemantic.of(context);
        return Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: s.mediaStage.withValues(alpha: 0.58),
              borderRadius: AppTheme.metrics.radius8,
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace12,
                vertical: AppTheme.metrics.kSpace4,
              ),
              child: Text(
                text,
                textAlign: TextAlign.center,
                style: AppTextStyles.role(
                  context,
                  color: s.onMedia,
                  fontSize: AppTheme.metrics.fontSize16,
                  weight: FontWeight.w500,
                  height: 1.35,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}
