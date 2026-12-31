import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/display_format.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/section_header.dart';
import 'package:slime_works/pages/clipboard/clipboard_history_screen.dart';

/// 「其他设置 → 输入法」配置页签。
///
/// 主应用只负责配置、节点词库状态与个人模型管理；真正打字时的键盘与候选窗
/// 由独立输入法进程原生渲染。远程模式下只调用当前远程节点，节点不支持或不可达时
/// 明确提示并禁用远程相关操作，不静默回退到本机。
class ImeSettingsTab extends StatefulWidget {
  const ImeSettingsTab({super.key});

  @override
  State<ImeSettingsTab> createState() => _ImeSettingsTabState();
}

class _ImeSettingsTabState extends State<ImeSettingsTab> {
  static const int _termPageSize = 20;

  late final ImeService _ime;
  late final ClipboardService _clipboard;
  late final NodeSettingsService _nodes;
  Worker? _nodeWorker;

  bool _initializing = true;
  bool _loadingData = false;

  ImeUserModelStats _stats = ImeUserModelStats.empty;
  List<ImeUserTerm> _terms = <ImeUserTerm>[];
  bool _hasMoreTerms = false;
  bool _loadingMoreTerms = false;

  ImeRankingConfig? _ranking;
  String? _rankingError;
  bool _savingRanking = false;

  ClipboardConfig? _clipConfig;
  String? _clipConfigError;
  bool _savingClipConfig = false;

  String? _userModelError;
  ImeSyncResult? _lastSync;
  int _syncCursor = 0;
  bool _syncingNow = false;
  bool _clearingModel = false;
  String? _busyTermKey;

  @override
  void initState() {
    super.initState();
    _ime = getIt<ImeService>();
    _clipboard = getIt<ClipboardService>();
    _nodes = getIt<NodeSettingsService>();
    _nodeWorker = ever<String>(_nodes.activeNodeId, (_) => _onNodeChanged());
    unawaited(_bootstrap());
  }

  @override
  void dispose() {
    _nodeWorker?.dispose();
    super.dispose();
  }

  Future<void> _bootstrap() async {
    await _ime.init();
    await _clipboard.init();
    if (!mounted) return;
    setState(() => _initializing = false);
    await _refreshAll();
  }

  Future<void> _onNodeChanged() async {
    if (!mounted) return;
    setState(() {
      _terms = <ImeUserTerm>[];
      _stats = ImeUserModelStats.empty;
      _hasMoreTerms = false;
      _ranking = null;
      _rankingError = null;
      _clipConfig = null;
      _clipConfigError = null;
      _userModelError = null;
      _lastSync = null;
      _syncCursor = 0;
    });
    _ime.resetNodeState();
    await _refreshAll();
  }

  bool get _remoteReady => _ime.nodeStatus.value == ImeNodeStatus.supported;

  Future<void> _refreshAll({bool showManifestMessage = false}) async {
    if (!mounted) return;
    setState(() {
      _loadingData = true;
      _userModelError = null;
      _rankingError = null;
      _clipConfigError = null;
    });
    await Future.wait<void>([
      _refreshManifest(showMessage: showManifestMessage),
      _reloadStatsAndTerms(),
      _refreshRanking(),
      _refreshClipConfig(),
      _loadSyncInfo(),
    ]);
    if (mounted) setState(() => _loadingData = false);
  }

  // ── 节点词库清单 ──

  Future<void> _refreshManifest({bool showMessage = false}) async {
    try {
      final manifest = await _ime.fetchManifest();
      if (!mounted || !showMessage) return;
      if (manifest.hasPackage) {
        AppFeedback.success('词库清单已同步：${manifest.version}（${manifest.tier}）');
      } else {
        AppFeedback.info('已连接节点，但节点尚未发布词库包（版本 0.0.0）');
      }
    } on ImeException catch (error) {
      if (!mounted || !showMessage) return;
      AppFeedback.error('词库检查失败', body: error.message);
    } catch (error) {
      if (!mounted || !showMessage) return;
      AppFeedback.error('词库检查失败');
    }
  }

  Future<void> _syncDictionary() async {
    try {
      final installed = await _ime.syncDictionary();
      if (!mounted) return;
      AppFeedback.success(
        '词库已安装并切换：${installed.version}（${installed.tier}）',
        body: installed.sha256.isEmpty
            ? null
            : 'SHA-256 校验通过：${_shortHash(installed.sha256)}',
      );
    } on ImeException catch (error) {
      if (!mounted) return;
      AppFeedback.error('词库下载/安装失败', body: error.message);
    } catch (_) {
      if (mounted) AppFeedback.error('词库下载/安装失败');
    }
  }

  Future<void> _rollbackDictionary() async {
    try {
      final restored = await _ime.rollbackDictionary();
      if (!mounted) return;
      if (restored == null) {
        AppFeedback.info('没有可回滚的上一版本词库');
      } else {
        AppFeedback.success('已回滚词库到 ${restored.version}');
      }
    } on ImeException catch (error) {
      if (!mounted) return;
      AppFeedback.error('回滚词库失败', body: error.message);
    }
  }

