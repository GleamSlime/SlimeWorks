import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/system_notification_event_bridge.dart';
import 'package:slime_works/core/feedback/system_notification_event_bus.dart';
import 'package:slime_works/core/feedback/system_notification_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/ota_update_service.dart';

import '../../helpers/fake_node_server.dart';

class _FakeSender implements SystemNotificationSender {
  final requests = <SystemNotificationRequest>[];
  ValueChanged<String?>? onTap;
  String? launchPayload;
  bool permissionGranted = true;

  @override
  Future<void> initialize({required ValueChanged<String?> onTap}) async {
    this.onTap = onTap;
  }

  @override
  Future<String?> launchRoute() async => launchPayload;

  @override
  Future<bool> requestPermission() async => permissionGranted;

  @override
  Future<void> show(SystemNotificationRequest request) async {
    requests.add(request);
  }
}

class _FakeOtaAdapter implements OtaAdapter {
  _FakeOtaAdapter({
    this.patch,
    this.error,
    this.applyCompleter,
  });

  final OtaPatchHandle? patch;
  final OtaFailure? error;
  final Completer<void>? applyCompleter;
  int applyCalls = 0;

  @override
  Future<void> init() async {}

  @override
  Future<bool> isAvailable() async => true;

  @override
  Future<OtaPatchHandle?> check() async => patch;

  @override
  Future<OtaApplyResult> apply(
    OtaPatchHandle handle, {
    void Function(double fraction)? onProgress,
  }) async {
    applyCalls++;
    onProgress?.call(0.5);
    final completer = applyCompleter;
    if (completer != null) await completer.future;
    final failure = error;
    if (failure != null) {
      return OtaApplyResult.failure(failure);
    }
    onProgress?.call(1);
    return const OtaApplyResult.success();
  }

  @override
  Future<void> rollback() async {}

  @override
  Future<String?> currentPatchVersion() async => null;

  @override
  Future<OtaBootDiagnostic?> lastBootDiagnostic() async => null;
}

