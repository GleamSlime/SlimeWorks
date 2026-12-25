import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/view_models/novel_reader_reading_sync.dart';

class _RecordingNodeService extends NodeSettingsService {
  final List<({String nodeId, String novelId, double progress})> calls = [];

  @override
  Future<void> updateNodeNovelProgress({
    required String nodeId,
    required String novelId,
    required double progress,
  }) async {
    calls.add((nodeId: nodeId, novelId: novelId, progress: progress));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await GetIt.instance.reset();
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  test('本机书籍阅读进度不会请求远程节点', () async {
    final service = _RecordingNodeService();
    GetIt.instance.registerSingleton<NodeSettingsService>(service);

    syncRemoteNovelReadingProgress('local-book-1', 0.6);
    await flushRemoteNovelReadingProgress('local-book-1');

    expect(service.calls, isEmpty);
  });

  test('远程书阅读进度按合成 ID 写回节点且以最新进度为准', () async {
    final service = _RecordingNodeService();
    GetIt.instance.registerSingleton<NodeSettingsService>(service);

    syncRemoteNovelReadingProgress('remote:node-a:raw-1', 0.2);
    syncRemoteNovelReadingProgress('remote:node-a:raw-1', 0.55);
    await flushRemoteNovelReadingProgress('remote:node-a:raw-1');

    expect(service.calls.length, 1);
    expect(service.calls.single.nodeId, 'node-a');
    expect(service.calls.single.novelId, 'raw-1');
    expect(service.calls.single.progress, closeTo(0.55, 0.0001));
  });

  test('退出阅读器时使用立即同步，不等节流窗口', () async {
    final service = _RecordingNodeService();
    GetIt.instance.registerSingleton<NodeSettingsService>(service);

    syncRemoteNovelReadingProgress('remote:node-a:raw-2', 0.8, immediate: true);
    await pumpEventQueue();

    expect(service.calls.length, 1);
    expect(service.calls.single.progress, closeTo(0.8, 0.0001));
  });
}
