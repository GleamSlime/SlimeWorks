import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/core/widgets/app_update_action_button.dart';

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
                  child: versions.isEmpty
                      ? const _EmptyNotes()
                      : Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            for (var i = 0; i < versions.length; i++) ...[
                              if (i > 0) SizedBox(height: m.kSpace12),
                              _VersionSection(
                                notes: versions[i],
                                isLatest: i == 0,
                              ),
                            ],
                          ],
                        ),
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
                    FilledButton(
                      onPressed: onUpdate,
                      child: Text(actionLabel),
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

class _VersionSection extends StatelessWidget {
  const _VersionSection({required this.notes, required this.isLatest});

  final AppUpdateVersionNotes notes;
  final bool isLatest;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final buildTime = notes.buildTime.isEmpty ? '未知' : notes.buildTime;

    return AppCard(
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace14),
      color: isLatest ? s.surface : s.surfaceSunken,
      borderColor: isLatest ? s.accentContainerBorder : s.hairline,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: m.kSpace6,
            runSpacing: m.kSpace6,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              StatusChip(
                label: 'v${notes.version}',
                tone: isLatest ? Tone.accent : Tone.neutral,
                dense: true,
              ),
              if (isLatest)
                const StatusChip(label: '最新', tone: Tone.success, dense: true),
            ],
          ),
          SizedBox(height: m.kSpace6),
          Row(
            children: [
              DrawIcon(
                StrokeIcons.accessTime,
                size: m.iconSize12,
                color: s.textTertiary,
              ),
              SizedBox(width: m.kSpace4),
              Expanded(
                child: Text(
                  '构建时间：$buildTime',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize11,
                    color: s.textTertiary,
                    height: 1.4,
                  ),
                ),
              ),
            ],
          ),
          if (!notes.hasChanges) ...[
            SizedBox(height: m.kSpace10),
            Text(
              '该版本暂无详细更新说明',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
                height: 1.5,
              ),
            ),
          ] else ...[
            for (final group in notes.groups) ...[
              SizedBox(height: m.kSpace12),
              _ChangeGroup(group: group),
            ],
          ],
        ],
      ),
    );
  }
}

class _ChangeGroup extends StatelessWidget {
  const _ChangeGroup({required this.group});

  final AppUpdateChangeGroup group;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            StatusChip(
              label: group.category.label,
              tone: _toneFor(group.category),
              dense: true,
            ),
            SizedBox(width: m.kSpace6),
            Text(
              '${group.items.length} 项',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                color: s.textTertiary,
                height: 1.4,
              ),
            ),
          ],
        ),
        SizedBox(height: m.kSpace4),
        for (final item in group.items)
          Padding(
            padding: EdgeInsets.symmetric(vertical: m.kSpace3),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: EdgeInsets.only(top: scaleW(6)),
                  child: Container(
                    width: scaleW(4),
                    height: scaleW(4),
                    decoration: BoxDecoration(
                      color: resolveToneColor(s, _toneFor(group.category)),
                      shape: BoxShape.circle,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: Text(
                    item.text,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textSecondary,
                      height: 1.55,
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

class _EmptyNotes extends StatelessWidget {
  const _EmptyNotes();

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      padding: EdgeInsets.all(m.kSpace16),
      decoration: BoxDecoration(
        color: s.surfaceSunken,
        borderRadius: m.radiusCard,
        border: Border.all(color: s.hairline, width: m.strokeHairline),
      ),
      child: Text(
        '暂无可展示的更新内容',
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize12,
          color: s.textTertiary,
          height: 1.5,
        ),
      ),
    );
  }
}

Tone _toneFor(AppUpdateChangeCategory category) => switch (category) {
  AppUpdateChangeCategory.fix => Tone.info,
  AppUpdateChangeCategory.feature => Tone.success,
  AppUpdateChangeCategory.remove => Tone.danger,
  AppUpdateChangeCategory.polish => Tone.accent,
  AppUpdateChangeCategory.optimize => Tone.warning,
  AppUpdateChangeCategory.other => Tone.neutral,
};
