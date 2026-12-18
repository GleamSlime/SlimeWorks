import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 倍速显示文案，整数部分带一位小数。
String formatPlaybackRate(double rate) {
  if (rate == rate.roundToDouble()) return '${rate.toInt()}.0x';
  return '${rate}x';
}

/// 格式化睡眠定时器剩余时间为 mm:ss。
String formatSleepTimerRemaining(int seconds) {
  final safe = seconds < 0 ? 0 : seconds;
  final min = safe ~/ 60;
  final sec = safe % 60;
  return '${min.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
}

/// 打开播放倍速选择面板。
Future<void> showPlaybackSpeedSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final s = AppSemantic.of(ctx);
      return SafeArea(
        child: SingleChildScrollView(
          child: Obx(() {
          final current = viewModel.playbackRate.value;
          return Column(
            key: const ValueKey('music_speed_sheet'),
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace16,
                  vertical: AppTheme.metrics.kSpace8,
                ),
                child: Row(
                  children: [
                    DrawIcon(StrokeIcons.speed, size: AppTheme.metrics.iconSize18),
                    SizedBox(width: AppTheme.metrics.kSpace8),
                    Text('播放速度', style: AppTextStyles.sectionTitle(ctx)),
                  ],
                ),
              ),
              for (final rate in musicPlaybackRates)
                ListTile(
                  key: ValueKey('music_speed_option_$rate'),
                  dense: true,
                  leading: DrawIcon(
                    current == rate
                        ? StrokeIcons.radioButtonChecked
                        : StrokeIcons.radioButtonUnchecked,
                    size: AppTheme.metrics.iconSize18,
                    color: current == rate ? s.accent : s.textTertiary,
                  ),
                  title: Text(formatPlaybackRate(rate)),
                  trailing: current == rate
                      ? Text('当前', style: AppTextStyles.caption(ctx))
                      : null,
                  onTap: () {
                    Navigator.pop(ctx);
                    viewModel.setPlaybackRate(rate);
                  },
                ),
            ],
          );
          }),
        ),
      );
    },
  );
}

/// 打开睡眠定时器面板。
Future<void> showSleepTimerSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final s = AppSemantic.of(ctx);
      return SafeArea(
        child: SingleChildScrollView(
          child: Obx(() {
            final remaining = viewModel.sleepTimerRemainingSeconds.value;
            final active = remaining > 0;
            return Column(
              key: const ValueKey('music_sleep_sheet'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTheme.metrics.kSpace16,
                    vertical: AppTheme.metrics.kSpace8,
                  ),
                  child: Row(
                    children: [
                      DrawIcon(StrokeIcons.timer, size: AppTheme.metrics.iconSize18),
                      SizedBox(width: AppTheme.metrics.kSpace8),
                      Text('睡眠定时器', style: AppTextStyles.sectionTitle(ctx)),
                      const Spacer(),
                      if (active)
                        Text(
                          '剩余 ${formatSleepTimerRemaining(remaining)}',
                          style: AppTextStyles.caption(ctx),
                        ),
                    ],
                  ),
                ),
                if (active)
                  ListTile(
                    key: const ValueKey('music_sleep_option_off'),
                    dense: true,
                    leading: DrawIcon(
                      StrokeIcons.close,
                      size: AppTheme.metrics.iconSize18,
                      color: s.danger.color,
                    ),
                    title: Text(
                      '关闭定时器',
                      style: AppTextStyles.rowTitle(
                        ctx,
                      ).copyWith(color: s.danger.color),
                    ),
                    onTap: () {
                      Navigator.pop(ctx);
                      viewModel.cancelSleepTimer();
                    },
                  ),
                for (final minutes in musicSleepTimerPresetMinutes)
                  ListTile(
                    key: ValueKey('music_sleep_option_$minutes'),
                    dense: true,
                    leading: DrawIcon(
                      StrokeIcons.timer,
                      size: AppTheme.metrics.iconSize18,
                      color: s.textTertiary,
                    ),
                    title: Text('$minutes 分钟后暂停'),
                    onTap: () {
                      Navigator.pop(ctx);
                      viewModel.startSleepTimer(Duration(minutes: minutes));
                    },
                  ),
              ],
            );
          }),
        ),
      );
    },
  );
}

/// 打开 A-B 复读面板。
Future<void> showABRepeatSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel,
) {
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (ctx) {
      final s = AppSemantic.of(ctx);
      return SafeArea(
        child: SingleChildScrollView(
          child: Obx(() {
            final position = viewModel.currentPositionMs.value;
            final start = viewModel.abRepeatStartMs.value;
            final end = viewModel.abRepeatEndMs.value;
            String clock(int ms) {
              final total = ms ~/ 1000;
              final m = total ~/ 60;
              final sec = total % 60;
              return '${m.toString().padLeft(2, '0')}:${sec.toString().padLeft(2, '0')}';
            }

            return Column(
              key: const ValueKey('music_ab_sheet'),
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: EdgeInsets.symmetric(
                    horizontal: AppTheme.metrics.kSpace16,
                    vertical: AppTheme.metrics.kSpace8,
                  ),
                  child: Row(
                    children: [
                      DrawIcon(
                        StrokeIcons.eventRepeat,
                        size: AppTheme.metrics.iconSize18,
                      ),
                      SizedBox(width: AppTheme.metrics.kSpace8),
                      Text('A-B 复读', style: AppTextStyles.sectionTitle(ctx)),
                      const Spacer(),
                      Text(
                        start == null
                            ? '未设置'
                            : end == null
                            ? 'A ${clock(start)}'
                            : 'A ${clock(start)} - B ${clock(end)}',
                        style: AppTextStyles.caption(ctx),
                      ),
                    ],
                  ),
                ),
                ListTile(
                  key: const ValueKey('music_ab_set_start'),
                  dense: true,
                  leading: DrawIcon(
                    StrokeIcons.playArrow,
                    size: AppTheme.metrics.iconSize18,
                    color: s.textTertiary,
                  ),
                  title: const Text('将当前位置设为 A 点'),
                  trailing: Text(
                    clock(position),
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    if (!viewModel.setABRepeatStart()) {
                      AppFeedback.warning('无法设置 A 点，请先播放歌曲');
                    }
                  },
                ),
                ListTile(
                  key: const ValueKey('music_ab_set_end'),
                  dense: true,
                  enabled: start != null && position > start,
                  leading: DrawIcon(
                    StrokeIcons.checkCircleOutline,
                    size: AppTheme.metrics.iconSize18,
                    color: s.textTertiary,
                  ),
                  title: const Text('将当前位置设为 B 点'),
                  trailing: Text(
                    clock(position),
                    style: AppTextStyles.caption(ctx),
                  ),
                  onTap: start == null || position <= start
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          viewModel.setABRepeatEnd();
                        },
                ),
                ListTile(
                  key: const ValueKey('music_ab_clear'),
                  dense: true,
                  enabled: start != null || end != null,
                  leading: DrawIcon(
                    StrokeIcons.close,
                    size: AppTheme.metrics.iconSize18,
                    color: s.danger.color,
                  ),
                  title: Text(
                    '清除 A-B 区间',
                    style: AppTextStyles.rowTitle(
                      ctx,
                    ).copyWith(color: s.danger.color),
                  ),
                  onTap: start == null && end == null
                      ? null
                      : () {
                          Navigator.pop(ctx);
                          viewModel.clearABRepeat();
                        },
                ),
              ],
            );
          }),
        ),
      );
    },
  );
}
