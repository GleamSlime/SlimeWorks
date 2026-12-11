import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/widget/widget_bridge.dart';
import 'package:slime_works/core/services/widget/widget_deep_link_navigation.dart';

void main() {
  test('合法 Widget URI 在首帧后导航，非法 URI 与外部 scheme 被忽略', () async {
    final locations = <String>[];
    final windows = <String>[];
    var frameReady = false;
    final firstFrame = Completer<void>();

    final pending = navigateToWidgetLink(
      'slimeworks://widget/mijia/device?did=plug%2F42',
      showWindow: () async => windows.add('show'),
      waitForFirstFrame: () => firstFrame.future,
      go: locations.add,
    );
    await Future<void>.delayed(Duration.zero);
    expect(windows, ['show']);
    expect(locations, isEmpty);

    frameReady = true;
    firstFrame.complete();
    await pending;
    expect(frameReady, isTrue);
    expect(locations, ['/mijia/stats?did=plug%2F42']);

    await navigateToWidgetLink(
      'https://evil.example/power',
      showWindow: () async => windows.add('bad'),
      waitForFirstFrame: () async {},
      go: locations.add,
    );
    await navigateToWidgetLink(
      'slimeworks://widget/other',
      showWindow: () async => windows.add('bad'),
      waitForFirstFrame: () async {},
      go: locations.add,
    );
    expect(locations, hasLength(1));
    expect(windows, ['show']);
  });

  test('启动时读取 initialDeepLink，运行时链接走同一导航入口', () async {
    final bridge = _FakeBridge('slimeworks://widget/power');
    final locations = <String>[];
    final service = WidgetDeepLinkService(
      bridge: bridge,
      navigate: (raw) => navigateToWidgetLink(
        raw,
        showWindow: () async {},
        waitForFirstFrame: () async {},
        go: locations.add,
      ),
    );

    await service.start();
    expect(locations, ['/power-stats']);

    bridge.controller.add('slimeworks://widget/mijia/overview');
    await Future<void>.delayed(Duration.zero);
    expect(locations, ['/power-stats', '/mijia']);

    bridge.controller.add('not a uri');
    await Future<void>.delayed(Duration.zero);
    expect(locations, hasLength(2));
    await service.dispose();
    await bridge.controller.close();
  });
}

class _FakeBridge implements WidgetBridge {
  _FakeBridge(this.initial);

  final String? initial;
  final StreamController<String> controller =
      StreamController<String>.broadcast();

  @override
  Future<String?> getInitialDeepLink() async => initial;

  @override
  Stream<String> get deepLinks => controller.stream;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
