import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/pages/game_library/components/game_page_skeletons.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

/// 分类详情页：展示某个分类下的游戏列表。
class GameCategoryDetailScreen extends BasePage<GameLibraryViewModel> {
  const GameCategoryDetailScreen({super.key, required this.categoryId});

  final String categoryId;

  @override
  State<GameCategoryDetailScreen> createState() => _GameCategoryDetailScreenState();
}

class _GameCategoryDetailScreenState
    extends BasePageState<GameLibraryViewModel, GameCategoryDetailScreen> {
  @override
  bool get showAppBar => false;

  @override
  GameLibraryViewModel createViewModel() => GameLibraryViewModel();

  @override
  Future<void> fetchData() => viewModel.refresh();

  @override
  Future<void> onPageInit() async {
    await super.onPageInit();
    await viewModel.refresh();
  }

  ScreenChromeData _buildChromeData() {
    return ScreenChromeData(
      title: '分类详情',
      mobileBodyHandlesInsets: true,
      leading: IconButton(
        icon: DrawIcon(StrokeIcons.arrowBack),
        onPressed: () => goBackOrDashboard(context),
      ),
    );
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) => const GameCategoryDetailSkeleton();

  @override
  Widget buildContent(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: _buildChromeData(),
      child: FutureBuilder<List<GameItem>>(
        future: viewModel.getGamesByCategory(widget.categoryId),
        builder: (BuildContext ctx, AsyncSnapshot<List<GameItem>> snap) {
          if (snap.connectionState != ConnectionState.done) {
            return const AppLoading(message: '正在加载分类游戏...');
          }
          final List<GameItem> display = snap.data ?? <GameItem>[];
          if (display.isEmpty) {
            return const EmptyState(
              title: '该分类下暂无游戏',
              description: '可在游戏详情页的「分类」页签勾选加入。',
              icon: StrokeIcons.folderOff,
            );
          }

          return ListView.separated(
            padding: mobileContentPadding(ctx, EdgeInsets.all(m.kSpace16)),
            itemCount: display.length,
            separatorBuilder: (_, _) => SizedBox(height: m.kSpace8),
            itemBuilder: (BuildContext context, int index) {
              final GameItem game = display[index];
              return AppCard(
                onTap: () => GameDetailRoute(gameId: game.id).push<void>(context),
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace16,
                  vertical: m.kSpace12,
                ),
                child: Row(
                  children: <Widget>[
                    Container(
                      width: m.kSpace40,
                      height: m.kSpace40,
                      alignment: Alignment.center,
                      decoration: BoxDecoration(
                        color: AppSemantic.of(context).accentContainer,
                        borderRadius: m.radiusCard,
                      ),
                      child: DrawIcon(
                        StrokeIcons.sportsEsports,
                        size: m.iconSize20,
                        color: AppSemantic.of(context).accentText,
                      ),
                    ),
                    SizedBox(width: m.kSpace12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: <Widget>[
                          Text(
                            game.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.cardTitle(context),
                          ),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '${game.company} · ${game.status.label}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.caption(context),
                          ),
                        ],
                      ),
                    ),
                    Text(
                      viewModel.formatDuration(game.totalPlayTimeSec),
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        weight: FontWeight.w600,
                        color: AppSemantic.of(context).textSecondary,
                      ),
                    ),
                  ],
                ),
              );
            },
          );
        },
      ),
    );
  }
}
