import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_patcher/flutter_patcher.dart';
import 'package:slime_works/core/feedback/system_notification_event_bus.dart';
import 'package:slime_works/core/utils/logger.dart';

/// 补丁句柄。token 保存插件返回的原始 PatchInfo，下载时必须原样传回。
@immutable
class OtaPatchHandle {
  const OtaPatchHandle({
    required this.token,
    required this.version,
    required this.size,
  });

  final Object token;
  final String version;
  final int size;
}

enum OtaPatchState {
  unsupported,
  unavailable,
  idle,
  checking,
  upToDate,
  available,
  downloading,
  readyForRestart,
  error,
}

enum OtaCheckOutcome { unavailable, upToDate, updateAvailable, failed }

enum OtaFailure { network, signature, storage, rejected, unknown }

enum OtaBootStatus {
  noPatch,
  patched,
  versionMismatch,
  circuitBreaker,
  hookFailed,
  bootFailed,
  unknown,
}

@immutable
class OtaBootDiagnostic {
  const OtaBootDiagnostic({
    required this.status,
    this.patchVersion,
    this.crashCount,
    this.message,
  });

  final OtaBootStatus status;
  final String? patchVersion;
  final int? crashCount;
  final String? message;
}

@immutable
class OtaApplyResult {
  const OtaApplyResult.success() : failure = null;
  const OtaApplyResult.failure(this.failure);

  final OtaFailure? failure;
  bool get ok => failure == null;
}

/// 隔离 flutter_patcher 的平台实现，便于测试和避免桌面端误调用。
abstract interface class OtaAdapter {
  Future<void> init();
  Future<bool> isAvailable();
  Future<OtaPatchHandle?> check();
  Future<OtaApplyResult> apply(
    OtaPatchHandle handle, {
    void Function(double fraction)? onProgress,
  });
  Future<void> rollback();
  Future<String?> currentPatchVersion();
  Future<OtaBootDiagnostic?> lastBootDiagnostic();
}

class FlutterPatcherAdapter implements OtaAdapter {
  @override
  Future<void> init() => FlutterPatcher.init();

  @override
  Future<bool> isAvailable() => FlutterPatcher.isAvailable;

  @override
  Future<OtaPatchHandle?> check() async {
    final result = await FlutterPatcher.checkUpdate();
    final patch = result.patch;
    if (!result.hasUpdate || patch == null) return null;
    final rawSize = patch.raw['size'];
    return OtaPatchHandle(
      token: patch,
      version: patch.version,
      size: rawSize is num ? rawSize.toInt() : 0,
    );
  }

  @override
  Future<OtaApplyResult> apply(
    OtaPatchHandle handle, {
    void Function(double fraction)? onProgress,
  }) async {
    final patch = handle.token;
    if (patch is! PatchInfo) {
      return const OtaApplyResult.failure(OtaFailure.rejected);
    }
    final result = await FlutterPatcher.applyPatch(
      patch,
      onProgress: (progress) {
        final fraction = progress.fraction;
        if (fraction != null) onProgress?.call(fraction);
      },
    );
    if (result.ok) return const OtaApplyResult.success();
    return OtaApplyResult.failure(_mapApplyError(result.error));
  }

  @override
  Future<void> rollback() => FlutterPatcher.rollback();

  @override
  Future<String?> currentPatchVersion() => FlutterPatcher.currentVersion;

  @override
  Future<OtaBootDiagnostic?> lastBootDiagnostic() async {
    final diagnostic = await FlutterPatcher.lastBootDiagnostic;
    if (diagnostic == null) return null;
    return OtaBootDiagnostic(
      status: _mapBootStatus(diagnostic.status),
      patchVersion: diagnostic.patchVersion,
      crashCount: diagnostic.crashCount,
      message: diagnostic.message,
    );
  }
}

OtaFailure _mapApplyError(PatchApplyError? error) {
  switch (error) {
    case PatchApplyError.network:
      return OtaFailure.network;
    case PatchApplyError.signatureInvalid:
      return OtaFailure.signature;
    case PatchApplyError.ioError:
      return OtaFailure.storage;
    case PatchApplyError.invalidArgs:
    case PatchApplyError.blacklisted:
      return OtaFailure.rejected;
    case PatchApplyError.unknown:
    case null:
      return OtaFailure.unknown;
  }
}

OtaBootStatus _mapBootStatus(PatchBootStatus status) {
  switch (status) {
    case PatchBootStatus.noPatch:
      return OtaBootStatus.noPatch;
    case PatchBootStatus.patched:
      return OtaBootStatus.patched;
    case PatchBootStatus.droppedVersionCodeMismatch:
      return OtaBootStatus.versionMismatch;
    case PatchBootStatus.droppedCircuitBreaker:
      return OtaBootStatus.circuitBreaker;
    case PatchBootStatus.hookInstallFailed:
      return OtaBootStatus.hookFailed;
    case PatchBootStatus.bytecodeBootFailed:
    case PatchBootStatus.soBootFailed:
      return OtaBootStatus.bootFailed;
    case PatchBootStatus.unknown:
      return OtaBootStatus.unknown;
  }
}

