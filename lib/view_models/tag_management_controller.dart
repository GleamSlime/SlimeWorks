import 'dart:async';

import 'package:get/get.dart';
import 'package:slime_works/core/models/novel_tag_rule.dart';
import 'package:slime_works/core/services/novel_tag_repository.dart';

/// 标签管理页控制器：规则增删改 + 扫描任务轮询。
///
/// 轮询只在页面处于打开（active）状态时运行；离开页面、切换节点或销毁时
/// 立即取消定时器并递增代数，令在途请求的结果被丢弃。
class TagManagementController {
  TagManagementController({
    required this.repository,
    RxString? nodeScope,
    this.pollInterval = const Duration(milliseconds: 500),
    this.onScanCompleted,
  }) {
    if (nodeScope != null) {
      _scopeWorker = ever<String>(nodeScope, (_) => _handleScopeChanged());
    }
  }

  final NovelTagRepository repository;

  /// 仅用于测试的可调轮询间隔。
  final Duration pollInterval;

  /// 扫描完成回调（用于刷新书库页面等）。
  final void Function(TagScanStatus status)? onScanCompleted;

  final RxList<NovelTagRule> rules = <NovelTagRule>[].obs;
  final RxBool isLoading = false.obs;
  final RxBool isSaving = false.obs;
  final RxString errorMessage = ''.obs;
  final Rxn<TagScanStatus> scanStatus = Rxn<TagScanStatus>();

  Worker? _scopeWorker;
  Timer? _pollTimer;
  bool _active = false;
  int _generation = 0;
  String? _currentJobId;

  bool get isActive => _active;
  bool get isScanning => scanStatus.value?.isRunning ?? false;
  String? get scanningRuleId => isScanning ? scanStatus.value?.ruleId : null;

  /// 进入页面：加载规则，并尝试恢复节点/本机正在执行的扫描进度。
  Future<void> activate() async {
    if (_active) return;
    _active = true;
    final generation = ++_generation;
    await _loadRulesFor(generation);
    if (!_active || generation != _generation) return;
    await _restoreActiveScan(generation);
  }

  /// 离开页面：立即停止轮询并丢弃在途响应。
  void deactivate() {
    if (!_active && _pollTimer == null) return;
    _active = false;
    _generation++;
    _currentJobId = null;
    _cancelPollTimer();
  }

  /// 销毁控制器：停止轮询、解绑节点监听。
  void dispose() {
    _active = false;
    _generation++;
    _currentJobId = null;
    _cancelPollTimer();
    _scopeWorker?.dispose();
    _scopeWorker = null;
  }

  Future<void> refreshRules() async {
    final generation = _generation;
    await _loadRulesFor(generation);
  }

  Future<void> _loadRulesFor(int generation) async {
    final repo = repository;
    isLoading.value = true;
    errorMessage.value = '';
    try {
      final loaded = await repo.listRules();
      if (generation != _generation) return;
      rules.assignAll(loaded);
    } catch (e) {
      if (generation != _generation) return;
      errorMessage.value = '加载标签规则失败: ${_describeError(e)}';
    } finally {
      if (generation == _generation) {
        isLoading.value = false;
      }
    }
  }

  Future<void> _restoreActiveScan(int generation) async {
    try {
      final status = await repository.fetchScanStatus();
      if (!_active || generation != _generation || status == null) return;
      _applyScanStatus(status);
      if (status.isRunning) {
        _currentJobId = status.jobId;
        _schedulePoll();
      }
    } catch (_) {
      // 页面打开时的状态探测失败不阻塞规则列表展示，也不进入轮询。
    }
  }

