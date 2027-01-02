import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/clipboard_favorites.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/display_format.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/view_models/clipboard/clipboard_history_viewmodel.dart';

/// 剪切板历史页：展示当前节点的加密历史元数据（含删除墓碑），
/// 对未删除条目提供内存内解密预览（文本 / 图片），支持单条删除与清空。
///
/// 本页为自包含页面：从「设置 → 其他设置 → 输入法」用 `Navigator.push` 打开，
/// 未新增顶级 TypedGoRoute，也不加入 `kRemoteUnsupportedPathPrefixes`（本机/远程均可用）。
class ClipboardHistoryScreen extends BasePage<ClipboardHistoryViewModel> {
  const ClipboardHistoryScreen({super.key, this.service});

  /// 测试可注入替代实现；为空时取 GetIt 中的 [ClipboardService]。
  final ClipboardService? service;

  @override
  State<ClipboardHistoryScreen> createState() => _ClipboardHistoryScreenState();
}

class _ClipboardHistoryScreenState
    extends BasePageState<ClipboardHistoryViewModel, ClipboardHistoryScreen> {
  @override
  String? get title => '剪切板历史';

  @override
  bool get showAppBar => false;

  /// 本页不做网络状态监听与自动重连，手动刷新即可。
  @override
  bool get enableNetworkMonitoring => false;

  /// 列表加载失败在页面内展示错误与重试入口，不整页替换。
  @override
  bool get showErrorPageOnInitFailed => false;

  ClipboardService get _service => widget.service ?? getIt<ClipboardService>();

  final TextEditingController _searchController = TextEditingController();
  String _query = '';
  ClipboardFavorites _favorites = ClipboardFavorites.empty;
  bool _showFavoritesOnly = false;

  @override
  void initState() {
    super.initState();
    _loadFavorites();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _loadFavorites() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final loaded = ClipboardFavorites.decode(
        prefs.getString(ClipboardFavorites.prefsKey),
      );
      if (!mounted) return;
      setState(() => _favorites = loaded);
    } catch (_) {
      // 本地偏好不可用（测试/首次启动）时退回空收藏集合。
    }
  }

  Future<void> _toggleFavorite(String itemId) async {
    final next = _favorites.toggle(itemId);
    setState(() => _favorites = next);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(ClipboardFavorites.prefsKey, next.encode());
    } catch (_) {
      // 持久化失败仅影响下次启动，不阻塞当前收藏切换。
    }
  }

  List<ClipboardEntry> _visibleEntries() {
    return ClipboardSearch.filter(
      entries: viewModel.entries,
      query: _query,
      favoriteIds: _favorites.ids,
      favoritesOnly: _showFavoritesOnly,
      decryptedTextOf: (id) =>
          viewModel.previews[id]?.isText == true ? viewModel.previews[id]?.text : null,
    );
  }

  @override
  ClipboardHistoryViewModel createViewModel() =>
      ClipboardHistoryViewModel(service: _service);

  @override
  Widget buildLoadingSkeleton(BuildContext context) =>
      const Center(child: CircularProgressIndicator());

  @override
  Widget buildContent(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      // 统一页面骨架：通过 Navigator.push 打开时由前置返回按钮触发 maybePop。
      data: ScreenChromeData(
        title: '剪切板历史',
        leading: IconButton(
          tooltip: '返回',
          icon: const DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth > scaleW(760);
          final horizontal = wide ? m.kSpace24 : m.kSpace12;
          return Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: scaleW(960)),
              child: RefreshIndicator(
                onRefresh: viewModel.load,
                child: Obx(
                  () => ListView(
                    physics: const AlwaysScrollableScrollPhysics(),
                    padding: EdgeInsets.fromLTRB(
                      horizontal,
                      m.kSpace16,
                      horizontal,
                      m.kSpace32,
                    ),
                    children: [
                      _buildOverview(context),
                      if (viewModel.loadError.value != null) ...[
                        SizedBox(height: m.kSpace12),
                        _buildErrorCard(context, viewModel.loadError.value!),
                      ],
                      SizedBox(height: m.kSpace12),
                      _buildSearchBar(context),
                      SizedBox(height: m.kSpace12),
                      ..._buildHistorySlivers(context),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final activeCount = viewModel.entries
        .where((entry) => !entry.deleted)
        .length;
    final favoriteCount = _favorites.ids.length;
    return AppCard(
      hoverable: false,
      fullWidth: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('clipboard-search-field'),
                  controller: _searchController,
                  onChanged: (value) => setState(() => _query = value),
                  decoration: InputDecoration(
                    hintText: '搜索历史（ID / 设备 / 类型 / 已解密文本）',
                    prefixIcon: Padding(
                      padding: EdgeInsets.all(m.kSpace10),
                      child: DrawIcon(
                        StrokeIcons.search,
                        size: m.iconSize16,
                        color: s.textTertiary,
                      ),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(width: m.kSpace8),
              AnimatedButton(
                key: const ValueKey('clipboard-favorites-filter'),
                label: _showFavoritesOnly
                    ? '仅收藏 · 开（$favoriteCount）'
                    : '仅收藏（$favoriteCount）',
                icon: _showFavoritesOnly
                    ? StrokeIcons.star
                    : StrokeIcons.starBorder,
                variant: _showFavoritesOnly
                    ? AnimatedButtonVariant.primary
                    : AnimatedButtonVariant.secondary,
                onTap: () =>
                    setState(() => _showFavoritesOnly = !_showFavoritesOnly),
              ),
            ],
          ),
          SizedBox(height: m.kSpace6),
          Text(
            '共 $activeCount 条可用${_query.trim().isEmpty ? '' : ' · 当前筛选 ${_visibleEntries().length} 条'}'
            '${favoriteCount > 0 ? ' · 本地收藏 $favoriteCount 条' : ''}（收藏仅保存在本机，不同步到节点）',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildHistorySlivers(BuildContext context) {
    final entries = viewModel.entries;
    if (entries.isEmpty && viewModel.loadError.value == null) {
      return [
        EmptyState(
          title: '暂无剪切板历史',
          description: '在任意设备复制文本或图片并完成同步后，会出现在这里。',
          icon: StrokeIcons.contentCopy,
          action: AnimatedButton(
            label: '刷新',
            icon: StrokeIcons.refresh,
            variant: AnimatedButtonVariant.secondary,
            onTap: viewModel.load,
          ),
        ),
      ];
    }
    final visible = _visibleEntries();
    if (visible.isEmpty) {
      final filtering = _query.trim().isNotEmpty || _showFavoritesOnly;
      return [
        EmptyState(
          title: _favorites.ids.isEmpty && _showFavoritesOnly
              ? '还没有收藏的剪切板条目'
              : '没有匹配的剪切板条目',
          description: filtering
              ? '调整关键词或关闭「仅收藏」筛选；已解密过的条目可按明文内容搜索。'
              : '在任意设备复制文本或图片并完成同步后，会出现在这里。',
          icon: StrokeIcons.search,
          action: AnimatedButton(
            label: '清除筛选',
            icon: StrokeIcons.refresh,
            variant: AnimatedButtonVariant.secondary,
            onTap: () {
              _searchController.clear();
              setState(() {
                _query = '';
                _showFavoritesOnly = false;
              });
            },
          ),
        ),
      ];
    }
    return [for (final entry in visible) _buildEntryCard(context, entry)];
  }

  Widget _buildOverview(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final entries = viewModel.entries;
    final deletedCount = entries.where((entry) => entry.deleted).length;
    final activeCount = entries.length - deletedCount;
    final config = viewModel.config.value;
    final canClear = activeCount > 0;
    return AppCard(
      hoverable: false,
      fullWidth: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: m.kSpace32,
                height: m.kSpace32,
                decoration: BoxDecoration(
                  color: s.accentContainer,
                  borderRadius: m.radius8,
                ),
                child: DrawIcon(
                  StrokeIcons.contentCopy,
                  size: m.iconSize16,
                  color: s.accent,
                ),
              ),
              SizedBox(width: m.kSpace10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '同步概览',
                      style: AppTextStyles.cardTitle(context),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    SizedBox(height: m.kSpace2),
                    Text(
                      '当前节点：${_service.currentNodeLabel} · 可用 $activeCount 条'
                      '${deletedCount > 0 ? ' · 已删除墓碑 $deletedCount 条' : ''}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                        height: 1.6,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(width: m.kSpace8),
              Wrap(
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AnimatedButton(
                    label: '刷新',
                    icon: StrokeIcons.refresh,
                    variant: AnimatedButtonVariant.secondary,
                    loading: viewModel.refreshing.value,
                    onTap: viewModel.load,
                  ),
                  AnimatedButton(
                    label: '同步当前剪切板',
                    icon: StrokeIcons.cloudSync,
                    variant: AnimatedButtonVariant.secondary,
                    loading: viewModel.syncingCurrent.value,
                    onTap: viewModel.syncingCurrent.value
                        ? null
                        : _syncCurrentClipboard,
                  ),
                  AnimatedButton(
                    label: '清空历史',
                    icon: StrokeIcons.deleteSweep,
                    variant: AnimatedButtonVariant.dangerTonal,
                    onTap: canClear ? _confirmClearAll : null,
                  ),
                ],
              ),
            ],
          ),
          SizedBox(height: m.kSpace10),
          Text(
            '保留策略：${config == null ? '读取失败或不可用（默认 100 条 / 7 天）' : '最近 ${config.maxItems} 条 / ${config.retentionDays} 天'}'
            '（可在「设置 → 其他设置 → 输入法」中调整）',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.6,
            ),
          ),
          SizedBox(height: m.kSpace4),
          Text(
            '条目在客户端本地解密，明文仅在内存中展示、不写入日志；节点只保存密文与最小元数据。',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.6,
            ),
          ),
          if (viewModel.lastCursor > 0) ...[
            SizedBox(height: m.kSpace4),
            Text(
              '当前同步游标：${viewModel.lastCursor}',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildErrorCard(BuildContext context, String message) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppCard(
      hoverable: false,
      fullWidth: true,
      borderColor: s.danger.containerBorder,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          DrawIcon(
            StrokeIcons.errorOutline,
            size: m.iconSize18,
            color: s.danger.color,
          ),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('剪切板历史加载失败', style: AppTextStyles.rowTitle(context)),
                SizedBox(height: m.kSpace2),
                Text(
                  message,
                  key: const ValueKey('clipboard-history-error'),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.danger.color,
                    height: 1.5,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(width: m.kSpace8),
          AnimatedButton(
            label: '重试',
            icon: StrokeIcons.refresh,
            variant: AnimatedButtonVariant.secondary,
            onTap: viewModel.load,
          ),
        ],
      ),
    );
  }

  Widget _buildEntryCard(BuildContext context, ClipboardEntry entry) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final id = entry.itemId;
    final loading = viewModel.loadingPreview.contains(id);
    final preview = viewModel.previews[id];
    final previewError = viewModel.previewErrors[id];
    final kindLabel = entry.isImage ? '图片' : (entry.isText ? '文本' : entry.kind);
    final isFavorite = _favorites.contains(id);
    final isHtml = ClipboardSearch.isHtmlMime(entry.mime);
    return Padding(
      key: ValueKey('clipboard-entry-$id'),
      padding: EdgeInsets.only(bottom: m.kSpace10),
      child: AppCard(
        hoverable: false,
        fullWidth: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: m.kSpace8,
              runSpacing: m.kSpace6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                StatusChip(
                  label: kindLabel,
                  tone: entry.isImage ? Tone.info : Tone.accent,
                  dense: true,
                ),
                if (isFavorite)
                  const StatusChip(
                    label: '已收藏',
                    tone: Tone.warning,
                    dense: true,
                  ),
                if (isHtml)
                  const StatusChip(
                    label: '富文本 HTML',
                    tone: Tone.info,
                    dense: true,
                  ),
                if (entry.deleted)
                  const StatusChip(
                    label: '已删除（墓碑）',
                    tone: Tone.danger,
                    dense: true,
                  ),
                Text(
                  formatUnixTime(entry.createdAt),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textSecondary,
                  ),
                ),
                Text(
                  formatByteSize(entry.size),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                  ),
                ),
                if (entry.mime.isNotEmpty)
                  Text(
                    entry.mime,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textTertiary,
                    ),
                  ),
              ],
            ),
            SizedBox(height: m.kSpace6),
            Text(
              '来源设备：${entry.deviceId.isEmpty ? '未知设备' : entry.deviceId}'
              ' · 条目 ${entry.itemId}',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
                height: 1.5,
              ),
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
            ),
            if (entry.sha256.isNotEmpty) ...[
              SizedBox(height: m.kSpace2),
              Text(
                '内容 SHA-256：${_shortHash(entry.sha256)}',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textTertiary,
                ),
              ),
            ],
            SizedBox(height: m.kSpace10),
            if (entry.deleted)
              Text(
                '条目已删除，仅保留同步墓碑；密文已清理，无法解密。',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textTertiary,
                  height: 1.5,
                ),
              )
            else
              Wrap(
                spacing: m.kSpace8,
                runSpacing: m.kSpace8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  AnimatedButton(
                    label: preview != null ? '收起预览' : '解密预览',
                    icon: preview != null
                        ? StrokeIcons.visibilityOff
                        : StrokeIcons.visibility,
                    variant: AnimatedButtonVariant.secondary,
                    loading: loading,
                    onTap: loading
                        ? null
                        : () => viewModel.togglePreview(entry),
                  ),
                  AnimatedButton(
                    label: '复制',
                    icon: StrokeIcons.contentCopy,
                    variant: AnimatedButtonVariant.secondary,
                    loading: viewModel.copying.contains(entry.itemId),
                    onTap: viewModel.copying.contains(entry.itemId)
                        ? null
                        : () => _copyEntry(entry),
                  ),
                  AnimatedButton(
                    key: ValueKey('clipboard-favorite-$id'),
                    label: isFavorite ? '取消收藏' : '收藏',
                    icon: isFavorite ? StrokeIcons.star : StrokeIcons.starBorder,
                    variant: AnimatedButtonVariant.secondary,
                    onTap: () => _toggleFavorite(id),
                  ),
                  AnimatedButton(
                    label: '删除',
                    icon: StrokeIcons.deleteOutline,
                    variant: AnimatedButtonVariant.dangerTonal,
                    onTap: () => _confirmDelete(entry),
                  ),
                ],
              ),
            if (previewError != null) ...[
              SizedBox(height: m.kSpace10),
              _PreviewBanner(
                key: ValueKey('clipboard-preview-error-$id'),
                text: previewError,
                color: s.danger.color,
                background: s.danger.container,
                border: s.danger.containerBorder,
                icon: StrokeIcons.lock,
              ),
            ],
            if (preview != null) ...[
              SizedBox(height: m.kSpace10),
              _buildPreview(context, entry, preview),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildPreview(
    BuildContext context,
    ClipboardEntry entry,
    ClipboardDecryptedContent preview,
  ) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final id = entry.itemId;
    final isHtml = ClipboardSearch.isHtmlMime(entry.mime);
    if (preview.isText) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(m.kSpace10),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radius8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              isHtml
                  ? '富文本 HTML 预览（仅内存展示；复制时同时写入 HTML 与纯文本）'
                  : '文本预览（仅内存展示，不写入日志）',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                color: s.textTertiary,
              ),
            ),
            SizedBox(height: m.kSpace6),
            SelectableText(
              preview.text ?? '',
              key: ValueKey('clipboard-preview-text-$id'),
              style: AppTextStyles.body(context),
            ),
          ],
        ),
      );
    }
    if (preview.isImage) {
      return Container(
        width: double.infinity,
        padding: EdgeInsets.all(m.kSpace10),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radius8,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '图片预览（仅内存展示，不写入日志）',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                color: s.textTertiary,
              ),
            ),
            SizedBox(height: m.kSpace6),
            ClipRRect(
              borderRadius: m.radius8,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: scaleW(180)),
                child: Image.memory(
                  preview.bytes!,
                  key: ValueKey('clipboard-preview-image-$id'),
                  fit: BoxFit.contain,
                  errorBuilder: (context, error, stackTrace) => Text(
                    '图片无法解码，内容可能已损坏',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.danger.color,
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      );
    }
    return _PreviewBanner(
      text: '不支持的预览类型：${entry.kind}',
      color: s.warning.color,
      background: s.warning.container,
      border: s.warning.containerBorder,
      icon: StrokeIcons.warning,
    );
  }

  Future<void> _syncCurrentClipboard() async {
    try {
      final accepted = await viewModel.syncCurrentClipboard();
      if (!mounted) return;
      if (accepted) {
        AppFeedback.success('当前系统剪切板已同步到节点');
      } else {
        AppFeedback.info('当前系统剪切板内容已存在，已按重复条目去重');
      }
    } on ClipboardException catch (error) {
      if (!mounted) return;
      AppFeedback.error('同步当前剪切板失败', body: error.message);
    } catch (_) {
      if (mounted) AppFeedback.error('同步当前剪切板失败');
    }
  }

  Future<void> _copyEntry(ClipboardEntry entry) async {
    try {
      await viewModel.copyEntry(entry);
      if (!mounted) return;
      AppFeedback.success(entry.isImage ? '图片已复制到系统剪切板' : '文本已复制到系统剪切板');
    } on ClipboardException catch (error) {
      if (!mounted) return;
      AppFeedback.error('复制到系统剪切板失败', body: error.message);
    } catch (_) {
      if (mounted) AppFeedback.error('复制到系统剪切板失败');
    }
  }

  Future<void> _confirmDelete(ClipboardEntry entry) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除剪切板条目',
      message:
          '将删除这条${entry.isImage ? '图片' : '文本'}记录，并把删除墓碑同步到其它设备。'
          '\n此操作不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      final deleted = await viewModel.deleteEntry(entry.itemId);
      if (!mounted) return;
      if (deleted) {
        AppFeedback.success('已删除剪切板条目');
      } else {
        AppFeedback.warning('条目不存在或已被删除');
      }
    } on ClipboardException catch (error) {
      if (mounted) AppFeedback.error('删除剪切板条目失败', body: error.message);
    } catch (error) {
      if (mounted) {
        AppFeedback.error(
          '删除剪切板条目失败',
          body: ClipboardException.from(error).message,
        );
      }
    }
  }

  Future<void> _confirmClearAll() async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '清空剪切板历史',
      message:
          '将清空「${_service.currentNodeLabel}」上的全部剪切板历史，并同步移除其它设备上的对应条目。'
          '\n此操作不可恢复。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    try {
      final cleared = await viewModel.clearAll();
      if (!mounted) return;
      AppFeedback.success(
        '已清空剪切板历史',
        body: cleared > 0 ? '清除 $cleared 条' : '没有需要清除的条目',
      );
    } on ClipboardException catch (error) {
      if (mounted) AppFeedback.error('清空剪切板历史失败', body: error.message);
    } catch (error) {
      if (mounted) {
        AppFeedback.error(
          '清空剪切板历史失败',
          body: ClipboardException.from(error).message,
        );
      }
    }
  }

  static String _shortHash(String hash) {
    final normalized = hash.trim();
    if (normalized.length <= 16) return normalized;
    return '${normalized.substring(0, 16)}…';
  }
}

/// 预览区提示条（解码失败 / 不支持的类型）。
class _PreviewBanner extends StatelessWidget {
  const _PreviewBanner({
    super.key,
    required this.text,
    required this.color,
    required this.background,
    required this.border,
    required this.icon,
  });

  final String text;
  final Color color;
  final Color background;
  final Color border;
  final StrokeIcon icon;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: m.radius8,
        border: Border.all(color: border, width: m.strokeHairline),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          DrawIcon(icon, size: m.iconSize16, color: color),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              text,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: color,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
