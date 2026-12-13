import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/backup/capture_screen/models/recording_task.dart';
import 'package:slime_works/pages/backup/capture_screen/widgets/stat_widgets.dart';

/// 构建可录制视频卡片。
class CapturedVideoCard extends StatelessWidget {
  const CapturedVideoCard({
    super.key,
    required this.video,
    required this.onTap,
    required this.onSelectChanged,
    required this.onCopy,
  });

  final RecordingTask video;
  final VoidCallback onTap;
  final ValueChanged<bool?> onSelectChanged;
  final VoidCallback onCopy;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.only(bottom: AppTheme.metrics.kSpace12),
      elevation: 2,
      child: InkWell(
        onTap: onTap,
        borderRadius: AppTheme.metrics.radius12,
        child: Padding(
          padding: EdgeInsets.all(AppTheme.metrics.kSpace12),
          child: Row(
            children: [
              // 选择框
              Checkbox(value: video.isSelected, onChanged: onSelectChanged),

              SizedBox(width: AppTheme.metrics.kSpace12),

              // 缩略图
              ClipRRect(
                borderRadius: AppTheme.metrics.radius8,
                child: Container(
                  width: 120,
                  height: 68,
                  color: Theme.of(context).colorScheme.outline,
                  child: video.thumbnail.isNotEmpty
                      ? Image.file(
                          File(video.thumbnail),
                          fit: BoxFit.cover,
                          errorBuilder: (context, error, stackTrace) {
                            return DrawIcon(
                              StrokeIcons.videocam,
                              size: AppTheme.metrics.iconSize32,
                            );
                          },
                        )
                      : DrawIcon(
                          StrokeIcons.videocam,
                          size: AppTheme.metrics.iconSize32,
                        ),
                ),
              ),

              SizedBox(width: AppTheme.metrics.kSpace16),

              // 视频信息
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      video.name,
                      style: Theme.of(context).textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        InfoChip(
                          icon: StrokeIcons.aspectRatio,
                          label: video.resolution,
                          color: Colors.blue,
                        ),
                        InfoChip(
                          icon: StrokeIcons.speed,
                          label: video.frameRate,
                          color:
                              (Theme.of(context).brightness == Brightness.dark)
                              ? DarkColors.success
                              : LightColors.success,
                        ),
                        InfoChip(
                          icon: StrokeIcons.signalCellularAlt,
                          label: video.bitrate,
                          color: Colors.orange,
                        ),
                      ],
                    ),
                    SizedBox(height: AppTheme.metrics.kSpace8),
                    Text(
                      video.url,
                      style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: Theme.of(context).colorScheme.outline,
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),

              SizedBox(width: AppTheme.metrics.kSpace12),

              // 操作按钮
              IconButton(
                icon: DrawIcon(
                  StrokeIcons.copy,
                  size: AppTheme.metrics.iconSize20,
                ),
                onPressed: onCopy,
                tooltip: '复制链接',
              ),
            ],
          ),
        ),
      ),
    );
  }
}
