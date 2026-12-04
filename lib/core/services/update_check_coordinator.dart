import 'package:slime_works/core/services/ota_update_service.dart';

enum StartupCheckResult { fullUpdateAvailable, otaUpdateAvailable, noUpdate }

/// 统一整包与 OTA 的检查顺序，避免两个更新弹窗叠加。
class UpdateCheckCoordinator {
  UpdateCheckCoordinator({
    required bool isIOS,
    required Future<bool> Function() performFullCheck,
    required OtaUpdateService ota,
  }) : _isIOS = isIOS,
       _performFullCheck = performFullCheck,
       _ota = ota;

  final bool _isIOS;
  final Future<bool> Function() _performFullCheck;
  final OtaUpdateService _ota;

  Future<StartupCheckResult> checkStartup() => _check();

  Future<StartupCheckResult> checkManual() => _check();

  Future<StartupCheckResult> _check() async {
    var fullUpdate = false;
    try {
      fullUpdate = await _performFullCheck();
    } catch (_) {
      // 整包查询失败时仍允许 OTA 独立检查；具体错误由原服务记录。
    }
    if (fullUpdate) return StartupCheckResult.fullUpdateAvailable;
    if (!_isIOS) return StartupCheckResult.noUpdate;

    try {
      final outcome = await _ota.checkForUpdate();
      if (outcome == OtaCheckOutcome.updateAvailable) {
        return StartupCheckResult.otaUpdateAvailable;
      }
    } catch (_) {
      // OTA 服务内部已转换错误；协调器保证不影响整包流程。
    }
    return StartupCheckResult.noUpdate;
  }
}
