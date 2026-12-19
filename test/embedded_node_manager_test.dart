import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/node/embedded_node_edition.dart';
import 'package:slime_works/core/services/node/embedded_node_manager.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';

/// 进程管理测试替身：支持输出、退出码与 kill 信号记录。
class _FakeProcess implements Process {
  _FakeProcess({this.pid = 4321});

  @override
  final int pid;
  final Completer<int> _exit = Completer<int>();
  final StreamController<List<int>> _stdout = StreamController<List<int>>.broadcast();
  final StreamController<List<int>> _stderr = StreamController<List<int>>.broadcast();
  final StreamController<List<int>> _stdin = StreamController<List<int>>();
  final List<ProcessSignal> signals = <ProcessSignal>[];

  bool get hasExited => _exit.isCompleted;

  @override
  Stream<List<int>> get stdout => _stdout.stream;

  @override
  Stream<List<int>> get stderr => _stderr.stream;

  @override
  IOSink get stdin => IOSink(_stdin.sink);

  @override
  Future<int> get exitCode => _exit.future;

  void emitOutput(String line) => _stdout.add(utf8.encode('$line\n'));

  void crash([int code = 1]) {
    if (!_exit.isCompleted) _exit.complete(code);
  }

  @override
  bool kill([ProcessSignal signal = ProcessSignal.sigterm]) {
    signals.add(signal);
    crash(0);
    return true;
  }
}

/// 隔离 FFI 的服务替身：节点启停只走内嵌节点管理器。
class _TestNodeService extends NodeSettingsService {
  int stopCalls = 0;
  int startCalls = 0;

  @override
  Future<void> stopLocalNodeServer() async {
    stopCalls++;
    await embeddedNode.stop();
  }

  @override
  Future<void> startLocalNodeServer() async {
    startCalls++;
    await embeddedNode.startLocalNode();
  }

  @override
  bool get isLocalServerRunning => embeddedNode.isRunning;

  @override
  Future<void> selectActiveNode(String nodeId) async {
    activeNodeId.value = nodeId;
  }
}

