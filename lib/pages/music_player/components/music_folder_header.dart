import 'dart:io';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_chips.dart';

/// 播放器文件夹/播放列表头部卡片，统一走全局圆角、间距与语义色。
class MusicFolderHeader extends StatelessWidget {
  final String name;
  final String? coverPath;
  final int songCount;
  final int playCount;
  final String? author;
  final String? tags;
  final int? createdAt;
  final VoidCallback? onPlayAll;
  final VoidCallback onImportFiles;
  final VoidCallback onImportFolder;
  final VoidCallback onImportAsmr;
  final VoidCallback onSettings;

  const MusicFolderHeader({
    super.key,
    required this.name,
    this.coverPath,
    required this.songCount,
    this.playCount = 0,
    this.author,
    this.tags,
    this.createdAt,
    this.onPlayAll,
    required this.onImportFiles,
    required this.onImportFolder,
    required this.onImportAsmr,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return Container(
      key: const ValueKey('music-folder-header'),
      padding: EdgeInsets.fromLTRB(m.kSpace24, m.kSpace20, m.kSpace24, m.kSpace16),
      decoration: BoxDecoration(
        color: s.surface.withValues(alpha: 0.72),
        border: Border(
          bottom: BorderSide(color: s.hairline, width: m.strokeHairline),
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildCover(context),
          SizedBox(width: m.kSpace20),
          Expanded(child: _buildInfo(context)),
        ],
      ),
    );
  }

  /// 封面：优先当前列表封面，缺失时显示统一占位并保留设置入口。
  Widget _buildCover(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final coverSize = scaleW(96);
    final hasCover = coverPath != null && File(coverPath!).existsSync();

    return GestureDetector(
      onTap: onSettings,
      child: Container(
        width: coverSize,
        height: coverSize,
        decoration: BoxDecoration(
          borderRadius: m.radiusCard,
          color: s.surfaceSunken,
          boxShadow: s.elevation(Elevation.raised),
        ),
        clipBehavior: Clip.antiAlias,
        child: hasCover
            ? Image.file(
                File(coverPath!),
                fit: BoxFit.cover,
                width: coverSize,
                height: coverSize,
                errorBuilder: (_, _, _) => _buildDefaultCoverContent(context, coverSize),
              )
            : _buildDefaultCoverContent(context, coverSize),
      ),
    );
  }

  Widget _buildDefaultCoverContent(BuildContext context, double size) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ColoredBox(
      color: s.surfaceSunken,
      child: Stack(
        alignment: Alignment.center,
        children: [
          DrawIcon(
            StrokeIcons.musicNote,
            size: size * 0.35,
            color: s.accent.withValues(alpha: 0.4),
          ),
          Positioned(
            right: m.kSpace4,
            bottom: m.kSpace4,
            child: DrawIcon(
              StrokeIcons.settings,
              size: m.iconSize14,
              color: s.textTertiary.withValues(alpha: 0.6),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildInfo(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          name,
          style: AppTextStyles.pageTitle(context),
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
        ),
        SizedBox(height: m.kSpace8),
        Wrap(
          spacing: m.kSpace12,
          runSpacing: m.kSpace4,
          children: [
            _InfoChip(icon: StrokeIcons.audiotrack, label: '$songCount 首'),
            if (playCount > 0)
              _InfoChip(icon: StrokeIcons.playCircleOutline, label: '$playCount 次播放'),
            if (author != null && author!.isNotEmpty)
              _InfoChip(icon: StrokeIcons.personOutline, label: author!),
            if (createdAt != null)
              _InfoChip(icon: StrokeIcons.calendarToday, label: _formatTimestamp(createdAt!)),
          ],
        ),
        if (tags != null && tags!.isNotEmpty)
          Padding(
            padding: EdgeInsets.only(top: m.kSpace8),
            child: Wrap(
              spacing: m.kSpace6,
              runSpacing: m.kSpace4,
              children: [
                for (final raw in tags!.split(','))
                  if (raw.trim().isNotEmpty) TagChip(label: raw.trim()),
              ],
            ),
          ),
        SizedBox(height: m.kSpace12),
        Row(
          children: [
            Expanded(
              child: Wrap(
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: onPlayAll,
                    icon: DrawIcon(StrokeIcons.playArrow, size: m.iconSize20),
                    label: const Text('全部播放'),
                    style: ElevatedButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace16,
                        vertical: m.kSpace6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onImportFiles,
                    icon: DrawIcon(StrokeIcons.fileOpen, size: m.iconSize18),
                    label: const Text('导入文件'),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onImportFolder,
                    icon: DrawIcon(StrokeIcons.folderOpen, size: m.iconSize18),
                    label: const Text('导入文件夹'),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: onImportAsmr,
                    icon: DrawIcon(StrokeIcons.link, size: m.iconSize18),
                    label: const Text('ASMR链接'),
                    style: OutlinedButton.styleFrom(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace12,
                        vertical: m.kSpace6,
                      ),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(width: m.kSpace8),
            IconButton(
              onPressed: onSettings,
              icon: DrawIcon(StrokeIcons.moreHoriz),
              tooltip: '设置',
              style: IconButton.styleFrom(backgroundColor: s.surfaceSunken),
            ),
          ],
        ),
      ],
    );
  }

  String _formatTimestamp(int ts) {
    try {
      final dt = DateTime.fromMillisecondsSinceEpoch(ts);
      return '${dt.year}.${dt.month.toString().padLeft(2, '0')}';
    } catch (_) {
      return '';
    }
  }
}

/// 信息标签。
class _InfoChip extends StatelessWidget {
  final StrokeIcon icon;
  final String label;

  const _InfoChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        DrawIcon(icon, size: m.iconSize14, color: s.textTertiary),
        SizedBox(width: m.kSpace4),
        Text(label, style: AppTextStyles.caption(context)),
      ],
    );
  }
}
