import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_twodfan_card.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_utils.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 详情页「启动」页签：启动配置、可执行文件列表、百科与 2DFan 入口。
class GameDetailLaunchTab extends StatefulWidget {
  const GameDetailLaunchTab({
    super.key,
    required this.game,
    required this.viewModel,
  });

  final GameItem game;
  final GameLibraryDetailViewModel viewModel;

  @override
  State<GameDetailLaunchTab> createState() => _GameDetailLaunchTabState();
}

class _GameDetailLaunchTabState extends State<GameDetailLaunchTab> {
  bool _exeListExpanded = false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Obx(() {
      final GameItem game = widget.viewModel.game.value ?? widget.game;
      final List<String> exePaths = widget.viewModel.gameExePaths;
      final bool running = widget.viewModel.processTracker.isRunning(game.id);

      return ListView(
        padding: EdgeInsets.fromLTRB(m.kSpace4, m.kSpace8, m.kSpace4, m.kSpace16),
        children: <Widget>[
          if (running) ...<Widget>[
            AppCard(
              hoverable: false,
              color: s.success.container,
              padding: EdgeInsets.symmetric(
                horizontal: m.kSpace16,
                vertical: m.kSpace12,
              ),
              child: Row(
                children: <Widget>[
                  SizedBox(
                    width: m.kSpace20,
                    height: m.kSpace20,
                    child: CircularProgressIndicator(
                      strokeWidth: m.strokeRegular,
                      color: s.success.color,
                    ),
                  ),
                  SizedBox(width: m.kSpace12),
                  Expanded(
                    child: Text(
                      '游戏运行中... 退出后将自动记录游玩时间',
                      style: AppTextStyles.body(context).copyWith(
                        color: s.success.onContainer,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
          ],
          AppCard(
            hoverable: false,
            padding: EdgeInsets.all(m.kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionBadgeTitle('启动配置', icon: StrokeIcons.playCircleOutline),
                SizedBox(height: m.kSpace12),
                if (game.gameDir.trim().isNotEmpty) ...<Widget>[
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: <Widget>[
                      DrawIcon(
                        StrokeIcons.folderOpen,
                        size: m.iconSize18,
                        color: s.textTertiary,
                      ),
                      SizedBox(width: m.kSpace8),
                      Expanded(
                        child: Text(
                          '游戏目录: ${game.gameDir}',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.textSecondary,
                            height: 1.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace12),
                ],
                if (Platform.isMacOS) ...<Widget>[
                  Obx(
                    () => Row(
                      children: <Widget>[
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: <Widget>[
                              Text('使用 open 命令启动', style: AppTextStyles.rowTitle(context)),
                              SizedBox(height: m.kSpace2),
                              Text(
                                '适用于 Wine/Crossover 包装或需要 macOS 关联打开的程序',
                                style: AppTextStyles.caption(context),
                              ),
                            ],
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        AppSwitch(
                          value: widget.viewModel.useOpenOnMacos.value,
                          onChanged: (bool v) async {
                            widget.viewModel.useOpenOnMacos.value = v;
                            try {
                              final GameLibrarySettings cur =
                                  await widget.viewModel.getSettings();
                              await widget.viewModel.saveSettings(
                                cur.copyWith(useOpenOnMacos: v),
                              );
                            } catch (_) {}
                          },
                        ),
                      ],
                    ),
                  ),
                  SizedBox(height: m.kSpace12),
                ],
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: <Widget>[
                    Expanded(
                      child: FilledButton.icon(
                        style: FilledButton.styleFrom(
                          padding: EdgeInsets.symmetric(
                            horizontal: m.kSpace16,
                            vertical: m.kSpace12,
                          ),
                        ),
                        onPressed:
                            (game.path.trim().isNotEmpty || exePaths.isNotEmpty) &&
                                !running
                            ? () => launchGameWithFeedback(widget.viewModel)
                            : null,
                        icon: running
                            ? SizedBox(
                                width: m.kSpace18,
                                height: m.kSpace18,
                                child: CircularProgressIndicator(
                                  strokeWidth: m.strokeRegular,
                                  color: s.accentOn,
                                ),
                              )
                            : DrawIcon(StrokeIcons.playArrow),
                        label: Text(
                          running
                              ? '游戏运行中...'
                              : exePaths.isEmpty
                              ? '启动游戏'
                              : '启动游戏（${exeDisplayName(game.path.isNotEmpty ? game.path : exePaths.first)}）',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    IconButton(
                      tooltip: '打开所在文件夹',
                      onPressed: () {
                        final String openPath = game.gameDir.trim().isNotEmpty
                            ? game.gameDir.trim()
                            : (game.path.trim().isNotEmpty
                                  ? File(game.path).parent.path
                                  : '');
                        if (openPath.isNotEmpty) {
                          openContainingFolder(openPath);
                        }
                      },
                      icon: DrawIcon(StrokeIcons.folderOpen),
                    ),
                    if (exePaths.isNotEmpty) ...<Widget>[
                      SizedBox(width: m.kSpace4),
                      IconButton.outlined(
                        tooltip: _exeListExpanded ? '收起选项' : '展开可执行文件列表',
                        onPressed: () => setState(
                          () => _exeListExpanded = !_exeListExpanded,
                        ),
                        icon: AnimatedRotation(
                          turns: _exeListExpanded ? 0.5 : 0,
                          duration: AppMotion.fast,
                          child: DrawIcon(StrokeIcons.expandMore),
                        ),
                      ),
                    ],
                  ],
                ),
                if (_exeListExpanded && exePaths.isNotEmpty) ...<Widget>[
                  SizedBox(height: m.kSpace12),
                  RadioGroup<String>(
                    groupValue: game.path.trim().isNotEmpty
                        ? game.path.trim()
                        : (exePaths.isNotEmpty ? exePaths.first : ''),
                    onChanged: (String? val) async {
                      if (val != null) await widget.viewModel.setDefaultExe(val);
                    },
                    child: Container(
                      decoration: BoxDecoration(
                        border: Border.all(color: s.hairline),
                        borderRadius: m.radiusCard,
                      ),
                      child: Column(
                        children: exePaths.asMap().entries.map((entry) {
                          final String p = entry.value;
                          final bool isDefault = game.path.trim() == p;
                          final bool isLast = entry.key == exePaths.length - 1;
                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.symmetric(
                                  horizontal: m.kSpace8,
                                ),
                                leading: Radio<String>(value: p),
                                title: Text(
                                  exeDisplayName(p),
                                  style: AppTextStyles.role(
                                    context,
                                    fontSize: m.fontSize13,
                                    weight: isDefault
                                        ? FontWeight.w600
                                        : FontWeight.w400,
                                    color: s.textSecondary,
                                  ),
                                ),
                                subtitle: Text(
                                  p,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: AppTextStyles.role(
                                    context,
                                    fontSize: m.fontSize12,
                                    color: s.textTertiary,
                                    height: 1.6,
                                  ),
                                ),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: <Widget>[
                                    if (!running)
                                      IconButton(
                                        tooltip: '直接启动此文件',
                                        icon: DrawIcon(
                                          StrokeIcons.playCircleOutline,
                                          size: m.iconSize20,
                                        ),
                                        onPressed: () => launchGameWithFeedback(
                                          widget.viewModel,
                                          overrideExePath: p,
                                        ),
                                      ),
                                    IconButton(
                                      tooltip: '移除此启动项',
                                      icon: DrawIcon(
                                        StrokeIcons.close,
                                        size: m.iconSize18,
                                        color: s.danger.color,
                                      ),
                                      onPressed: exePaths.length > 1
                                          ? () async {
                                              await widget.viewModel.removeExePath(p);
                                            }
                                          : null,
                                    ),
                                  ],
                                ),
                              ),
                              if (!isLast)
                                Divider(
                                  height: m.strokeHairline,
                                  indent: m.kSpace8,
                                  endIndent: m.kSpace8,
                                  color: s.hairline,
                                ),
                            ],
                          );
                        }).toList(growable: false),
                      ),
                    ),
                  ),
                ],
                SizedBox(height: m.kSpace12),
                Obx(() {
                  final String savePath = widget.viewModel.detectedSaveFolder.value;
                  if (savePath.trim().isEmpty) return const SizedBox.shrink();
                  return Column(
                    children: <Widget>[
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          DrawIcon(
                            StrokeIcons.save,
                            size: m.iconSize18,
                            color: s.textTertiary,
                          ),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: Text(
                              '存档目录: $savePath',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: s.textSecondary,
                                height: 1.6,
                              ),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          TextButton.icon(
                            onPressed: () => openContainingFolder(savePath),
                            icon: DrawIcon(
                              StrokeIcons.openInNew,
                              size: m.iconSize16,
                            ),
                            label: const Text('打开'),
                          ),
                        ],
                      ),
                      SizedBox(height: m.kSpace8),
                    ],
                  );
                }),
                OutlinedButton.icon(
                  onPressed: () async {
                    final DateTime end = DateTime.now();
                    final DateTime start = end.subtract(const Duration(hours: 1));
                    await widget.viewModel.addManualSession(start: start, end: end);
                    AppFeedback.success('已追加 1 小时记录');
                  },
                  icon: DrawIcon(StrokeIcons.addAlarm),
                  label: const Text('追加 1 小时记录'),
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace12),
          AppCard(
            hoverable: false,
            padding: EdgeInsets.all(m.kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: <Widget>[
                const SectionBadgeTitle('万物皆可萌', icon: StrokeIcons.menuBook),
                SizedBox(height: m.kSpace12),
                OutlinedButton.icon(
                  onPressed: () => openExternalHttpUrl(
                    'https://zh.moegirl.org.cn/${Uri.encodeComponent(game.name)}',
                  ),
                  icon: DrawIcon(StrokeIcons.openInBrowser, size: m.iconSize16),
                  label: Text('在萌娘百科查看「${game.name}」'),
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace12),
          GameDetailTwodfanCard(game: game, viewModel: widget.viewModel),
        ],
      );
    });
  }
}
