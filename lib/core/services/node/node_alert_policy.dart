import 'package:get_it/get_it.dart';

import 'node_settings_service.dart';

/// 节点状态提示的统一模式门控：仅远程模式展示节点断开、容灾/重连失败类提示。
abstract final class NodeAlertPolicy {
  /// 按节点服务当前模式判断是否允许展示节点状态提示。
  static bool allowsFor(NodeSettingsService service) => service.isRemoteMode;

  /// 全局节点服务是否允许展示节点状态提示；未注册时按允许处理。
  static bool get allowsCurrentNodeStatusAlerts {
    if (!GetIt.instance.isRegistered<NodeSettingsService>()) {
      return true;
    }
    return allowsFor(GetIt.instance<NodeSettingsService>());
  }

  /// 按当前模式过滤节点状态提示文本；本机模式返回空串。
  static String filterStatusMessage(
    NodeSettingsService service,
    String message,
  ) {
    if (message.isEmpty || allowsFor(service)) return message;
    return '';
  }

  /// 判断指定来源的错误是否应展示：本机来源始终展示，远程来源仅远程模式展示。
  static bool allowsSourceError(
    NodeSettingsService service, {
    required bool isRemoteSource,
  }) {
    return !isRemoteSource || allowsFor(service);
  }
}