class OtaUpdateService {
  OtaUpdateService({
    OtaAdapter? adapter,
    bool? isIOS,
    bool? debugMode,
    SystemNotificationEventBus? eventBus,
  }) : _adapter = adapter ?? FlutterPatcherAdapter(),
       _isIOS = isIOS ?? Platform.isIOS,
       _debugMode = debugMode ?? kDebugMode,
       _eventBus = eventBus;

  static const String updateUrl = 'https://works.gleamslime.com/ota/ios';

  final OtaAdapter _adapter;
  final bool _isIOS;
  final bool _debugMode;
  final SystemNotificationEventBus? _eventBus;
  final Loggers _logger = const Loggers(name: 'iOS OTA');
  int _updateEventRevision = 0;
  int _operationEpoch = 0;

  final ValueNotifier<OtaPatchState> state = ValueNotifier(
    OtaPatchState.unsupported,
  );
  final ValueNotifier<String?> patchVersion = ValueNotifier(null);
  final ValueNotifier<double?> downloadFraction = ValueNotifier(null);
  final ValueNotifier<String?> errorMessage = ValueNotifier(null);
  final ValueNotifier<OtaBootDiagnostic?> bootDiagnostic = ValueNotifier(null);

  OtaPatchHandle? _pendingPatch;
  Future<OtaCheckOutcome>? _ongoingCheck;
  bool _initialized = false;
  bool _disposed = false;

  bool get canRetry =>
      state.value == OtaPatchState.error ||
      state.value == OtaPatchState.upToDate;

  bool get isAvailable => state.value != OtaPatchState.unavailable;
  bool get hasPendingPatch => _pendingPatch != null;

  Future<void> init() async {
    if (!_isIOS || _debugMode || _initialized || _disposed) {
      if (_debugMode && _isIOS) state.value = OtaPatchState.unavailable;
      return;
    }
    _initialized = true;
    try {
      await _adapter.init();
      final available = await _adapter.isAvailable();
      if (!available) {
        state.value = OtaPatchState.unavailable;
        return;
      }
      state.value = OtaPatchState.idle;
      // lastBootDiagnostic 在本次启动已应用补丁时会等待首帧；不能在
      // runApp 前 await，否则会无谓拖延冷启动。首帧后由启动流程刷新。
      unawaited(refreshBootDiagnostic());
    } catch (error) {
      _logger.info('[OTA] 初始化失败: $error');
      state.value = OtaPatchState.unavailable;
    }
  }

  Future<OtaCheckOutcome> checkForUpdate() {
    final ongoing = _ongoingCheck;
    if (ongoing != null) return ongoing;
    final future = _checkForUpdate();
    _ongoingCheck = future;
    return future.whenComplete(() => _ongoingCheck = null);
  }

  Future<OtaCheckOutcome> _checkForUpdate() async {
    if (!_isIOS || _debugMode) {
      state.value = OtaPatchState.unavailable;
      return OtaCheckOutcome.unavailable;
    }
    if (!_initialized) await init();
    if (state.value == OtaPatchState.unavailable ||
        state.value == OtaPatchState.unsupported) {
      return OtaCheckOutcome.unavailable;
    }

    _invalidateUpdateReady(UpdateInvalidationReason.superseded);
    state.value = OtaPatchState.checking;
    errorMessage.value = null;
    // 一次新的检查失败后，不允许继续安装上一次发现的旧句柄。
    _pendingPatch = null;
    patchVersion.value = null;
    try {
      final patch = await _adapter.check();
      if (_disposed) return OtaCheckOutcome.failed;
      if (patch == null) {
        _pendingPatch = null;
        patchVersion.value = null;
        state.value = OtaPatchState.upToDate;
        return OtaCheckOutcome.upToDate;
      }
      _pendingPatch = patch;
      patchVersion.value = patch.version;
      state.value = OtaPatchState.available;
      return OtaCheckOutcome.updateAvailable;
    } catch (error) {
      _logger.info('[OTA] 检查补丁失败: $error');
      errorMessage.value = '暂时无法检查补丁，请稍后重试';
      state.value = OtaPatchState.error;
      return OtaCheckOutcome.failed;
    }
  }

  Future<void> dismissUpdate() async {
    if (state.value != OtaPatchState.available) return;
    _invalidateUpdateReady(UpdateInvalidationReason.cancelled);
    _pendingPatch = null;
    patchVersion.value = null;
    state.value = OtaPatchState.idle;
  }

