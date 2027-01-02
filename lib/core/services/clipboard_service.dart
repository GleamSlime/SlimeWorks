import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math';
import 'dart:typed_data';

import 'package:dio/dio.dart'
    show BaseOptions, DioException, DioExceptionType, Options, ResponseType;
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/clipboard_favorites.dart';
import 'package:slime_works/core/services/clipboard_platform_bridge.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/node/node_transport.dart';
import 'package:slime_works/core/utils/clipboard_crypto.dart';
import 'package:slime_works/core/utils/instance_id.dart';


part 'clipboard_service_models.dart';
/// 剪切板历史管理与跨端加密服务（GetIt 单例）。
///
/// - 元数据读写全部走当前节点（本机回环或全局远程节点）的 `clipboard_*` action，
///   远程模式只调用当前远程节点，**不会静默回退到本机**。
/// - 加解密在客户端完成：HKDF-SHA256 从当前节点授权码明文派生密钥，
///   AES-256-GCM 密文上传给节点；节点只存密文与最小元数据。
/// - 「实时剪切板」使用 [platformBridge]（macOS 宿主已在 `WidgetHostBridge` 中
///   实现 NSPasteboard 监听/写入与敏感类型排除）；实际轮询由
///   `ClipboardRealtimeCoordinator` 驱动，本服务只负责偏好、加密上传/下载解密与状态。
class ClipboardService extends GetxService {
  ClipboardService(
    this._nodes, {
    ClipboardPlatformBridge? platformBridge,
    Future<String?> Function()? systemTextReader,
    bool? realtimeSupportedOverride,
  }) : platformBridge = platformBridge ?? MethodChannelClipboardBridge(),
       _systemTextReader = systemTextReader ?? _defaultSystemTextReader,
       _realtimeSupportedOverride = realtimeSupportedOverride;

  final NodeSettingsService _nodes;
  final Future<String?> Function() _systemTextReader;
  final bool? _realtimeSupportedOverride;

