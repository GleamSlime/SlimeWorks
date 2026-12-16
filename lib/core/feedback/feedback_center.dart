import 'dart:async';

import 'package:flutter/foundation.dart';

/// 反馈语义。颜色与图标由 UI 层映射，状态层不依赖 Theme。
enum FeedbackTone { success, error, warning, info, neutral }

/// 全局 Message 的展示范围。
enum FeedbackScope { global, local }

/// Toast / Message 共用的操作。
///
/// [id] 是动作的稳定标识（如 retry / undo / details）。
/// 回调只捕获业务 Service / 必要参数，禁止捕获 BuildContext 或页面 State；
/// Toast/Message 过期或关闭后，模型与回调随队列一起释放。
class FeedbackAction {
  const FeedbackAction({required this.id, required this.label, this.onPressed});

  final String id;
  final String label;
  final Future<void> Function()? onPressed;
}

class FeedbackToast {
  const FeedbackToast({
    this.id = '',
    this.key,
    this.tone = FeedbackTone.info,
    required this.title,
    this.body,
    this.action,
    this.duration = const Duration(seconds: 4),
    this.scope = FeedbackScope.global,
    this.localOwner,
    this.repeatCount = 1,
    this.remaining,
  });

  /// 运行时唯一 id；调用方通常不传，由 [FeedbackCenter] 分配。
  final String id;

  /// 去重键。相同 key + scope 的活动提示原位合并。
  final String? key;
  final FeedbackTone tone;
  final String title;
  final String? body;
  final FeedbackAction? action;
  final Duration duration;
  final FeedbackScope scope;

  /// 局部作用域标识；全局提示为 null。
  final Object? localOwner;
  final int repeatCount;

  /// 暂停后剩余时间，仅队列内部使用。
  final Duration? remaining;

  FeedbackToast copyWith({
    String? id,
    String? key,
    String? title,
    String? body,
    int? repeatCount,
    Duration? remaining,
    bool clearRemaining = false,
  }) {
    return FeedbackToast(
      id: id ?? this.id,
      key: key ?? this.key,
      tone: tone,
      title: title ?? this.title,
      body: body ?? this.body,
      action: action,
      duration: duration,
      scope: scope,
      localOwner: localOwner,
      repeatCount: repeatCount ?? this.repeatCount,
      remaining: clearRemaining ? null : (remaining ?? this.remaining),
    );
  }
}

class FeedbackMessage {
  const FeedbackMessage({
    required this.key,
    this.tone = FeedbackTone.info,
    required this.title,
    this.body,
    this.actions = const [],
    this.duration,
    this.dismissible = true,
    this.scope = FeedbackScope.global,
    this.localOwner,
  });

  /// 同 scope + key 原位更新，也是关闭指定消息的唯一句柄。
  final String key;
  final FeedbackTone tone;
  final String title;
  final String? body;
  final List<FeedbackAction> actions;

  /// null 表示常驻，直到条件解除或用户关闭。
  final Duration? duration;
  final bool dismissible;
  final FeedbackScope scope;
  final Object? localOwner;

  FeedbackMessage copyWith({
    FeedbackTone? tone,
    String? title,
    String? body,
    List<FeedbackAction>? actions,
    Duration? duration,
    bool? dismissible,
  }) {
    return FeedbackMessage(
      key: key,
      tone: tone ?? this.tone,
      title: title ?? this.title,
      body: body ?? this.body,
      actions: actions ?? this.actions,
      duration: duration ?? this.duration,
      dismissible: dismissible ?? this.dismissible,
      scope: scope,
      localOwner: localOwner,
    );
  }
}

/// 通知中心里的不可变历史条目。
class FeedbackHistoryEntry {
  const FeedbackHistoryEntry({
    required this.id,
    required this.tone,
    required this.title,
    this.body,
    required this.createdAt,
    this.kind = 'notice',
  });

  final String id;
  final FeedbackTone tone;
  final String title;
  final String? body;
  final DateTime createdAt;
  final String kind;
}

