import 'dart:async';

import 'package:flutter/foundation.dart';

/// 安全告警类别；仅“需要用户处理”的事件可以发布，常规失败/探测抖动不发布。
enum SecurityAlertKind { authorizationFailed }

/// 更新就绪来源；OTA 与整包更新共用同一事件契约。
enum UpdateReadySource { ota, app }

/// 使已发布更新就绪事件失效的原因：取消、失败或被新状态取代。
enum UpdateInvalidationReason { cancelled, failed, superseded }

/// 可进入系统通知的业务事实。
///
/// [topic] 标识唯一状态源，[revision] 在同一 topic 内单调递增；通知桥用它丢弃
/// 重复事件以及恢复/取消后迟到的旧事件。
@immutable
sealed class SystemNotificationEvent {
  const SystemNotificationEvent({
    required this.entityId,
    required this.revision,
    required this.occurredAt,
    this.expiresAt,
  });

  final String entityId;
  final int revision;
  final DateTime occurredAt;
  final DateTime? expiresAt;

  String get topic;

  /// 是否应生成系统通知；恢复/失效事件只用于推进版本号。
  bool get wantsNotification => false;

  bool isExpiredAt(DateTime now) {
    final expiresAt = this.expiresAt;
    return expiresAt != null && now.isAfter(expiresAt);
  }
}

/// 节点授权失效等需要用户处理的安全事件。
final class SecurityAlertEvent extends SystemNotificationEvent {
  const SecurityAlertEvent({
    required this.nodeId,
    required this.nodeName,
    required super.revision,
    required super.occurredAt,
    this.kind = SecurityAlertKind.authorizationFailed,
    this.route,
  }) : super(entityId: nodeId);

  final String nodeId;
  final String nodeName;
  final SecurityAlertKind kind;
  final String? route;

  @override
  String get topic => 'security:node:$nodeId';

  @override
  bool get wantsNotification => true;
}

/// 安全状态恢复/节点移除后发布，用于丢弃恢复前迟到的旧事件。
final class SecurityAlertResolvedEvent extends SystemNotificationEvent {
  const SecurityAlertResolvedEvent({
    required this.nodeId,
    required super.revision,
    required super.occurredAt,
  }) : super(entityId: nodeId);

  final String nodeId;

  @override
  String get topic => 'security:node:$nodeId';
}

/// 更新产物确已准备完成（OTA readyForRestart / 整包安装就绪）。
final class UpdateReadyEvent extends SystemNotificationEvent {
  const UpdateReadyEvent({
    required this.version,
    required this.source,
    required super.revision,
    required super.occurredAt,
    this.route,
    super.expiresAt,
  }) : super(entityId: version);

  final String version;
  final UpdateReadySource source;
  final String? route;

  @override
  String get topic => 'update:${source.name}';

  @override
  bool get wantsNotification => true;
}

/// 更新被取消、失败或新检查取代后发布，用于丢弃过期的就绪事件。
final class UpdateInvalidatedEvent extends SystemNotificationEvent {
  const UpdateInvalidatedEvent({
    required this.source,
    required this.reason,
    required super.revision,
    required super.occurredAt,
    this.version,
  }) : super(entityId: version ?? '');

  final UpdateReadySource source;
  final UpdateInvalidationReason reason;
  final String? version;

  @override
  String get topic => 'update:${source.name}';
}

/// 系统通知领域事件总线；状态源只发布事实，不直接依赖通知服务。
class SystemNotificationEventBus {
  final StreamController<SystemNotificationEvent> _controller =
      StreamController<SystemNotificationEvent>.broadcast(sync: true);

  Stream<SystemNotificationEvent> get events => _controller.stream;

  bool get isClosed => _controller.isClosed;

  void publish(SystemNotificationEvent event) {
    if (_controller.isClosed) return;
    _controller.add(event);
  }

  Future<void> close() => _controller.close();
}