  // ── 个人词频模型 ──

  Future<void> _reloadStatsAndTerms() async {
    try {
      final stats = await _ime.fetchStats();
      final page = await _ime.listTerms(limit: _termPageSize, offset: 0);
      if (!mounted) return;
      setState(() {
        _stats = stats;
        _terms = page.terms;
        _hasMoreTerms = page.terms.length >= _termPageSize;
        _userModelError = null;
      });
    } on ImeException catch (error) {
      if (!mounted) return;
      setState(() => _userModelError = error.message);
    } catch (error) {
      if (!mounted) return;
      setState(() => _userModelError = '读取个人词频失败：$error');
    }
  }

  Future<void> _loadMoreTerms() async {
    if (_loadingMoreTerms || !_hasMoreTerms) return;
    setState(() => _loadingMoreTerms = true);
    try {
      final page = await _ime.listTerms(
        limit: _termPageSize,
        offset: _terms.length,
      );
      if (!mounted) return;
      setState(() {
        _terms = <ImeUserTerm>[..._terms, ...page.terms];
        _hasMoreTerms = page.terms.length >= _termPageSize;
        _stats = ImeUserModelStats(
          termCount: page.termCount,
          eventCount: page.eventCount,
        );
      });
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('加载更多词条失败', body: error.message);
    } finally {
      if (mounted) setState(() => _loadingMoreTerms = false);
    }
  }

  Future<void> _loadSyncInfo() async {
    try {
      final cursor = await _ime.syncCursor();
      final summary = await _ime.lastSyncSummary();
      if (!mounted) return;
      setState(() {
        _syncCursor = cursor;
        _lastSync = summary;
      });
    } catch (_) {
      // 本地同步摘要损坏不影响主流程，按“尚未同步”展示。
    }
  }

  Future<void> _manualSync() async {
    if (_syncingNow || !_remoteReady) return;
    setState(() => _syncingNow = true);
    try {
      final result = await _ime.syncUserModel();
      await _loadSyncInfo();
      if (!mounted) return;
      if (result.pulledCount == 0) {
        AppFeedback.success('个人模型已是最新', body: '当前游标 ${result.cursor}');
      } else {
        AppFeedback.success(
          '个人模型同步完成',
          body:
              '拉取 ${result.pulledCount} 条（${result.pages} 页，其中删除 '
              '${result.deletedCount} 条），游标 ${result.fromCursor} → ${result.cursor}',
        );
      }
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('同步个人模型失败', body: error.message);
    } finally {
      if (mounted) setState(() => _syncingNow = false);
    }
  }

