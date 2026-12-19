import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';

import 'package:slime_works/core/utils/logger.dart';

import 'embedded_node_edition.dart';
import 'headless_node_launcher.dart';
import 'node_settings_service.dart';

/// 本机节点运行时模式：内嵌版默认使用包内内置节点，也可手动切到外部无头节点。
enum LocalNodeRuntimeMode { embedded, externalHeadless }

/// 内置/外部节点进程生命周期状态。
enum EmbeddedNodeStatus { stopped, starting, running, failed }

/// 启动结果：区分「缺少可执行文件」与「启动/健康检查失败」。
enum EmbeddedNodeStartOutcome { started, unavailable, failed }

/// 切换运行模式的结果；失败时会尽量回滚到切换前模式。
class LocalNodeSwitchResult {
  const LocalNodeSwitchResult._(
    this.ok,
    this.message, {
    this.rolledBack = false,
  });

  const LocalNodeSwitchResult.success(String message)
    : this._(true, message);

  const LocalNodeSwitchResult.failure(String message, {bool rolledBack = false})
    : this._(false, message, rolledBack: rolledBack);

  final bool ok;
  final String message;
  final bool rolledBack;
}

typedef EmbeddedProcessStarter =
    Future<Process> Function(
      String executable,
      List<String> arguments, {
      Map<String, String>? environment,
      String? workingDirectory,
    });

class _NodePaths {
  const _NodePaths({
    required this.dataDir,
    required this.logDir,
    required this.processLog,
    required this.slimeLogs,
  });

  final String dataDir;
  final String logDir;
  final String processLog;
  final String slimeLogs;
}

class _NodeProcessSession {
  _NodeProcessSession({
    required this.generation,
    required this.process,
    required this.port,
    required this.binaryPath,
    required this.mode,
    required this.logSink,
  });

  final int generation;
  final Process process;
  final int port;
  final String binaryPath;
  final LocalNodeRuntimeMode mode;
  final IOSink? logSink;

  StreamSubscription<String>? stdoutSub;
  StreamSubscription<String>? stderrSub;
  int? exitCodeValue;
  bool intentionalStop = false;
  bool healthy = false;
  bool logClosed = false;
}

/// 管理内嵌版包内 `slime_node`（以及手动切换后的外部无头节点）子进程。
///
/// 负责端口选择、健康检查、异常退出重启、日志落盘与优雅停止；进程状态用
/// [EmbeddedNodeStatus] 与代数（generation）区分，过期进程事件直接丢弃。
class EmbeddedNodeManager {
  EmbeddedNodeManager(this._service);

  final NodeSettingsService _service;
  final Loggers _logger = Loggers(name: 'EmbeddedNode');

  final Rx<LocalNodeRuntimeMode> runtimeMode = LocalNodeRuntimeMode.embedded.obs;
  final Rx<EmbeddedNodeStatus> status = EmbeddedNodeStatus.stopped.obs;
  final RxString lastError = ''.obs;
  final RxString diagnostic = ''.obs;
  final RxString bundledBinaryPath = ''.obs;
  final RxString externalBinaryPath = ''.obs;
  final RxString logPath = ''.obs;
  final RxInt activePort = 0.obs;
  final RxBool fallbackToFfi = false.obs;
  final RxList<String> recentOutput = <String>[].obs;

  /// 最近一次失败的可诊断信息（错误 + 日志目录 + 末尾输出）。
  String get diagnosticText => diagnostic.value;

  /// 进程是否处于健康运行状态。
  bool get isRunning =>
      status.value == EmbeddedNodeStatus.running && activePort.value > 0;

  int _generation = 0;
  bool _wantRunning = false;
  _NodeProcessSession? _session;
  Timer? _restartTimer;
  final List<DateTime> _crashTimes = <DateTime>[];

