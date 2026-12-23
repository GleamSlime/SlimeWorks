import 'dart:async';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/embedded_node_edition.dart';
import 'package:slime_works/core/services/node/embedded_node_manager.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/settings/components/embedded_node_section.dart';
import 'package:slime_works/pages/settings/components/node_settings_tab.dart';

class _FakeProcess implements Process {
  _FakeProcess({this.pid = 5001});

  @override
  final int pid;
  final Completer<int> _exit = Completer<int>();
  final StreamController<List<int>> _stdout = StreamController<List<int>>.broadcast();
  final StreamController<List<int>> _stderr = StreamController<List<int>>.broadcast();
  final StreamController<List<int>> _stdin = StreamController<List<int>>();
  final List<ProcessSignal> signals = <ProcessSignal>[];

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  IOSink get stdin => IOSink(_stdin.sink);

  @override
  Future<int> get exitCode => _exit.future;

  void crash([int code = 0]) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    crash();
    return true;
  }
}

/// 隔离 FFI 与初始化流程的设置页服务替身。
class _FakeSettingsService extends NodeSettingsService {
  int stopCalls = 0;

  @override
  Future<void> init({bool startLocalServer = true}) async {}

  @override
  Future<void> refreshNodeConnectivity() async {}

  @override
  Future<void> stopLocalNodeServer() async {
    stopCalls++;
    await embeddedNode.stop();
  }

  @override
  Future<void> startLocalNodeServer() async {
    await embeddedNode.startLocalNode();
  }

  @override
  bool get isLocalServerRunning => embeddedNode.isRunning;

  @override
  Future<void> selectActiveNode(String nodeId) async {
    activeNodeId.value = nodeId;
  }
}

