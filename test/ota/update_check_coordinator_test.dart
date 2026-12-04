import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/services/update_check_coordinator.dart';

void main() {
  test('发现新整包时不查询 OTA', () async {
    final ota = FakeOtaService();
    final coordinator = UpdateCheckCoordinator(
      isIOS: true,
      performFullCheck: () async => true,
      ota: ota,
    );

    final result = await coordinator.checkStartup();

    expect(result, StartupCheckResult.fullUpdateAvailable);
    expect(ota.checkCalls, 0);
  });

  test('无整包更新时才查询 OTA，并返回补丁可用', () async {
    final ota = FakeOtaService(outcome: OtaCheckOutcome.updateAvailable);
    final coordinator = UpdateCheckCoordinator(
      isIOS: true,
      performFullCheck: () async => false,
      ota: ota,
    );

    final result = await coordinator.checkStartup();

    expect(result, StartupCheckResult.otaUpdateAvailable);
    expect(ota.checkCalls, 1);
  });

  test('非 iOS 不查询 OTA', () async {
    final ota = FakeOtaService();
    final coordinator = UpdateCheckCoordinator(
      isIOS: false,
      performFullCheck: () async => false,
      ota: ota,
    );

    final result = await coordinator.checkStartup();

    expect(result, StartupCheckResult.noUpdate);
    expect(ota.checkCalls, 0);
  });

  test('整包检查抛异常时仍允许 OTA 检查，异常不向外传播', () async {
    final ota = FakeOtaService();
    final coordinator = UpdateCheckCoordinator(
      isIOS: true,
      performFullCheck: () async => throw StateError('network'),
      ota: ota,
    );

    final result = await coordinator.checkStartup();

    expect(result, StartupCheckResult.noUpdate);
    expect(ota.checkCalls, 1);
  });

  test('手动检查使用相同优先级', () async {
    final ota = FakeOtaService();
    final coordinator = UpdateCheckCoordinator(
      isIOS: true,
      performFullCheck: () async => true,
      ota: ota,
    );

    final result = await coordinator.checkManual();

    expect(result, StartupCheckResult.fullUpdateAvailable);
    expect(ota.checkCalls, 0);
  });
}

class FakeOtaService implements OtaUpdateService {
  FakeOtaService({this.outcome = OtaCheckOutcome.upToDate});

  final OtaCheckOutcome outcome;
  int checkCalls = 0;

  @override
  Future<OtaCheckOutcome> checkForUpdate() async {
    checkCalls++;
    return outcome;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