  Future<void> _deleteTerm(ImeUserTerm term) async {
    if (!_remoteReady || _busyTermKey != null) return;
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除个人词条',
      message:
          '确定删除「${term.text}」（${term.keyPinyin}）吗？\n'
          '节点会写入删除墓碑并同步到其它设备，此操作不可恢复。',
      confirmLabel: '删除',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _busyTermKey = '${term.keyPinyin}|${term.text}');
    try {
      final deleted = await _ime.deleteTerm(
        keyPinyin: term.keyPinyin,
        text: term.text,
      );
      await _reloadStatsAndTerms();
      if (!mounted) return;
      if (deleted) {
        AppFeedback.success('已删除词条「${term.text}」');
      } else {
        AppFeedback.warning('词条不存在或已被删除');
      }
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('删除词条失败', body: error.message);
    } finally {
      if (mounted) setState(() => _busyTermKey = null);
    }
  }

  Future<void> _pinTerm(ImeUserTerm term) async {
    if (!_remoteReady || _busyTermKey != null) return;
    setState(() => _busyTermKey = '${term.keyPinyin}|${term.text}');
    try {
      final freq = await _ime.pinTerm(
        keyPinyin: term.keyPinyin,
        text: term.text,
      );
      await _reloadStatsAndTerms();
      if (!mounted) return;
      AppFeedback.success('已置顶「${term.text}」', body: '当前频次 $freq');
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('置顶词条失败', body: error.message);
    } finally {
      if (mounted) setState(() => _busyTermKey = null);
    }
  }

  Future<void> _clearUserModel() async {
    if (!_remoteReady || _clearingModel) return;
    final confirmed = await AppDialog.confirm(
      context,
      title: '清空个人模型',
      message:
          '将清空「${_ime.currentNodeLabel}」上的全部个人词条与词频统计，并同步到所有设备。'
          '\n此操作不可恢复。',
      confirmLabel: '清空',
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() => _clearingModel = true);
    try {
      final cleared = await _ime.clearUserTerms();
      await _reloadStatsAndTerms();
      if (!mounted) return;
      AppFeedback.success('已清空个人模型', body: '清除 $cleared 个词条');
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('清空个人模型失败', body: error.message);
    } finally {
      if (mounted) setState(() => _clearingModel = false);
    }
  }

  // ── 排序参数 ──

  Future<void> _refreshRanking() async {
    try {
      final config = await _ime.fetchRankingConfig();
      if (!mounted) return;
      setState(() {
        _ranking = config;
        _rankingError = null;
      });
    } on ImeException catch (error) {
      if (!mounted) return;
      setState(() {
        _ranking = null;
        _rankingError = error.message;
      });
    }
  }

  Future<void> _openRankingDialog() async {
    if (!_remoteReady || _savingRanking) return;
    final current = _ranking ?? ImeRankingConfig.defaults;
    final edited = await showDialog<ImeRankingConfig>(
      context: context,
      builder: (_) => _RankingEditDialog(initial: current),
    );
    if (edited == null || !mounted) return;
    await _applyRanking(edited, successText: '排序参数已保存');
  }

  Future<void> _resetRanking() async {
    if (!_remoteReady || _savingRanking) return;
    await _applyRanking(ImeRankingConfig.defaults, successText: '已恢复默认排序参数');
  }

  Future<void> _applyRanking(
    ImeRankingConfig config, {
    required String successText,
  }) async {
    setState(() => _savingRanking = true);
    try {
      final applied = await _ime.saveRankingConfig(config);
      if (!mounted) return;
      setState(() {
        _ranking = applied;
        _rankingError = null;
      });
      AppFeedback.success(successText);
    } on ImeException catch (error) {
      if (mounted) AppFeedback.error('保存排序参数失败', body: error.message);
    } finally {
      if (mounted) setState(() => _savingRanking = false);
    }
  }

  // ── 剪切板保留策略 ──

  Future<void> _refreshClipConfig() async {
    try {
      final config = await _clipboard.fetchConfig();
      if (!mounted) return;
      setState(() {
        _clipConfig = config;
        _clipConfigError = null;
      });
    } on ClipboardException catch (error) {
      if (!mounted) return;
      setState(() {
        _clipConfig = null;
        _clipConfigError = error.message;
      });
    }
  }

  Future<void> _openClipConfigDialog() async {
    if (_savingClipConfig) return;
    final current = _clipConfig ?? ClipboardConfig.defaults;
    final edited = await showDialog<ClipboardConfig>(
      context: context,
      builder: (_) => _ClipboardConfigDialog(initial: current),
    );
    if (edited == null || !mounted) return;
    setState(() => _savingClipConfig = true);
    try {
      final applied = await _clipboard.saveConfig(
        maxItems: edited.maxItems,
        retentionDays: edited.retentionDays,
      );
      if (!mounted) return;
      setState(() {
        _clipConfig = applied;
        _clipConfigError = null;
      });
      // 保留策略已持久化到本地偏好，异步刷新输入法共享快照（不阻塞弹窗关闭）。
      unawaited(_ime.refreshSharedSnapshot());
      AppFeedback.success(
        '剪切板保留策略已保存',
        body: '保留 ${applied.maxItems} 条 / ${applied.retentionDays} 天',
      );
    } on ClipboardException catch (error) {
      if (mounted) AppFeedback.error('保存剪切板保留策略失败', body: error.message);
    } finally {
      if (mounted) setState(() => _savingClipConfig = false);
    }
  }

  Future<void> _toggleRealtimeClipboard(bool value) async {
    if (value) {
      if (!_clipboard.realtimeSupported) {
        await _clipboard.setRealtimeEnabled(false);
        if (mounted) {
          AppFeedback.info(
            '当前平台不支持实时剪切板',
            body: '实时剪切板仅在桌面端（macOS/Windows）可用。',
          );
        }
        return;
      }
      final ok = await _clipboard.probeRealtimeBridge();
      if (!ok) {
        await _clipboard.setRealtimeEnabled(false);
        if (mounted) {
          AppFeedback.error('实时剪切板暂不可用', body: '当前安装包缺少系统剪切板原生桥，未开启采集。');
        }
        return;
      }
    }
    await _clipboard.setRealtimeEnabled(value);
    _ime.refreshSharedSnapshot().ignore();
    if (!mounted) return;
    AppFeedback.info(
      value ? '实时剪切板已开启' : '实时剪切板已关闭',
      body: value
          ? '应用运行期间监听系统剪切板并同步到当前节点；密码管理器/敏感标记内容不会采集。'
          : '不再自动采集或写入系统剪切板。',
    );
  }

  void _openClipboardHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => const ClipboardHistoryScreen()),
    );
  }

  // ── 构建 ──

  @override
  Widget build(BuildContext context) {
    if (_initializing) {
      return const Center(child: CircularProgressIndicator());
    }
    final m = AppTheme.metrics;
    return LayoutBuilder(
      builder: (context, constraints) {
        final twoColumn = constraints.maxWidth >= scaleW(900);
        final left = <Widget>[
          _buildHeader(context),
          SizedBox(height: m.kSpace16),
          _buildManifestCard(context),
          SizedBox(height: m.kSpace16),
          _buildRankingCard(context),
          SizedBox(height: m.kSpace16),
          _buildUserModelCard(context),
        ];
        final right = <Widget>[
          _buildPersonalizationCard(context),
          SizedBox(height: m.kSpace16),
          _buildClipboardCard(context),
        ];
        final body = twoColumn
            ? Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Column(children: left)),
                  SizedBox(width: m.kSpace16),
                  Expanded(child: Column(children: right)),
                ],
              )
            : Column(children: [...left, ...right]);
        return SingleChildScrollView(
          padding: mobileContentPadding(
            context,
            EdgeInsets.symmetric(
              horizontal: twoColumn ? m.kSpace16 : m.kSpace12,
              vertical: m.kSpace20,
            ),
          ),
          child: body,
        );
      },
    );
  }

  Widget _buildHeader(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('输入法', icon: StrokeIcons.translate),
        SizedBox(height: m.kSpace8),
        Text(
          '主应用只负责配置、词库状态与个人模型管理；打字时的键盘与候选窗由独立输入法进程原生渲染。'
          '所有读写都作用于当前节点，不会静默切换到其它节点。',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textTertiary,
            height: 1.6,
          ),
        ),
      ],
    );
  }

  Widget _buildManifestCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('节点词库', icon: StrokeIcons.cloudDownload),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final status = _ime.nodeStatus.value;
            final manifest = _ime.manifest.value;
            final error = _ime.nodeError.value;
            final loading = _ime.loadingManifest.value;
            final (statusLabel, tone) = switch (status) {
              ImeNodeStatus.unknown => (loading ? '检查中…' : '未检查', Tone.neutral),
              ImeNodeStatus.supported =>
                manifest?.hasPackage == true
                    ? ('词库版本 ${manifest!.version}', Tone.success)
                    : ('节点尚未发布词库', Tone.warning),
              ImeNodeStatus.unsupported => ('节点版本不支持', Tone.danger),
              ImeNodeStatus.unauthorized => ('授权失败', Tone.danger),
              ImeNodeStatus.unreachable => ('节点不可达', Tone.danger),
            };
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: m.kSpace32,
                      height: m.kSpace32,
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: m.radius8,
                      ),
                      child: DrawIcon(
                        StrokeIcons.cloudDownload,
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
                            '节点词库清单',
                            style: AppTextStyles.cardTitle(context),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '当前节点：${_ime.currentNodeLabel}',
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textTertiary,
                              height: 1.6,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    StatusChip(label: statusLabel, tone: tone, dense: true),
                  ],
                ),
                if (error != null) ...[
                  SizedBox(height: m.kSpace10),
                  _InfoBanner(
                    text: error,
                    tone: status == ImeNodeStatus.unsupported
                        ? Tone.danger
                        : Tone.warning,
                  ),
                ],
                if (status == ImeNodeStatus.supported && manifest != null) ...[
                  SizedBox(height: m.kSpace12),
                  _KeyValueLine(label: '档位', value: _tierLabel(manifest.tier)),
                  _KeyValueLine(
                    label: '词库大小',
                    value: manifest.hasPackage
                        ? formatByteSize(manifest.sizeBytes)
                        : '—',
                  ),
                  _KeyValueLine(
                    label: '最低客户端版本',
                    value: manifest.minClientVersion.isEmpty
                        ? '—'
                        : manifest.minClientVersion,
                  ),
                  _KeyValueLine(
                    label: '支持方案',
                    value: manifest.schemas.isEmpty
                        ? '—'
                        : manifest.schemas.join('、'),
                  ),
                  _KeyValueLine(
                    label: 'SHA-256',
                    value: manifest.sha256.isEmpty
                        ? '—'
                        : _shortHash(manifest.sha256),
                  ),
                  if (!manifest.hasPackage) ...[
                    SizedBox(height: m.kSpace8),
                    Text(
                      '节点尚未发布词库包（版本 0.0.0），发布后重新检查即可看到版本与校验信息。',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
                SizedBox(height: m.kSpace12),
                Obx(() {
                  final installed = _ime.installedDictionary.value;
                  final syncing = _ime.dictionarySyncing.value;
                  final dictError = _ime.dictionaryError.value;
                  final pkgReady = manifest?.hasPackage == true;
                  final progress = _ime.dictionaryProgress.value;
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (installed != null) ...[
                        SizedBox(height: m.kSpace8),
                        _KeyValueLine(
                          label: '已安装词库',
                          value:
                              '${installed.version}（${installed.tier}）'
                              ' · ${_shortHash(installed.sha256)}',
                        ),
                      ],
                      if (syncing) ...[
                        SizedBox(height: m.kSpace8),
                        Text(
                          '正在下载并校验词库：${(progress * 100).round()}%',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.textSecondary,
                          ),
                        ),
                      ],
                      if (dictError != null && !syncing) ...[
                        SizedBox(height: m.kSpace8),
                        Text(
                          dictError,
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.warning.color,
                            height: 1.6,
                          ),
                        ),
                      ],
                      SizedBox(height: m.kSpace12),
                      Wrap(
                        spacing: m.kSpace8,
                        runSpacing: m.kSpace8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          AnimatedButton(
                            label: '检查词库',
                            icon: StrokeIcons.sync,
                            variant: AnimatedButtonVariant.secondary,
                            loading: loading,
                            onTap: () => _refreshManifest(showMessage: true),
                          ),
                          AnimatedButton(
                            label: syncing ? '安装中…' : '下载并安装词库',
                            icon: StrokeIcons.cloudDownload,
                            variant: AnimatedButtonVariant.secondary,
                            loading: syncing,
                            onTap: pkgReady && !syncing
                                ? _syncDictionary
                                : null,
                          ),
                          if (installed != null)
                            AnimatedButton(
                              label: '回滚上一版本',
                              icon: StrokeIcons.restore,
                              variant: AnimatedButtonVariant.secondary,
                              loading: syncing,
                              onTap: !syncing ? _rollbackDictionary : null,
                            ),
                        ],
                      ),
                      SizedBox(height: m.kSpace8),
                      Text(
                        '下载对应档位词库包并校验 SHA-256 后原子切换版本，失败时保留现有词库；'
                        '安装成功后同步写入输入法共享配置。',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textTertiary,
                          height: 1.6,
                        ),
                      ),
                    ],
                  );
                }),
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildRankingCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('排序参数', icon: StrokeIcons.tune),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final ready = _remoteReady;
            final ranking = _ranking;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '统一联想排序权重（由节点下发并保存，多端共用同一套公式）',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace8),
                if (_rankingError != null)
                  _InfoBanner(text: _rankingError!, tone: Tone.warning)
                else if (ranking != null)
                  Wrap(
                    spacing: m.kSpace16,
                    runSpacing: m.kSpace6,
                    children: [
                      _MetricText(
                        label: 'α 权重',
                        value: _fmtDouble(ranking.alpha),
                      ),
                      _MetricText(
                        label: 'β 上下文',
                        value: _fmtDouble(ranking.beta),
                      ),
                      _MetricText(
                        label: 'γ 近期',
                        value: _fmtDouble(ranking.gamma),
                      ),
                      _MetricText(
                        label: '半衰期',
                        value: '${_fmtDouble(ranking.halfLifeDays)} 天',
                      ),
                    ],
                  )
                else
                  Text(
                    '暂无排序参数',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textTertiary,
                    ),
                  ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    AnimatedButton(
                      label: '编辑排序参数',
                      icon: StrokeIcons.tune,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _savingRanking,
                      onTap: ready ? _openRankingDialog : null,
                    ),
                    AnimatedButton(
                      label: '恢复默认',
                      variant: AnimatedButtonVariant.secondary,
                      onTap: ready && !_savingRanking ? _resetRanking : null,
                    ),
                  ],
                ),
                if (!ready) ...[
                  SizedBox(height: m.kSpace8),
                  _InfoBanner(
                    text: '节点输入法能力不可用，排序参数暂不可编辑。',
                    tone: Tone.warning,
                  ),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildUserModelCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('个人词频模型', icon: StrokeIcons.insights),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Obx(() {
            final ready = _remoteReady;
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '节点是个人词频的唯一权威存储；这里查看、置顶、删除或清空当前节点的个人词条。',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace10),
                Wrap(
                  spacing: m.kSpace16,
                  runSpacing: m.kSpace6,
                  children: [
                    _MetricText(label: '个人词条', value: '${_stats.termCount}'),
                    _MetricText(label: '选词事件', value: '${_stats.eventCount}'),
                    _MetricText(label: '同步游标', value: '$_syncCursor'),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                Text(
                  _lastSync == null
                      ? '尚未手动同步'
                      : '上次同步：${formatUnixTime(_lastSync!.syncedAt)}，'
                            '拉取 ${_lastSync!.pulledCount} 条'
                            '（${_lastSync!.pages} 页），'
                            '游标 ${_lastSync!.fromCursor} → ${_lastSync!.cursor}',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace12),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    AnimatedButton(
                      label: '刷新词频',
                      icon: StrokeIcons.refresh,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _loadingData,
                      onTap: ready ? _reloadStatsAndTerms : null,
                    ),
                    AnimatedButton(
                      label: '手动同步',
                      icon: StrokeIcons.sync,
                      variant: AnimatedButtonVariant.secondary,
                      loading: _syncingNow,
                      onTap: ready && !_syncingNow ? _manualSync : null,
                    ),
                    AnimatedButton(
                      label: '清空个人模型',
                      icon: StrokeIcons.deleteSweep,
                      variant: AnimatedButtonVariant.dangerTonal,
                      loading: _clearingModel,
                      onTap: ready && !_clearingModel ? _clearUserModel : null,
                    ),
                  ],
                ),
                if (_userModelError != null) ...[
                  SizedBox(height: m.kSpace10),
                  _InfoBanner(text: _userModelError!, tone: Tone.warning),
                ],
                if (!ready) ...[
                  SizedBox(height: m.kSpace10),
                  const _InfoBanner(
                    text: '节点输入法能力不可用，无法读取或修改个人词频。',
                    tone: Tone.warning,
                  ),
                ],
                SizedBox(height: m.kSpace12),
                Divider(
                  height: m.strokeHairline,
                  thickness: m.strokeHairline,
                  color: s.hairline,
                ),
                SizedBox(height: m.kSpace8),
                if (_terms.isEmpty)
                  Padding(
                    padding: EdgeInsets.symmetric(vertical: m.kSpace12),
                    child: Text(
                      ready ? '暂无个人词条' : '个人词条列表不可用',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                  )
                else
                  Column(
                    children: [
                      for (final term in _terms)
                        _buildTermRow(context, term, enabled: ready),
                    ],
                  ),
                if (_hasMoreTerms) ...[
                  SizedBox(height: m.kSpace8),
                  AnimatedButton(
                    label: '加载更多词条',
                    variant: AnimatedButtonVariant.secondary,
                    loading: _loadingMoreTerms,
                    onTap: ready ? _loadMoreTerms : null,
                  ),
                ],
              ],
            );
          }),
        ),
      ],
    );
  }

  Widget _buildTermRow(
    BuildContext context,
    ImeUserTerm term, {
    required bool enabled,
  }) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final key = '${term.keyPinyin}|${term.text}';
    final busy = _busyTermKey == key;
    return Padding(
      key: ValueKey('ime-term-$key'),
      padding: EdgeInsets.symmetric(vertical: m.kSpace6),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  term.text,
                  style: AppTextStyles.rowTitle(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                SizedBox(height: m.kSpace2),
                Text(
                  '${term.keyPinyin} · 频次 ${term.freq}'
                  '${term.lastUsedAt > 0 ? ' · ${formatUnixTime(term.lastUsedAt)}' : ''}',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
          SizedBox(width: m.kSpace8),
          AnimatedButton(
            label: '置顶',
            icon: StrokeIcons.pushPin,
            variant: AnimatedButtonVariant.secondary,
            height: m.kSpace32,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace4,
            ),
            onTap: enabled && !busy ? () => _pinTerm(term) : null,
          ),
          SizedBox(width: m.kSpace6),
          AnimatedButton(
            label: '删除',
            variant: AnimatedButtonVariant.dangerTonal,
            height: m.kSpace32,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace4,
            ),
            onTap: enabled && !busy ? () => _deleteTerm(term) : null,
          ),
        ],
      ),
    );
  }

  Widget _buildPersonalizationCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('键盘个性化', icon: StrokeIcons.palette),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Obx(() {
                final ready = _remoteReady;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '节点在线联想',
                            style: AppTextStyles.rowTitle(context),
                          ),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '异步获取节点补充候选，不阻塞本地打字；节点不支持或不可达时保持关闭。',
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
                    AppSwitch(
                      value: _ime.nodePredictEnabled.value,
                      onChanged: ready ? _ime.setNodePredictEnabled : null,
                    ),
                  ],
                );
              }),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Text('键盘皮肤', style: AppTextStyles.rowTitle(context)),
              SizedBox(height: m.kSpace8),
              Obx(
                () => Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    for (final option in ImeKeyboardSkin.values)
                      ChoiceChip(
                        label: Text(option.label),
                        selected: _ime.skin.value == option,
                        onSelected: (_) => _ime.setSkin(option),
                      ),
                  ],
                ),
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Obx(
                () => Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('吉祥物互动', style: AppTextStyles.rowTitle(context)),
                          SizedBox(height: m.kSpace2),
                          Text(
                            '按键高亮、黑猫手势与爪印粒子等互动效果；关闭后仅保留静态图标。',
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
                    AppSwitch(
                      value: _ime.mascotEnabled.value,
                      onChanged: _ime.setMascotEnabled,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildClipboardCard(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionBadgeTitle('剪切板', icon: StrokeIcons.contentCopy),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          fullWidth: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('剪切板历史', style: AppTextStyles.rowTitle(context)),
                        SizedBox(height: m.kSpace2),
                        Text(
                          '浏览当前节点的加密历史（文本 / 图片），支持内联解密预览、删除与清空。',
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
                  AnimatedButton(
                    label: '打开历史',
                    icon: StrokeIcons.history,
                    variant: AnimatedButtonVariant.secondary,
                    onTap: _openClipboardHistory,
                  ),
                ],
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('保留策略', style: AppTextStyles.rowTitle(context)),
                        SizedBox(height: m.kSpace2),
                        if (_clipConfigError != null)
                          Text(
                            _clipConfigError!,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.warning.color,
                              height: 1.6,
                            ),
                          )
                        else
                          Text(
                            _clipConfig == null
                                ? '读取中…'
                                : '保留最近 ${_clipConfig!.maxItems} 条 / '
                                      '${_clipConfig!.retentionDays} 天（默认 100 条 / 7 天）',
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
                  AnimatedButton(
                    label: '编辑策略',
                    icon: StrokeIcons.tune,
                    variant: AnimatedButtonVariant.secondary,
                    loading: _savingClipConfig,
                    onTap: !_savingClipConfig ? _openClipConfigDialog : null,
                  ),
                ],
              ),
              SizedBox(height: m.kSpace12),
              Divider(
                height: m.strokeHairline,
                thickness: m.strokeHairline,
                color: s.hairline,
              ),
              SizedBox(height: m.kSpace12),
              Obx(
                () => Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: m.kSpace8,
                            runSpacing: m.kSpace4,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                '实时剪切板',
                                style: AppTextStyles.rowTitle(context),
                              ),
                              StatusChip(
                                label: !_clipboard.realtimeSupported
                                    ? '仅桌面端支持'
                                    : (_clipboard.realtimeBridgeAvailable.value
                                          ? '可用'
                                          : '原生桥待探测'),
                                tone: _clipboard.realtimeSupported
                                    ? (_clipboard.realtimeBridgeAvailable.value
                                          ? Tone.success
                                          : Tone.neutral)
                                    : Tone.neutral,
                                dense: true,
                              ),
                            ],
                          ),
                          SizedBox(height: m.kSpace2),
                          Obx(() {
                            final notice = _clipboard.realtimeNotice.value;
                            return Text(
                              notice ??
                                  '默认关闭。开启后应用运行期间监听系统剪切板并加密同步到当前节点，'
                                      '远端条目写入桌面系统剪切板（Cmd+V / Ctrl+V 直接粘贴）；'
                                      '密码管理器/敏感标记内容不采集。',
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: notice != null
                                    ? s.warning.color
                                    : s.textTertiary,
                                height: 1.6,
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    AppSwitch(
                      value: _clipboard.realtimeEnabled.value,
                      onChanged: _toggleRealtimeClipboard,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  static String _tierLabel(String tier) {
    switch (tier) {
      case 'full':
        return '完整（full）';
      case 'lite':
        return '精简（lite）';
      default:
        return tier.isEmpty ? '—' : tier;
    }
  }

  static String _shortHash(String hash) {
    final normalized = hash.trim();
    if (normalized.length <= 16) return normalized;
    return '${normalized.substring(0, 16)}…';
  }

  static String _fmtDouble(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(1);
    return value.toStringAsFixed(2).replaceFirst(RegExp(r'0+$'), '');
  }
}

/// 通用信息条：警告/错误文案的轻量底板。
class _InfoBanner extends StatelessWidget {
  const _InfoBanner({required this.text, this.tone = Tone.warning});

  final String text;
  final Tone tone;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final color = resolveToneColor(s, tone);
    final role = resolveToneRole(s, tone);
    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: role?.container ?? s.surfaceSunken,
        borderRadius: m.radius8,
        border: Border.all(
          color: role?.containerBorder ?? s.hairline,
          width: m.strokeHairline,
        ),
      ),
      child: Text(
        text,
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize12,
          color: role?.onContainer ?? color,
          height: 1.5,
        ),
      ),
    );
  }
}

