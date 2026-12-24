import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_update_action_button.dart';
import 'package:slime_works/core/widgets/app_update_notes.dart';

/// 打开更新弹窗：沿用浮层进场规范（淡入 + scaleEnter，开 slow 收 fast）。
Future<void> showAppUpdateDialog({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showDialog<void>(
    context: context,
    animationStyle: const AnimationStyle(
      duration: AppMotion.slow,
      reverseDuration: AppMotion.fast,
      curve: AppMotion.decelerate,
      reverseCurve: AppMotion.accelerate,
    ),
    builder: (dialogContext) {
      final child = builder(dialogContext);
      final reduceMotion = MediaQuery.maybeReduceMotionOf(dialogContext) ?? false;
      if (reduceMotion) return child;
      return TweenAnimationBuilder<double>(
        tween: Tween(begin: AppMotion.scaleEnter, end: 1),
        duration: AppMotion.slow,
        curve: AppMotion.decelerate,
        builder: (context, scale, child) =>
            Transform.scale(scale: scale, child: child),
        child: child,
      );
    },
  );
}

/// 新版本更新内容弹窗：按版本聚合、按变更大类分组展示。
class AppUpdateDialog extends StatelessWidget {
  const AppUpdateDialog({
    super.key,
    required this.currentVersion,
    required this.versions,
    required this.supportsAutoInstall,
    required this.actionLabel,
    required this.busy,
    required this.installing,
    this.progress,
    required this.onDismiss,
    this.onUpdate,
  });

  final String currentVersion;
  final List<AppUpdateVersionNotes> versions;
  final bool supportsAutoInstall;
  final String actionLabel;
  final bool busy;
  final bool installing;
  final double? progress;
  final VoidCallback onDismiss;
  final VoidCallback? onUpdate;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final latest = versions.isEmpty ? null : versions.first;
    final totalChanges = versions.fold<int>(
      0,
      (total, notes) => total + notes.changeCount,
    );

    return Dialog(
      key: const ValueKey('app-update-dialog'),
      backgroundColor: s.surfaceRaised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: m.radiusOverlay,
        side: BorderSide(color: s.glassBorder, width: m.strokeHairline),
      ),
      insetPadding: EdgeInsets.all(m.kSpace24),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: scaleW(520),
          maxHeight: MediaQuery.sizeOf(context).height * .86,
        ),
        child: Padding(
          padding: EdgeInsets.all(m.kSpace24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _Header(
                latest: latest,
                currentVersion: currentVersion,
                versionCount: versions.length,
                changeCount: totalChanges,
              ),
              SizedBox(height: m.kSpace16),
              Flexible(
                child: SingleChildScrollView(
                  key: const ValueKey('app-update-dialog-scroll'),
                  child: AppUpdateNotes(versions: versions),
                ),
              ),
              SizedBox(height: m.kSpace20),
              Wrap(
                alignment: WrapAlignment.end,
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                children: [
                  if (!supportsAutoInstall || !busy)
                    TextButton(
                      onPressed: onDismiss,
                      child: const Text('稍后提醒'),
                    ),
                  if (supportsAutoInstall)
                    AppUpdateActionButton(
                      idleLabel: actionLabel,
                      stage: !busy
                          ? AppUpdateActionStage.idle
                          : installing
                          ? AppUpdateActionStage.installing
                          : AppUpdateActionStage.downloading,
                      progress: progress,
                      onPressed: busy ? null : onUpdate,
                    )
                  else
                    AnimatedButton(
                      onTap: onUpdate,
                      label: actionLabel,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Header extends StatelessWidget {
  const _Header({
    required this.latest,
    required this.currentVersion,
    required this.versionCount,
    required this.changeCount,
  });

  final AppUpdateVersionNotes? latest;
  final String currentVersion;
  final int versionCount;
  final int changeCount;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final latestVersion = latest?.version ?? currentVersion;
    final summary = StringBuffer('当前版本 v$currentVersion');
    if (versionCount > 1) summary.write(' · 共 $versionCount 个版本');
    if (changeCount > 0) summary.write(' · $changeCount 项变更');

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: scaleW(40),
          height: scaleW(40),
          decoration: BoxDecoration(
            color: s.accentContainer,
            borderRadius: m.radiusCard,
            border: Border.all(
              color: s.accentContainerBorder,
              width: m.strokeHairline,
            ),
          ),
          alignment: Alignment.center,
          child: DrawIcon(
            StrokeIcons.newReleases,
            size: m.iconSize20,
            color: s.accentText,
          ),
        ),
        SizedBox(width: m.kSpace12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '发现新版本 v$latestVersion',
                style: AppTextStyles.sectionTitle(context),
              ),
              SizedBox(height: m.kSpace2),
              Text(
                summary.toString(),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textSecondary,
                  height: 1.45,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
