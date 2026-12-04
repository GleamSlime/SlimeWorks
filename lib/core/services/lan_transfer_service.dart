import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:get_it/get_it.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/secure_store.dart';

import 'package:slime_works/mock/seams/lan_api_seam.dart' as rust_api;
import 'package:slime_rust/rust/frb_generated.dart';
import 'package:slime_rust/rust/rust_runtime.dart';
const Loggers _logger = Loggers(name: '局域网互传');

/// 设备信息模型
class DeviceInfo {
  final String deviceId;
  final String deviceName;
  final String deviceType;
  final String ipAddress;
  final int port;
  final String discoveredAt;
  final bool isOnline;

  DeviceInfo({
    required this.deviceId,
    required this.deviceName,
    required this.deviceType,
    required this.ipAddress,
    required this.port,
    required this.discoveredAt,
    required this.isOnline,
  });

  factory DeviceInfo.fromJson(Map<String, dynamic> json) {
    return DeviceInfo(
      deviceId: json['device_id'] as String,
      deviceName: json['device_name'] as String,
      deviceType: json['device_type'] as String,
      ipAddress: json['ip_address'] as String,
      port: json['port'] as int,
      discoveredAt: json['discovered_at'] as String,
      isOnline: json['is_online'] as bool,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'device_id': deviceId,
      'device_name': deviceName,
      'device_type': deviceType,
      'ip_address': ipAddress,
      'port': port,
      'discovered_at': discoveredAt,
      'is_online': isOnline,
    };
  }
}

/// 传输类型
enum TransferType { file, text, image, video }

/// 传输状�?
enum TransferStatus {
  pending,
  accepted,
  rejected,
  transferring,
  completed,
  failed,
  cancelled,
  queued,
}

/// 传输项模�?
class TransferItem {
  final String transferId;
  final String senderDeviceId;
  final String senderDeviceName;
  final String receiverDeviceId;

  /// 接收方设备名称（本地队列发送时保存，Rust 侧无此字段）
  final String? receiverDeviceName;
  final TransferType transferType;
  final String? fileName;
  final int? fileSize;
  final String? textContent;
  final String? filePath;
  final TransferStatus status;
  final double progress;
  final String createdAt;
  final String updatedAt;
  final String? errorMessage;

  TransferItem({
    required this.transferId,
    required this.senderDeviceId,
    required this.senderDeviceName,
    required this.receiverDeviceId,
    this.receiverDeviceName,
    required this.transferType,
    this.fileName,
    this.fileSize,
    this.textContent,
    this.filePath,
    required this.status,
    required this.progress,
    required this.createdAt,
    required this.updatedAt,
    this.errorMessage,
  });

  /// 浅拷贝，只替换指定字段
  TransferItem copyWith({
    String? transferId,
    String? senderDeviceId,
    String? senderDeviceName,
    String? receiverDeviceId,
    String? receiverDeviceName,
    TransferType? transferType,
    Object? fileName = _sentinel,
    Object? fileSize = _sentinel,
    Object? textContent = _sentinel,
    Object? filePath = _sentinel,
    TransferStatus? status,
    double? progress,
    String? createdAt,
    String? updatedAt,
    Object? errorMessage = _sentinel,
  }) {
    return TransferItem(
      transferId: transferId ?? this.transferId,
      senderDeviceId: senderDeviceId ?? this.senderDeviceId,
      senderDeviceName: senderDeviceName ?? this.senderDeviceName,
      receiverDeviceId: receiverDeviceId ?? this.receiverDeviceId,
      receiverDeviceName: receiverDeviceName ?? this.receiverDeviceName,
      transferType: transferType ?? this.transferType,
      fileName: fileName == _sentinel ? this.fileName : fileName as String?,
      fileSize: fileSize == _sentinel ? this.fileSize : fileSize as int?,
      textContent: textContent == _sentinel ? this.textContent : textContent as String?,
      filePath: filePath == _sentinel ? this.filePath : filePath as String?,
      status: status ?? this.status,
      progress: progress ?? this.progress,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      errorMessage: errorMessage == _sentinel ? this.errorMessage : errorMessage as String?,
    );
  }