Future<void> _flushEvents() => pumpEventQueue(times: 20);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late SharedPreferences prefs;

  setUpAll(() => HttpOverrides.global = null);

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  Future<SystemNotificationService> createNotifications(
    _FakeSender sender, {
    Duration dedupWindow = const Duration(minutes: 5),
  }) async {
    final service = SystemNotificationService(
      sender: sender,
      platform: SupportedNotificationPlatform.macOS,
      prefs: prefs,
      dedupWindow: dedupWindow,
    );
    await service.init();
    service.setAppForeground(false);
    return service;
  }

  group('SystemNotificationService 准入与脱敏', () {
    test('安全告警标题/正文脱敏，非白名单路由被丢弃', () async {
      final sender = _FakeSender();
      final service = await createNotifications(sender);

      await service.notifySecurityAlert(
        entityId: 'node-1',
        title: '节点 https://node.example.com/x 异常',
        body:
            '授权码 ABCD-1234-EF56-7890 读取 /Users/example/a.txt '
            '用户 a@b.com Authorization: Bearer secret-token',
        route: '/evil',
      );

      final request = sender.requests.single;
      expect(request.category, SystemNotificationCategory.security);
      expect(request.route, isNull);
      final text = '${request.title} ${request.body}';
      expect(text, isNot(contains('node.example.com')));
      expect(text, isNot(contains('ABCD-1234')));
      expect(text, isNot(contains('/Users/example')));
      expect(text, isNot(contains('a@b.com')));
      expect(text, isNot(contains('secret-token')));
      expect(text, contains('[地址已隐藏]'));
      expect(text, contains('[路径已隐藏]'));
      expect(text, contains('[凭据已隐藏]'));
      expect(text, contains('[邮箱已隐藏]'));
    });

    test('白名单路由保留，分类关闭、权限拒绝与前台均不发送', () async {
      final sender = _FakeSender();
      final service = await createNotifications(sender);

      await service.notifyUpdateReady(
        version: '1.2.3',
        route: '/notifications',
      );
      expect(sender.requests.single.route, '/notifications');

      await service.setCategoryEnabled(
        SystemNotificationCategory.update,
        false,
      );
      await service.notifyUpdateReady(version: '1.2.4');
      expect(sender.requests, hasLength(1));

      sender.permissionGranted = false;
      expect(await service.requestPermission(), isFalse);
      service.setAppForeground(false);
      await service.notifySecurityAlert(
        entityId: 'node-2',
        title: '节点授权失效',
      );
      expect(sender.requests, hasLength(1));

      sender.permissionGranted = true;
      expect(await service.requestPermission(), isTrue);
      service.setAppForeground(true);
      await service.notifySecurityAlert(
        entityId: 'node-3',
        title: '节点授权失效',
      );
      expect(sender.requests, hasLength(1));
    });

    test('深链点击只接受白名单，冷启动与热启动都不丢导航事件', () async {
      final sender = _FakeSender();
      sender.launchPayload = '/settings';
      final service = SystemNotificationService(
        sender: sender,
        platform: SupportedNotificationPlatform.macOS,
        prefs: prefs,
      );
      await service.init();

      expect(service.pendingRoute, '/settings');
      final routes = <String>[];
      service.onOpenRoute = routes.add;
      service.flushPendingRoute();
      expect(routes, ['/settings']);
      expect(service.pendingRoute, isNull);

      sender.onTap?.call('/notifications');
      sender.onTap?.call('/evil');
      expect(routes, ['/settings', '/notifications']);
    });
  });

  group('SystemNotificationEventBridge 事件过滤', () {
    late _FakeSender sender;
    late SystemNotificationService notifications;
    late SystemNotificationEventBus bus;
    late SystemNotificationEventBridge bridge;
    late DateTime now;

    setUp(() async {
      sender = _FakeSender();
      notifications = await createNotifications(
        sender,
        dedupWindow: Duration.zero,
      );
      bus = SystemNotificationEventBus();
      now = DateTime(2026, 12, 18, 12);
      bridge = SystemNotificationEventBridge(
        notifications: notifications,
        bus: bus,
        nowProvider: () => now,
      )..start();
    });

    tearDown(() async {
      await bridge.dispose();
      await bus.close();
    });

    test('重复修订、失效旧事件与过期事件不通知', () async {
      bus.publish(
        UpdateReadyEvent(
          version: '2.0.0',
          source: UpdateReadySource.ota,
          revision: 1,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));

      // 同修订重复事件丢弃
      bus.publish(
        UpdateReadyEvent(
          version: '2.0.0',
          source: UpdateReadySource.ota,
          revision: 1,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));

      // 取消/失败/新检查取代只推进版本号
      bus.publish(
        UpdateInvalidatedEvent(
          source: UpdateReadySource.ota,
          reason: UpdateInvalidationReason.cancelled,
          revision: 2,
          occurredAt: now,
        ),
      );
      // 恢复后迟到的旧事件必须被丢弃
      bus.publish(
        UpdateReadyEvent(
          version: '2.0.0',
          source: UpdateReadySource.ota,
          revision: 1,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));

      // 过期事件不通知
      bus.publish(
        UpdateReadyEvent(
          version: '2.0.1',
          source: UpdateReadySource.ota,
          revision: 3,
          occurredAt: now.subtract(const Duration(hours: 1)),
          expiresAt: now.subtract(const Duration(minutes: 1)),
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));

      // 新版本就绪正常通知
      bus.publish(
        UpdateReadyEvent(
          version: '2.0.2',
          source: UpdateReadySource.ota,
          revision: 4,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests.map((r) => r.body), [
        contains('2.0.0'),
        contains('2.0.2'),
      ]);
      expect(sender.requests.last.category, SystemNotificationCategory.update);
    });

    test('安全告警去重、恢复后旧事件丢弃，并过滤非白名单路由', () async {
      bus.publish(
        SecurityAlertEvent(
          nodeId: 'n1',
          nodeName: '书房节点',
          revision: 1,
          occurredAt: now,
          route: '/evil',
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));
      expect(sender.requests.single.category, SystemNotificationCategory.security);
      expect(sender.requests.single.route, isNull);

      bus.publish(
        SecurityAlertEvent(
          nodeId: 'n1',
          nodeName: '书房节点',
          revision: 1,
          occurredAt: now,
        ),
      );
      bus.publish(
        SecurityAlertResolvedEvent(
          nodeId: 'n1',
          revision: 2,
          occurredAt: now,
        ),
      );
      // 恢复后迟到的旧告警
      bus.publish(
        SecurityAlertEvent(
          nodeId: 'n1',
          nodeName: '书房节点',
          revision: 1,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(1));

      bus.publish(
        SecurityAlertEvent(
          nodeId: 'n1',
          nodeName: '书房节点',
          revision: 3,
          occurredAt: now,
        ),
      );
      await _flushEvents();
      expect(sender.requests, hasLength(2));
    });
  });

  group('OtaUpdateService 更新就绪事件', () {
    late _FakeSender sender;
    late SystemNotificationService notifications;
    late SystemNotificationEventBus bus;
    late SystemNotificationEventBridge bridge;

    setUp(() async {
      sender = _FakeSender();
      notifications = await createNotifications(sender);
      bus = SystemNotificationEventBus();
      bridge = SystemNotificationEventBridge(
        notifications: notifications,
        bus: bus,
      )..start();
    });

    tearDown(() async {
      await bridge.dispose();
      await bus.close();
    });

    OtaUpdateService createService(OtaAdapter adapter) => OtaUpdateService(
      adapter: adapter,
      isIOS: true,
      debugMode: false,
      eventBus: bus,
    );

    test('下载安装成功才通知更新就绪，重复安装按版本去重', () async {
      final adapter = _FakeOtaAdapter(
        patch: OtaPatchHandle(token: Object(), version: '42', size: 1024),
      );
      final service = createService(adapter);

      await service.checkForUpdate();
      await service.downloadAndInstall();
      await _flushEvents();
      expect(sender.requests, hasLength(1));
      expect(sender.requests.single.category, SystemNotificationCategory.update);
      expect(sender.requests.single.body, contains('42'));
      expect(sender.requests.single.route, '/settings');

      await service.downloadAndInstall();
      await _flushEvents();
      expect(sender.requests, hasLength(1));
    });

    test('检查后取消、安装失败均不通知', () async {
      final cancelled = createService(
        _FakeOtaAdapter(
          patch: OtaPatchHandle(token: Object(), version: '43', size: 1024),
        ),
      );
      await cancelled.checkForUpdate();
      await cancelled.dismissUpdate();
      await _flushEvents();
      expect(sender.requests, isEmpty);

      final failed = createService(
        _FakeOtaAdapter(
          patch: OtaPatchHandle(token: Object(), version: '44', size: 1024),
          error: OtaFailure.signature,
        ),
      );
      await failed.checkForUpdate();
      await failed.downloadAndInstall();
      await _flushEvents();
      expect(sender.requests, isEmpty);
    });

    test('安装中被回滚/取消，迟到的成功结果不通知', () async {
      final completer = Completer<void>();
      final adapter = _FakeOtaAdapter(
        patch: OtaPatchHandle(token: Object(), version: '45', size: 1024),
        applyCompleter: completer,
      );
      final service = createService(adapter);
      await service.checkForUpdate();

      final installing = service.downloadAndInstall();
      await service.rollback();
      completer.complete();
      await installing;
      await _flushEvents();

      expect(sender.requests, isEmpty);
    });
  });

  group('NodeSettingsService 授权失效安全告警', () {
    late FakeNodeServer server;
    late FeedbackCenter feedback;
    late _FakeSender sender;
    late SystemNotificationService notifications;
    late SystemNotificationEventBus bus;
    late SystemNotificationEventBridge bridge;
    late NodeSettingsService service;

    setUp(() async {
      server = await FakeNodeServer.start();
      feedback = FeedbackCenter();
      FeedbackStore.overrideForTest(feedback);
      await GetIt.instance.reset();
      sender = _FakeSender();
      notifications = await createNotifications(sender);
      bus = SystemNotificationEventBus();
      bridge = SystemNotificationEventBridge(
        notifications: notifications,
        bus: bus,
      )..start();
      GetIt.instance.registerSingleton<SystemNotificationEventBus>(bus);
      service = NodeSettingsService();
      service.remoteNodes.add(
        NodeEndpoint(
          id: 'node-a',
          name: '书房节点',
          apiBaseUrl: server.baseUrl,
          authCode: 'SECRET-AUTH-CODE',
        ),
      );
    });

    tearDown(() async {
      await bridge.dispose();
      await bus.close();
      await GetIt.instance.reset();
      FeedbackStore.overrideForTest(null);
      feedback.dispose();
      await server.dispose();
    });

    test('确认 401 才告警一次，不暴露地址与授权码', () async {
      server.responder = (request) => FakeNodeReply.unauthorized();

      await service.checkNodeConnectivity('node-a');
      await _flushEvents();
      expect(sender.requests, hasLength(1));
      final request = sender.requests.single;
      expect(request.category, SystemNotificationCategory.security);
      expect(request.route, '/settings');
      final text = '${request.title} ${request.body}';
      expect(text, contains('书房节点'));
      expect(text, isNot(contains(server.baseUrl)));
      expect(text, isNot(contains('SECRET-AUTH-CODE')));
      expect(feedback.messages, hasLength(1));

      // 重复探活不重复告警
      await service.checkNodeConnectivity('node-a');
      await _flushEvents();
      expect(sender.requests, hasLength(1));
    });

    test('恢复后迟到的旧探测结果不再告警', () async {
      var requests = 0;
      server.responder = (request) {
        requests++;
        if (requests == 1) {
          return FakeNodeReply(
            statusCode: HttpStatus.unauthorized,
            json: <String, dynamic>{'success': false, 'error': 'unauthorized'},
            delay: const Duration(milliseconds: 150),
          );
        }
        return FakeNodeReply.successData(<String, dynamic>{'pong': true});
      };

      final staleProbe = service.checkNodeConnectivity('node-a');
      await server.waitForRequestCount(1);
      final recoveredProbe = service.checkNodeConnectivity('node-a');
      await recoveredProbe;
      await staleProbe;
      await _flushEvents();

      expect(service.nodeConnectivity['node-a'], isTrue);
      expect(sender.requests, isEmpty);
      expect(feedback.messages, isEmpty);
    });

    test('探测期间节点被禁用/删除，取消后的旧结果不告警', () async {
      server.responder = (_) => FakeNodeReply(
        statusCode: HttpStatus.unauthorized,
        json: <String, dynamic>{'success': false, 'error': 'unauthorized'},
        delay: const Duration(milliseconds: 150),
      );

      final probe = service.checkNodeConnectivity('node-a');
      await server.waitForRequestCount(1);
      service.remoteNodes[0] = service.remoteNodes[0].copyWith(enabled: false);
      await probe;
      await _flushEvents();

      expect(sender.requests, isEmpty);
    });

    test('节点禁用或普通成功状态不产生安全告警', () async {
      server.responder = (_) => FakeNodeReply.unauthorized();
      service.remoteNodes[0] = service.remoteNodes[0].copyWith(enabled: false);
      await service.checkNodeConnectivity('node-a');
      await _flushEvents();
      expect(sender.requests, isEmpty);

      service.remoteNodes[0] = service.remoteNodes[0].copyWith(enabled: true);
      server.responder = (_) => FakeNodeReply.successData(<String, dynamic>{});
      await service.checkNodeConnectivity('node-a');
      await _flushEvents();
      expect(sender.requests, isEmpty);
    });

    test('授权恢复后清理告警消息', () async {
      server.responder = (_) => FakeNodeReply.unauthorized();
      await service.checkNodeConnectivity('node-a');
      await _flushEvents();
      expect(feedback.messages, hasLength(1));

      server.responder = (_) => FakeNodeReply.successData(<String, dynamic>{});
      await service.checkNodeConnectivity('node-a');
      expect(feedback.messages, isEmpty);
      expect(service.nodeConnectivityError['node-a'], '');
    });
  });
}
