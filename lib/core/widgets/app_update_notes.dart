import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/app_update_notes.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';

/// 更新内容公共组件：弹窗与关于页共用同一套版本/分组/列表项排版。
///
/// 组件本身不自带滚动，由外层容器决定滚动；宽度随父容器自适应，避免嵌套
/// 滚动与固定宽度导致的双重滚动或过度留白。
class AppUpdateNotes extends StatelessWidget {
  const AppUpdateNotes({
    super.key,
    required this.versions,
    this.emptyMessage = '暂无可展示的更新内容',
  });

  final List<AppUpdateVersionNotes> versions;
  final String emptyMessage;

  @override
  Widget build(BuildContext context) {
    if (versions.isEmpty) return _EmptyNotes(message: emptyMessage);

    return LayoutBuilder(
      builder: (context, constraints) {
        final m = AppTheme.metrics;
        // 窄容器（移动端/窄窗）收紧卡片内距，保持条目可读且不挤压正文。
        final compact =
            constraints.hasBoundedWidth && constraints.maxWidth < scaleW(360);
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < versions.length; i++) ...[
              if (i > 0) SizedBox(height: m.kSpace12),
              _VersionSection(
                notes: versions[i],
                isLatest: i == 0,
                compact: compact,
              ),
            ],
          ],
        );
      },
    );
  }
}

class _VersionSection extends StatelessWidget {
  const _VersionSection({
    required this.notes,
    required this.isLatest,
    required this.compact,
  });

  final AppUpdateVersionNotes notes;
  final bool isLatest;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final buildTime = notes.buildTime.isEmpty ? '未知' : notes.buildTime;
    final groups = notes.groups
        .where((group) => group.items.isNotEmpty)
        .toList(growable: false);

    return AppCard(
      key: ValueKey('app-update-version-${notes.version}-${notes.buildNumber}'),
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(compact ? m.kSpace12 : m.kSpace14),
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
          if (groups.isEmpty) ...[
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
            for (final group in groups) ...[
              SizedBox(height: m.kSpace12),
              _ChangeGroup(
                version: notes.version,
                group: group,
              ),
            ],
          ],
        ],
      ),
    );
  }
}

class _ChangeGroup extends StatelessWidget {
  const _ChangeGroup({required this.version, required this.group});

  final String version;
  final AppUpdateChangeGroup group;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return Column(
      key: ValueKey('app-update-group-$version-${group.category.name}'),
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
        for (var i = 0; i < group.items.length; i++)
          Padding(
            key: ValueKey(
              'app-update-item-$version-${group.category.name}-$i',
            ),
            padding: EdgeInsets.only(
              left: m.kSpace4,
              top: m.kSpace3,
              bottom: m.kSpace3,
            ),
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
                    group.items[i].text,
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
  const _EmptyNotes({required this.message});

  final String message;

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
        message,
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