  static const Object _sentinel = Object();

  factory TransferItem.fromJson(Map<String, dynamic> json) {
    return TransferItem(
      transferId: json['transfer_id'] as String,
      senderDeviceId: json['sender_device_id'] as String,
      senderDeviceName: json['sender_device_name'] as String,
      receiverDeviceId: json['receiver_device_id'] as String,
      receiverDeviceName: json['receiver_device_name'] as String?,
      transferType: _parseTransferType(json['transfer_type'] as String),
      fileName: json['file_name'] as String?,
      fileSize: json['file_size'] as int?,
      textContent: json['text_content'] as String?,
      filePath: json['file_path'] as String?,
      status: _parseTransferStatus(json['status'] as String),
      progress: (json['progress'] as num).toDouble(),
      createdAt: json['created_at'] as String,
      updatedAt: json['updated_at'] as String,
      errorMessage: json['error_message'] as String?,
    );
  }

  static TransferType _parseTransferType(String type) {
    switch (type) {
      case 'File':
        return TransferType.file;
      case 'Text':
        return TransferType.text;
      case 'Image':
        return TransferType.image;
      case 'Video':
        return TransferType.video;
      default:
        return TransferType.file;
    }
  }

  static TransferStatus _parseTransferStatus(String status) {
    switch (status) {
      case 'Pending':
        return TransferStatus.pending;
      case 'Accepted':
        return TransferStatus.accepted;
      case 'Rejected':
        return TransferStatus.rejected;
      case 'Transferring':
        return TransferStatus.transferring;
      case 'Completed':
        return TransferStatus.completed;
      case 'Failed':
        return TransferStatus.failed;
      case 'Cancelled':
        return TransferStatus.cancelled;
      case 'Queued':
        return TransferStatus.queued;
      default:
        return TransferStatus.pending;
    }
  }

  static String _transferTypeToString(TransferType type) {
    switch (type) {
      case TransferType.file:
        return 'File';
      case TransferType.text:
        return 'Text';
      case TransferType.image:
        return 'Image';
      case TransferType.video:
        return 'Video';
    }
  }

  static String _transferStatusToString(TransferStatus status) {
    switch (status) {
      case TransferStatus.pending:
        return 'Pending';
      case TransferStatus.accepted:
        return 'Accepted';
      case TransferStatus.rejected:
        return 'Rejected';
      case TransferStatus.transferring:
        return 'Transferring';
      case TransferStatus.completed:
        return 'Completed';
      case TransferStatus.failed:
        return 'Failed';
      case TransferStatus.cancelled:
        return 'Cancelled';
      case TransferStatus.queued:
        return 'Queued';
    }
  }

  Map<String, dynamic> toJson() {
    return {
      'transfer_id': transferId,
      'sender_device_id': senderDeviceId,
      'sender_device_name': senderDeviceName,
      'receiver_device_id': receiverDeviceId,
      'receiver_device_name': receiverDeviceName,
      'transfer_type': _transferTypeToString(transferType),
      'file_name': fileName,
      'file_size': fileSize,
      'text_content': textContent,
      'file_path': filePath,
      'status': _transferStatusToString(status),
      'progress': progress,
      'created_at': createdAt,
      'updated_at': updatedAt,
      'error_message': errorMessage,
    };
  }
}

/// 信任设备模型
class TrustedDevice {
  final String deviceId;
  final String deviceName;
  final String trustedAt;

  TrustedDevice({required this.deviceId, required this.deviceName, required this.trustedAt});

  factory TrustedDevice.fromJson(Map<String, dynamic> json) {
    return TrustedDevice(
      deviceId: json['device_id'] as String,
      deviceName: json['device_name'] as String,
      trustedAt: json['trusted_at'] as String,
    );
  }
}

/// 局域网传输服务
class LanTransferService {
  static const int kDefaultPort = 8889;

