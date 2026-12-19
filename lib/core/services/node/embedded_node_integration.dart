part of 'node_settings_service.dart';

/// 内嵌版节点运行状态与节点服务的衔接方法。
extension EmbeddedNodeIntegration on NodeSettingsService {
  /// 本机节点实际监听端口：内嵌版使用节点进程端口，否则用设置端口。
  int get localNodeEffectivePort {
    final port = embeddedNode.activePort.value;
    return port > 0 ? port : localNodePort.value;
  }

  /// 节点进程启动/切换后刷新本机 API 列表并通知数据页重连。
  Future<void> notifyLocalNodeChanged() async {
    await _refreshLocalApiList();
    _emitLibraryMutation();
  }

  /// 应用退出时优雅停止内置节点；失败只记日志，不阻塞退出。
  Future<void> shutdownEmbeddedNode() async {
    try {
      await embeddedNode.stop();
    } catch (error) {
      _logger.log('退出时停止内置节点失败: $error', name: 'WARN');
    }
  }
}