  @visibleForTesting
  Future<String?> Function()? bundledBinaryResolverForTest;
  @visibleForTesting
  Future<String?> Function()? externalBinaryResolverForTest;
  @visibleForTesting
  Future<String> Function()? supportBaseDirProviderForTest;
  @visibleForTesting
  EmbeddedProcessStarter? processStarterForTest;
  @visibleForTesting
  Future<bool> Function(int port)? healthCheckForTest;
  @visibleForTesting
  Future<int> Function(int preferred)? portSelectorForTest;
  @visibleForTesting
  bool skipIoForTest = false;
  @visibleForTesting
  Duration readyTimeout = const Duration(seconds: 15);
  @visibleForTesting
  Duration healthInterval = const Duration(milliseconds: 250);
  @visibleForTesting
  Duration stopGrace = const Duration(seconds: 3);
  @visibleForTesting
  Duration restartDelay = const Duration(seconds: 1);
  @visibleForTesting
  Duration crashWindow = const Duration(seconds: 60);
  @visibleForTesting
  int maxRestartsInWindow = 3;

  /// 解析包内节点二进制路径；没有则返回 null（调用方回退本机 FFI）。
  Future<String?> resolveBundledBinary() async {
    final resolver = bundledBinaryResolverForTest;
    if (resolver != null) return resolver();
    for (final path in EmbeddedNodeEdition.bundledCandidates()) {
      final file = File(path);
      if (await file.exists()) return file.absolute.path;
    }
    return null;
  }

  /// 解析外部无头节点路径：优先上次保存的路径，其次常见安装位置。
  Future<String?> resolveExternalBinary() async {
    final resolver = externalBinaryResolverForTest;
    if (resolver != null) return resolver();
    final launcher = HeadlessNodeLauncher(_service);
    final saved = await launcher.loadSavedBinary();
    if (saved != null) return saved;
    return launcher.detectBinary();
  }

  /// 包内/外部节点可执行文件名。
  String get binaryName => HeadlessNodeLauncher.executableName;

  /// 按常见安装位置探测外部无头节点（不读取已保存路径）。
  Future<String?> detectExternalBinary() async {
    final resolver = externalBinaryResolverForTest;
    if (resolver != null) return resolver();
    return HeadlessNodeLauncher(_service).detectBinary();
  }

  /// 保存用户手动选择的外部无头节点路径。
  Future<void> saveExternalBinary(String path) async {
    final trimmed = path.trim();
    if (trimmed.isEmpty) return;
    externalBinaryPath.value = trimmed;
    await HeadlessNodeLauncher(_service).saveBinary(trimmed);
  }

  /// 界面初始化时刷新二进制路径与可用性，不启动进程。
  Future<void> prepareForUi() async {
    if (!EmbeddedNodeEdition.enabled) return;
    final bundled = await resolveBundledBinary();
    bundledBinaryPath.value = bundled ?? '';
    final external = await resolveExternalBinary();
    externalBinaryPath.value = external ?? '';
  }

  /// 启动当前模式对应的节点进程（服务层启动入口）。
  Future<EmbeddedNodeStartOutcome> startLocalNode() async {
    if (!EmbeddedNodeEdition.enabled) {
      return EmbeddedNodeStartOutcome.unavailable;
    }
    if (status.value == EmbeddedNodeStatus.running && activePort.value > 0) {
      return EmbeddedNodeStartOutcome.started;
    }
    if (status.value == EmbeddedNodeStatus.starting) {
      return EmbeddedNodeStartOutcome.failed;
    }
    _wantRunning = true;
    return _startCurrentMode();
  }