  /// 本机接入授权码存储键（值在钥匙串，不再落明文 prefs）
  static const String kAccessCodeKey = 'lan_transfer_access_code';
  static const SecureStore _secure = SecureStore();

  bool _isRunning = false;
  Timer? _deviceRefreshTimer;
  Future<void>? _pendingStart;
  Future<void>? _pendingStop;
  Future<void>? _rustInitFuture;
  DateTime? _lastEmptyDevicesSelfCheckAt;

  Future<void> _ensureRustReady() async {
    // Already initialized by main.dart (or a prior call); skip to avoid "init twice" error.
    if (RustRuntime.isInitialized) return;

    final existing = _rustInitFuture;
    if (existing != null) {
      await existing;
      return;
    }

    final future = RustLib.init();
    _rustInitFuture = future;
    try {
      await future;
    } catch (_) {
      if (identical(_rustInitFuture, future)) {
        _rustInitFuture = null;
      }
      rethrow;
    }
  }

  /// 启动服务
  ///
  /// [preTrustedJson] 为已持久化的信任设备 JSON 列表（每项形如 `{"device_id":"…","device_name":"…"}`），
  /// 在 TCP 监听开始前注入 Rust，避免连接请求在信任设备尚未注册时到达的竞态问题。
  Future<void> startService({
    int port = kDefaultPort,
    List<String> preTrustedJson = const [],
  }) async {
    if (_isRunning) {
      _logger.info('LAN Transfer service already running');
      return;
    }

    if (_pendingStart != null) {
      await _pendingStart;
      return;
    }

    _pendingStart = _startServiceInternal(port: port, preTrustedJson: preTrustedJson);
    try {
      await _pendingStart;
    } finally {
      _pendingStart = null;
    }
  }

  Future<void> _startServiceInternal({
    required int port,
    List<String> preTrustedJson = const [],
  }) async {
    if (_pendingStop != null) {
      await _pendingStop;
    }

    try {
      await _ensureRustReady();
      _logger.info('LAN Transfer start begin, port=$port');
      rust_api.lanTransferInit();
      // 获取 documents 目录才能在 iOS 等移动端保存文件
      final docsDir = await getApplicationDocumentsDirectory();
      final saveDir = '${docsDir.path}/LanTransfer';
      final accessCode = await getAndPersistAccessCode();
      await rust_api.lanTransferStart(
        port: port,
        saveDir: saveDir,
        preTrustedJson: preTrustedJson,
        accessCode: accessCode,
      );
      _isRunning = true;

      // 定期刷新设备列表
      _startDeviceRefresh();

      _logger.info('LAN Transfer service started on port $port');
      await runSelfCheck(reason: 'start-service-success');
    } catch (e) {
      if (_isAddressInUseError(e)) {
        _logger.info('Port $port is in use, try restart with stop + retry');
        try {
          await rust_api.lanTransferStop();
        } catch (_) {}

        // 移动端 OS 释放端口可能需要更长时间，多次重试并递增等待间隔
        const retryDelays = [400, 800, 1500];
        final docsDir = await getApplicationDocumentsDirectory();
        final saveDir = '${docsDir.path}/LanTransfer';
        final accessCode = await getAndPersistAccessCode();
        for (int attempt = 0; attempt < retryDelays.length; attempt++) {
          await Future<void>.delayed(Duration(milliseconds: retryDelays[attempt]));
          try {
            await rust_api.lanTransferStart(
              port: port,
              saveDir: saveDir,
              preTrustedJson: preTrustedJson,
              accessCode: accessCode,
            );
            _isRunning = true;
            _startDeviceRefresh();
            _logger.info('LAN Transfer service restarted on port $port (attempt ${attempt + 1})');
            await runSelfCheck(reason: 'start-service-restarted');
            return;
          } catch (retryErr) {
            if (!_isAddressInUseError(retryErr) || attempt >= retryDelays.length - 1) {
              _logger.error('LAN Transfer restart attempt ${attempt + 1} failed: $retryErr');
              rethrow;
            }
            _logger.info('Port $port still in use, retrying (attempt ${attempt + 1})...');
          }
        }
        return;
      }

      if (_isManagerAlreadyStartedError(e)) {
        _isRunning = true;
        _startDeviceRefresh();
        _logger.info('LAN Transfer manager already started, sync local running state');
        await runSelfCheck(reason: 'manager-already-started');
        return;
      }

      _logger.error('Failed to start LAN Transfer service: $e');
      rethrow;
    }
  }

