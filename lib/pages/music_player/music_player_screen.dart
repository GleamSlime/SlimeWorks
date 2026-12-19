import 'package:desktop_drop/desktop_drop.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_head.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;
import 'package:slime_works/pages/music_player/components/bottom_player_bar.dart';
import 'package:slime_works/pages/music_player/components/immersive_player_screen.dart';
import 'package:slime_works/pages/music_player/components/music_folder_header.dart';
import 'package:slime_works/pages/music_player/components/music_library_states.dart';
import 'package:slime_works/pages/music_player/components/music_list_item.dart';
import 'package:slime_works/pages/music_player/components/music_player_dialogs.dart';
import 'package:slime_works/pages/music_player/components/playlist_sidebar.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 播放队列里「当前曲目」的 id；下标越界或无选中返回 null。
///
/// 抽成顶层纯函数是因为这是列表高亮的唯一判据，而 [MusicPlayerViewModel]
/// 的字段初始化会构造 media_kit 的 Player（测试环境里必抛），VM 实例没法在
/// 单测里造出来——判据本身必须可独立验证。
String? currentMusicItemId(int index, List<music_api.MusicItem> items) {
  if (index < 0 || index >= items.length) return null;
  return items[index].id;
}

class MusicPlayerScreen extends BasePage<MusicPlayerViewModel> {
  const MusicPlayerScreen({super.key});

  @override
  State<MusicPlayerScreen> createState() => _MusicPlayerScreenState();
}

class _MusicPlayerScreenState extends BasePageState<MusicPlayerViewModel, MusicPlayerScreen> {
  bool _isDraggingFiles = false;

  // 已经注册过就复用，避免每次进页面都多造一份播放队列与监听
  late final MusicPlayerViewModel _persistentViewModel = Get.isRegistered<MusicPlayerViewModel>()
      ? Get.find<MusicPlayerViewModel>()
      : Get.put(MusicPlayerViewModel(), permanent: true);

  bool get _isMobileShell =>
      PlatformUtil.isMobile || getIt<DesktopScreenProvider>().isMobile.value;

  @override
  MusicPlayerViewModel createViewModel() => _persistentViewModel;

  @override
  Future<void> fetchData() => viewModel.refreshPlaylistView();

  @override
  Widget buildContent(BuildContext context) {
    final isMobile = _isMobileShell;

    return ScreenChrome(
      data: _buildScreenChromeData(context, isMobile),
      child: Obx(() {
        // 沉浸式播放模式（全屏唱片机，覆盖整个页面）
        if (viewModel.isImmersiveMode.value) {
          return ImmersivePlayerScreen(viewModel: viewModel);
        }

        // 桌面端：业务内菜单挂到左侧外壳，主区单面板 + 底部悬浮播放条
        if (!isMobile) {
          return DropTarget(
            onDragEntered: (_) => setState(() => _isDraggingFiles = true),
            onDragExited: (_) => setState(() => _isDraggingFiles = false),
            onDragDone: (detail) {
              setState(() => _isDraggingFiles = false);
              viewModel.importDroppedPaths(detail.files.map((f) => f.path).toList());
            },
            child: Stack(
              children: [
                Column(
                  children: [
                    Expanded(child: _buildContentPanel(context)),
                    BottomPlayerBar(
                      viewModel: viewModel,
                      onTapExpand: viewModel.enterImmersiveMode,
                      onShowPlaylists: _showPlaylistPanel,
                    ),
                  ],
                ),
                if (_isDraggingFiles)
                  Positioned.fill(child: IgnorePointer(child: const MusicDragOverlay())),
              ],
            ),
          );
        }

        // 移动端：单栏面板 + 底部播放条，播放列表通过底部面板访问
        return Column(
          children: [
            Expanded(child: _buildContentPanel(context)),
            BottomPlayerBar(
              viewModel: viewModel,
              onTapExpand: viewModel.enterImmersiveMode,
              onShowPlaylists: _showPlaylistPanel,
            ),
          ],
        );
      }),
    );
  }

  /// 构建 ScreenChromeData（顶栏工具 + 桌面端业务内菜单注入）。
  ScreenChromeData _buildScreenChromeData(BuildContext context, bool isMobile) {
    final toolbar = _MusicPlayerToolbar(
      onFavorites: () => showFavoritesSheet(context, viewModel),
      onRecentPlayed: () => showRecentPlayedSheet(context, viewModel),
      onEqPanel: () => showEqBottomSheet(context),
    );

    return ScreenChromeData(
      title: '音乐播放器',
      toolbarHeight: AppTheme.metrics.kSpace32,
      toolbar: toolbar,
      // 桌面端由左侧导航承载业务内菜单；移动端没有常驻左栏，改用底部面板。
      businessSidebar: isMobile ? null : PlaylistSidebar(viewModel: viewModel),
      businessSidebarTitle: '播放列表',
      businessSidebarIcon: StrokeIcons.queueMusic,
    );
  }

