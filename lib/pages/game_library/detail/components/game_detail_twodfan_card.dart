import 'dart:io';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_menu.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_utils.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 详情页 2DFan 存档卡片：搜索、版本选择、一键下载与说明渲染。
class GameDetailTwodfanCard extends StatefulWidget {
  const GameDetailTwodfanCard({
    super.key,
    required this.game,
    required this.viewModel,
  });

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;

  @override
  State<GameDetailTwodfanCard> createState() => _GameDetailTwodfanCardState();
}

class _GameDetailTwodfanCardState extends State<GameDetailTwodfanCard> {
  final GlobalKey _pickerKey = GlobalKey();
  bool _pickerLoading = false;

  /// 在按钮位置弹出菜单让用户选择存档版本。
  Future<void> _showPickerMenu() async {
    setState(() => _pickerLoading = true);
    try {
      final List<Map<String, String>> items = await widget.viewModel
          .fetchTwodfanDownloadItems();
      if (!mounted) return;
      if (items.isEmpty) {
        AppFeedback.warning('未找到存档资源');
        return;
      }
      final RenderBox? btnBox =
          _pickerKey.currentContext?.findRenderObject() as RenderBox?;
      final RenderBox overlay =
          Overlay.of(context).context.findRenderObject()! as RenderBox;
      final RelativeRect position = btnBox != null
          ? RelativeRect.fromRect(
              Rect.fromPoints(
                btnBox.localToGlobal(Offset.zero, ancestor: overlay),
                btnBox.localToGlobal(
                  btnBox.size.bottomRight(Offset.zero),
                  ancestor: overlay,
                ),
              ),
              Offset.zero & overlay.size,
            )
          : RelativeRect.fill;
      final Map<String, String>? selected = await showMenu<Map<String, String>>(
        context: context,
        position: position,
        items: items
            .asMap()
            .entries
            .map(
              (MapEntry<int, Map<String, String>> entry) =>
                  AppMenuItem<Map<String, String>>(
                    value: entry.value,
                    child: Text(
                      '${entry.key + 1}. ${entry.value['title'] ?? entry.value['path'] ?? ''}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
            )
            .toList(growable: false),
      );
      if (selected != null && mounted) {
        final String? path = selected['path'];
        if (path != null && path.isNotEmpty) {
          widget.viewModel.downloadTwodfanSave(downloadItemPath: path);
        }
      }
    } catch (e) {
      AppFeedback.error('获取存档列表失败: $e');
    } finally {
      if (mounted) setState(() => _pickerLoading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final String gameName = widget.game.name;
    return AppCard(
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Row(
            children: <Widget>[
              DrawIcon(StrokeIcons.inventory2, size: m.iconSize18, color: s.accentText),
              SizedBox(width: m.kSpace8),
              Text('2DFan', style: AppTextStyles.sectionTitle(context)),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Wrap(
            spacing: m.kSpace8,
            runSpacing: m.kSpace8,
            children: <Widget>[
              OutlinedButton.icon(
                onPressed: () => openExternalHttpUrl(
                  'https://2dfan.com/subjects/search?keyword=${Uri.encodeComponent(gameName)}',
                ),
                icon: DrawIcon(StrokeIcons.search, size: m.iconSize16),
                label: Text('在 2DFan 搜索「$gameName」'),
              ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          Obx(() {
            final bool processing = widget.viewModel.twodfanProcessing.value;
            final String status = widget.viewModel.twodfanStatus.value;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                Row(
                  children: <Widget>[
                    FilledButton.icon(
                      onPressed: processing
                          ? null
                          : () => widget.viewModel.downloadTwodfanSave(),
                      icon: processing
                          ? SizedBox(
                              width: m.kSpace16,
                              height: m.kSpace16,
                              child: CircularProgressIndicator(
                                strokeWidth: m.strokeRegular,
                                color: s.accentOn,
                              ),
                            )
                          : DrawIcon(StrokeIcons.download, size: m.iconSize16),
                      label: Text(processing ? '处理中...' : '一键下载存档'),
                    ),
                    SizedBox(width: m.kSpace8),
                    Tooltip(
                      message: '选择存档版本',
                      child: SizedBox(
                        width: scaleW(36),
                        height: scaleW(36),
                        child: OutlinedButton(
                          key: _pickerKey,
                          onPressed: processing || _pickerLoading
                              ? null
                              : _showPickerMenu,
                          style: OutlinedButton.styleFrom(
                            padding: EdgeInsets.zero,
                            shape: RoundedRectangleBorder(
                              borderRadius: m.radiusCard,
                            ),
                          ),
                          child: _pickerLoading
                              ? SizedBox(
                                  width: m.kSpace14,
                                  height: m.kSpace14,
                                  child: CircularProgressIndicator(
                                    strokeWidth: m.strokeThin,
                                  ),
                                )
                              : DrawIcon(
                                  StrokeIcons.expandMore,
                                  size: m.iconSize18,
                                ),
                        ),
                      ),
                    ),
                  ],
                ),
                if (status.isNotEmpty) ...<Widget>[
                  SizedBox(height: m.kSpace8),
                  Text(
                    status,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      height: 1.6,
                      color: status.startsWith('下载完成')
                          ? s.success.color
                          : (status.startsWith('下载失败') || status.startsWith('未'))
                          ? s.danger.color
                          : s.textSecondary,
                    ),
                  ),
                ],
              ],
            );
          }),
          Obx(() {
            final String desc = widget.viewModel.twodfanDesc.value;
            if (desc.isEmpty) return const SizedBox.shrink();
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                SizedBox(height: m.kSpace16),
                Divider(height: m.strokeHairline, color: s.hairline),
                SizedBox(height: m.kSpace8),
                Text(
                  '存档说明',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    weight: FontWeight.w600,
                    color: s.textSecondary,
                    height: 1.4,
                  ),
                ),
                SizedBox(height: m.kSpace8),
                _buildDesc(context, desc),
              ],
            );
          }),
        ],
      ),
    );
  }

  /// 渲染存档简介：高亮 Windows 路径并替换用户名占位符。
  Widget _buildDesc(BuildContext context, String rawDesc) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final String username =
        Platform.environment['USER'] ??
        Platform.environment['USERNAME'] ??
        '用户名';
    final String text = rawDesc
        .replaceAll('你的用户名', username)
        .replaceAll('(你的|用户名)', username)
        .replaceAll('ユーザー名', username)
        .replaceAll('あなたのユーザー名', username);

    final RegExp pathRegex = RegExp(r'[A-Z]:\\(?:[^\\\r\n]+\\)*[^\\\r\n]*');
    final List<InlineSpan> spans = <InlineSpan>[];
    int lastEnd = 0;

    for (final RegExpMatch match in pathRegex.allMatches(text)) {
      if (match.start > lastEnd) {
        spans.add(TextSpan(text: text.substring(lastEnd, match.start)));
      }
      final String path = match.group(0)!;
      spans.add(
        WidgetSpan(
          alignment: PlaceholderAlignment.middle,
          child: Tooltip(
            message: '点击：复制路径并尝试打开',
            child: InkWell(
              borderRadius: m.radius4,
              onTap: () {
                Clipboard.setData(ClipboardData(text: path));
                openContainingFolder(path);
                AppFeedback.success('已复制: $path', duration: AppMotion.dwell);
              },
              child: Padding(
                padding: EdgeInsets.symmetric(horizontal: m.kSpace2),
                child: Text(
                  path,
                  style: AppTextStyles.mono(context, size: m.fontSize11).copyWith(
                    color: s.accent,
                    decoration: TextDecoration.underline,
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      lastEnd = match.end;
    }
    if (lastEnd < text.length) {
      spans.add(TextSpan(text: text.substring(lastEnd)));
    }

    return SelectionArea(
      child: Text.rich(
        TextSpan(
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textTertiary,
            height: 1.7,
          ),
          children: spans,
        ),
      ),
    );
  }
}
