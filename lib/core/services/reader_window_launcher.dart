import 'package:get_it/get_it.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';

import 'reader_window_protocol.dart';
import 'reader_window_service.dart';

/// 页面层使用的唯一窗口入口；未注册或非 macOS 时按“不支持”处理。
class ReaderWindowLauncher {
  static bool get isSupported {
    final di = GetIt.instance;
    return di.isRegistered<ReaderWindowService>() &&
        di<ReaderWindowService>().isSupported;
  }

  static Future<bool> openLocal(NovelMetadata novel) =>
      _open(ReaderWindowPayload.local(novel));

  static Future<bool> openRemote(
    NovelMetadata novel, {
    required String nodeId,
    required String nodeName,
  }) => _open(
    ReaderWindowPayload.remote(novel, nodeId: nodeId, nodeName: nodeName),
  );

  static Future<void> hideCurrent() async {
    if (!isSupported) return;
    await GetIt.instance<ReaderWindowService>().hideCurrentReader();
  }

  static Future<void> hideAllWindows() async {
    if (!isSupported) return;
    await GetIt.instance<ReaderWindowService>().hideAllWindows();
  }

  static Future<bool> _open(ReaderWindowPayload payload) async {
    if (!isSupported) return false;
    final window = await GetIt.instance<ReaderWindowService>().openReader(
      payload,
    );
    return window != null;
  }
}