  /// 停止服务
  Future<void> stopService() async {
    if (_pendingStop != null) {
      await _pendingStop;
      return;
    }

    // 启动是异步长操作（Rust init + 建目录 + 授权码 + 端口重试最长数秒）。
    // 启动途中用户关开关时 _isRunning 还是 false，直接 return 会「静默丢弃停止」：
    // 启动随后完成置 true 并开设备刷新定时器，用户以为已关、实际 mDNS/TCP 一直在跑。
    // 因此先等启动收敛，再按结果决定是否需要真正停一次。
    if (_pendingStart != null) {
      _logger.info('LAN Transfer stop requested while starting, waiting for start to settle');
      try {
        await _pendingStart;
      } catch (_) {
        // 启动本身失败就没什么可停的
      }
    }

    if (!_isRunning) {
      return;
    }

    _pendingStop = _stopServiceInternal();
    try {
      await _pendingStop;
    } finally {
      _pendingStop = null;
    }
  }

  Future<void> _stopServiceInternal() async {
    try {
      await _ensureRustReady();
      _logger.info('LAN Transfer stop begin');
      _stopDeviceRefresh();
      await rust_api.lanTransferStop();
      _isRunning = false;
      _logger.info('LAN Transfer service stopped');
    } catch (e) {
      _logger.error('Failed to stop LAN Transfer service: $e');
      rethrow;
    }
  }

  bool _isAddressInUseError(Object error) {
    final message = error.toString();
    return message.contains('Address already in use') || message.contains('os error 48');
  }

  bool _isManagerAlreadyStartedError(Object error) {
    return error.toString().contains('Manager already started');
  }

  /// 获取本机设备信息
  Future<DeviceInfo> getLocalDevice({int port = kDefaultPort}) async {
    try {
      await _ensureRustReady();
      final jsonStr = await rust_api.lanTransferGetLocalDevice(port: port);
      final json = jsonDecode(jsonStr) as Map<String, dynamic>;
      return DeviceInfo.fromJson(json);
    } catch (e) {
      _logger.error('Failed to get local device: $e');
      rethrow;
    }
  }