/// 「标签：值」一行。
class _KeyValueLine extends StatelessWidget {
  const _KeyValueLine({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: m.kSpace2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: scaleW(104),
            child: Text(
              label,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textSecondary,
                height: 1.5,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 指标块：小标题 + 数值。
class _MetricText extends StatelessWidget {
  const _MetricText({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(
          '$label ',
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: s.textTertiary,
          ),
        ),
        Text(
          value,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize15,
            weight: FontWeight.w600,
            color: s.textPrimary,
          ),
        ),
      ],
    );
  }
}

/// 排序参数编辑弹窗：带范围校验与恢复默认，确认后返回新配置。
class _RankingEditDialog extends StatefulWidget {
  const _RankingEditDialog({required this.initial});

  final ImeRankingConfig initial;

  @override
  State<_RankingEditDialog> createState() => _RankingEditDialogState();
}

class _RankingEditDialogState extends State<_RankingEditDialog> {
  late final TextEditingController _alpha;
  late final TextEditingController _beta;
  late final TextEditingController _gamma;
  late final TextEditingController _halfLife;
  String? _error;

  @override
  void initState() {
    super.initState();
    _alpha = TextEditingController(text: _fmt(widget.initial.alpha));
    _beta = TextEditingController(text: _fmt(widget.initial.beta));
    _gamma = TextEditingController(text: _fmt(widget.initial.gamma));
    _halfLife = TextEditingController(text: _fmt(widget.initial.halfLifeDays));
  }