Future<void> _waitFor(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('等待条件超时');
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    FlutterSecureStorage.setMockInitialValues(<String, String>{});
    EmbeddedNodeEdition.overrideForTest(true);
    tempDir = await Directory.systemTemp.createTemp('sw_embedded_node_test_');
  });

  tearDown(() async {
    EmbeddedNodeEdition.overrideForTest(null);
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  void configure(NodeSettingsService service, {int port = 17888}) {
    service.localNodePort.value = port;
    service.localNodeName.value = '测试节点';
    service.localNodeAuthCode.value = 'auth-test-code';
    service.localNodeEnabled.value = true;
    final manager = service.embeddedNode;
    manager.supportBaseDirProviderForTest = () async => tempDir.path;
    manager.readyTimeout = const Duration(milliseconds: 300);
    manager.healthInterval = const Duration(milliseconds: 10);
    manager.restartDelay = const Duration(milliseconds: 20);
    manager.stopGrace = const Duration(milliseconds: 200);
    manager.crashWindow = const Duration(seconds: 60);
  }

  _TestNodeService makeService({int port = 17888}) {
    final service = _TestNodeService();
    configure(service, port: port);
    return service;
  }

  group('EmbeddedNodeManager 进程管理', () {
    test('启动成功：参数/环境/数据目录正确，停止时优雅结束', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      final process = _FakeProcess();
      List<String>? capturedArgs;
      Map<String, String>? capturedEnv;
      String? capturedWorkdir;

      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => true;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            capturedArgs = arguments;
            capturedEnv = environment;
            capturedWorkdir = workingDirectory;
            return process;
          };

      final outcome = await manager.startLocalNode();
      expect(outcome, EmbeddedNodeStartOutcome.started);
      expect(manager.status.value, EmbeddedNodeStatus.running);
      expect(manager.isRunning, isTrue);
      expect(manager.activePort.value, 17888);
      expect(capturedArgs, containsAll(<String>['--port', '17888']));
      expect(
        capturedArgs,
        containsAll(<String>['--data-dir', '${tempDir.path}/embedded_node/data']),
      );
      expect(
        capturedArgs,
        containsAll(<String>['--log-dir', '${tempDir.path}/embedded_node']),
      );
      expect(capturedArgs, isNot(contains('auth-test-code')));
      expect(capturedEnv?['SLIME_NODE_AUTH'], 'auth-test-code');
      expect(capturedWorkdir, '/tmp/embedded');
      expect(manager.logPath.value, endsWith('/embedded_node/logs'));

      process.emitOutput('slime_node ready');
      await Future<void>.delayed(const Duration(milliseconds: 30));
      await manager.stop();
      expect(manager.status.value, EmbeddedNodeStatus.stopped);
      expect(manager.activePort.value, 0);
      expect(process.signals, isNotEmpty);
      expect(process.hasExited, isTrue);

      final logFile = File('${tempDir.path}/embedded_node/embedded_node.log');
      expect(await logFile.exists(), isTrue);
      expect(await logFile.readAsString(), contains('slime_node ready'));
    });

    test('固定端口被占用时自动选择空闲端口', () async {
      final occupied = await ServerSocket.bind(InternetAddress.anyIPv4, 0);
      addTearDown(occupied.close);
      final service = makeService(port: occupied.port);
      final manager = service.embeddedNode;
      final process = _FakeProcess();
      List<String>? capturedArgs;

      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.healthCheckForTest = (port) async => true;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            capturedArgs = arguments;
            return process;
          };

      final outcome = await manager.startLocalNode();
      expect(outcome, EmbeddedNodeStartOutcome.started);
      final portIndex = capturedArgs!.indexOf('--port');
      final actualPort = int.parse(capturedArgs![portIndex + 1]);
      expect(actualPort, isNot(occupied.port));
      expect(actualPort, greaterThan(0));
      expect(manager.activePort.value, actualPort);
      await manager.stop();
    });

    test('健康检查超时：标记失败并输出诊断信息与日志路径', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      final process = _FakeProcess();
      manager.readyTimeout = const Duration(milliseconds: 80);
      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => false;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async => process;

      final outcome = await manager.startLocalNode();
      expect(outcome, EmbeddedNodeStartOutcome.failed);
      expect(manager.status.value, EmbeddedNodeStatus.failed);
      expect(manager.lastError.value, contains('未能在 17888 端口就绪'));
      expect(manager.diagnosticText, contains('等待超时'));
      expect(manager.diagnosticText, contains('日志目录'));
      expect(manager.activePort.value, 0);
      expect(process.signals, contains(ProcessSignal.sigterm));
    });

    test('启动阶段进程提前退出：失败且不触发自动重启', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      final process = _FakeProcess();
      var starts = 0;
      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => false;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            starts++;
            Future<void>.delayed(const Duration(milliseconds: 20), () => process.crash(2));
            return process;
          };

      final outcome = await manager.startLocalNode();
      expect(outcome, EmbeddedNodeStartOutcome.failed);
      expect(manager.status.value, EmbeddedNodeStatus.failed);
      expect(manager.lastError.value, contains('退出码 2'));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      expect(starts, 1);
    });

    test('运行中异常退出会自动重启并恢复运行', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      final first = _FakeProcess(pid: 1001);
      final second = _FakeProcess(pid: 1002);
      final processes = <_FakeProcess>[first, second];
      var index = 0;

      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => true;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            return processes[index++];
          };

      expect(await manager.startLocalNode(), EmbeddedNodeStartOutcome.started);
      first.emitOutput('panic: boom');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      first.crash(9);
      await _waitFor(() => manager.status.value == EmbeddedNodeStatus.running && index == 2);
      expect(manager.isRunning, isTrue);
      expect(manager.lastError.value, isEmpty);
      expect(manager.recentOutput.join('\n'), contains('panic: boom'));
      await manager.stop();
      expect(second.signals, isNotEmpty);
    });

    test('时间窗内连续崩溃超过上限后停止自动重启', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      manager.maxRestartsInWindow = 2;
      final spawned = <_FakeProcess>[];
      manager.bundledBinaryResolverForTest = () async => '/tmp/embedded/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => true;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            final process = _FakeProcess(pid: 2000 + spawned.length);
            spawned.add(process);
            return process;
          };

      expect(await manager.startLocalNode(), EmbeddedNodeStartOutcome.started);
      for (var i = 0; i < 3; i++) {
        await _waitFor(() => spawned.length > i && manager.status.value == EmbeddedNodeStatus.running);
        spawned[i].crash(3);
        await Future<void>.delayed(const Duration(milliseconds: 60));
      }
      expect(manager.status.value, EmbeddedNodeStatus.failed);
      expect(manager.lastError.value, contains('连续异常退出'));
      expect(spawned.length, 3);
    });

    test('缺少内置节点二进制：返回 unavailable 并标记回退 FFI', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      manager.bundledBinaryResolverForTest = () async => null;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            fail('缺少二进制时不应启动进程');
          };

      final outcome = await manager.startLocalNode();
      expect(outcome, EmbeddedNodeStartOutcome.unavailable);
      expect(manager.status.value, EmbeddedNodeStatus.failed);
      expect(manager.fallbackToFfi.value, isTrue);
      expect(manager.lastError.value, contains('未找到内置节点可执行文件'));
    });

    test('手动切换内置节点与外部无头节点：停旧进程、起新进程并重连', () async {
      final service = makeService();
      final manager = service.embeddedNode;
      final embeddedProcess = _FakeProcess(pid: 3001);
      final externalProcess = _FakeProcess(pid: 3002);
      final launched = <String>[];

      manager.bundledBinaryResolverForTest = () async => '/tmp/bundled/slime_node';
      manager.externalBinaryResolverForTest = () async => '/tmp/external/slime_node';
      manager.portSelectorForTest = (preferred) async => preferred;
      manager.healthCheckForTest = (port) async => true;
      manager.processStarterForTest =
          (executable, arguments, {environment, workingDirectory}) async {
            launched.add(executable);
            return executable.contains('external') ? externalProcess : embeddedProcess;
          };

      expect(await manager.startLocalNode(), EmbeddedNodeStartOutcome.started);
      final toExternal = await manager.switchRuntimeMode(
        LocalNodeRuntimeMode.externalHeadless,
        externalBinaryPath: '/tmp/external/slime_node',
      );
      expect(toExternal.ok, isTrue);
      expect(manager.runtimeMode.value, LocalNodeRuntimeMode.externalHeadless);
      expect(embeddedProcess.signals, isNotEmpty);
      expect(manager.status.value, EmbeddedNodeStatus.running);
      expect(launched, <String>['/tmp/bundled/slime_node', '/tmp/external/slime_node']);

      final backToEmbedded = await manager.switchRuntimeMode(LocalNodeRuntimeMode.embedded);
      expect(backToEmbedded.ok, isTrue);
      expect(manager.runtimeMode.value, LocalNodeRuntimeMode.embedded);
      expect(externalProcess.signals, isNotEmpty);
      expect(manager.status.value, EmbeddedNodeStatus.running);
      await manager.stop();
    });
  });

  group('内嵌版节点服务衔接', () {
    test('开发环境缺少内置二进制时回退本机 FFI，不崩溃', () async {
      final service = NodeSettingsService();
      configure(service);
      final manager = service.embeddedNode;
      manager.bundledBinaryResolverForTest = () async => null;
      var fallbackCalls = 0;
      service.localFfiStartOverrideForTest = () async {
        fallbackCalls++;
      };

      await service.startLocalNodeServer();
      expect(fallbackCalls, 1);
      expect(manager.status.value, EmbeddedNodeStatus.failed);
      expect(manager.fallbackToFfi.value, isTrue);
    });

    test('内嵌版启动默认内置节点并清理持久化的远程节点选择', () async {
      SharedPreferences.setMockInitialValues(<String, Object>{
        'node_active_node_id': 'remote_1',
        'node_local_enabled': false,
        'node_local_port': 19000,
      });
      final service = NodeSettingsService();
      await service.init(startLocalServer: false);
      expect(service.activeNodeId.value, isEmpty);
      expect(service.localNodeEnabled.value, isTrue);
      expect(service.localNodePort.value, 19000);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey('node_active_node_id'), isFalse);
    });

    test('普通客户端版保留持久化的远程节点选择', () async {
      EmbeddedNodeEdition.overrideForTest(false);
      SharedPreferences.setMockInitialValues(<String, Object>{
        'node_active_node_id': 'remote_1',
        'node_local_enabled': false,
        'node_remote_nodes': jsonEncode([
          {
            'id': 'remote_1',
            'name': '远程节点',
            'apiBaseUrl': 'http://127.0.0.1:1',
          },
        ]),
      });
      final service = NodeSettingsService();
      await service.init(startLocalServer: false);
      expect(service.activeNodeId.value, 'remote_1');
      expect(service.localNodeEnabled.value, isFalse);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('node_active_node_id'), 'remote_1');
    });
  });
}