/// 全局反馈状态中心。
///
/// 只负责队列、去重、计时、容量与历史；不持有 context，也不直接弹窗。
/// UI 通过 Listenable 重建。测试可创建独立实例，生产由 GetIt 注册单例。
class FeedbackCenter extends ChangeNotifier {
  FeedbackCenter({
    this.maxVisibleToasts = 3,
    this.maxVisibleMessages = 2,
    this.maxActiveToasts = 8,
    this.maxHistory = 30,
    bool? autoDismissEnabled,
  }) : autoDismissEnabled = autoDismissEnabled ?? !disableAutoDismissForTest;

  final int maxVisibleToasts;
  final int maxVisibleMessages;
  final int maxActiveToasts;
  final int maxHistory;

  /// 测试配置统一关闭自动计时，避免无关反馈留下 pending Timer；
  /// 超时与暂停/恢复测试显式开启。生产环境不会设置禁用开关。
  @visibleForTesting
  static bool disableAutoDismissForTest = false;

  final bool autoDismissEnabled;

  final List<FeedbackToast> _toasts = [];
  final List<FeedbackToast> _pendingToasts = [];
  final List<FeedbackMessage> _messages = [];
  final List<FeedbackHistoryEntry> _history = [];
  final Map<String, Timer> _toastTimers = {};
  final Map<String, DateTime> _toastStartedAt = {};
  final Map<String, Timer> _messageTimers = {};
  final Set<String> _pausedToastIds = {};
  final Set<String> _unreadHistoryIds = {};

  int _seed = 0;
  int _unreadCount = 0;
  bool _modalOpen = false;
  bool _notificationOpen = false;
  bool _disposed = false;

  /// 当前顶部可见的 Toast；排队中的折叠项不在此列。
  List<FeedbackToast> get toasts => visibleToasts;

  /// 当前顶部可见的全局 Message；局部消息走 [messagesForOwner]。
  List<FeedbackMessage> get messages => visibleMessages;
  List<FeedbackHistoryEntry> get history => List.unmodifiable(_history);
  int get unreadCount => _unreadCount;
  bool get modalOpen => _modalOpen;
  bool get notificationOpen => _notificationOpen;

  void setNotificationOpen(bool open) {
    if (_notificationOpen == open) return;
    _notificationOpen = open;
    if (open) {
      markAllRead();
      for (final toast in _toasts) {
        pauseToast(toast.id);
      }
    } else {
      for (final toast in _toasts) {
        resumeToast(toast.id);
      }
    }
    _notify();
  }

  int get foldedToastCount => visibleToasts.length >= maxVisibleToasts
      ? _toasts
                .where((item) => item.scope == FeedbackScope.global)
                .skip(maxVisibleToasts)
                .length +
            _pendingToasts.length
      : _pendingToasts.length;

  int get foldedMessageCount => _messages.length > maxVisibleMessages
      ? _messages.length - maxVisibleMessages
      : 0;

  int get pendingToastCount => _pendingToasts.length;

  /// 全局可见 Toast（局部提示由对应作用域自行读取）。
  List<FeedbackToast> get visibleToasts => _toasts
      .where((item) => item.scope == FeedbackScope.global)
      .take(maxVisibleToasts)
      .toList(growable: false);

  List<FeedbackMessage> get visibleMessages {
    final global = _messages
        .where((item) => item.scope == FeedbackScope.global)
        .toList();
    const priority = {
      FeedbackTone.error: 0,
      FeedbackTone.warning: 1,
      FeedbackTone.info: 2,
      FeedbackTone.success: 3,
      FeedbackTone.neutral: 4,
    };
    global.sort((a, b) {
      final byTone = (priority[a.tone] ?? 9).compareTo(priority[b.tone] ?? 9);
      if (byTone != 0) return byTone;
      return _messages.indexOf(a).compareTo(_messages.indexOf(b));
    });
    return global.take(maxVisibleMessages).toList(growable: false);
  }

  /// 被顶部容量折叠的消息数（不是全部隐藏的局部消息）。
  int get globalFoldedMessageCount {
    final count = _messages
        .where((item) => item.scope == FeedbackScope.global)
        .length;
    return count > maxVisibleMessages ? count - maxVisibleMessages : 0;
  }