  @override
  void dispose() {
    _alpha.dispose();
    _beta.dispose();
    _gamma.dispose();
    _halfLife.dispose();
    super.dispose();
  }

  static String _fmt(double value) {
    if (value == value.roundToDouble()) return value.toStringAsFixed(1);
    return value.toStringAsFixed(4).replaceFirst(RegExp(r'0+$'), '');
  }

  void _restoreDefaults() {
    const defaults = ImeRankingConfig.defaults;
    _alpha.text = _fmt(defaults.alpha);
    _beta.text = _fmt(defaults.beta);
    _gamma.text = _fmt(defaults.gamma);
    _halfLife.text = _fmt(defaults.halfLifeDays);
    setState(() => _error = null);
  }

  void _submit() {
    final alpha = double.tryParse(_alpha.text.trim());
    final beta = double.tryParse(_beta.text.trim());
    final gamma = double.tryParse(_gamma.text.trim());
    final halfLife = double.tryParse(_halfLife.text.trim());
    if (alpha == null || beta == null || gamma == null || halfLife == null) {
      setState(() => _error = '请输入有效数字');
      return;
    }
    final config = ImeRankingConfig(
      alpha: alpha,
      beta: beta,
      gamma: gamma,
      halfLifeDays: halfLife,
    );
    final error = config.validate();
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(context).pop(config);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AlertDialog(
      title: const Text('编辑排序参数'),
      content: SizedBox(
        width: scaleW(360),
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '权重范围 0–10，半衰期 1–365 天；默认 α=1.0、β=0.6、γ=0.25、半衰期 30 天。',
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.textTertiary,
                  height: 1.5,
                ),
              ),
              SizedBox(height: m.kSpace12),
              _field(
                key: const ValueKey('ime-ranking-alpha'),
                controller: _alpha,
                label: 'α（词频权重）',
              ),
              _field(
                key: const ValueKey('ime-ranking-beta'),
                controller: _beta,
                label: 'β（上下文加成）',
              ),
              _field(
                key: const ValueKey('ime-ranking-gamma'),
                controller: _gamma,
                label: 'γ（近期增益）',
              ),
              _field(
                key: const ValueKey('ime-ranking-half-life'),
                controller: _halfLife,
                label: '半衰期（天）',
              ),
              if (_error != null) ...[
                SizedBox(height: m.kSpace4),
                Text(
                  _error!,
                  key: const ValueKey('ime-ranking-error'),
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.danger.color,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('ime-ranking-reset'),
          onPressed: _restoreDefaults,
          child: const Text('恢复默认'),
        ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ElevatedButton(
          key: const ValueKey('ime-ranking-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }

  Widget _field({
    required Key key,
    required TextEditingController controller,
    required String label,
  }) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace8),
      child: AppTextField(
        key: key,
        controller: controller,
        keyboardType: const TextInputType.numberWithOptions(decimal: true),
        decoration: InputDecoration(labelText: label),
      ),
    );
  }
}

/// 剪切板保留策略编辑弹窗：条数 1–5000、天数 1–365。
class _ClipboardConfigDialog extends StatefulWidget {
  const _ClipboardConfigDialog({required this.initial});

  final ClipboardConfig initial;

  @override
  State<_ClipboardConfigDialog> createState() => _ClipboardConfigDialogState();
}

class _ClipboardConfigDialogState extends State<_ClipboardConfigDialog> {
  late final TextEditingController _maxItems;
  late final TextEditingController _retentionDays;
  String? _error;

  @override
  void initState() {
    super.initState();
    _maxItems = TextEditingController(text: '${widget.initial.maxItems}');
    _retentionDays = TextEditingController(
      text: '${widget.initial.retentionDays}',
    );
  }

  @override
  void dispose() {
    _maxItems.dispose();
    _retentionDays.dispose();
    super.dispose();
  }

  void _submit() {
    final maxItems = int.tryParse(_maxItems.text.trim());
    final retentionDays = int.tryParse(_retentionDays.text.trim());
    if (maxItems == null || retentionDays == null) {
      setState(() => _error = '请输入有效整数');
      return;
    }
    final error = ClipboardConfig.validateValues(
      maxItems: maxItems,
      retentionDays: retentionDays,
    );
    if (error != null) {
      setState(() => _error = error);
      return;
    }
    Navigator.of(
      context,
    ).pop(ClipboardConfig(maxItems: maxItems, retentionDays: retentionDays));
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AlertDialog(
      title: const Text('编辑剪切板保留策略'),
      content: SizedBox(
        width: scaleW(320),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '默认保留 100 条 / 7 天；条数范围 1–5000，天数范围 1–365。',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textTertiary,
                height: 1.5,
              ),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              key: const ValueKey('clipboard-config-max-items'),
              controller: _maxItems,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '保留条数'),
            ),
            SizedBox(height: m.kSpace8),
            AppTextField(
              key: const ValueKey('clipboard-config-retention-days'),
              controller: _retentionDays,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '保留天数'),
            ),
            if (_error != null) ...[
              SizedBox(height: m.kSpace8),
              Text(
                _error!,
                key: const ValueKey('clipboard-config-error'),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: s.danger.color,
                ),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('取消'),
        ),
        ElevatedButton(
          key: const ValueKey('clipboard-config-save'),
          onPressed: _submit,
          child: const Text('保存'),
        ),
      ],
    );
  }
}
