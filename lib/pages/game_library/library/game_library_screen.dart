import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/game_library/categories/game_categories_tab.dart';
import 'package:slime_works/pages/game_library/home/game_hub_tab.dart';
import 'package:slime_works/pages/game_library/library/game_library_dialogs.dart';
import 'package:slime_works/pages/game_library/library/game_library_filter_bar.dart';
import 'package:slime_works/pages/game_library/library/game_library_states.dart';
import 'package:slime_works/pages/game_library/library/game_library_tab.dart';
import 'package:slime_works/pages/game_library/models/game_library_tab.dart';
import 'package:slime_works/pages/game_library/stats/game_stats_tab.dart';
import 'package:slime_works/pages/settings/components/game_settings_tab.dart';
import 'package:slime_works/view_models/game_library/game_library_categories_viewmodel.dart';
import 'package:slime_works/view_models/game_library/game_library_home_viewmodel.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';
import 'package:slime_works/view_models/game_library/game_library_stats_viewmodel.dart';

/// 统一游戏页：概览 / 游戏库 / 分类 / 统计 / 设置 五个页签。
class GameLibraryScreen extends BasePage<GameLibraryViewModel> {
  const GameLibraryScreen({
    super.key,
    this.initialTab = GameLibraryTab.library,
  });

  final GameLibraryTab initialTab;

  @override
  State<GameLibraryScreen> createState() => _GameLibraryScreenState();
}

class _GameLibraryScreenState extends BasePageState<GameLibraryViewModel, GameLibraryScreen> {
  late final GameLibraryHomeViewModel _homeVm;
  late final GameLibraryCategoriesViewModel _catVm;
  late final GameLibraryStatsViewModel _statsVm;
  late int _selectedIndex;

  GameLibraryTab get _currentTab => GameLibraryTab.values[_selectedIndex];

  @override
  void initState() {
    super.initState();
    _selectedIndex = widget.initialTab.index;
    _homeVm = GameLibraryHomeViewModel();
    _catVm = GameLibraryCategoriesViewModel();
    _statsVm = GameLibraryStatsViewModel();
  }

  @override
  bool get showAppBar => false;

  @override
  String get pageStateKey => 'game_library';

  @override
  Map<String, Object?> exportPageState() => viewModel.exportPageState();

  @override
  void restorePageState(Map<String, Object?> filters) => viewModel.restorePageState(filters);

  @override
  GameLibraryViewModel createViewModel() => GameLibraryViewModel();

  @override
  Future<void> fetchData() => viewModel.refresh();

  @override
  Future<void> onPageInit() async {
    await viewModel.onInitAsync();
    // 其余页签按需异步加载，不阻塞游戏库列表首屏。
    unawaited(_homeVm.onInitAsync().catchError((Object _) {}));
    unawaited(_catVm.onInitAsync().catchError((Object _) {}));
    unawaited(_statsVm.onInitAsync().catchError((Object _) {}));
  }

  @override
  void dispose() {
    _homeVm.onClose();
    _catVm.onClose();
    _statsVm.onClose();
    super.dispose();
  }

  @override
  Widget buildLoadingSkeleton(BuildContext context) {
    return ScreenChrome(
      data: const ScreenChromeData(title: '游戏库'),
      child: const GameLibraryGridSkeleton(),
    );
  }

  /// 切换页签并刷新顶部操作区。
  void _selectTab(int index) {
    if (index == _selectedIndex) return;
    setState(() => _selectedIndex = index);
  }

  /// 按当前页签生成顶部标题、操作按钮与工具栏。
  ScreenChromeData _buildChromeData(BuildContext context) {
    final m = AppTheme.metrics;
    final List<Widget> actions = <Widget>[];
    Widget? toolbar;
    double? toolbarHeight;

    switch (_currentTab) {
      case GameLibraryTab.overview:
        break;
      case GameLibraryTab.library:
        actions.addAll(<Widget>[
          OutlinedButton.icon(
            onPressed: () => batchImportGames(context, viewModel),
            icon: DrawIcon(StrokeIcons.driveFolderUpload),
            label: const Text('批量导入'),
          ),
          FilledButton.icon(
            onPressed: () => showGameAddDialog(context, viewModel),
            icon: DrawIcon(StrokeIcons.add),
            label: const Text('添加游戏'),
          ),
        ]);
        toolbar = GameLibraryFilterBar(viewModel: viewModel);
        toolbarHeight = m.kSpace32;
        break;
      case GameLibraryTab.categories:
        actions.add(
          FilledButton.icon(
            onPressed: () => showCategoryCreateDialog(context, _catVm),
            icon: DrawIcon(StrokeIcons.createNewFolder),
            label: const Text('新增分类'),
          ),
        );
        toolbar = SizedBox(
          width: scaleW(280),
          child: AppTextField(
            key: const ValueKey('game-category-search'),
            decoration: const InputDecoration(
              hintText: '搜索分类',
              prefixIcon: DrawIcon(StrokeIcons.search),
              isDense: true,
            ),
            onChanged: (String value) => _catVm.searchQuery.value = value,
          ),
        );
        toolbarHeight = m.kSpace32;
        break;
      case GameLibraryTab.stats:
        actions.add(
          FilledButton.icon(
            onPressed: () => pickStatsRange(context, _statsVm),
            icon: DrawIcon(StrokeIcons.dateRange),
            label: const Text('选择区间'),
          ),
        );
        break;
      case GameLibraryTab.settings:
        break;
    }

    return ScreenChromeData(
      title: '游戏库',
      actions: actions,
      toolbar: toolbar,
      toolbarHeight: toolbarHeight,
    );
  }

  @override
  Widget buildContent(BuildContext context) {
    final m = AppTheme.metrics;
    final List<AppTabItem> items = GameLibraryTab.values
        .map((GameLibraryTab tab) => AppTabItem(label: tab.label, icon: tab.icon))
        .toList(growable: false);

    return ScreenChrome(
      data: _buildChromeData(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace12,
              m.kSpace16,
              m.kSpace4,
            ),
            child: Align(
              alignment: Alignment.centerLeft,
              child: AppPillTabBar(
                items: items,
                selectedIndex: _selectedIndex,
                onSelected: _selectTab,
              ),
            ),
          ),
          Expanded(
            child: IndexedStack(
              index: _selectedIndex,
              children: <Widget>[
                GameHubTab(
                  viewModel: _homeVm,
                  onBrowseLibrary: () => _selectTab(GameLibraryTab.library.index),
                  onOpenCategories: () => _selectTab(GameLibraryTab.categories.index),
                  onOpenStats: () => _selectTab(GameLibraryTab.stats.index),
                  onOpenSettings: () => _selectTab(GameLibraryTab.settings.index),
                ),
                GameLibraryListTab(viewModel: viewModel),
                GameCategoriesTab(viewModel: _catVm),
                GameStatsTab(viewModel: _statsVm),
                const GameSettingsTab(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