  Future<OtaApplyResult> downloadAndInstall() async {
    final patch = _pendingPatch;
    if (patch == null) {
      return const OtaApplyResult.failure(OtaFailure.rejected);
    }
    _invalidateUpdateReady(UpdateInvalidationReason.superseded);
    final operation = _operationEpoch;
    state.value = OtaPatchState.downloading;
    errorMessage.value = null;
    downloadFraction.value = 0;
    try {
      final result = await _adapter.apply(
        patch,
        onProgress: (fraction) {
          if (!_disposed) downloadFraction.value = fraction;
        },
      );
      if (_disposed) return result;
      if (_operationEpoch != operation) {
        return const OtaApplyResult.failure(OtaFailure.rejected);
      }
      if (result.ok) {
        downloadFraction.value = 1;
        state.value = OtaPatchState.readyForRestart;
        _publishUpdateReady(patch.version);
        _logger.info('[OTA] 补丁 ${patch.version} 已安装，下次冷启动生效');
      } else {
        _showApplyError(result.failure ?? OtaFailure.unknown);
      }
      return result;
    } catch (error) {
      _logger.info('[OTA] 安装补丁失败: $error');
      _showApplyError(OtaFailure.unknown);
      return const OtaApplyResult.failure(OtaFailure.unknown);
    }
  }

  void _showApplyError(OtaFailure failure) {
    errorMessage.value = switch (failure) {
      OtaFailure.network => '补丁下载失败，请检查网络后重试',
      OtaFailure.signature => '补丁签名校验失败，请重新检查更新',
      OtaFailure.storage => '补丁无法写入，请检查剩余存储空间',
      OtaFailure.rejected => '当前补丁已失效或已被撤回，请重新检查',
      OtaFailure.unknown => '补丁安装失败，请稍后重试',
    };
    _invalidateUpdateReady(UpdateInvalidationReason.failed);
    state.value = OtaPatchState.error;
  }

  void _publishUpdateReady(String rawVersion) {
    final bus = _eventBus;
    final version = rawVersion.trim();
    if (bus == null || version.isEmpty) return;
    _updateEventRevision++;
    bus.publish(
      UpdateReadyEvent(
        source: UpdateReadySource.ota,
        version: version,
        revision: _updateEventRevision,
        occurredAt: DateTime.now(),
      ),
    );
  }

  void _invalidateUpdateReady(UpdateInvalidationReason reason) {
    _operationEpoch++;
    final bus = _eventBus;
    if (bus == null) return;
    _updateEventRevision++;
    bus.publish(
      UpdateInvalidatedEvent(
        source: UpdateReadySource.ota,
        reason: reason,
        version: patchVersion.value,
        revision: _updateEventRevision,
        occurredAt: DateTime.now(),
      ),
    );
  }

  Future<void> refreshBootDiagnostic() async {
    if (!_isIOS || state.value == OtaPatchState.unavailable) return;
    try {
      bootDiagnostic.value = await _adapter.lastBootDiagnostic();
    } catch (_) {
      // 诊断只用于关于页，不能影响更新主流程。
    }
  }

  Future<void> rollback() async {
    if (!_isIOS) return;
    _invalidateUpdateReady(UpdateInvalidationReason.cancelled);
    try {
      await _adapter.rollback();
      // 插件 rollback 会吞掉原生异常，必须回读确认补丁确实已删除。
      final remainingVersion = await _adapter.currentPatchVersion();
      if (remainingVersion != null && remainingVersion.isNotEmpty) {
        throw StateError('回滚后仍存在补丁 $remainingVersion');
      }
      _pendingPatch = null;
      patchVersion.value = null;
      downloadFraction.value = null;
      errorMessage.value = null;
      state.value = OtaPatchState.idle;
      await refreshBootDiagnostic();
    } catch (error) {
      _logger.info('[OTA] 恢复内置版本失败: $error');
      _invalidateUpdateReady(UpdateInvalidationReason.failed);
      errorMessage.value = '恢复失败，请稍后重试';
      state.value = OtaPatchState.error;
    }
  }

  String diagnosticLabel(OtaBootStatus status, {String? patchVersion}) {
    final version = patchVersion;
    final suffix = version == null ? '' : '（补丁 $version）';
    return switch (status) {
      OtaBootStatus.noPatch => '当前使用应用内置版本',
      OtaBootStatus.patched => '上次冷启动已加载补丁$suffix',
      OtaBootStatus.versionMismatch => '整包版本已变化，旧补丁已自动移除',
      OtaBootStatus.circuitBreaker => '补丁连续启动失败，已被自动禁用$suffix',
      OtaBootStatus.hookFailed => '补丁加载失败，当前使用内置版本',
      OtaBootStatus.bootFailed => '补丁启动异常，保护机制已介入$suffix',
      OtaBootStatus.unknown => '补丁启动状态未知$suffix',
    };
  }

  void dispose() {
    if (!_disposed) {
      _invalidateUpdateReady(UpdateInvalidationReason.cancelled);
    }
    _disposed = true;
    state.dispose();
    patchVersion.dispose();
    downloadFraction.dispose();
    errorMessage.dispose();
    bootDiagnostic.dispose();
  }
}