  List<FeedbackToast> toastsForOwner(Object owner) => _toasts
      .where(
        (item) => item.scope == FeedbackScope.local && item.localOwner == owner,
      )
      .toList(growable: false);

  List<FeedbackMessage> messagesForOwner(Object owner) => _messages
      .where(
        (item) => item.scope == FeedbackScope.local && item.localOwner == owner,
      )
      .toList(growable: false);

  String _nextId(String prefix) =>
      '$prefix-${++_seed}-${DateTime.now().microsecondsSinceEpoch}';

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  String? _dedupeOf(FeedbackToast toast) {
    if (toast.key == null) return null;
    return '${toast.scope.name}:${toast.localOwner ?? ''}:${toast.key}';
  }

  String _messageIdentity(FeedbackMessage message) =>
      '${message.scope.name}:${message.localOwner ?? ''}:${message.key}';

  /// 显示或合并 Toast，返回运行时 id。
  String showToast(FeedbackToast request) {
    request = _sanitizeToast(request);
    final dedupe = _dedupeOf(request);
    FeedbackToast? existing;
    if (dedupe != null) {
      for (final item in [..._toasts, ..._pendingToasts]) {
        if (_dedupeOf(item) == dedupe) {
          existing = item;
          break;
        }
      }
    }

    if (existing != null) {
      final updated = existing.copyWith(
        repeatCount: existing.repeatCount + 1,
        remaining: existing.duration,
        clearRemaining: true,
      );
      final activeIndex = _toasts.indexWhere((item) => item.id == existing!.id);
      if (activeIndex >= 0) {
        _toasts[activeIndex] = updated;
        _restartToastTimer(updated);
      } else {
        final pendingIndex = _pendingToasts.indexWhere(
          (item) => item.id == existing!.id,
        );
        if (pendingIndex >= 0) _pendingToasts[pendingIndex] = updated;
      }
      _recordToastHistory(updated);
      _notify();
      return existing.id;
    }

    final toast = request.copyWith(id: _nextId('toast'));
    if (_modalOpen && toast.scope == FeedbackScope.global) {
      _pendingToasts.add(toast);
      if (_pendingToasts.length > 8) _pendingToasts.removeAt(0);
    } else {
      _toasts.insert(0, toast);
      _trimActiveToasts();
      _syncToastTimers();
    }
    _recordToastHistory(toast);
    _notify();
    return toast.id;
  }

  void _trimActiveToasts() {
    // 容量只约束全局队列；局部 Toast 属于各自作用域，不能被全局事件挤掉。
    final global = _toasts
        .where((item) => item.scope == FeedbackScope.global)
        .toList();
    if (global.length <= maxActiveToasts) return;
    final removed = global.last;
    _toasts.remove(removed);
    _cancelToastTimer(removed.id);
  }

  /// 只为当前可见的三条启动计时器；新提示插入后，被挤到折叠区的计时器暂停。
  void _syncToastTimers() {
    final visibleIds = {
      ...visibleToasts.map((item) => item.id),
      ..._toasts
          .where((item) => item.scope == FeedbackScope.local)
          .map((item) => item.id),
    };
    for (final toast in List<FeedbackToast>.from(_toasts)) {
      if (!visibleIds.contains(toast.id)) {
        final timer = _toastTimers.remove(toast.id);
        timer?.cancel();
        _toastStartedAt.remove(toast.id);
      } else if (!_pausedToastIds.contains(toast.id) &&
          !_toastTimers.containsKey(toast.id)) {
        _armToastTimer(toast);
      }
    }
  }

