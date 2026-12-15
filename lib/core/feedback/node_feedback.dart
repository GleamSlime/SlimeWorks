import 'dart:async';

import 'package:get_it/get_it.dart';

import 'app_feedback.dart';
import 'feedback_center.dart';
import 'system_notification_service.dart';

/// 节点状态对用户的统一反馈入口。
///
/// 节点探测只报告可达性；应用内常驻 Message 与后台系统通知的组合收敛在这里，
/// 避免把展示文案、关闭动作和通知服务依赖散落到节点服务的各个探测分支。
abstract final class NodeFeedback {
  static String _unavailableKey(String nodeId) =>
      'node-unavailable-$nodeId';

  static void showUnavailable({
    required String nodeId,
    required String nodeName,
  }) {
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
}
