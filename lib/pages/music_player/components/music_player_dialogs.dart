import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/music_player/components/eq_panel.dart';
import 'package:slime_works/pages/music_player/components/music_player_settings_sheet.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';

/// 播放列表/文件夹设置面板。
void showPlaylistSettings(BuildContext context, MusicPlayerViewModel viewModel) {
  showMusicPlayerSettingsSheet(
    context,
    viewModel,
    onRename: () => showRenamePlaylistDialog(context, viewModel),
  );
}

/// 重命名当前播放列表弹窗。
void showRenamePlaylistDialog(BuildContext context, MusicPlayerViewModel viewModel) {
  final playlistId = viewModel.currentPlaylistId.value;
  if (playlistId == null) return;
  final playlist = viewModel.playlists.firstWhereOrNull((p) => p.id == playlistId);
  final nameController = TextEditingController(text: playlist?.name ?? '');
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('重命名'),
      content: AppTextField(
        controller: nameController,
        decoration: const InputDecoration(hintText: '名称'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        ElevatedButton(
          onPressed: () {
            final name = nameController.text.trim();
            if (name.isNotEmpty) viewModel.renamePlaylist(playlistId, name);
            Navigator.of(ctx).pop();
          },
          child: const Text('确定'),
        ),
      ],
    ),
  ).whenComplete(nameController.dispose);
}

/// 新建播放列表弹窗。
void showCreatePlaylistDialog(BuildContext context, MusicPlayerViewModel viewModel) {
  final nameController = TextEditingController(text: '新播放列表');
  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('新建播放列表'),
      content: AppTextField(
        controller: nameController,
        decoration: const InputDecoration(hintText: '播放列表名称'),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        ElevatedButton(
          onPressed: () {
            final name = nameController.text.trim();
            if (name.isNotEmpty) viewModel.createPlaylist(name);
            Navigator.of(ctx).pop();
          },
          child: const Text('创建'),
        ),
      ],
    ),
  ).whenComplete(nameController.dispose);
}

/// ASMR 链接导入对话框，可选择本地下载或远程流。
void showAsmrImportDialog(BuildContext context, MusicPlayerViewModel viewModel) {
  final urlController = TextEditingController();
  var downloadLocal = true;
  var remoteStream = false;
  var mp3 = true;
  var wav = false;

  void submit() {
    final url = urlController.text.trim();
    if (url.isEmpty) return;
    final formats = <String>{if (mp3) 'mp3', if (wav) 'wav'};
    Navigator.of(context).pop();
    viewModel.importAsmrLink(
      url,
      downloadLocal: downloadLocal,
      remoteStream: remoteStream,
      formats: formats,
    );
  }

  showDialog(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('ASMR 链接导入'),
      content: StatefulBuilder(
        builder: (ctx, setState) {
          final m = AppTheme.metrics;
          return SizedBox(
            width: scaleW(420),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '自动抓取作品信息：可下载到本地「下载/asmr」目录并导入，或直接导入远程流地址。',
                  style: AppTextStyles.caption(ctx),
                ),
                SizedBox(height: m.kSpace12),
                AppTextField(
                  controller: urlController,
                  decoration: const InputDecoration(
                    labelText: 'ASMR 链接',
                    hintText: 'https://asmr.one/work/RJ01292783',
                  ),
                  onSubmitted: (_) => submit(),
                ),
                SizedBox(height: m.kSpace8),
                CheckboxListTile(
                  value: downloadLocal,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('下载到本地'),
                  subtitle: const Text('音频保存到「下载/asmr」并扫描入库'),
                  onChanged: (v) => setState(() {
                    downloadLocal = v ?? false;
                    if (downloadLocal) remoteStream = false;
                  }),
                ),
                CheckboxListTile(
                  value: remoteStream,
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  title: const Text('远程流地址'),
                  subtitle: const Text('仅导入可在线播放的流地址，不下载文件'),
                  onChanged: (v) => setState(() {
                    remoteStream = v ?? false;
                    if (remoteStream) downloadLocal = false;
                  }),
                ),
                if (downloadLocal) ...[
                  AppDivider(spacing: m.kSpace16),
                  Text('下载格式', style: AppTextStyles.caption(ctx)),
                  Row(
                    children: [
                      Checkbox(value: mp3, onChanged: (v) => setState(() => mp3 = v ?? false)),
                      const Text('mp3'),
                      SizedBox(width: m.kSpace16),
                      Checkbox(value: wav, onChanged: (v) => setState(() => wav = v ?? false)),
                      const Text('wav'),
                    ],
                  ),
                ],
              ],
            ),
          );
        },
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('取消')),
        ElevatedButton.icon(
          onPressed: submit,
          icon: DrawIcon(StrokeIcons.link, size: AppTheme.metrics.iconSize18),
          label: const Text('导入'),
        ),
      ],
    ),
  ).whenComplete(urlController.dispose);
}

