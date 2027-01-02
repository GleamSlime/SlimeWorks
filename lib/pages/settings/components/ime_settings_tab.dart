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

part 'ime_settings_tab_cards.dart';
part 'ime_settings_tab_more_cards.dart';
part 'ime_settings_tab_widgets.dart';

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
          SizedBox(height: m.kSpace16),
          const LlmCorrectionCard(),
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
