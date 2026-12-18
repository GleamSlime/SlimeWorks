import 'dart:async';

import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/node/node_alert_policy.dart';

import 'app_feedback.dart';
import 'feedback_center.dart';
import 'system_notification_event_bus.dart';
import 'system_notification_service.dart';

/// 节点状态对用户的统一反馈入口。
///
/// 节点探测只报告可达性；应用内常驻 Message 与后台系统通知的组合收敛在这里，
/// 避免把展示文案、关闭动作和通知服务依赖散落到节点服务的各个探测分支。
abstract final class NodeFeedback {
  static String _unavailableKey(String nodeId) =>
      'node-unavailable-$nodeId';

  static String _authFailedKey(String nodeId) => 'node-auth-failed-$nodeId';

  static void showUnavailable({
    required String nodeId,
    required String nodeName,
  }) {
    // 本机模式下不展示节点断开/重连失败类提示。
    if (!NodeAlertPolicy.allowsCurrentNodeStatusAlerts) return;
    final key = _unavailableKey(nodeId);
    AppFeedback.showMessage(
      key: key,
      tone: FeedbackTone.warning,
      title: '$nodeName 连接中断',
      body: '远程数据暂时无法刷新，恢复后会自动重试。',
      actions: [
        FeedbackAction(
          id: 'dismiss-node-offline',
          label: '知道了',
          onPressed: () async => AppFeedback.clearMessage(key),
        ),
      ],
    );
    if (GetIt.instance.isRegistered<SystemNotificationService>()) {
      unawaited(
        GetIt.instance<SystemNotificationService>().notifyNodeUnavailable(
          nodeId: nodeId,
          nodeName: nodeName,
        ),
      );
    }
  }

  /// 探测恢复或确认只是授权问题时，移除对应的断线警告。
  static void clearUnavailable(String nodeId) {
    AppFeedback.clearMessage(_unavailableKey(nodeId));
  }

  /// 切到本机模式时清理所有远程节点遗留的断线提示。
  static void clearUnavailableForNodes(Iterable<String> nodeIds) {
    for (final nodeId in nodeIds) {
      AppFeedback.clearMessage(_unavailableKey(nodeId));
    }
  }

  /// 节点授权失效需要用户处理：应用内常驻警告，并经事件总线转成安全告警通知。
  static void showAuthorizationFailed({
    required String nodeId,
    required String nodeName,
    required int revision,
  }) {
    final key = _authFailedKey(nodeId);
    AppFeedback.showMessage(
      key: key,
      tone: FeedbackTone.warning,
      title: '$nodeName 授权失效',
      body: '节点授权码错误，请在节点设置中重新核对授权码。',
      actions: [
        FeedbackAction(
          id: 'dismiss-node-auth',
          label: '知道了',
          onPressed: () async => AppFeedback.clearMessage(key),
        ),
      ],
    );
    if (GetIt.instance.isRegistered<SystemNotificationEventBus>()) {
      GetIt.instance<SystemNotificationEventBus>().publish(
        SecurityAlertEvent(
          nodeId: nodeId,
          nodeName: nodeName,
          revision: revision,
          occurredAt: DateTime.now(),
        ),
      );
    }
  }

  /// 授权恢复、节点禁用/删除或配置变更后清理警告并发布恢复事件。
  static void clearAuthorizationFailed({
    required String nodeId,
    required int revision,
  }) {
    AppFeedback.clearMessage(_authFailedKey(nodeId));
    if (GetIt.instance.isRegistered<SystemNotificationEventBus>()) {
      GetIt.instance<SystemNotificationEventBus>().publish(
        SecurityAlertResolvedEvent(
          nodeId: nodeId,
          revision: revision,
          occurredAt: DateTime.now(),
        ),
      );
    }
  }
}