  Future<EmbeddedNodeStartOutcome> _startCurrentMode({bool clearOutput = true}) async {
    final generation = ++_generation;
    _restartTimer?.cancel();
    _restartTimer = null;
    status.value = EmbeddedNodeStatus.starting;
    lastError.value = '';
    diagnostic.value = '';
    fallbackToFfi.value = false;
    activePort.value = 0;
    if (clearOutput) recentOutput.clear();

    final mode = runtimeMode.value;
    final binary = mode == LocalNodeRuntimeMode.embedded
        ? await resolveBundledBinary()
        : await resolveExternalBinary();
    if (generation != _generation) return EmbeddedNodeStartOutcome.failed;
    if (binary == null) {
      final label = _modeLabel(mode);
      _fail(
        '未找到$label可执行文件（${HeadlessNodeLauncher.executableName}）',
        mode: mode,
        unavailable: true,
      );
      return EmbeddedNodeStartOutcome.unavailable;
    }
    if (mode == LocalNodeRuntimeMode.embedded) {
      bundledBinaryPath.value = binary;
    } else {
      externalBinaryPath.value = binary;
    }

    final paths = await _resolvePaths();
    try {
      if (!skipIoForTest) {
        await Directory(paths.dataDir).create(recursive: true);
        await Directory(paths.logDir).create(recursive: true);
      }
    } catch (error) {
      _fail('创建节点数据目录失败: $error', mode: mode);
      return EmbeddedNodeStartOutcome.failed;
    }
    if (generation != _generation) return EmbeddedNodeStartOutcome.failed;

    final authCode = _service.localNodeAuthCode.value;
    final preferredPort = _service.localNodePort.value;
    final port = await _selectPort(preferredPort, anyHost: authCode.trim().isNotEmpty);
    if (generation != _generation) return EmbeddedNodeStartOutcome.failed;
    activePort.value = port;
    logPath.value = paths.slimeLogs;

    final arguments = HeadlessNodeLauncher.buildArguments(
      port: port,
      name: _service.localNodeName.value,
      authCode: authCode,
      dataDir: paths.dataDir,
      logDir: paths.logDir,
    );
    final environment = HeadlessNodeLauncher.buildEnvironment(authCode);

    IOSink? sink;
    Process process;
    try {
      sink = skipIoForTest
          ? null
          : File(paths.processLog).openWrite(mode: FileMode.append);
      process = await _launchProcess(
        binary,
        arguments,
        environment: environment,
        workingDirectory: File(binary).parent.path,
      );
    } catch (error) {
      await sink?.close();
      if (generation != _generation) return EmbeddedNodeStartOutcome.failed;
      _fail('启动${_modeLabel(mode)}失败: $error', mode: mode);
      return EmbeddedNodeStartOutcome.failed;
    }
    if (generation != _generation) {
      try {
        process.kill();
      } catch (_) {}
      await sink?.close();
      return EmbeddedNodeStartOutcome.failed;
    }

    final session = _NodeProcessSession(
      generation: generation,
      process: process,
      port: port,
      binaryPath: binary,
      mode: mode,
      logSink: sink,
    );
    _session = session;
    _bindOutput(session);
    unawaited(process.exitCode.then((code) => _onProcessExit(session, code)));

    final healthy = await _waitHealthy(session);
    if (generation != _generation) return EmbeddedNodeStartOutcome.failed;
    if (!healthy) {
      final code = session.exitCodeValue;
      await _terminateProcess(session);
      await _closeSessionLog(session);
      if (identical(_session, session)) _session = null;
      activePort.value = 0;
      _fail(
        '${_modeLabel(mode)}未能在 $port 端口就绪'
        '（${code != null ? '退出码 $code' : '等待超时'}）',
        mode: mode,
        includeOutput: true,
      );
      return EmbeddedNodeStartOutcome.failed;
    }

    session.healthy = true;
    status.value = EmbeddedNodeStatus.running;
    lastError.value = '';
    diagnostic.value = '';
    fallbackToFfi.value = false;
    _logger.info(
      '${_modeLabel(mode)}已就绪: $binary（端口 $port，进程 ${process.pid}）',
    );
    await _service.notifyLocalNodeChanged();
    return EmbeddedNodeStartOutcome.started;
  }

  /// 切换运行模式：先停当前进程，再启动目标进程并重连；失败回滚到切换前模式。
  Future<LocalNodeSwitchResult> switchRuntimeMode(
    LocalNodeRuntimeMode target, {
    String? externalBinaryPath,
  }) async {
    if (target == runtimeMode.value && status.value == EmbeddedNodeStatus.running) {
      return LocalNodeSwitchResult.success('已在使用${_modeLabel(target)}');
    }
    if (target == LocalNodeRuntimeMode.externalHeadless) {
      final path = externalBinaryPath?.trim() ?? '';
      if (path.isNotEmpty) {
        await saveExternalBinary(path);
      }
    }
    final previous = runtimeMode.value;
    await _service.stopLocalNodeServer();
    runtimeMode.value = target;
    final outcome = await startLocalNode();
    if (outcome == EmbeddedNodeStartOutcome.started) {
      await _service.selectActiveNode('');
      await _service.notifyLocalNodeChanged();
      return LocalNodeSwitchResult.success(
        '已切换到${_modeLabel(target)}（端口 ${activePort.value}）',
      );
    }

    final error = lastError.value.isEmpty
        ? '${_modeLabel(target)}启动失败'
        : lastError.value;
    await stop();
    runtimeMode.value = previous;
    await _service.startLocalNodeServer();
    final recovered = _service.isLocalServerRunning;
    final suffix = recovered
        ? '，已恢复${_modeLabel(previous)}'
        : '，且恢复${_modeLabel(previous)}失败';
    return LocalNodeSwitchResult.failure('$error$suffix', rolledBack: recovered);
  }