  /// 仅写入通知中心，不弹 Toast、不制造顶部干扰；用于后台任务成功摘要。
  void recordHistory({
    required String id,
    required String title,
    String? body,
    FeedbackTone tone = FeedbackTone.info,
    String kind = 'task',
    bool unread = false,
  }) {
    final containsSensitive =
        _containsSensitiveText(title) || _containsSensitiveText(body ?? '');
    final safeTitle = containsSensitive ? _safeText(title) : title;
    final safeBody = body == null
        ? null
        : containsSensitive
        ? _safeText(body)
        : body;
    _history.removeWhere((entry) => entry.id == id);
    _history.insert(
      0,
      FeedbackHistoryEntry(
        id: id,
        tone: tone,
        title: safeTitle,
        body: safeBody,
        createdAt: DateTime.now(),
        kind: kind,
      ),
    );
    if (unread) _unreadHistoryIds.add(id);
    _trimHistory();
    _notify();
  }

  // 脱敏检测与替换共用字段清单；中英文键名、下划线/驼峰变体都在这里收敛。
  static const _credentialKeyPattern =
      r'(?:access[_-]?token|auth[_-]?code|client[_-]?secret|api[_-]?key|'
      r'token|authorization|password|passwd|secret|'
      r'密码|口令|令牌|授权码|密钥)';

  static String _safeText(String value) {
    var safe = value
        // 整条 URL 替换，查询参数中的令牌不会单独残留。
        .replaceAll(RegExp(r'https?://[^\s]+'), '[地址已隐藏]')
        .replaceAll(
          RegExp(
            r'(?:/Users/|/Volumes/|/private/var/|/var/folders/|[A-Za-z]:\\)[^\s]+',
          ),
          '[路径已隐藏]',
        )
        .replaceAllMapped(
          // Authorization 后面的整段凭据都要隐藏，不能只遮住 Bearer/Basic。
          RegExp(
            r'\b(authorization)\s*[=:]\s*[^\r\n,;；]+',
            caseSensitive: false,
          ),
          (match) => '${match[1]}=***',
        )
        .replaceAll(
          RegExp(r'\bBearer\s+[A-Za-z0-9._~+/=-]+', caseSensitive: false),
          'Bearer ***',
        )
        .replaceAllMapped(
          RegExp(
            '($_credentialKeyPattern)\\s*[=:：]\\s*[^\\s,;；]+',
            caseSensitive: false,
          ),
          (match) => '${match[1]}=***',
        );
    if (safe.length > 500) safe = '${safe.substring(0, 497)}…';
    return safe;
  }

  FeedbackToast _sanitizeToast(FeedbackToast toast) {
    if (toast.title.length <= 500 &&
        (toast.body == null || toast.body!.length <= 500) &&
        !_containsSensitiveText(toast.title) &&
        !_containsSensitiveText(toast.body ?? '')) {
      return toast;
    }
    return toast.copyWith(
      title: _safeText(toast.title),
      body: toast.body == null ? null : _safeText(toast.body!),
    );
  }

  FeedbackMessage _sanitizeMessage(FeedbackMessage message) {
    if (!_containsSensitiveText(message.title) &&
        !_containsSensitiveText(message.body ?? '')) {
      return message;
    }
    return message.copyWith(
      title: _safeText(message.title),
      body: message.body == null ? null : _safeText(message.body!),
    );
  }

  static bool _containsSensitiveText(String value) {
    return RegExp(
      'https?://|/Users/|/Volumes/|/private/var/|/var/folders/|[A-Za-z]:\\\\'
      r'|\bBearer\s+[A-Za-z0-9._~+/=-]+'
      '|$_credentialKeyPattern\\s*[=:：]',
      caseSensitive: false,
    ).hasMatch(value);
  }

  void _recordToastHistory(FeedbackToast toast) {
    // 同一运行时 Toast 的重复触发只更新历史，不制造重复通知。
    _history.removeWhere((entry) => entry.id == toast.id);
    _history.insert(
      0,
      FeedbackHistoryEntry(
        id: toast.id,
        tone: toast.tone,
        title: toast.repeatCount > 1
            ? '${toast.title} ×${toast.repeatCount}'
            : toast.title,
        body: toast.body,
        createdAt: DateTime.now(),
        kind: 'toast',
      ),
    );
    _unreadHistoryIds.add(toast.id);
    _trimHistory();
  }

