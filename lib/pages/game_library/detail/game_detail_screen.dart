import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/game_library/components/game_page_skeletons.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_categories_tab.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_edit_tab.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_header.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_launch_tab.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_moegirl_panel.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_progress_tab.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_stats_tab.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

export 'components/game_detail_utils.dart' show parseSafeGameDetailHttpUri;

/// 游戏详情页：左侧头部与页签内容，右侧约 4/6 宽度展示萌娘百科。
class GameDetailScreen extends BasePage<GameLibraryDetailViewModel> {
  const GameDetailScreen({super.key, required this.gameId});

  final String gameId;

  @override
  State<GameDetailScreen> createState() => _GameDetailScreenState();
}

class _GameDetailScreenState
    extends BasePageState<GameLibraryDetailViewModel, GameDetailScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _tabLabels = <String>['统计', '编辑', '启动', '分类', '进度'];

  late TabController _tabController;
  int _selectedTab = 0;

  final TextEditingController _nameController = TextEditingController();
  final TextEditingController _companyController = TextEditingController();
  final TextEditingController _summaryController = TextEditingController();
  final TextEditingController _ratingController = TextEditingController();
  final TextEditingController _releaseController = TextEditingController();
  final TextEditingController _pathController = TextEditingController();

  final TextEditingController _chapterController = TextEditingController();
  final TextEditingController _routeController = TextEditingController();
  final TextEditingController _noteController = TextEditingController();

  GameStatus _editStatus = GameStatus.notStarted;

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: _tabLabels.length, vsync: this);
    _tabController.addListener(_handleTabChange);
  }

  /// 同步滑动/点击导致的页签变化，只驱动胶囊选中态重建。
  void _handleTabChange() {
    if (!mounted) return;
    if (_tabController.index != _selectedTab) {
      setState(() => _selectedTab = _tabController.index);
    }
  }

  @override
  bool get showAppBar => false;

  @override
  GameLibraryDetailViewModel createViewModel() => GameLibraryDetailViewModel();

  @override
  Future<void> fetchData() => viewModel.load(widget.gameId);

  @override
  Future<void> onPageInit() async {
    await super.onPageInit();
    try {
      Get.find<SidebarController>().closeSidebar();
    } catch (_) {}
    await viewModel.load(widget.gameId);
    final String cover = viewModel.game.value?.coverPath ?? '';
    if (cover.isNotEmpty) {
      getIt<DesktopScreenProvider>().globalBackgroundPath.value = cover;
    }
    _syncEditControllers();
  }

  /// 把详情数据同步到编辑/进度表单控制器。
  void _syncEditControllers() {
    final GameItem? game = viewModel.game.value;
    if (game == null) return;
    _nameController.text = game.name;
    _companyController.text = game.company;
    _summaryController.text = game.summary;
    _ratingController.text = game.rating > 0
        ? game.rating.toStringAsFixed(1)
        : '';
    _releaseController.text = game.releaseDate;
    _pathController.text = game.path;
    _editStatus = game.status;

    final GameProgress? progress = viewModel.progress.value;
    _chapterController.text = progress?.chapter ?? '';
    _routeController.text = progress?.route ?? '';
    _noteController.text = progress?.note ?? '';
  }

  ScreenChromeData _buildChromeData() {
    return ScreenChromeData(
      title: '游戏详情',
      leading: IconButton(
        icon: DrawIcon(StrokeIcons.arrowBack),
        onPressed: () => goBackOrDashboard(context),
      ),
    );
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) => const GameDetailSkeleton();

  @override
  Widget buildContent(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (FocusNode node, KeyEvent event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          goBackOrDashboard(context);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ScreenChrome(
        data: _buildChromeData(),
        child: Obx(() {
          final GameItem? game = viewModel.game.value;
          if (game == null) {
            return const AppLoading(message: '正在加载游戏详情...');
          }
          return LayoutBuilder(
            builder: (BuildContext context, BoxConstraints constraints) {
              final bool wide = constraints.maxWidth >= 1000;
              if (wide) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(
                    AppTheme.metrics.kSpace16,
                    AppTheme.metrics.kSpace12,
                    AppTheme.metrics.kSpace16,
                    AppTheme.metrics.kSpace12,
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: <Widget>[
                      Expanded(
                        flex: 2,
                        child: _buildLeftColumn(game, showMoegirlInline: false),
                      ),
                      SizedBox(width: AppTheme.metrics.kSpace16),
                      Expanded(
                        flex: 4,
                        child: GameDetailMoegirlPanel(
                          viewModel: viewModel,
                          fillHeight: true,
                        ),
                      ),
                    ],
                  ),
                );
              }
              return Padding(
                padding: EdgeInsets.fromLTRB(
                  AppTheme.metrics.kSpace16,
                  AppTheme.metrics.kSpace12,
                  AppTheme.metrics.kSpace16,
                  0,
                ),
                child: _buildLeftColumn(game, showMoegirlInline: true),
              );
            },
          );
        }),
      ),
    );
  }

  /// 左侧主列：头部 + 胶囊页签 + 页签内容。
  Widget _buildLeftColumn(GameItem game, {required bool showMoegirlInline}) {
    final m = AppTheme.metrics;
    final List<AppTabItem> items = _tabLabels
        .map((String label) => AppTabItem(label: label))
        .toList(growable: false);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: <Widget>[
        GameDetailHeader(game: game, viewModel: viewModel),
        SizedBox(height: m.kSpace10),
        Align(
          alignment: Alignment.centerLeft,
          child: AppPillTabBar(
            items: items,
            selectedIndex: _selectedTab,
            onSelected: (int index) {
              setState(() => _selectedTab = index);
              _tabController.animateTo(index);
            },
          ),
        ),
        SizedBox(height: m.kSpace4),
        Expanded(
          child: TabBarView(
            controller: _tabController,
            children: <Widget>[
              GameDetailStatsTab(
                game: game,
                viewModel: viewModel,
                showMoegirlInline: showMoegirlInline,
              ),
              GameDetailEditTab(
                nameController: _nameController,
                companyController: _companyController,
                summaryController: _summaryController,
                ratingController: _ratingController,
                releaseController: _releaseController,
                pathController: _pathController,
                status: _editStatus,
                onStatusChanged: (GameStatus value) =>
                    setState(() => _editStatus = value),
                onSave: _saveEdit,
                onRefreshMetadata: _refreshMetadata,
              ),
              GameDetailLaunchTab(game: game, viewModel: viewModel),
              GameDetailCategoriesTab(viewModel: viewModel),
              GameDetailProgressTab(
                chapterController: _chapterController,
                routeController: _routeController,
                noteController: _noteController,
                onSave: _saveProgress,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 保存编辑表单。
  Future<void> _saveEdit() async {
    final GameItem? game = viewModel.game.value;
    if (game == null) return;
    await viewModel.updateGame(
      game.copyWith(
        name: _nameController.text.trim(),
        company: _companyController.text.trim(),
        summary: _summaryController.text.trim(),
        rating: double.tryParse(_ratingController.text.trim()) ?? game.rating,
        releaseDate: _releaseController.text.trim(),
        path: _pathController.text.trim(),
        status: _editStatus,
      ),
    );
    AppFeedback.success('已保存');
  }

  /// 从网络刷新元数据并回填表单。
  Future<void> _refreshMetadata() async {
    await viewModel.refreshMetadata();
    _syncEditControllers();
    AppFeedback.success('元数据已刷新');
  }

  /// 保存游玩进度。
  Future<void> _saveProgress() async {
    await viewModel.saveProgress(
      chapter: _chapterController.text.trim(),
      route: _routeController.text.trim(),
      note: _noteController.text.trim(),
    );
    AppFeedback.success('进度已保存');
  }

  @override
  void dispose() {
    _tabController.removeListener(_handleTabChange);
    _tabController.dispose();
    // 离开详情页时，等路由反向过渡动画结束后再清除全局背景。
    Future<void>.delayed(AppMotion.emphasis, () {
      getIt<DesktopScreenProvider>().globalBackgroundPath.value = '';
    });
    _nameController.dispose();
    _companyController.dispose();
    _summaryController.dispose();
    _ratingController.dispose();
    _releaseController.dispose();
    _pathController.dispose();
    _chapterController.dispose();
    _routeController.dispose();
    _noteController.dispose();
    super.dispose();
  }
}
