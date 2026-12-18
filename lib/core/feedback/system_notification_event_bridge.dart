import 'dart:async';

import 'system_notification_event_bus.dart';
import 'system_notification_service.dart';

/// 把安全/更新领域事件收敛到 [SystemNotificationService] 的唯一桥接层。
///
/// 仅当事件是当前 topic 的最新版本、未过期且属于成功/待处理事实时才转成通知；
/// 取消、失败、恢复后的迟到事件和过期更新事件在此丢弃。
class SystemNotificationEventBridge {
  SystemNotificationEventBridge({
    required SystemNotificationService notifications,
    required SystemNotificationEventBus bus,
    DateTime Function()? nowProvider,
  }) : _notifications = notifications,
       _bus = bus,
       _now = nowProvider ?? DateTime.now;

  static const int _maxTrackedTopics = 256;

  final SystemNotificationService _notifications;
  final SystemNotificationEventBus _bus;
  final DateTime Function() _now;
  final Map<String, int> _latestRevision = {};
  StreamSubscription<SystemNotificationEvent>? _subscription;

  void start() {
    _subscription ??= _bus.events.listen(_onEvent);
  }

  Future<void> dispose() async {
    await _subscription?.cancel();
    _subscription = null;
  }

  void _onEvent(SystemNotificationEvent event) {
    final latest = _latestRevision[event.topic];
    if (latest != null && event.revision <= latest) return;
    if (latest == null && _latestRevision.length >= _maxTrackedTopics) {
      // 节点被长期增删时维持有界容量；淘汰最早的主题不会影响当前活跃节点。
      _latestRevision.remove(_latestRevision.keys.first);
    }
    _latestRevision[event.topic] = event.revision;
    if (!event.wantsNotification) return;
    if (event.isExpiredAt(_now())) return;
    unawaited(_dispatch(event));
  }

  Future<void> _dispatch(SystemNotificationEvent event) async {
    switch (event) {
      case SecurityAlertEvent():
        await _notifications.notifySecurityAlert(
          entityId: event.entityId,
          title: _securityTitle(event),
          body: _securityBody(event),
          route: event.route ?? '/settings',
        );
      case UpdateReadyEvent():
        await _notifications.notifyUpdateReady(
          entityId: event.entityId,
          version: event.version,
          route: event.route ?? '/settings',
        );
      case SecurityAlertResolvedEvent():
      case UpdateInvalidatedEvent():
        break;
    }
  }

  String _securityTitle(SecurityAlertEvent event) {
    return switch (event.kind) {
      SecurityAlertKind.authorizationFailed => '${event.nodeName} 授权失效',
    };
  }

  String _securityBody(SecurityAlertEvent event) {
    return switch (event.kind) {
      SecurityAlertKind.authorizationFailed =>
        '节点授权码错误，请在节点设置中重新核对授权码。',
    };
  }
}