  /// 优雅停止当前节点进程；可重复调用。
  Future<void> stop() async {
    _wantRunning = false;
    _generation++;
    _restartTimer?.cancel();
    _restartTimer = null;
    final session = _session;
    _session = null;
    activePort.value = 0;
    if (session != null) {
      session.intentionalStop = true;
      await _terminateProcess(session);
      await _closeSessionLog(session);
    }
    status.value = EmbeddedNodeStatus.stopped;
    lastError.value = '';
    diagnostic.value = '';
    fallbackToFfi.value = false;
  }

  Future<void> _bindOutput(_NodeProcessSession session) async {
    session.stdoutSub = session.process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => _handleOutput(session, line),
          onError: (_) {},
          cancelOnError: false,
        );
    session.stderrSub = session.process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen(
          (line) => _handleOutput(session, line),
          onError: (_) {},
          cancelOnError: false,
        );
  }

  void _handleOutput(_NodeProcessSession session, String line) {
    final text = line.trimRight();
    if (text.isEmpty) return;
    final sink = session.logSink;
    if (sink != null && !session.logClosed) {
      try {
        sink.writeln(text);
      } catch (_) {}
    }
    recentOutput.add(text);
    while (recentOutput.length > 30) {
      recentOutput.removeAt(0);
    }
  }

  Future<void> _closeSessionLog(_NodeProcessSession session) async {
    if (session.logClosed) return;
    session.logClosed = true;
    try {
      unawaited(session.stdoutSub?.cancel() ?? Future<void>.value());
      unawaited(session.stderrSub?.cancel() ?? Future<void>.value());
    } catch (_) {}
    final sink = session.logSink;
    if (sink == null) return;
    try {
      await sink.flush();
    } catch (_) {}
    try {
      await sink.close();
    } catch (_) {}
  }

  void _onProcessExit(_NodeProcessSession session, int code) {
    session.exitCodeValue = code;
    if (!identical(_session, session)) return;
    _session = null;
    activePort.value = 0;
    final wasHealthy = session.healthy;
    final intentional = session.intentionalStop;
    unawaited(_closeSessionLog(session));
    if (intentional) return;
    if (!wasHealthy) return; // 启动等待阶段由 _waitHealthy 统一收口失败
    status.value = EmbeddedNodeStatus.failed;
    lastError.value = '${_modeLabel(session.mode)}异常退出（退出码 $code）';
    _logger.log(lastError.value, name: 'WARN');
    if (!_wantRunning) return;

    final now = DateTime.now();
    _crashTimes.removeWhere((time) => now.difference(time) > crashWindow);
    _crashTimes.add(now);
    if (_crashTimes.length > maxRestartsInWindow) {
      _fail(
        '${_modeLabel(session.mode)}连续异常退出（${crashWindow.inSeconds} 秒内 '
        '${_crashTimes.length} 次），已停止自动重启',
        mode: session.mode,
        includeOutput: true,
      );
      return;
    }
    final attempt = _crashTimes.length;
    status.value = EmbeddedNodeStatus.starting;
    lastError.value = '${_modeLabel(session.mode)}异常退出（退出码 $code），正在重启（第 $attempt 次）';
    _restartTimer?.cancel();
    final expectedGeneration = _generation;
    _restartTimer = Timer(restartDelay, () {
      _restartTimer = null;
      if (!_wantRunning || _generation != expectedGeneration) return;
      unawaited(_startCurrentMode(clearOutput: false));
    });
  }

  Future<bool> _waitHealthy(_NodeProcessSession session) async {
    final deadline = DateTime.now().add(readyTimeout);
    while (DateTime.now().isBefore(deadline)) {
      if (session.exitCodeValue != null) return false;
      if (await _healthCheck(session.port)) return true;
      if (session.exitCodeValue != null) return false;
      await Future<void>.delayed(healthInterval);
    }
    return false;
  }

  Future<bool> _healthCheck(int port) async {
    final check = healthCheckForTest;
    if (check != null) return check(port);
    final client = HttpClient()
      ..connectionTimeout = const Duration(milliseconds: 600);
    try {
      final request = await client.getUrl(
        Uri.parse('http://127.0.0.1:$port/health'),
      );
      final response = await request.close().timeout(const Duration(seconds: 1));
      await response.drain<void>();
      return response.statusCode == 200;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }

  Future<int> _selectPort(int preferred, {required bool anyHost}) async {
    final selector = portSelectorForTest;
    if (selector != null) return selector(preferred);
    if (preferred > 0 && preferred <= 65535 && await _canBind(preferred, anyHost)) {
      return preferred;
    }
    final socket = await ServerSocket.bind(
      anyHost ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
      0,
    );
    final port = socket.port;
    await socket.close();
    return port;
  }

  Future<bool> _canBind(int port, bool anyHost) async {
    try {
      final socket = await ServerSocket.bind(
        anyHost ? InternetAddress.anyIPv4 : InternetAddress.loopbackIPv4,
        port,
      );
      await socket.close();
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<Process> _launchProcess(
    String executable,
    List<String> arguments, {
    Map<String, String>? environment,
    String? workingDirectory,
  }) async {
    final starter = processStarterForTest;
    if (starter != null) {
      return starter(
        executable,
        arguments,
        environment: environment,
        workingDirectory: workingDirectory,
      );
    }
    return Process.start(
      executable,
      arguments,
      environment: environment,
      workingDirectory: workingDirectory,
      mode: ProcessStartMode.normal,
      runInShell: false,
    );
  }

  Future<void> _terminateProcess(_NodeProcessSession session) async {
    if (session.exitCodeValue != null) return;
    try {
      if (Platform.isWindows) {
        session.process.kill();
      } else {
        session.process.kill(ProcessSignal.sigterm);
      }
    } catch (_) {}
    try {
      session.exitCodeValue = await session.process.exitCode.timeout(stopGrace);
      return;
    } on TimeoutException {
      try {
        session.process.kill(ProcessSignal.sigkill);
      } catch (_) {}
      try {
        session.exitCodeValue = await session.process.exitCode.timeout(stopGrace);
      } catch (_) {}
    } catch (_) {
      try {
        session.process.kill();
      } catch (_) {}
    }
  }

  Future<_NodePaths> _resolvePaths() async {
    final provider = supportBaseDirProviderForTest;
    final support = provider != null
        ? await provider()
        : (await getApplicationSupportDirectory()).path;
    final sep = Platform.pathSeparator;
    final base = '$support${sep}embedded_node';
    return _NodePaths(
      dataDir: '$base${sep}data',
      logDir: base,
      processLog: '$base${sep}embedded_node.log',
      slimeLogs: '$base${sep}logs',
    );
  }

  void _fail(
    String message, {
    required LocalNodeRuntimeMode mode,
    bool unavailable = false,
    bool includeOutput = false,
  }) {
    status.value = EmbeddedNodeStatus.failed;
    activePort.value = 0;
    lastError.value = message;
    if (unavailable && mode == LocalNodeRuntimeMode.embedded) {
      fallbackToFfi.value = true;
    }
    final buffer = StringBuffer(message);
    if (logPath.value.isNotEmpty) {
      buffer.write('\n日志目录: ${logPath.value}');
    }
    if (includeOutput && recentOutput.isNotEmpty) {
      buffer.write('\n最近输出:\n${recentOutput.join('\n')}');
    }
    diagnostic.value = buffer.toString();
    _logger.log(diagnostic.value, name: 'WARN');
  }

  static String _modeLabel(LocalNodeRuntimeMode mode) =>
      mode == LocalNodeRuntimeMode.embedded ? '内置节点' : '外部无头节点';
}