  static Future<String?> _defaultSystemTextReader() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    return text == null || text.isEmpty ? null : text;
  }

  /// 系统剪切板原生桥（桌面端实时剪切板使用，测试可注入替身）。
  final ClipboardPlatformBridge platformBridge;

  static const String prefsRealtimeEnabled = 'clipboard_realtime_enabled';
  static const String prefsClipboardEnabled = 'clipboard_enabled';
  static const String prefsMaxItems = 'clipboard_max_items';
  static const String prefsRetentionDays = 'clipboard_retention_days';
  static const String defaultBlobPath = '/node/clipboard/blob';
  static const int defaultPageLimit = 200;
  static const int maxListPages = 50;

  /// 单条明文上限：文本 256KB / 图片 10MB（与 Rust `clipboard_module::types` 一致）。
  static const int maxTextBytes = 256 * 1024;
  static const int maxImageBytes = 10 * 1024 * 1024;

  /// 实时剪切板开关偏好（默认关闭）。
  final RxBool realtimeEnabled = false.obs;

  /// 最近一次操作的错误文案；成功后清空。界面可据此展示错误状态。
  final Rxn<String> lastError = Rxn<String>();

  SharedPreferences? _prefs;
  String? _deviceId;
  bool _initialized = false;

  bool get isInitialized => _initialized;

  /// 当前平台是否为具备系统剪切板桥接能力的桌面端。
  ///
  /// 即使平台支持，原生桥仍需通过 [probeRealtimeBridge] 探测；未实现时
  /// 协调器会保持关闭并给出明确提示，不伪装已生效。
  bool get realtimeSupported =>
      _realtimeSupportedOverride ?? (Platform.isMacOS || Platform.isWindows);

  /// 最近一次原生桥探测结果（默认 false，探测成功后置 true）。
  final RxBool realtimeBridgeAvailable = false.obs;

  /// 原生桥不可用或同步失败时的提示（不包含剪切板内容）。
  final Rxn<String> realtimeNotice = Rxn<String>();

  /// 探测原生剪切板桥是否可用。
  Future<bool> probeRealtimeBridge() async {
    final ok = realtimeSupported && await platformBridge.probe();
    realtimeBridgeAvailable.value = ok;
    if (!ok && realtimeSupported) {
      realtimeNotice.value = '当前安装包缺少系统剪切板原生桥，实时剪切板暂不可用';
    }
    return ok;
  }

  Future<SharedPreferences> get _preferences async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 读取本地偏好（幂等），不发起节点请求。
  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    realtimeEnabled.value = _prefs?.getBool(prefsRealtimeEnabled) ?? false;
    _initialized = true;
  }

  /// 保存「实时剪切板」偏好（默认关闭）。系统级监听尚未接入，只做偏好持久化。
  Future<void> setRealtimeEnabled(bool value) async {
    realtimeEnabled.value = value;
    final prefs = await _preferences;
    await prefs.setBool(prefsRealtimeEnabled, value);
    await prefs.setBool(prefsClipboardEnabled, value);
  }

  // ── 当前节点与密钥 ──

  /// 当前节点作用域（本机 / 具体远程节点 ID）。
  String get currentScopeKey {
    if (!_nodes.isRemoteMode) return 'local';
    final nodeId = _nodes.resolveNodeSelection('');
    return nodeId.isEmpty ? 'remote:unknown' : 'remote:$nodeId';
  }

  /// 当前节点展示名。
  String get currentNodeLabel {
    if (!_nodes.isRemoteMode) return '本机节点';
    final nodeId = _nodes.resolveNodeSelection('');
    return _nodes.getNodeById(nodeId)?.name ?? '远程节点';
  }

  /// 当前节点的授权码明文（仅用于客户端派生剪切板密钥，禁止写日志）。
  ///
  /// 两端空白忽略，与 `NodeAuth.digest` 对授权码的 trim 口径一致。
  String? get currentAuthCode {
    final raw = _nodes.isRemoteMode
        ? (_nodes.getNodeById(_nodes.resolveNodeSelection(''))?.authCode ?? '')
        : _nodes.localNodeAuthCode.value;
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// 当前节点是否具备可用的加密凭据。
  bool get hasKey => currentAuthCode != null;

  /// 当前设备 ID（写入剪切板条目的 `device_id`）。
  Future<String> currentDeviceId() async {
    final cached = _deviceId;
    if (cached != null) return cached;
    final id = await InstanceId.ensure(await _preferences);
    _deviceId = id;
    return id;
  }

  Uint8List _requireKey() {
    final code = currentAuthCode;
    if (code == null) {
      throw const ClipboardException(
        '未配置节点授权码，无法派生剪切板密钥',
        kind: ClipboardErrorKind.keyMissing,
      );
    }
    return ClipboardCrypto.deriveKey(code);
  }

  /// 统一包一层错误归类并维护 [lastError]。
  Future<T> _run<T>(Future<T> Function() action) async {
    try {
      final result = await action();
      lastError.value = null;
      return result;
    } on ClipboardException catch (error) {
      lastError.value = error.message;
      rethrow;
    } catch (error) {
      final wrapped = ClipboardException.from(error);
      lastError.value = wrapped.message;
      throw wrapped;
    }
  }

  /// 调用当前节点的 `clipboard_*` action 并解出 `data`。
  Future<Map<String, dynamic>> _call(
    String action,
    Map<String, dynamic> params, {
    bool silent = false,
  }) async {
    final scope = currentScopeKey;
    final remote = _nodes.isRemoteMode;
    try {
      final Map<String, dynamic> body;
      if (remote) {
        final nodeId = _nodes.resolveNodeSelection('');
        if (nodeId.isEmpty) {
          throw const ClipboardException(
            '未选择远程节点',
            kind: ClipboardErrorKind.unreachable,
          );
        }
        body = await _nodes.callNodeAction(
          nodeId: nodeId,
          action: action,
          params: params,
          silent: silent,
        );
      } else {
        body = await _nodes.callLocalNodeAction(
          action: action,
          params: params,
          silent: true,
        );
      }
      if (scope != currentScopeKey) {
        throw const ClipboardException(
          '节点已切换，已丢弃过期响应',
          kind: ClipboardErrorKind.stale,
        );
      }
      final raw = body['data'];
      if (raw is Map) {
        return raw.map((key, value) => MapEntry(key.toString(), value));
      }
      return body;
    } on ClipboardException {
      rethrow;
    } catch (error) {
      throw ClipboardException.from(error);
    }
  }

  // ── 历史列表 / 删除 / 清空 ──

  /// 分页拉取当前节点的全部剪切板元数据（含删除墓碑）。
  Future<ClipboardListResult> listEntries({
    int pageLimit = defaultPageLimit,
    bool includeDeleted = true,
  }) {
    return _run(() async {
      final entries = <ClipboardEntry>[];
      var cursor = 0;
      var pages = 0;
      var hasMore = false;
      final limit = pageLimit.clamp(1, 500);
      do {
        final data = await _call(NodeActions.clipboardList, <String, dynamic>{
          'since_cursor': cursor,
          'limit': limit,
        });
        final rawEntries = data['entries'];
        if (rawEntries is List) {
          for (final raw in rawEntries) {
            if (raw is! Map) continue;
            final entry = ClipboardEntry.fromJson(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            );
            if (includeDeleted || !entry.deleted) entries.add(entry);
          }
        }
        final nextCursor = (data['cursor'] as num?)?.toInt();
        if (nextCursor != null && nextCursor >= cursor) cursor = nextCursor;
        hasMore = data['has_more'] == true;
        pages++;
        if (hasMore && pages >= maxListPages) break;
        // 游标没有前进时继续翻页只会重复拉同一页，直接结束避免死循环。
        if (hasMore && nextCursor == null) break;
      } while (hasMore);
      return ClipboardListResult(
        entries: entries,
        cursor: cursor,
        pagesLoaded: pages,
      );
    });
  }

  /// 删除单条剪切板历史（节点写入删除墓碑并推进同步游标）。
  Future<bool> deleteEntry(String itemId) {
    return _run(() async {
      final id = itemId.trim();
      if (id.isEmpty) {
        throw const ClipboardException(
          '缺少剪切板条目 ID',
          kind: ClipboardErrorKind.invalidInput,
        );
      }
      final data = await _call(NodeActions.clipboardDelete, <String, dynamic>{
        'item_id': id,
      });
      return data['deleted'] == true;
    });
  }

  /// 清空当前节点的剪切板历史（返回清除的条目数）。
  Future<int> clearAll() {
    return _run(() async {
      final data = await _call(
        NodeActions.clipboardClear,
        const <String, dynamic>{},
      );
      return (data['cleared'] as num?)?.toInt() ?? 0;
    });
  }

  // ── 保留策略 ──

  /// 读取节点保留策略（条数 / 天数）。
  Future<ClipboardConfig> fetchConfig() {
    return _run(() async {
      final data = await _call(
        NodeActions.clipboardGetConfig,
        const <String, dynamic>{},
      );
      final raw = data['config'];
      if (raw is! Map) {
        throw const ClipboardException(
          '节点返回的保留策略格式无效',
          kind: ClipboardErrorKind.invalidResponse,
        );
      }
      return ClipboardConfig.fromJson(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    });
  }

  /// 保存节点保留策略；先做本地范围校验（1–5000 条、1–365 天），非法值不发往节点。
  Future<ClipboardConfig> saveConfig({int? maxItems, int? retentionDays}) {
    return _run(() async {
      final error = ClipboardConfig.validateValues(
        maxItems: maxItems,
        retentionDays: retentionDays,
      );
      if (error != null) {
        throw ClipboardException(error, kind: ClipboardErrorKind.invalidInput);
      }
      final params = <String, dynamic>{
        'max_items': ?maxItems,
        'retention_days': ?retentionDays,
      };
      final data = await _call(NodeActions.clipboardSetConfig, params);
      final ClipboardConfig applied;
      final raw = data['config'];
      if (raw is Map) {
        applied = ClipboardConfig.fromJson(
          raw.map((key, value) => MapEntry(key.toString(), value)),
        );
      } else {
        applied = ClipboardConfig(
          maxItems: maxItems ?? ClipboardConfig.defaultMaxItems,
          retentionDays: retentionDays ?? ClipboardConfig.defaultRetentionDays,
        );
      }
      // 持久化一份本地配置供输入法共享快照（ime_config.json）回写使用；
      // 节点仍是实际保留策略的权威源。
      final prefs = await _preferences;
      await prefs.setInt(prefsMaxItems, applied.maxItems);
      await prefs.setInt(prefsRetentionDays, applied.retentionDays);
      await prefs.setBool(prefsClipboardEnabled, true);
      return applied;
    });
  }

  /// 把解密后的明文写入本机系统剪切板（仅内存中转，不落盘、不写日志）。
  ///
  /// [mime] 为 `text/html` 时按富文本保真写入：HTML 原文进 `html`，同时附带提取后的
  /// 纯文本表示，粘贴到富文本应用保留格式、粘贴到纯文本应用仍有内容。
  Future<void> writeDecryptedToSystemClipboard(
    ClipboardDecryptedContent content, {
    String mime = '',
  }) async {
    if (content.isText) {
      final text = content.text!;
      if (ClipboardSearch.isHtmlMime(mime)) {
        final plain = ClipboardSearch.plainTextFromHtml(text);
        final fallback = plain.isEmpty ? text : plain;
        // 桌面端调用原生桥把 HTML 与纯文本同时写入系统剪切板（富文本保真）；
        // 原生桥不可用或平台不支持时降级为写入纯文本表示。
        if (realtimeSupported && await platformBridge.probe()) {
          final wrote = await platformBridge.writeRichText(fallback, text);
          if (wrote) return;
        }
        await Clipboard.setData(ClipboardData(text: fallback));
        return;
      }
      await Clipboard.setData(ClipboardData(text: text));
      return;
    }
    if (!content.isImage) {
      throw const ClipboardException(
        '条目内容为空，无法复制',
        kind: ClipboardErrorKind.invalidInput,
      );
    }
    final bytes = content.bytes!;
    if (bytes.isEmpty) {
      throw const ClipboardException(
        '图片内容为空，无法复制',
        kind: ClipboardErrorKind.invalidInput,
      );
    }
    final available = realtimeSupported && await platformBridge.probe();
    if (!available) {
      throw const ClipboardException(
        '当前平台暂不支持写入图片到系统剪切板',
        kind: ClipboardErrorKind.unsupported,
      );
    }
    realtimeBridgeAvailable.value = true;
    final count = await platformBridge.writeImage(bytes);
    if (count == null) {
      throw const ClipboardException(
        '写入系统剪切板失败，请检查原生桥接',
        kind: ClipboardErrorKind.unknown,
      );
    }
  }

  /// 前台显式同步当前系统剪切板到节点（iOS 不允许后台监听时的手动入口）。
  ///
  /// 桌面端优先通过原生桥读取（支持图片与敏感内容排除），其他平台回退读取
  /// 系统文本；不读取也不会上传任何被标记为敏感或超过上限的内容。
  Future<ClipboardPushResult> syncCurrentClipboard() {
    return _run(() async {
      if (!hasKey) {
        throw const ClipboardException(
          '未配置节点授权码，无法上传剪切板',
          kind: ClipboardErrorKind.keyMissing,
        );
      }
      final bridgeAvailable = realtimeSupported && await platformBridge.probe();
      if (bridgeAvailable) {
        final change = await platformBridge.readChange(-1);
        if (change.concealed) {
          throw const ClipboardException(
            '系统剪切板为敏感内容，已跳过同步',
            kind: ClipboardErrorKind.invalidInput,
          );
        }
        if (change.tooLarge) {
          throw const ClipboardException(
            '系统剪切板内容超过大小上限，已跳过同步',
            kind: ClipboardErrorKind.tooLarge,
          );
        }
        if (change.kind == 'text' &&
            change.text != null &&
            change.text!.isNotEmpty) {
          final mime = change.mime.isEmpty
              ? 'text/plain; charset=utf-8'
              : change.mime;
          return pushContent(
            bytes: utf8.encode(change.text!),
            kind: 'text',
            mime: mime,
          );
        }
        if (change.kind == 'image' &&
            change.bytes != null &&
            change.bytes!.isNotEmpty) {
          final mime = change.mime.isEmpty ? 'image/png' : change.mime;
          return pushContent(bytes: change.bytes!, kind: 'image', mime: mime);
        }
      }
      final text = await _systemTextReader();
      if (text == null || text.isEmpty) {
        throw const ClipboardException(
          '系统剪切板没有可同步的文本',
          kind: ClipboardErrorKind.invalidInput,
        );
      }
      return pushText(text);
    });
  }

  // ── 上传（客户端加密）──

  final Random _rng = Random.secure();

  String _randomHex(int bytes) {
    final buffer = StringBuffer();
    for (var i = 0; i < bytes; i++) {
      buffer.write(_rng.nextInt(256).toRadixString(16).padLeft(2, '0'));
    }
    return buffer.toString();
  }

  String _newId(String prefix) =>
      '${prefix}_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}_'
      '${_randomHex(6)}';

  /// 上传一段文本：本地 AES-256-GCM 加密后调用 `clipboard_push`。
  Future<ClipboardPushResult> pushText(
    String text, {
    String mime = 'text/plain; charset=utf-8',
  }) {
    return pushContent(bytes: utf8.encode(text), kind: 'text', mime: mime);
  }

  /// 上传一张图片（原始字节）：本地加密后调用 `clipboard_push`。
  Future<ClipboardPushResult> pushImage(
    List<int> bytes, {
    String mime = 'image/png',
  }) {
    return pushContent(bytes: bytes, kind: 'image', mime: mime);
  }

  /// 上传明文内容（仅内存中加密，不落盘）：文本 ≤256KB、图片 ≤10MB。
  Future<ClipboardPushResult> pushContent({
    required List<int> bytes,
    required String kind,
    required String mime,
  }) {
    return _run(() async {
      if (kind != 'text' && kind != 'image') {
        throw const ClipboardException(
          '不支持的剪切板条目类型',
          kind: ClipboardErrorKind.invalidInput,
        );
      }
      if (bytes.isEmpty) {
        throw const ClipboardException(
          '剪切板内容为空，已跳过上传',
          kind: ClipboardErrorKind.invalidInput,
        );
      }
      final maxBytes = kind == 'text' ? maxTextBytes : maxImageBytes;
      if (bytes.length > maxBytes) {
        throw ClipboardException(
          kind == 'text' ? '文本超过 256KB 上限，已拒绝上传' : '图片超过 10MB 上限，已拒绝上传',
          kind: ClipboardErrorKind.tooLarge,
        );
      }
      final key = _requireKey();
      final deviceId = await currentDeviceId();
      final itemId = _newId('cb');
      final nonce = ClipboardCrypto.randomNonce(_rng);
      final ciphertext = ClipboardCrypto.encryptWithNonce(
        key: key,
        nonce: nonce,
        itemId: itemId,
        kind: kind,
        plaintext: bytes,
      );
      final payload = <String, dynamic>{
        'event_id': _newId('ev'),
        'item': <String, dynamic>{
          'item_id': itemId,
          'kind': kind,
          'mime': mime,
          'size': bytes.length,
          'sha256': ClipboardCrypto.sha256Hex(bytes),
          'nonce': base64Encode(nonce),
          'created_at': DateTime.now().millisecondsSinceEpoch ~/ 1000,
          'device_id': deviceId,
          'ciphertext_base64': base64Encode(ciphertext),
        },
      };
      final data = await _call(NodeActions.clipboardPush, payload);
      return ClipboardPushResult(
        accepted: data['accepted'] == true,
        duplicate: data['duplicate'] == true,
        cursor: (data['cursor'] as num?)?.toInt() ?? 0,
        itemId: itemId,
      );
    });
  }

  // ── 密文下载与解密预览 ──

  /// 下载指定条目的密文 blob（GET `/node/clipboard/blob`），并校验哈希响应头。
  Future<Uint8List> fetchBlobBytes(String itemId, {ClipboardEntry? entry}) {
    return _run(() async {
      final id = itemId.trim();
      if (id.isEmpty) {
        throw const ClipboardException(
          '缺少剪切板条目 ID',
          kind: ClipboardErrorKind.invalidInput,
        );
      }
      final scope = currentScopeKey;
      final remote = _nodes.isRemoteMode;
      final String base;
      final String? authCode;
      if (remote) {
        final nodeId = _nodes.resolveNodeSelection('');
        if (nodeId.isEmpty) {
          throw const ClipboardException(
            '未选择远程节点',
            kind: ClipboardErrorKind.unreachable,
          );
        }
        base = _nodes.getNodeEffectiveBaseUrl(nodeId);
        authCode = _nodes.getNodeById(nodeId)?.authCode;
      } else {
        base = 'http://127.0.0.1:${_nodes.localNodeEffectivePort}';
        authCode = _nodes.localNodeAuthCode.value;
      }
      if (base.isEmpty) {
        throw const ClipboardException(
          '节点地址为空，无法下载密文',
          kind: ClipboardErrorKind.unreachable,
        );
      }
      final headers = <String, String>{};
      final code = authCode?.trim() ?? '';
      if (code.isNotEmpty) {
        headers[NodeAuth.headerName] = NodeAuth.digest(code);
      }
      final dio = _nodes.createNodeDio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 6),
          sendTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 30),
        ),
      );
      try {
        final response = await dio.get<List<int>>(
          '$base$defaultBlobPath',
          queryParameters: <String, dynamic>{'item_id': id},
          options: Options(
            responseType: ResponseType.bytes,
            headers: headers,
            connectTimeout: const Duration(seconds: 6),
            sendTimeout: const Duration(seconds: 10),
            receiveTimeout: const Duration(seconds: 30),
          ),
        );
        if (scope != currentScopeKey) {
          throw const ClipboardException(
            '节点已切换，已丢弃过期响应',
            kind: ClipboardErrorKind.stale,
          );
        }
        final data = response.data;
        if (data == null || data.isEmpty) {
          throw const ClipboardException(
            '节点返回空密文',
            kind: ClipboardErrorKind.invalidResponse,
          );
        }
        final bytes = Uint8List.fromList(data);
        final headerSha = (response.headers.value('x-content-sha256') ?? '')
            .trim()
            .toLowerCase();
        if (headerSha.isNotEmpty) {
          // 节点可能给密文哈希或明文哈希（元数据 sha256）：两者之一匹配即通过，
          // 都不匹配说明传输内容被改动，拒绝用于解密。
          final matchesCipher = headerSha == ClipboardCrypto.sha256Hex(bytes);
          final matchesPlain =
              entry != null && entry.sha256.toLowerCase() == headerSha;
          if (!matchesCipher && !matchesPlain) {
            throw const ClipboardException(
              '剪切板密文校验失败：内容哈希不一致',
              kind: ClipboardErrorKind.integrity,
            );
          }
        }
        return bytes;
      } on ClipboardException {
        rethrow;
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        if (status == 404) {
          throw const ClipboardException(
            '剪切板条目不存在或已被清理',
            kind: ClipboardErrorKind.deleted,
          );
        }
        if (status == 401 || status == 403) {
          throw const ClipboardException(
            '节点授权失败，请核对授权码',
            kind: ClipboardErrorKind.unauthorized,
          );
        }
        if (error.type == DioExceptionType.connectionTimeout ||
            error.type == DioExceptionType.sendTimeout ||
            error.type == DioExceptionType.receiveTimeout ||
            error.type == DioExceptionType.connectionError) {
          throw const ClipboardException(
            '节点不可达，无法下载剪切板密文',
            kind: ClipboardErrorKind.unreachable,
          );
        }
        throw ClipboardException.from(error);
      }
    });
  }

  /// 纯函数（可单测）：解密已下载的密文 blob 并校验明文 SHA-256。
  ///
  /// [authCode] 为空时使用当前节点授权码；解密结果只在内存中返回。
  ClipboardDecryptedContent decryptBlob({
    required ClipboardEntry entry,
    required List<int> blob,
    String? authCode,
  }) {
    if (entry.deleted) {
      throw const ClipboardException(
        '该条目已删除（仅保留同步墓碑），无法解密',
        kind: ClipboardErrorKind.deleted,
      );
    }
    final code = (authCode ?? currentAuthCode)?.trim() ?? '';
    if (code.isEmpty) {
      throw const ClipboardException(
        '未配置节点授权码，无法派生剪切板密钥',
        kind: ClipboardErrorKind.keyMissing,
      );
    }
    final nonce = _decodeNonce(entry.nonce);
    final key = ClipboardCrypto.deriveKey(code);
    final Uint8List plain;
    try {
      plain = ClipboardCrypto.decryptWithNonce(
        key: key,
        nonce: nonce,
        itemId: entry.itemId,
        kind: entry.kind,
        ciphertext: blob,
      );
    } on ClipboardCryptoException catch (error) {
      throw ClipboardException(
        error.message,
        kind: ClipboardErrorKind.decryptFailed,
      );
    }
    final actualSha = ClipboardCrypto.sha256Hex(plain);
    if (entry.sha256.isNotEmpty &&
        actualSha != entry.sha256.trim().toLowerCase()) {
      throw const ClipboardException(
        '剪切板内容校验失败：明文哈希与元数据不一致',
        kind: ClipboardErrorKind.integrity,
      );
    }
    if (entry.kind == 'text') {
      try {
        return ClipboardDecryptedContent(
          kind: 'text',
          text: utf8.decode(plain),
        );
      } on FormatException {
        throw const ClipboardException(
          '剪切板文本解码失败：内容已损坏',
          kind: ClipboardErrorKind.integrity,
        );
      }
    }
    return ClipboardDecryptedContent(kind: entry.kind, bytes: plain);
  }

  Uint8List _decodeNonce(String raw) {
    try {
      final bytes = base64Decode(raw.trim());
      if (bytes.length != ClipboardCrypto.nonceLength) {
        throw const ClipboardException(
          '剪切板条目随机数长度无效',
          kind: ClipboardErrorKind.invalidContent,
        );
      }
      return bytes;
    } on FormatException {
      throw const ClipboardException(
        '剪切板条目随机数格式无效',
        kind: ClipboardErrorKind.invalidContent,
      );
    }
  }

  /// 下载并解密一条历史记录（仅内存返回，用于内联预览）。
  Future<ClipboardDecryptedContent> decryptEntry(ClipboardEntry entry) {
    return _run(() async {
      if (entry.deleted) {
        throw const ClipboardException(
          '该条目已删除（仅保留同步墓碑），无法解密',
          kind: ClipboardErrorKind.deleted,
        );
      }
      final blob = await fetchBlobBytes(entry.itemId, entry: entry);
      return decryptBlob(entry: entry, blob: blob);
    });
  }
}