  Future<bool> saveRule({
    String? id,
    required String name,
    required String regex,
    required List<String> keywords,
  }) async {
    errorMessage.value = '';
    isSaving.value = true;
    final generation = _generation;
    try {
      final saved = await repository.saveRule(
        NovelTagRule(
          id: id ?? '',
          name: name.trim(),
          regex: regex.trim(),
          keywords: keywords
              .map((item) => item.trim())
              .where((item) => item.isNotEmpty)
              .toList(growable: false),
        ),
      );
      if (generation != _generation) return false;
      final index = rules.indexWhere((rule) => rule.id == saved.id);
      if (index >= 0) {
        rules[index] = saved;
      } else {
        rules.add(saved);
      }
      rules.sort((a, b) => a.name.compareTo(b.name));
      return true;
    } catch (e) {
      if (generation == _generation) {
        errorMessage.value = '保存标签失败: ${_describeError(e)}';
      }
      return false;
    } finally {
      if (generation == _generation) {
        isSaving.value = false;
      }
    }
  }

  Future<bool> deleteRule(String ruleId) async {
    errorMessage.value = '';
    final generation = _generation;
    try {
      await repository.deleteRule(ruleId);
      if (generation != _generation) return false;
      rules.removeWhere((rule) => rule.id == ruleId);
      final status = scanStatus.value;
      if (status != null && status.ruleId == ruleId && !status.isRunning) {
        scanStatus.value = null;
      }
      return true;
    } catch (e) {
      if (generation == _generation) {
        errorMessage.value = '删除标签失败: ${_describeError(e)}';
      }
      return false;
    }
  }

  /// 发起扫描；页面未激活时拒绝启动，避免产生页面外的全局轮询。
  Future<bool> startScan(String ruleId) async {
    if (!_active) return false;
    if (isScanning) {
      errorMessage.value = '已有标签扫描任务进行中，请等待完成';
      return false;
    }
    errorMessage.value = '';
    final generation = _generation;
    try {
      final status = await repository.startScan(ruleId);
      if (!_active || generation != _generation) return false;
      _applyScanStatus(status);
      if (status.isRunning) {
        _currentJobId = status.jobId;
        _schedulePoll();
      } else {
        _currentJobId = null;
        _cancelPollTimer();
        if (status.isCompleted) {
          onScanCompleted?.call(status);
        }
      }
      return true;
    } catch (e) {
      if (generation == _generation) {
        errorMessage.value = '启动扫描失败: ${_describeError(e)}';
      }
      return false;
    }
  }

  void _applyScanStatus(TagScanStatus status) {
    scanStatus.value = status;
    if (!status.isRunning) {
      _currentJobId = null;
    }
  }

  void _schedulePoll() {
    _pollTimer?.cancel();
    if (!_active || _currentJobId == null) return;
    final generation = _generation;
    _pollTimer = Timer(pollInterval, () => _pollOnce(generation));
  }

  Future<void> _pollOnce(int generation) async {
    if (!_active || generation != _generation || _currentJobId == null) return;
    final jobId = _currentJobId;
    try {
      final status = await repository.fetchScanStatus(jobId: jobId);
      if (!_active || generation != _generation) return;
      if (status == null) {
        _currentJobId = null;
        scanStatus.value = null;
        return;
      }
      _applyScanStatus(status);
      if (status.isRunning) {
        _schedulePoll();
        return;
      }
      _currentJobId = null;
      if (status.isCompleted) {
        onScanCompleted?.call(status);
      }
    } catch (e) {
      if (!_active || generation != _generation) return;
      errorMessage.value = '查询扫描进度失败: ${_describeError(e)}';
      _currentJobId = null;
      _cancelPollTimer();
    }
  }

  void _handleScopeChanged() {
    // 切换节点立即停止旧任务的轮询并丢弃在途响应，再按新作用域重新加载。
    _cancelPollTimer();
    _currentJobId = null;
    final generation = ++_generation;
    scanStatus.value = null;
    errorMessage.value = '';
    rules.clear();
    if (!_active) return;
    unawaited(() async {
      await _loadRulesFor(generation);
      if (!_active || generation != _generation) return;
      await _restoreActiveScan(generation);
    }());
  }

  void _cancelPollTimer() {
    _pollTimer?.cancel();
    _pollTimer = null;
  }

  String _describeError(Object error) {
    return error
        .toString()
        .replaceFirst(RegExp(r'^(Exception|StateError|Error):\s*'), '');
  }
}
