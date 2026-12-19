import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/game_process_tracker.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/pages/game_library/library/game_library_card.dart';
import 'package:slime_works/pages/game_library/library/game_library_dialogs.dart';
import 'package:slime_works/pages/game_library/library/game_library_states.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

/// 统一游戏页的「游戏库」页签：网格、框选、拖拽导入与批量操作。
class GameLibraryListTab extends StatefulWidget {
  const GameLibraryListTab({super.key, required this.viewModel});

  final GameLibraryViewModel viewModel;

  @override
  State<GameLibraryListTab> createState() => _GameLibraryListTabState();
}

class _GameLibraryListTabState extends State<GameLibraryListTab> {
  bool _isDraggingExternalPaths = false;

  // 键盘 & 框选状态
  final FocusNode _focusNode = FocusNode();
  final ScrollController _gridScrollController = ScrollController();
  Offset? _boxStart;
  Offset? _boxEnd;

  GameLibraryViewModel get viewModel => widget.viewModel;

  @override
  void dispose() {
    _focusNode.dispose();
    _gridScrollController.dispose();
    super.dispose();
  }

  /// 重新读取列表，失败原因由 VM 的 loadError 展示。
  Future<void> _retryLoad() async {
    try {
      await viewModel.refresh();
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final Widget body = Obx(() {
      final List<GameItem> items = viewModel.filteredGames;
      final Object? loadError = viewModel.loadError.value;
      if (items.isEmpty) {
        final bool hasFilter =
            viewModel.searchQuery.value.trim().isNotEmpty ||
            viewModel.selectedStatus.value != null ||
            viewModel.selectedTag.value.trim().isNotEmpty;
        return GameLibraryEmptyState(
          hasFilter: hasFilter,
          loadError: loadError,
          hasGames: viewModel.games.isNotEmpty,
          onRetry: _retryLoad,
        );
      }

      return Column(
        children: <Widget>[
          if (loadError != null) GameLoadErrorBanner(error: loadError, onRetry: _retryLoad),
          GameSelectionBar(
            viewModel: viewModel,
            onRefreshMetadata: () => batchRefreshSelectedMetadata(context, viewModel),
            onDelete: () => confirmBatchDeleteGames(context, viewModel),
          ),
          Expanded(
            child: LayoutBuilder(
              builder: (BuildContext context, BoxConstraints constraints) {
                final int crossAxisCount = gameGridCrossAxisCount(constraints.maxWidth);

                final Widget grid = AppPullRefresh(
                  onRefresh: _retryLoad,
                  child: GridView.builder(
                    controller: _gridScrollController,
                    physics: viewModel.isSelecting
                        ? const NeverScrollableScrollPhysics()
                        : const AlwaysScrollableScrollPhysics(parent: ClampingScrollPhysics()),
                    padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      childAspectRatio: kGameGridAspectRatio,
                      crossAxisSpacing: AppTheme.metrics.kSpace12,
                      mainAxisSpacing: AppTheme.metrics.kSpace12,
                    ),
                    itemCount: items.length,
                    itemBuilder: (BuildContext context, int index) {
                      final GameItem game = items[index];
                      return Obx(() {
                        final bool running = getIt<GameProcessTracker>().isRunning(game.id);
                        final bool isSelected = viewModel.selectedIds.contains(game.id);
                        return GameLibraryCard(
                          game: game,
                          isFavorite: viewModel.isFavorite(game.id),
                          isRunning: running,
                          isSelected: isSelected,
                          formatDuration: viewModel.formatDuration,
                          onTap: () {
                            if (viewModel.isSelecting) {
                              viewModel.toggleSelect(game.id);
                            } else {
                              final String cover = game.coverPath.trim();
                              if (cover.isNotEmpty) {
                                getIt<DesktopScreenProvider>().globalBackgroundPath.value = cover;
                              }
                              GameDetailRoute(gameId: game.id).push<void>(context);
                            }
                          },
                          onLongPress: () => viewModel.toggleSelect(game.id),
                          onToggleFavorite: () => viewModel.toggleFavorite(game),
                          onLaunch: () => launchGameFromCard(context, viewModel, game),
                          onDelete: () => confirmDeleteGame(context, viewModel, game),
                          onSelect: () => viewModel.toggleSelect(game.id),
                          onRefreshMeta: () => refreshSingleGameMetadata(context, viewModel, game),
                        );
                      });
                    },
                  ),
                );

                if (!viewModel.isSelecting) {
                  return grid;
                }

                // 框选手势覆盖层（仅在选择模式下激活）
                return GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onPanStart: (DragStartDetails d) {
                    setState(() {
                      _boxStart = d.localPosition;
                      _boxEnd = d.localPosition;
                    });
                  },
                  onPanUpdate: (DragUpdateDetails d) {
                    setState(() => _boxEnd = d.localPosition);
                    if (_boxStart != null && _boxEnd != null) {
                      final double scrollOffset = _gridScrollController.hasClients
                          ? _gridScrollController.offset
                          : 0.0;
                      final List<int> selected = _computeBoxSelectedIndices(
                        start: _boxStart! + Offset(0, scrollOffset),
                        end: _boxEnd! + Offset(0, scrollOffset),
                        crossAxisCount: crossAxisCount,
                        gridWidth: constraints.maxWidth,
                        itemCount: items.length,
                        scrollOffset: scrollOffset,
                      );
                      final Set<String> next = <String>{
                        for (final int i in selected)
                          if (i >= 0 && i < items.length) items[i].id,
                      };
                      viewModel.applyBoxSelection(next);
                    }
                  },
                  onPanEnd: (_) => setState(() {
                    _boxStart = null;
                    _boxEnd = null;
                  }),
                  onPanCancel: () => setState(() {
                    _boxStart = null;
                    _boxEnd = null;
                  }),
                  child: Stack(
                    children: <Widget>[
                      grid,
                      if (_boxStart != null && _boxEnd != null)
                        Positioned.fill(
                          child: IgnorePointer(
                            child: CustomPaint(
                              painter: _BoxSelectPainter(
                                start: _boxStart!,
                                end: _boxEnd!,
                                color: s.accent,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
          ),
        ],
      );
    });

    final Widget desktopDropBody = (Platform.isAndroid || Platform.isIOS)
        ? body
        : DropTarget(
            onDragEntered: (_) {
              setState(() => _isDraggingExternalPaths = true);
            },
            onDragExited: (_) {
              setState(() => _isDraggingExternalPaths = false);
            },
            onDragDone: (DropDoneDetails details) async {
              setState(() => _isDraggingExternalPaths = false);
              await _importDroppedPaths(details.files.map((file) => file.path).toList());
            },
            child: Stack(
              children: <Widget>[
                body,
                if (_isDraggingExternalPaths)
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: s.accent.withValues(alpha: .14),
                          border: Border.all(
                            color: s.accent,
                            width: AppTheme.metrics.strokeRegular,
                          ),
                        ),
                        child: Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: <Widget>[
                              DrawIcon(
                                StrokeIcons.inventory2,
                                size: AppTheme.metrics.iconSize64,
                                color: s.accent,
                              ),
                              SizedBox(height: AppTheme.metrics.kSpace12),
                              Text(
                                '松开以导入游戏文件夹',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize14,
                                  weight: FontWeight.w700,
                                  color: s.accent,
                                  height: 1.55,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          );

    return Focus(
      focusNode: _focusNode,
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent) {
          final bool ctrlHeld =
              HardwareKeyboard.instance.isControlPressed ||
              HardwareKeyboard.instance.isMetaPressed;
          if (ctrlHeld && event.logicalKey == LogicalKeyboardKey.keyA) {
            viewModel.selectAll();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            viewModel.clearSelection();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      child: desktopDropBody,
    );
  }

  /// 处理外部拖入的路径并批量导入。
  Future<void> _importDroppedPaths(List<String> droppedPaths) async {
    final int count = await viewModel.batchImportFromDroppedPaths(droppedPaths);
    if (count <= 0) {
      AppFeedback.warning('未从拖拽内容中识别到可导入游戏');
      return;
    }
    AppFeedback.success('拖拽导入成功，共导入 $count 个游戏');
  }
}

/// 计算在 [start]..[end] 框内（滚动坐标系）的 item 索引列表。
List<int> _computeBoxSelectedIndices({
  required Offset start,
  required Offset end,
  required int crossAxisCount,
  required double gridWidth,
  required int itemCount,
  required double scrollOffset,
}) {
  final double pad = AppTheme.metrics.kSpace16;
  final double spacing = AppTheme.metrics.kSpace12;
  final double totalSpacing = spacing * (crossAxisCount - 1);
  final double itemWidth = (gridWidth - 2 * pad - totalSpacing) / crossAxisCount;
  final double itemHeight = itemWidth / kGameGridAspectRatio;

  final Rect selRect = Rect.fromPoints(start, end);
  final List<int> result = <int>[];
  for (int i = 0; i < itemCount; i++) {
    final int col = i % crossAxisCount;
    final int row = i ~/ crossAxisCount;
    final double left = pad + col * (itemWidth + spacing);
    final double top = pad + row * (itemHeight + spacing);
    final Rect itemRect = Rect.fromLTWH(left, top, itemWidth, itemHeight);
    if (selRect.overlaps(itemRect)) {
      result.add(i);
    }
  }
  return result;
}

/// 框选矩形绘制。
class _BoxSelectPainter extends CustomPainter {
  const _BoxSelectPainter({required this.start, required this.end, required this.color});

  final Offset start;
  final Offset end;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final Rect rect = Rect.fromPoints(start, end);
    canvas.drawRect(
      rect,
      Paint()
        ..color = color.withAlpha(40)
        ..style = PaintingStyle.fill,
    );
    canvas.drawRect(
      rect,
      Paint()
        ..color = color
        ..strokeWidth = AppTheme.metrics.strokeThin
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(_BoxSelectPainter old) =>
      old.start != start || old.end != end || old.color != color;
}