  void _recordMessageHistory(FeedbackMessage message) {
    final identity = _messageIdentity(message);
    _history.removeWhere((entry) => entry.id == identity);
    _history.insert(
      0,
      FeedbackHistoryEntry(
        id: identity,
        tone: message.tone,
        title: message.title,
        body: message.body,
        createdAt: DateTime.now(),
        kind: 'message',
      ),
    );
    _unreadHistoryIds.add(identity);
    _trimHistory();
  }

  void _trimHistory() {
    if (_history.length > maxHistory) {
      _history.removeRange(maxHistory, _history.length);
    }
    // 已读条目不能因新通知重新变成未读；历史淘汰时同步丢弃其未读身份。
    final retainedIds = _history.map((entry) => entry.id).toSet();
    _unreadHistoryIds.removeWhere((id) => !retainedIds.contains(id));
    _unreadCount = _unreadHistoryIds.length;
  }

  void _armToastTimer(FeedbackToast toast) {
    if (!autoDismissEnabled ||
        toast.duration <= Duration.zero ||
        _pausedToastIds.contains(toast.id)) {
      return;
    }
    _toastTimers[toast.id]?.cancel();
    final remaining = toast.remaining ?? toast.duration;
    _toastStartedAt[toast.id] = DateTime.now();
    _toastTimers[toast.id] = Timer(remaining, () => dismissToast(toast.id));
  }

  void _restartToastTimer(FeedbackToast toast) {
    _cancelToastTimer(toast.id);
    final index = _toasts.indexWhere((item) => item.id == toast.id);
    if (index >= 0) _toasts[index] = toast.copyWith(clearRemaining: true);
    _armToastTimer(_toasts[index]);
  }

  void _cancelToastTimer(String id) {
    _toastTimers.remove(id)?.cancel();
    _toastStartedAt.remove(id);
    _pausedToastIds.remove(id);
  }

  void dismissToast(String id) {
    final existed = _toasts.any((item) => item.id == id);
    final wasPending = _pendingToasts.any((item) => item.id == id);
    _toasts.removeWhere((item) => item.id == id);
    _pendingToasts.removeWhere((item) => item.id == id);
    _cancelToastTimer(id);
    _syncToastTimers();
    if (existed || wasPending) {
      _notify();
    }
  }

  void pauseToast(String id) {
    final timer = _toastTimers[id];
    if (timer == null || !timer.isActive) {
      return;
    }
    final toast = _toasts.firstWhere((item) => item.id == id);
    final started = _toastStartedAt[id] ?? DateTime.now();
    final elapsed = DateTime.now().difference(started);
    final remaining = (toast.remaining ?? toast.duration) - elapsed;
    final index = _toasts.indexWhere((item) => item.id == id);
    if (index >= 0) {
      _toasts[index] = toast.copyWith(
        remaining: remaining.isNegative ? Duration.zero : remaining,
      );
    }
    timer.cancel();
    _toastTimers.remove(id);
    _toastStartedAt.remove(id);
    _pausedToastIds.add(id);
  }

  void resumeToast(String id) {
    if (!_pausedToastIds.remove(id)) return;
    final index = _toasts.indexWhere((item) => item.id == id);
    if (index < 0) return;
    _armToastTimer(_toasts[index]);
    _notify();
  }

  /// 路由观察器通知有/无主模态。只暂停全局 Toast，不清理历史。
  void setModalOpen(bool open) {
    if (_modalOpen == open) return;
    _modalOpen = open;
    if (open) {
      final globalIds = _toasts
          .where((item) => item.scope == FeedbackScope.global)
          .map((item) => item.id)
          .toList();
      for (final id in globalIds) {
        pauseToast(id);
      }
      // 只暂存全局 Toast；Dialog / 卡片内部的局部提示继续独立显示和计时。
      final suspended = _toasts
          .where((item) => item.scope == FeedbackScope.global)
          .toList();
      _pendingToasts.insertAll(0, suspended);
      _toasts.removeWhere((item) => item.scope == FeedbackScope.global);
    } else {
      final resumed = List<FeedbackToast>.from(_pendingToasts);
      _toasts.insertAll(0, resumed.reversed);
      _pendingToasts.clear();
      _trimActiveToasts();
      // 只恢复本次被暂存的全局提示；局部提示的悬停/聚焦暂停状态保持不变。
      for (final toast in resumed) {
        _pausedToastIds.remove(toast.id);
      }
      _syncToastTimers();
    }
    _notify();
  }

