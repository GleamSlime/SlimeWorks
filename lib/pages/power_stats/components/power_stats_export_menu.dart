import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:slime_works/view_models/power_stats_viewmodel.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 电力统计页导出入口：按当前时间区间导出 JSON 或 CSV。
class PowerStatsExportMenu extends StatelessWidget {
  const PowerStatsExportMenu({super.key, required this.viewModel});

  final PowerStatsViewModel viewModel;

  /// 保存当前区间数据到用户选择的文件。
  Future<void> _export(BuildContext context, String format) async {
    if (viewModel.summary.isEmpty &&
        viewModel.buckets.isEmpty &&
        viewModel.logs.isEmpty) {
      AppFeedback.info('暂无可导出的电力数据');
      return;
    }
    try {
      final asJson = format == 'json';
      final content = asJson
          ? viewModel.exportDataJson()
          : viewModel.exportDataCsv();
      final bytes = Uint8List.fromList(utf8.encode(content));
      final ext = asJson ? 'json' : 'csv';
      final now = DateTime.now();
      final stamp =
          '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
      final path = await FilePicker.platform.saveFile(
        dialogTitle: asJson ? '导出电力数据 JSON' : '导出电力数据 CSV',
        fileName: 'power_stats_${viewModel.selectedRange.value}_$stamp.$ext',
        type: FileType.custom,
        allowedExtensions: [ext],
        bytes: bytes,
        lockParentWindow: true,
      );
      if (path == null) return;
      if (!Platform.isAndroid && !Platform.isIOS) {
        await File(path).writeAsString(content);
      }
      if (!context.mounted) return;
      AppFeedback.success('已导出电力数据到 $path');
    } catch (e) {
      if (!context.mounted) return;
      AppFeedback.error('导出电力数据失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return AppPopupMenuButton<String>(
      tooltip: '导出电力数据',
      icon: DrawIcon(StrokeIcons.download, size: AppTheme.metrics.iconSize20),
      onSelected: (format) => _export(context, format),
      itemBuilder: (context) => [
        GlassMenuItem<String>(
          value: 'json',
          label: '导出 JSON',
          icon: StrokeIcons.fileDownload,
        ),
        GlassMenuItem<String>(
          value: 'csv',
          label: '导出 CSV',
          icon: StrokeIcons.saveAlt,
        ),
      ],
    );
  }
}