/// 均衡器底部面板。
void showEqBottomSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    showDragHandle: true,
    builder: (_) => const EqPanel(),
  );
}

/// 显示收藏列表抽屉。
Future<void> showFavoritesSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel,
) async {
  await viewModel.loadFavorites();
  if (!context.mounted) return;
  _showTrackSheet(
    context: context,
    title: '收藏',
    icon: StrokeIcons.favorite,
    emptyTitle: '暂无收藏',
    items: () => viewModel.favoriteItems,
    tileBuilder: (ctx, item) => _TrackTile(
      title: item.title,
      artist: item.artist,
      onTap: () {
        Navigator.pop(ctx);
        final idx = viewModel.currentItems.indexWhere((i) => i.id == item.id);
        if (idx >= 0) {
          viewModel.playItem(idx);
        } else {
          viewModel.currentItems.value = [item];
          viewModel.playItem(0);
        }
      },
    ),
  );
}

/// 显示最近播放抽屉。
Future<void> showRecentPlayedSheet(
  BuildContext context,
  MusicPlayerViewModel viewModel,
) async {
  await viewModel.loadRecentPlayed();
  if (!context.mounted) return;
  _showTrackSheet(
    context: context,
    title: '最近播放',
    icon: StrokeIcons.history,
    emptyTitle: '暂无播放记录',
    items: () => viewModel.recentRecords,
    tileBuilder: (ctx, record) {
      final musicItem = viewModel.currentItems.firstWhereOrNull((i) => i.id == record.musicId);
      return _TrackTile(
        title: musicItem?.title ?? '未知歌曲',
        artist: musicItem?.artist,
        onTap: () {
          Navigator.pop(ctx);
          final idx = viewModel.currentItems.indexWhere((i) => i.id == record.musicId);
          if (idx >= 0) viewModel.playItem(idx);
        },
      );
    },
  );
}

/// 收藏 / 最近播放共用的底部抽屉，只保留标题、图标、数据源与行内容差异。
void _showTrackSheet<T>({
  required BuildContext context,
  required String title,
  required StrokeIcon icon,
  required String emptyTitle,
  required List<T> Function() items,
  required Widget Function(BuildContext context, T item) tileBuilder,
}) {
  showModalBottomSheet(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: 0.6,
      minChildSize: 0.3,
      maxChildSize: 0.8,
      expand: false,
      builder: (_, scrollController) => Obx(() {
        final list = items();
        final m = AppTheme.metrics;
        return Column(
          children: [
            Padding(
              padding: EdgeInsets.all(m.kSpace16),
              child: Row(
                children: [
                  DrawIcon(icon, size: m.iconSize18, color: AppSemantic.of(ctx).accent),
                  SizedBox(width: m.kSpace8),
                  Text(title, style: AppTextStyles.sectionTitle(ctx)),
                  const Spacer(),
                  Text('${list.length} 首', style: AppTextStyles.caption(ctx)),
                ],
              ),
            ),
            const AppDivider(),
            Expanded(
              child: list.isEmpty
                  ? EmptyState(icon: icon, title: emptyTitle, compact: true)
                  : ListView.builder(
                      controller: scrollController,
                      itemCount: list.length,
                      itemBuilder: (_, index) => tileBuilder(ctx, list[index]),
                    ),
            ),
          ],
        );
      }),
    ),
  );
}

/// 抽屉里的歌曲行。
class _TrackTile extends StatelessWidget {
  const _TrackTile({required this.title, this.artist, this.onTap});

  final String title;
  final String? artist;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ListTile(
      dense: true,
      onTap: onTap,
      leading: DrawIcon(StrokeIcons.musicNote, size: m.iconSize20, color: s.textTertiary),
      title: Text(
        title,
        style: AppTextStyles.rowTitle(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        artist ?? '未知艺术家',
        style: AppTextStyles.caption(context),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
    );
  }
}