  /// 主内容面板：统一圆角玻璃容器，内部承载头部、导入状态与歌曲列表。
  Widget _buildContentPanel(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace8,
        m.kSpace16,
        m.kSpace8,
      ),
      child: Container(
        key: const ValueKey('music-main-panel'),
        decoration: AppCard.glassDecoration(
          context,
          borderRadius: m.radiusPanel,
        ),
        clipBehavior: Clip.antiAlias,
        child: _buildMainContent(context),
      ),
    );
  }

  /// 主内容区域：文件夹信息卡片 + 歌曲列表。
  Widget _buildMainContent(BuildContext context) {
    return Column(
      children: [
        _buildFolderInfoCard(context),
        AnimatedSize(
          duration: AppMotion.slow,
          curve: AppMotion.decelerate,
          alignment: Alignment.topCenter,
          child: MusicImportStatus(viewModel: viewModel),
        ),
        Expanded(child: _buildSongList(context)),
      ],
    );
  }

  /// 文件夹信息卡片（优先当前播放列表，否则当前目录）。
  Widget _buildFolderInfoCard(BuildContext context) {
    return Obx(() {
      final playlistId = viewModel.currentPlaylistId.value;
      final playlists = viewModel.playlists;
      final currentPlaylist = playlists.firstWhereOrNull((p) => p.id == playlistId);
      final folderId = viewModel.currentFolderId.value;
      final folders = viewModel.folders;
      final currentFolder = folders.firstWhereOrNull((f) => f.id == folderId);

      final name = currentPlaylist?.name ?? currentFolder?.name ?? '全部音乐';
      final coverPath =
          currentPlaylist?.coverPath ??
          currentFolder?.coverPath ??
          viewModel.currentItems
              .firstWhereOrNull((i) => i.coverPath != null && i.coverPath!.isNotEmpty)
              ?.coverPath;
      final songCount = currentPlaylist?.itemCount.toInt() ?? viewModel.currentItems.length;
      final playCount = currentFolder?.playCount ?? 0;
      final author = currentFolder?.author;
      final tags = currentFolder?.tags;
      final createdAt = currentPlaylist != null
          ? currentPlaylist.createdAt
          : currentFolder?.createdAt;

      return AnimatedSwitcher(
        duration: AppMotion.base,
        switchInCurve: AppMotion.decelerate,
        switchOutCurve: AppMotion.accelerate,
        transitionBuilder: (child, animation) => FadeTransition(
          opacity: animation,
          child: SlideTransition(
            position: Tween<Offset>(
              begin: const Offset(0, -0.04),
              end: Offset.zero,
            ).animate(animation),
            child: child,
          ),
        ),
        child: MusicFolderHeader(
          key: ValueKey('music-folder-header-$name'),
          name: name,
          coverPath: coverPath,
          songCount: songCount,
          playCount: playCount,
          author: author,
          tags: tags,
          createdAt: createdAt,
          onPlayAll: songCount > 0 ? () => viewModel.playItem(0) : null,
          onImportFiles: viewModel.pickAndImportFiles,
          onImportFolder: viewModel.pickAndImportFolder,
          onImportAsmr: () => showAsmrImportDialog(context, viewModel),
          onSettings: () => showPlaylistSettings(context, viewModel),
        ),
      );
    });
  }

  /// 歌曲列表：搜索栏常驻，加载/错误/空态与歌曲行共用同一面板宽度。
  Widget _buildSongList(BuildContext context) {
    final items = viewModel.filteredItems;
    final m = AppTheme.metrics;

    return Column(
      children: [
        Padding(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace8),
          child: Row(
            children: [
              Expanded(
                child: AppTextField(
                  onChanged: (v) => viewModel.searchQuery.value = v,
                  decoration: const InputDecoration(
                    hintText: '搜索歌曲...',
                    prefixIcon: DrawIcon(StrokeIcons.search),
                  ),
                ),
              ),
              SizedBox(width: m.kSpace8),
              ToolIconButton(
                icon: StrokeIcons.fileOpen,
                tooltip: '导入文件',
                onPressed: viewModel.pickAndImportFiles,
              ),
              ToolIconButton(
                icon: StrokeIcons.folderOpen,
                tooltip: '导入文件夹',
                onPressed: viewModel.pickAndImportFolder,
              ),
              ToolIconButton(
                icon: StrokeIcons.link,
                tooltip: 'ASMR链接导入',
                onPressed: () => showAsmrImportDialog(context, viewModel),
              ),
              ToolIconButton(
                icon: StrokeIcons.add,
                tooltip: '新建播放列表',
                onPressed: () => showCreatePlaylistDialog(context, viewModel),
              ),
              if (_isMobileShell) ...[
                SizedBox(width: m.kSpace4),
                ToolIconButton(
                  key: const ValueKey('music-open-playlists'),
                  icon: StrokeIcons.queueMusic,
                  tooltip: '播放列表',
                  onPressed: _showPlaylistSheet,
                ),
              ],
            ],
          ),
        ),
        Expanded(
          child: Obx(() {
            final error = viewModel.playlistError.value ?? viewModel.playlistsError.value;
            final isDifferentPlaylist =
                viewModel.loadedPlaylistId.value != viewModel.currentPlaylistId.value;
            if (viewModel.isInitialPlaylistLoading ||
                (items.isEmpty &&
                    viewModel.currentPlaylistId.value == null &&
                    viewModel.isPlaylistsLoading.value)) {
              return const MusicListSkeleton();
            }
            if (error != null && (items.isEmpty || isDifferentPlaylist)) {
              return AppPullRefresh(
                onRefresh: viewModel.refreshPlaylistView,
                child: RefreshableEmptyView(
                  onRefresh: viewModel.refreshPlaylistView,
                  child: AsyncErrorView(error: error, onRetry: viewModel.refreshPlaylistView),
                ),
              );
            }
            return Column(
              children: [
                if (error != null) MusicRefreshErrorBanner(onRetry: viewModel.refreshPlaylistView),
                Expanded(
                  child: AppPullRefresh(
                    onRefresh: viewModel.refreshPlaylistView,
                    child: items.isEmpty
                        ? RefreshableEmptyView(
                            onRefresh: viewModel.refreshPlaylistView,
                            child: MusicSongsEmpty(
                              searching: viewModel.searchQuery.value.trim().isNotEmpty,
                              onPickFiles: viewModel.pickAndImportFiles,
                              onPickFolder: viewModel.pickAndImportFolder,
                              onImportAsmr: () => showAsmrImportDialog(context, viewModel),
                            ),
                          )
                        : ListView.builder(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
                            itemCount: items.length,
                            itemBuilder: (context, index) {
                              final item = items[index];
                              // 每行自带订阅窗口：itemBuilder 在布局阶段回调，
                              // 必须在这里直接读 Rx 才能随切歌更新行样式。
                              return Obx(() {
                                final currentId = _currentItemId(viewModel);
                                final isCurrent = currentId != null && currentId == item.id;
                                return MusicListItem(
                                  item: item,
                                  isCurrent: isCurrent,
                                  isPlaying: isCurrent && viewModel.isPlaying.value,
                                  onTap: () {
                                    final idx = viewModel.currentItems.indexWhere(
                                      (i) => i.id == item.id,
                                    );
                                    if (idx >= 0) viewModel.playItem(idx);
                                  },
                                  onFavoriteTap: () => viewModel.toggleFavorite(item.id),
                                  onDeleteTap: () => viewModel.deleteMusicItem(item.id),
                                  onTranscribeTap: () => viewModel.transcribeItem(item),
                                  onRevealTap: () => viewModel.revealInFileManager(item.filePath),
                                );
                              });
                            },
                          ),
                  ),
                ),
              ],
            );
          }),
        ),
      ],
    );
  }

  /// 当前播放曲目的 id（无选中返回 null）。
  String? _currentItemId(MusicPlayerViewModel vm) =>
      currentMusicItemId(vm.currentIndex.value, vm.currentItems);

  /// 底部播放条「播放列表」入口：桌面端切到业务内菜单，移动端打开列表面板。
  void _showPlaylistPanel() {
    if (_isMobileShell) {
      _showPlaylistSheet();
      return;
    }
    if (!Get.isRegistered<SidebarController>()) return;
    Get.find<SidebarController>().revealBusinessMenu();
  }

  /// 移动端播放列表面板，复用同一套播放列表/目录/路径映射交互。
  void _showPlaylistSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => SizedBox(
        height: MediaQuery.sizeOf(ctx).height * 0.72,
        child: PlaylistSidebar(
          viewModel: viewModel,
          onNavigate: () => Navigator.of(ctx).maybePop(),
        ),
      ),
    );
  }
}

/// 音乐播放器顶部工具栏（收藏、最近播放、均衡器）。
class _MusicPlayerToolbar extends StatelessWidget {
  final VoidCallback onFavorites;
  final VoidCallback onRecentPlayed;
  final VoidCallback onEqPanel;

  const _MusicPlayerToolbar({
    required this.onFavorites,
    required this.onRecentPlayed,
    required this.onEqPanel,
  });

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Row(
      children: [
        DesktopHeadToolsButton(
          icon: DrawIcon(StrokeIcons.favorite, size: m.iconSize16),
          size: m.iconSize32,
          onTap: onFavorites,
        ),
        DesktopHeadToolsButton(
          icon: DrawIcon(StrokeIcons.history, size: m.iconSize16),
          size: m.iconSize32,
          onTap: onRecentPlayed,
        ),
        DesktopHeadToolsButton(
          icon: DrawIcon(StrokeIcons.equalizer, size: m.iconSize16),
          size: m.iconSize32,
          onTap: onEqPanel,
        ),
      ],
    );
  }
}