Future<void> _pumpSection(WidgetTester tester, NodeSettingsService service) async {
  await tester.pumpWidget(
    MaterialApp(
      theme: AppTheme.lightTheme,
      home: Scaffold(
        body: SingleChildScrollView(child: EmbeddedNodeSection(service: service)),
      ),
    ),
  );
  await _settle(tester);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.pump(const Duration(milliseconds: 50));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late _FakeSettingsService service;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    EmbeddedNodeEdition.overrideForTest(true);
    tempDir = await Directory.systemTemp.createTemp('sw_embedded_ui_test_');
    service = _FakeSettingsService();
    service.localNodePort.value = 17888;
    service.localNodeName.value = '测试节点';
    service.localNodeAuthCode.value = 'auth-test';
    service.localNodeEnabled.value = true;
    service.skipLocalApiRefreshForTest = true;
    final manager = service.embeddedNode;
    manager.skipIoForTest = true;
    manager.supportBaseDirProviderForTest = () async => tempDir.path;
    manager.readyTimeout = const Duration(milliseconds: 200);
    manager.healthInterval = const Duration(milliseconds: 10);
    manager.stopGrace = const Duration(milliseconds: 100);
    manager.bundledBinaryResolverForTest = () async => '/tmp/bundled/slime_node';
    manager.externalBinaryResolverForTest = () async => '/tmp/external/slime_node';
    manager.portSelectorForTest = (preferred) async => preferred;
    manager.healthCheckForTest = (port) async => true;
  });

  tearDown(() async {
    EmbeddedNodeEdition.overrideForTest(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  testWidgets('内嵌节点区块展示运行状态与失败诊断信息', (tester) async {
    final manager = service.embeddedNode;
    manager.status.value = EmbeddedNodeStatus.running;
    manager.activePort.value = 18000;
    await _pumpSection(tester, service);
    expect(find.text('内嵌节点'), findsOneWidget);
    expect(find.text('运行中'), findsOneWidget);
    expect(find.textContaining('端口 18000'), findsOneWidget);

    manager.status.value = EmbeddedNodeStatus.failed;
    manager.activePort.value = 0;
    manager.lastError.value = '内置节点未能在 18000 端口就绪';
    manager.diagnostic.value = '内置节点未能在 18000 端口就绪\n日志目录: /tmp/logs';
    await tester.pump();
    expect(find.text('失败'), findsOneWidget);
    expect(find.textContaining('内置节点未能在 18000 端口就绪'), findsWidgets);
    expect(find.textContaining('日志目录: /tmp/logs'), findsOneWidget);
  });

  testWidgets('模式切换：点击外部无头节点并确认后停内置节点、起外部进程', (tester) async {
    final manager = service.embeddedNode;
    final launched = <String>[];
    manager.processStarterForTest =
        (executable, arguments, {environment, workingDirectory}) async {
          launched.add(executable);
          return _FakeProcess(pid: 6000 + launched.length);
        };
    expect(await manager.startLocalNode(), EmbeddedNodeStartOutcome.started);
    await _pumpSection(tester, service);

    expect(find.text('内置节点'), findsOneWidget);
    expect(find.text('外部无头节点'), findsOneWidget);

    await tester.tap(find.text('外部无头节点'));
    await _settle(tester);
    expect(find.text('切换并重连'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await _settle(tester);
    expect(find.text('切换并重连'), findsNothing);

    expect(service.stopCalls, 1);
    expect(manager.runtimeMode.value, LocalNodeRuntimeMode.externalHeadless);
    expect(launched, <String>['/tmp/bundled/slime_node', '/tmp/external/slime_node']);
    expect(manager.status.value, EmbeddedNodeStatus.running);
    expect(find.textContaining('外部无头节点运行中'), findsOneWidget);
    await manager.stop();
  });

  testWidgets('非内嵌版不显示内嵌节点选项，仅保留原有客户端版界面', (tester) async {
    final tabService = _FakeSettingsService();
    tabService.embeddedNode.bundledBinaryResolverForTest = () async => null;
    tabService.embeddedNode.externalBinaryResolverForTest = () async => null;
    EmbeddedNodeEdition.overrideForTest(false);
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(tabService);
    addTearDown(getIt.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: NodeSettingsTab()),
      ),
    );
    await _settle(tester);
    expect(find.text('内嵌节点'), findsNothing);
    expect(find.text('无头模式'), findsOneWidget);
  });

  test('节点当前使用地址默认内网优先，禁用后不高亮', () {
    const enabled = NodeEndpoint(
      id: 'n1',
      name: '节点',
      apiBaseUrl: 'https://wan.example.com',
      lanApiBaseUrl: 'http://10.0.0.2:17888',
    );
    expect(service.activeBaseUrlFor(enabled), 'http://10.0.0.2:17888');
    expect(service.isNodeBaseActive(enabled, 'http://10.0.0.2:17888/'), isTrue);
    expect(service.isNodeBaseActive(enabled, 'https://wan.example.com'), isFalse);
    final disabled = enabled.copyWith(enabled: false);
    expect(service.activeBaseUrlFor(disabled), isNull);
    expect(service.isNodeBaseActive(disabled, 'http://10.0.0.2:17888'), isFalse);
  });

  testWidgets('远程节点仅高亮当前应用地址，禁用节点整项置灰且不显示不可达', (tester) async {
    final tabService = _FakeSettingsService();
    tabService.remoteNodes.addAll([
      const NodeEndpoint(
        id: 'enabled-node',
        name: '启用节点',
        apiBaseUrl: 'https://wan.example.com',
        lanApiBaseUrl: 'http://10.0.0.2:17888',
      ),
      const NodeEndpoint(
        id: 'disabled-node',
        name: '禁用节点',
        apiBaseUrl: 'https://wan2.example.com',
        enabled: false,
      ),
    ]);
    tabService.nodeConnectivity['disabled-node'] = false;
    tabService.nodeConnectivityError['disabled-node'] = '节点已禁用';
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(tabService);
    addTearDown(getIt.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: NodeSettingsTab()),
      ),
    );
    await _settle(tester);

    expect(find.text('不可达'), findsNothing);
    expect(find.text('节点已禁用'), findsNothing);
    final lanText = tester.widget<Text>(
      find.text('内网: http://10.0.0.2:17888'),
    );
    final wanText = tester.widget<Text>(
      find.text('外网: https://wan.example.com'),
    );
    expect(lanText.style?.fontWeight, FontWeight.w600);
    expect(wanText.style?.fontWeight, FontWeight.w400);
    final disabledOpacity = tester.widget<Opacity>(
      find.ancestor(
        of: find.text('禁用节点'),
        matching: find.byType(Opacity),
      ).first,
    );
    expect(disabledOpacity.opacity, 0.5);
  });

  testWidgets('内嵌版设置页展示内嵌节点区块并隐藏旧版无头退出入口', (tester) async {
    service.embeddedNode.bundledBinaryResolverForTest = () async => null;
    service.embeddedNode.externalBinaryResolverForTest = () async => null;
    final getIt = GetIt.instance;
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(service);
    addTearDown(getIt.reset);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: const Scaffold(body: NodeSettingsTab()),
      ),
    );
    await _settle(tester);
    expect(find.text('内嵌节点'), findsOneWidget);
    expect(find.text('无头模式'), findsNothing);
  });
}
