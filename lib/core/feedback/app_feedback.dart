import 'package:flutter/widgets.dart';

import 'feedback_center.dart';
import 'feedback_store.dart';

/// 业务代码的统一反馈入口。
///
/// 全局：AppFeedback.success('已保存')；
/// 局部：AppFeedback.of(context).warning('此目录不可读')。
/// 不允许在业务 Service 中保存 context；无 context 时始终走全局作用域。
class AppFeedback {
  const AppFeedback._(this._context);

  final BuildContext? _context;

  static AppFeedback of(BuildContext context) => AppFeedback._(context);

  static FeedbackCenter get _center => FeedbackStore.instance;

  static Object? _owner(BuildContext? context) =>
      context == null ? null : FeedbackScopeHost.maybeOwnerOf(context);

  static FeedbackScopeData _scope(BuildContext? context) {
    final owner = _owner(context);
    return FeedbackScopeData(
      scope: owner == null ? FeedbackScope.global : FeedbackScope.local,
      owner: owner,
    );
  }

  static String toast(
    String title, {
    String? body,
    FeedbackTone tone = FeedbackTone.info,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 4),
  }) {
    final scope = _scope(null);
    return _center.showToast(FeedbackToast(
      title: title,
      body: body,
      tone: tone,
      key: key,
      action: action,
      duration: _durationFor(tone, duration),
      scope: scope.scope,
      localOwner: scope.owner,
    ));
  }

  static String success(
    String title, {
    String? body,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 3),
  }) => toast(title, body: body, tone: FeedbackTone.success, key: key, action: action, duration: duration);

  static String info(
    String title, {
    String? body,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 4),
  }) => toast(title, body: body, tone: FeedbackTone.info, key: key, action: action, duration: duration);

  static String warning(
    String title, {
    String? body,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 6),
  }) => toast(title, body: body, tone: FeedbackTone.warning, key: key, action: action, duration: duration);

  static String error(
    String title, {
    String? body,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 8),
  }) => toast(title, body: body, tone: FeedbackTone.error, key: key, action: action, duration: duration);

  /// 常驻全局 Message。相同 [key] 原位更新，条件解除时必须调用 [clearMessage]。
  static String message(
    FeedbackMessage message,
  ) => _center.showMessage(message);

  static String showMessage({
    required String key,
    required String title,
    String? body,
    FeedbackTone tone = FeedbackTone.info,
    List<FeedbackAction> actions = const [],
    Duration? duration,
    bool dismissible = true,
  }) {
    return message(FeedbackMessage(
      key: key,
      title: title,
      body: body,
      tone: tone,
      actions: actions,
      duration: duration,
      dismissible: dismissible,
    ));
  }

  /// 旧 `showSnack(title, message)` 的语义适配，供尚未逐句改写的共享出口复用。
  /// 新代码应直接使用 success/error/warning/info，不再传中文标题判断级别。
  static void legacyTitle(
    String title,
    String message, {
    Duration duration = const Duration(seconds: 4),
  }) {
    final text = '$title：$message';
    final normalized = title.trim();
    if (normalized.contains('部分') || normalized.contains('警告')) {
      warning(text, duration: duration);
      return;
    }
    if (normalized.contains('失败') ||
        normalized.contains('错误') ||
        normalized.contains('异常') ||
        normalized.startsWith('无法')) {
      error(text, duration: duration);
      return;
    }
    if (normalized == '成功' ||
        normalized == '完成' ||
        normalized == '导入成功' ||
        normalized == '检测完成' ||
        normalized.endsWith('成功')) {
      success(text, duration: duration);
      return;
    }
    info(text, duration: duration);
  }

  static void clearMessage(String key) => _center.clearMessage(key);

  /// 局部 Toast；必须位于 [FeedbackScope] 或局部反馈宿主之下。
  String showToast(
    String title, {
    String? body,
    FeedbackTone tone = FeedbackTone.info,
    String? key,
    FeedbackAction? action,
    Duration duration = const Duration(seconds: 4),
  }) {
    final scope = _scope(_context);
    return _center.showToast(FeedbackToast(
      title: title,
      body: body,
      tone: tone,
      key: key,
      action: action,
      duration: _durationFor(tone, duration),
      scope: scope.scope,
      localOwner: scope.owner,
    ));
  }

  String successLocal(String title, {String? body, String? key}) =>
      showToast(title, body: body, tone: FeedbackTone.success, key: key, duration: const Duration(seconds: 3));

  String errorLocal(String title, {String? body, String? key, FeedbackAction? action}) =>
      showToast(title, body: body, tone: FeedbackTone.error, key: key, action: action, duration: const Duration(seconds: 8));

  String warningLocal(String title, {String? body, String? key, FeedbackAction? action}) =>
      showToast(title, body: body, tone: FeedbackTone.warning, key: key, action: action, duration: const Duration(seconds: 6));

  String showMessageLocal({
    required String key,
    required String title,
    String? body,
    FeedbackTone tone = FeedbackTone.info,
    List<FeedbackAction> actions = const [],
    Duration? duration,
    bool dismissible = true,
  }) {
    final scope = _scope(_context);
    return _center.showMessage(FeedbackMessage(
      key: key,
      title: title,
      body: body,
      tone: tone,
      actions: actions,
      duration: duration,
      dismissible: dismissible,
      scope: scope.scope,
      localOwner: scope.owner,
    ));
  }

  void clearMessageLocal(String key) {
    final scope = _scope(_context);
    _center.clearMessage(key, scope: scope.scope, localOwner: scope.owner);
  }

  static Duration _durationFor(FeedbackTone tone, Duration requested) {
    // 调用方显式传 Duration.zero 表示常驻；其余按语义给默认值，不强制截断。
    if (requested == Duration.zero) return Duration.zero;
    return requested;
  }
}

class FeedbackScopeData {
  const FeedbackScopeData({required this.scope, this.owner});

  final FeedbackScope scope;
  final Object? owner;
}