  /// 获取已发现的设备列表
  Future<List<DeviceInfo>> getDevices() async {
    try {
      await _ensureRustReady();
      final jsonStrList = await rust_api.lanTransferGetDevices();
      final devices = jsonStrList
          .map((jsonStr) => DeviceInfo.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>))
          .toList();
      _logger.info('LAN Transfer discovered devices count=${devices.length}');
      return devices;
    } catch (e) {
      _logger.error('Failed to get devices: $e');
      return [];
    }
  }

  /// 自检日志（用于排查设备发现和服务状态问题）
  Future<Map<String, dynamic>> runSelfCheck({String reason = 'manual'}) async {
    final DateTime now = DateTime.now();
    final List<ConnectivityResult> connectivityResults = await Connectivity().checkConnectivity();
    final bool connected = connectivityResults.any((result) => result != ConnectivityResult.none);

    DeviceInfo? local;
    String? localError;
    try {
      local = await getLocalDevice();
    } catch (e) {
      localError = e.toString();
    }

    final List<DeviceInfo> devices = await getDevices();

    final Map<String, dynamic> report = <String, dynamic>{
      'reason': reason,
      'timestamp': now.toIso8601String(),
      'platform': Platform.operatingSystem,
      'is_running_local': _isRunning,
      'default_port': kDefaultPort,
      'connectivity': connectivityResults.map((e) => e.name).toList(),
      'is_connected': connected,
      'local_device': local?.toJson(),
      'local_device_error': localError,
      'discovered_count': devices.length,
      'discovered_devices': devices.map((d) => d.toJson()).toList(),
    };

    _logger.info('LAN Transfer self-check: ${jsonEncode(report)}');
    return report;
  }

  /// 读取或创建持久化的本机接入授权码（首次自动生成随机码）
  Future<String> getAndPersistAccessCode() async {
    final existing = await getAccessCode();
    if (existing != null && existing.isNotEmpty) {
      return existing;
    }
    final generated = _generateAccessCode();
    await _persistAccessCode(generated);
    _logger.info('已生成并持久化接入授权码');
    return generated;
  }

  /// 读取当前授权码（未设置返回 null）
  Future<String?> getAccessCode() async {
    final fromSecure = await _secure.read(kAccessCodeKey);
    if (fromSecure != null && fromSecure.isNotEmpty) {
      return fromSecure;
    }
    // 旧版本把授权码写在 SharedPreferences（明文 plist/XML），首次读取时搬进钥匙串
    final prefs = await SharedPreferences.getInstance();
    final migrated = await _secure.migrateFromPrefs(key: kAccessCodeKey, prefs: prefs);
    return (migrated == null || migrated.isEmpty) ? null : migrated;
  }

  /// 更新授权码；[code] 为空则关闭授权校验
  Future<void> setAccessCode(String? code) async {
    final normalized = (code == null || code.trim().isEmpty) ? null : code.trim();
    await _persistAccessCode(normalized);
    try {
      await _ensureRustReady();
      await rust_api.lanTransferSetAccessCode(code: normalized);
    } catch (e) {
      _logger.error('推送授权码到 Rust 失败', error: e);
    }
  }

  /// 授权码只进钥匙串：它是「谁能往这台机器写文件」的唯一门槛，
  /// 而 SharedPreferences 在 macOS 是明文 plist、Android 是明文 XML，会随备份离开本机。
  /// 钥匙串不可用时只是这次不持久化，绝不写回明文。
  Future<void> _persistAccessCode(String? code) async {
    await _secure.write(key: kAccessCodeKey, value: code);
    // 明文键必须一并清掉：留着会被下次读取当成「旧版数据」再搬回来，等于关不掉授权码
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(kAccessCodeKey);
  }

  /// 生成 6 位可读随机授权码
  String _generateAccessCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = Random();
    return List.generate(6, (_) => chars[rnd.nextInt(chars.length)]).join();
  }

  bool shouldRunEmptyDevicesSelfCheck() {
    final DateTime now = DateTime.now();
    if (_lastEmptyDevicesSelfCheckAt == null) {
      _lastEmptyDevicesSelfCheckAt = now;
      return true;
    }

    final Duration delta = now.difference(_lastEmptyDevicesSelfCheckAt!);
    if (delta.inSeconds >= 15) {
      _lastEmptyDevicesSelfCheckAt = now;
      return true;
    }

    return false;
  }

  /// 发送文本消�?
  Future<String> sendText({
    required String targetIp,
    required int targetPort,
    required String targetDeviceId,
    required String text,
  }) async {
    try {
      await _ensureRustReady();
      final transferId = await rust_api.lanTransferSendText(
        targetIp: targetIp,
        targetPort: targetPort,
        targetDeviceId: targetDeviceId,
        text: text,
      );
      _logger.info('Started text transfer: $transferId');
      return transferId;
    } catch (e) {
      _logger.error('Failed to send text: $e');
      rethrow;
    }
  }

  /// 发送文�?
  Future<String> sendFile({
    required String targetIp,
    required int targetPort,
    required String targetDeviceId,
    required String filePath,
  }) async {
    try {
      await _ensureRustReady();
      final transferId = await rust_api.lanTransferSendFile(
        targetIp: targetIp,
        targetPort: targetPort,
        targetDeviceId: targetDeviceId,
        filePath: filePath,
      );
      _logger.info('Started file transfer: $transferId');
      return transferId;
    } catch (e) {
      _logger.error('Failed to send file: $e');
      rethrow;
    }
  }

  /// 接受传输
  Future<void> acceptTransfer(String transferId) async {
    try {
      await _ensureRustReady();
      await rust_api.lanTransferAccept(transferId: transferId);
      _logger.info('Transfer accepted: $transferId');
    } catch (e) {
      _logger.error('Failed to accept transfer: $e');
      rethrow;
    }
  }

  /// 拒绝传输
  Future<void> rejectTransfer(String transferId) async {
    try {
      await _ensureRustReady();
      await rust_api.lanTransferReject(transferId: transferId);
      _logger.info('Transfer rejected: $transferId');
    } catch (e) {
      _logger.error('Failed to reject transfer: $e');
      rethrow;
    }
  }

  /// 取消传输
  Future<void> cancelTransfer(String transferId) async {
    try {
      await _ensureRustReady();
      await rust_api.lanTransferCancel(transferId: transferId);
      _logger.info('Transfer cancelled: $transferId');
    } catch (e) {
      _logger.error('Failed to cancel transfer: $e');
      rethrow;
    }
  }

  /// 获取所有传输记�?
  Future<List<TransferItem>> getTransfers() async {
    try {
      await _ensureRustReady();
      final jsonStrList = await rust_api.lanTransferGetTransfers();
      return jsonStrList
          .map((jsonStr) => TransferItem.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _logger.error('Failed to get transfers: $e');
      return [];
    }
  }

  /// 添加信任设备
  Future<void> addTrustedDevice(String deviceId, String deviceName) async {
    try {
      await _ensureRustReady();
      await rust_api.lanTransferAddTrusted(deviceId: deviceId, deviceName: deviceName);
      _logger.info('Device trusted: $deviceName');
    } catch (e) {
      _logger.error('Failed to trust device: $e');
      rethrow;
    }
  }

  /// 移除信任设备
  Future<void> removeTrustedDevice(String deviceId) async {
    try {
      await _ensureRustReady();
      await rust_api.lanTransferRemoveTrusted(deviceId: deviceId);
      _logger.info('Device untrusted: $deviceId');
    } catch (e) {
      _logger.error('Failed to untrust device: $e');
      rethrow;
    }
  }

  /// 检查是否为信任设备
  Future<bool> isTrustedDevice(String deviceId) async {
    try {
      await _ensureRustReady();
      return await rust_api.lanTransferIsTrusted(deviceId: deviceId);
    } catch (e) {
      _logger.error('Failed to check trusted device: $e');
      return false;
    }
  }

  /// 获取信任设备列表
  Future<List<TrustedDevice>> getTrustedDevices() async {
    try {
      await _ensureRustReady();
      final jsonStrList = await rust_api.lanTransferGetTrustedDevices();
      return jsonStrList
          .map((jsonStr) => TrustedDevice.fromJson(jsonDecode(jsonStr) as Map<String, dynamic>))
          .toList();
    } catch (e) {
      _logger.error('Failed to get trusted devices: $e');
      return [];
    }
  }

  // 服务侧的 3s 设备轮询已删除：这里的 getDevices() 返回值从来没被任何人用过，
  // 真正的设备列表轮询在 LanTransferViewModel（每 3s refreshDevices → getDevices
  // 并写 UI）。两套并存等于每个周期白跑一次 FFI + 日志，纯浪费（审计 P3-8）。
  // 保留空方法只为不动 start/stop 里的调用点。
  void _startDeviceRefresh() {}

  void _stopDeviceRefresh() {
    _deviceRefreshTimer?.cancel();
    _deviceRefreshTimer = null;
  }

  /// 是否正在运行
  bool get isRunning => _isRunning;

  /// 清理资源
  Future<void> dispose() async {
    await stopService();
  }
}

/// 注册服务�?GetIt
void registerLanTransferService() {
  final getIt = GetIt.instance;
  if (!getIt.isRegistered<LanTransferService>()) {
    getIt.registerLazySingleton<LanTransferService>(() => LanTransferService());
  }
}
