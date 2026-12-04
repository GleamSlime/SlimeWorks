import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/ota_update_service.dart';

void main() {
  group('OtaUpdateService', () {
    test('不可用宿主直接返回 unavailable，不检查网络', () async {
      final adapter = FakeOtaAdapter(available: false);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.unavailable);
      expect(adapter.checkCalls, 0);
      expect(service.state.value, OtaPatchState.unavailable);
    });

    test('非 iOS 平台直接禁用', () async {
      final adapter = FakeOtaAdapter(available: true);
      final service = OtaUpdateService(adapter: adapter, isIOS: false);

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.unavailable);
      expect(adapter.initCalls, 0);
      expect(adapter.checkCalls, 0);
    });

    test('Debug iOS 不初始化、不检查且隐藏入口', () async {
      final adapter = FakeOtaAdapter(available: true);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: true,
      );

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.unavailable);
      expect(adapter.initCalls, 0);
      expect(adapter.checkCalls, 0);
      expect(service.state.value, OtaPatchState.unavailable);
    });

    test('无更新时状态为 upToDate', () async {
      final adapter = FakeOtaAdapter(available: true);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.upToDate);
      expect(service.state.value, OtaPatchState.upToDate);
    });

    test('发现补丁后只记录待确认状态，不下载', () async {
      final patch = OtaPatchHandle(token: Object(), version: '42', size: 2048);
      final adapter = FakeOtaAdapter(available: true, patch: patch);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.updateAvailable);
      expect(service.state.value, OtaPatchState.available);
      expect(service.patchVersion.value, '42');
      expect(adapter.applyCalls, 0);
    });

    test('用户取消时不调用 apply', () async {
      final patch = OtaPatchHandle(token: Object(), version: '42', size: 2048);
      final adapter = FakeOtaAdapter(available: true, patch: patch);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );
      await service.checkForUpdate();

      await service.dismissUpdate();

      expect(adapter.applyCalls, 0);
      expect(service.state.value, OtaPatchState.idle);
    });

    test('确认下载成功后等待下次冷启动，不自动重启', () async {
      final patch = OtaPatchHandle(token: Object(), version: '42', size: 2048);
      final adapter = FakeOtaAdapter(available: true, patch: patch);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );
      await service.checkForUpdate();

      await service.downloadAndInstall();

      expect(adapter.applyCalls, 1);
      expect(service.state.value, OtaPatchState.readyForRestart);
      expect(service.downloadFraction.value, 1.0);
    });

    test('下载失败保留补丁并重试', () async {
      final patch = OtaPatchHandle(token: Object(), version: '42', size: 2048);
      final adapter = FakeOtaAdapter(
        available: true,
        patch: patch,
        error: OtaFailure.network,
      );
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );
      await service.checkForUpdate();

      await service.downloadAndInstall();

      expect(service.state.value, OtaPatchState.error);
      expect(service.errorMessage.value, contains('网络'));
      expect(service.canRetry, isTrue);

      adapter.error = null;
      await service.downloadAndInstall();
      expect(adapter.applyCalls, 2);
      expect(service.state.value, OtaPatchState.readyForRestart);
    });

    test('检查异常不抛出且允许手动重试', () async {
      final adapter = FakeOtaAdapter(available: true, checkThrows: true);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      final result = await service.checkForUpdate();

      expect(result, OtaCheckOutcome.failed);
      expect(service.state.value, OtaPatchState.error);
      expect(service.canRetry, isTrue);
    });

    test('并发检查共享同一个 Future', () async {
      final adapter = FakeOtaAdapter(available: true);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      final results = await Future.wait([
        service.checkForUpdate(),
        service.checkForUpdate(),
      ]);

      expect(adapter.checkCalls, 1);
      expect(results, [OtaCheckOutcome.upToDate, OtaCheckOutcome.upToDate]);
    });

    test('rollback 需要显式调用并清除 ready 状态', () async {
      final patch = OtaPatchHandle(token: Object(), version: '42', size: 2048);
      final adapter = FakeOtaAdapter(available: true, patch: patch);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );
      await service.checkForUpdate();
      await service.downloadAndInstall();

      await service.rollback();

      expect(adapter.rollbackCalls, 1);
      expect(service.state.value, OtaPatchState.idle);
    });

    test('rollback 后仍能读到补丁时不得显示恢复成功', () async {
      final adapter = FakeOtaAdapter(available: true)..remainingVersion = '42';
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      await service.rollback();

      expect(service.state.value, OtaPatchState.error);
      expect(service.errorMessage.value, contains('恢复失败'));
    });

    test('启动诊断转换为可理解的中文', () async {
      final adapter = FakeOtaAdapter(available: true);
      final service = OtaUpdateService(
        adapter: adapter,
        isIOS: true,
        debugMode: false,
      );

      expect(service.diagnosticLabel(OtaBootStatus.patched), contains('已加载'));
      expect(
        service.diagnosticLabel(OtaBootStatus.circuitBreaker),
        contains('自动禁用'),
      );
      expect(
        service.diagnosticLabel(OtaBootStatus.versionMismatch),
        contains('整包版本'),
      );
      expect(service.diagnosticLabel(OtaBootStatus.noPatch), contains('内置'));
    });
  });
}

class FakeOtaAdapter implements OtaAdapter {
  FakeOtaAdapter({
    required this.available,
    this.patch,
    this.error,
    this.checkThrows = false,
  });

  bool available;
  OtaPatchHandle? patch;
  OtaFailure? error;
  bool checkThrows;
  String? remainingVersion;
  int initCalls = 0;
  int checkCalls = 0;
  int applyCalls = 0;
  int rollbackCalls = 0;

  @override
  Future<void> init() async => initCalls++;

  @override
  Future<bool> isAvailable() async => available;

  @override
  Future<OtaPatchHandle?> check() async {
    checkCalls++;
    if (checkThrows) {
      throw StateError('network down');
    }
    return patch;
  }

  @override
  Future<OtaApplyResult> apply(
    OtaPatchHandle handle, {
    void Function(double fraction)? onProgress,
  }) async {
    applyCalls++;
    onProgress?.call(0.5);
    final failure = error;
    if (failure != null) {
      return OtaApplyResult.failure(failure);
    }
    onProgress?.call(1);
    return const OtaApplyResult.success();
  }

  @override
  Future<void> rollback() async => rollbackCalls++;

  @override
  Future<String?> currentPatchVersion() async => remainingVersion;

  @override
  Future<OtaBootDiagnostic?> lastBootDiagnostic() async => null;
}