  /// 新增或原位更新 Message。返回稳定 key。
  String showMessage(FeedbackMessage message) {
    message = _sanitizeMessage(message);
    final index = _messages.indexWhere(
      (item) => _messageIdentity(item) == _messageIdentity(message),
    );
    if (index >= 0) {
      _messages[index] = message;
    } else {
      _messages.add(message);
    }
    _messageTimers.remove(_messageIdentity(message))?.cancel();
    if (autoDismissEnabled &&
        message.duration != null &&
        message.duration! > Duration.zero) {
      _messageTimers[_messageIdentity(message)] = Timer(message.duration!, () {
        clearMessage(
          message.key,
          scope: message.scope,
          localOwner: message.localOwner,
        );
      });
    }
    _recordMessageHistory(message);
    _notify();
    return message.key;
  }

  void clearMessage(
    String key, {
    FeedbackScope scope = FeedbackScope.global,
    Object? localOwner,
  }) {
    final identity = _messageIdentity(
      FeedbackMessage(
        key: key,
        scope: scope,
        localOwner: localOwner,
        title: '',
      ),
    );
    _messageTimers.remove(identity)?.cancel();
    final before = _messages.length;
    _messages.removeWhere((item) => _messageIdentity(item) == identity);
    if (before != _messages.length) _notify();
  }

  /// 页面、表单或 Dialog 销毁时清理其全部活动反馈，历史记录仍保留。
  void clearOwner(Object owner) {
    final ownedToastIds = _toasts
        .where(
          (item) =>
              item.scope == FeedbackScope.local && item.localOwner == owner,
        )
        .map((item) => item.id)
        .toSet();
    for (final id in ownedToastIds) {
      _cancelToastTimer(id);
      _pausedToastIds.remove(id);
    }
    _toasts.removeWhere((item) => ownedToastIds.contains(item.id));
    _pendingToasts.removeWhere(
      (item) => item.scope == FeedbackScope.local && item.localOwner == owner,
    );

    final ownedMessageIdentities = _messages
        .where(
          (item) =>
              item.scope == FeedbackScope.local && item.localOwner == owner,
        )
        .map(_messageIdentity)
        .toSet();
    for (final identity in ownedMessageIdentities) {
      _messageTimers.remove(identity)?.cancel();
    }
    _messages.removeWhere(
      (item) => ownedMessageIdentities.contains(_messageIdentity(item)),
    );
    if (ownedToastIds.isNotEmpty || ownedMessageIdentities.isNotEmpty) {
      _notify();
    }
  }

  void markAllRead() {
    if (_unreadCount == 0) return;
    _unreadCount = 0;
    _unreadHistoryIds.clear();
    _notify();
  }

  void clearHistory() {
    _history.clear();
    _unreadHistoryIds.clear();
    _unreadCount = 0;
    _notify();
  }

  /// 测试之间清理可见反馈和计时器，保留容器中的服务注册。
  @visibleForTesting
  void resetForTest() {
    for (final timer in _toastTimers.values) {
      timer.cancel();
    }
    for (final timer in _messageTimers.values) {
      timer.cancel();
    }
    _toastTimers.clear();
    _messageTimers.clear();
    _toasts.clear();
    _pendingToasts.clear();
    _toastStartedAt.clear();
    _messages.clear();
    _history.clear();
    _unreadHistoryIds.clear();
    _unreadCount = 0;
    _pausedToastIds.clear();
    _modalOpen = false;
    _notificationOpen = false;
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final timer in _toastTimers.values) {
      timer.cancel();
    }
    for (final timer in _messageTimers.values) {
      timer.cancel();
    }
    _toastTimers.clear();
    _messageTimers.clear();
    super.dispose();
  }
}
