import 'dart:async';
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:dio/dio.dart' show DioException, DioExceptionType;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/app_info_service.dart';
import 'package:slime_works/core/services/ime/ime_dictionary_installer.dart';
import 'package:slime_works/core/services/ime/ime_shared_bridge.dart';
import 'package:slime_works/core/services/ime/ime_shared_contract.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/node/node_transport.dart'
    show NodeAuth;
import 'package:slime_works/core/utils/instance_id.dart';
import 'package:slime_works/core/utils/logger.dart';

/// 输入法节点调用失败的原因分类。
///
/// 旧节点不支持 `ime_*`（`ime_unknown_action`）、网络不可达、授权失败必须分开，
/// 界面据此提示「升级节点」或「检查节点/网络」，绝不能静默改用其它节点或本机。
enum ImeErrorKind {
  unsupported,
  unauthorized,
  unreachable,
  invalidInput,
  invalidResponse,
  stale,
  unknown,
}

/// 输入法业务异常：只带可展示的中文原因，不含选词原文等敏感内容。
class ImeException implements Exception {
  const ImeException(this.message, {this.kind = ImeErrorKind.unknown});

  final String message;
  final ImeErrorKind kind;

  bool get unsupported => kind == ImeErrorKind.unsupported;
  bool get unreachable => kind == ImeErrorKind.unreachable;
  bool get unauthorized => kind == ImeErrorKind.unauthorized;

  @override
  String toString() => message;

  /// 把节点传输层异常归类为界面可区分的输入法错误。
  factory ImeException.from(Object error) {
    if (error is ImeException) return error;
    final kind = ImeService.classifyNodeError(error);
    final message = switch (kind) {
      ImeErrorKind.unsupported => '节点版本不支持，请升级节点',
      ImeErrorKind.unauthorized => '节点授权失败，请核对授权码',
      ImeErrorKind.unreachable => '节点不可达，请检查节点是否运行或网络连接',
      _ => ImeService.cleanErrorMessage(error),
    };
    return ImeException(message, kind: kind);
  }
}

/// 节点输入法能力状态（设置页状态灯 + 控件启用依据）。
enum ImeNodeStatus {
  unknown,
  supported,
  unsupported,
  unauthorized,
  unreachable,
}

/// 键盘皮肤枚举（仅持久化偏好；实际渲染由原生输入法壳读取共享快照）。
///
/// 与 `lib/core/services/ime/ime_shared_contract.dart` 的 `ImeSkinId` 及 PRD
/// P0 内置的两套主题一一对应：`slime_works`（SlimeWorks 协调）与
/// `black_cat_pink`（黑猫粉灰）；持久化用 [id]，不依赖 Dart 枚举名。
enum ImeKeyboardSkin {
  slimeWorks('slime_works', 'SlimeWorks 协调'),
  blackCatPink('black_cat_pink', '黑猫粉灰');

  const ImeKeyboardSkin(this.id, this.label);

  /// 写入 SharedPreferences / 共享配置的稳定标识。
  final String id;

  /// 设置页展示文案。
  final String label;

  static ImeKeyboardSkin fromStorage(String? raw) {
    for (final value in ImeKeyboardSkin.values) {
      if (value.id == raw || value.name == raw) return value;
    }
    return ImeKeyboardSkin.slimeWorks;
  }
}

/// 节点词库清单（`ime_dictionary_manifest` 返回）。
class ImeDictionaryManifest {
  const ImeDictionaryManifest({
    required this.supported,
    required this.ready,
    required this.version,
    required this.tier,
    required this.sha256,
    required this.sizeBytes,
    required this.minClientVersion,
    required this.schemas,
    required this.downloadPath,
    this.schema = '',
    this.platform = '',
  });

  final bool supported;
  final bool ready;
  final String version;
  final String tier;
  final String sha256;
  final int sizeBytes;
  final String minClientVersion;
  final List<String> schemas;
  final String downloadPath;
  final String schema;
  final String platform;

  /// 节点已发布可用词库包（未发布时节点返回 version=0.0.0、ready=false）。
  bool get hasPackage => ready && version != '0.0.0';

  factory ImeDictionaryManifest.fromJson(Map<String, dynamic> json) {
    final rawSchemas = json['schemas'];
    return ImeDictionaryManifest(
      supported: json['supported'] == true,
      ready: json['ready'] == true,
      version: (json['version'] ?? '0.0.0').toString(),
      tier: (json['tier'] ?? '').toString(),
      sha256: (json['sha256'] ?? '').toString(),
      sizeBytes: (json['size_bytes'] as num?)?.toInt() ?? 0,
      minClientVersion: (json['min_client_version'] ?? '0.0.0').toString(),
      schemas: rawSchemas is List
          ? rawSchemas.map((e) => e.toString()).toList(growable: false)
          : const <String>[],
      downloadPath: (json['download_path'] ?? '/node/ime/dict').toString(),
      schema: (json['schema'] ?? '').toString(),
      platform: (json['platform'] ?? '').toString(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'supported': supported,
    'ready': ready,
    'version': version,
    'tier': tier,
    'sha256': sha256,
    'size_bytes': sizeBytes,
    'min_client_version': minClientVersion,
    'schemas': schemas,
    'download_path': downloadPath,
    'schema': schema,
    'platform': platform,
  };
}

/// 个人词频模型中的一条词条（`ime_user_dict_manage` / `ime_sync_user_model` 共用）。
class ImeUserTerm {
  const ImeUserTerm({
    required this.keyPinyin,
    required this.text,
    required this.freq,
    required this.lastUsedAt,
    this.deleted = false,
    this.contextPrev,
    this.contextFreq,
  });

  final String keyPinyin;
  final String text;
  final int freq;

  /// 最近使用时间（Unix 秒），0 表示未知。
  final int lastUsedAt;
  final bool deleted;
  final String? contextPrev;
  final int? contextFreq;

  factory ImeUserTerm.fromJson(Map<String, dynamic> json) {
    final prev = json['context_prev']?.toString() ?? '';
    return ImeUserTerm(
      keyPinyin: (json['key_pinyin'] ?? '').toString(),
      text: (json['text'] ?? '').toString(),
      freq: (json['freq'] as num?)?.toInt() ?? 0,
      lastUsedAt: (json['last_used_at'] as num?)?.toInt() ?? 0,
      deleted: json['deleted'] == true,
      contextPrev: prev.isEmpty ? null : prev,
      contextFreq: (json['context_freq'] as num?)?.toInt(),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'key_pinyin': keyPinyin,
    'text': text,
    'freq': freq,
    'last_used_at': lastUsedAt,
    'deleted': deleted,
    if (contextPrev != null) 'context_prev': contextPrev,
    if (contextFreq != null) 'context_freq': contextFreq,
  };
}

/// 个人模型统计（词条数 / 选词事件数）。
class ImeUserModelStats {
  const ImeUserModelStats({required this.termCount, required this.eventCount});

  static const ImeUserModelStats empty = ImeUserModelStats(
    termCount: 0,
    eventCount: 0,
  );

  final int termCount;
  final int eventCount;
}

/// `ime_user_dict_manage` 的 list 响应（当前页词条 + 全量统计）。
class ImeTermPage {
  const ImeTermPage({
    required this.terms,
    required this.termCount,
    required this.eventCount,
  });

  final List<ImeUserTerm> terms;
  final int termCount;
  final int eventCount;
}

/// 统一排序权重配置（与 Rust `ime_module::ranking::RankingConfig` 字段一致）。
class ImeRankingConfig {
  const ImeRankingConfig({
    this.alpha = defaultAlpha,
    this.beta = defaultBeta,
    this.gamma = defaultGamma,
    this.halfLifeDays = defaultHalfLifeDays,
  });

  static const double defaultAlpha = 1.0;
  static const double defaultBeta = 0.6;
  static const double defaultGamma = 0.25;
  static const double defaultHalfLifeDays = 30.0;

  /// 设置页范围校验：权重 0–10，半衰期 1–365 天（Rust 侧只要求有限且半衰期 > 0）。
  static const double minWeight = 0.0;
  static const double maxWeight = 10.0;
  static const double minHalfLifeDays = 1.0;
  static const double maxHalfLifeDays = 365.0;

  static const ImeRankingConfig defaults = ImeRankingConfig();

  final double alpha;
  final double beta;
  final double gamma;
  final double halfLifeDays;

  factory ImeRankingConfig.fromJson(Map<String, dynamic> json) {
    double read(String key, double fallback) {
      final raw = json[key];
      if (raw is num && raw.isFinite) return raw.toDouble();
      if (raw is String) {
        final parsed = double.tryParse(raw);
        if (parsed != null && parsed.isFinite) return parsed;
      }
      return fallback;
    }

    return ImeRankingConfig(
      alpha: read('alpha', defaultAlpha),
      beta: read('beta', defaultBeta),
      gamma: read('gamma', defaultGamma),
      halfLifeDays: read('half_life_days', defaultHalfLifeDays),
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'alpha': alpha,
    'beta': beta,
    'gamma': gamma,
    'half_life_days': halfLifeDays,
  };

  /// 校验参数合法性：合法返回 null，否则返回可直接展示的中文错误。
  String? validate() {
    String? checkWeight(String name, double value) {
      if (!value.isFinite) return '$name 必须是有效数字';
      if (value < minWeight || value > maxWeight) {
        return '$name 需在 0–${maxWeight.toStringAsFixed(0)} 之间';
      }
      return null;
    }

    final weightError =
        checkWeight('α', alpha) ??
        checkWeight('β', beta) ??
        checkWeight('γ', gamma);
    if (weightError != null) return weightError;
    if (!halfLifeDays.isFinite) return '半衰期必须是有效数字';
    if (halfLifeDays < minHalfLifeDays || halfLifeDays > maxHalfLifeDays) {
      return '半衰期需在 ${minHalfLifeDays.toStringAsFixed(0)}–'
          '${maxHalfLifeDays.toStringAsFixed(0)} 天之间';
    }
    return null;
  }

  ImeRankingConfig copyWith({
    double? alpha,
    double? beta,
    double? gamma,
    double? halfLifeDays,
  }) {
    return ImeRankingConfig(
      alpha: alpha ?? this.alpha,
      beta: beta ?? this.beta,
      gamma: gamma ?? this.gamma,
      halfLifeDays: halfLifeDays ?? this.halfLifeDays,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is ImeRankingConfig &&
      other.alpha == alpha &&
      other.beta == beta &&
      other.gamma == gamma &&
      other.halfLifeDays == halfLifeDays;

  @override
  int get hashCode => Object.hash(alpha, beta, gamma, halfLifeDays);
}

/// 手动增量同步 `ime_sync_user_model` 的结果摘要（按节点范围持久化）。
class ImeSyncResult {
  const ImeSyncResult({
    required this.pages,
    required this.pulledCount,
    required this.deletedCount,
    required this.cursor,
    required this.fromCursor,
    required this.hasMore,
    required this.syncedAt,
  });

  final int pages;
  final int pulledCount;
  final int deletedCount;
  final int cursor;
  final int fromCursor;
  final bool hasMore;

  /// 同步完成时间（Unix 秒）。
  final int syncedAt;

  factory ImeSyncResult.fromJson(Map<String, dynamic> json) {
    return ImeSyncResult(
      pages: (json['pages'] as num?)?.toInt() ?? 0,
      pulledCount: (json['pulled_count'] as num?)?.toInt() ?? 0,
      deletedCount: (json['deleted_count'] as num?)?.toInt() ?? 0,
      cursor: (json['cursor'] as num?)?.toInt() ?? 0,
      fromCursor: (json['from_cursor'] as num?)?.toInt() ?? 0,
      hasMore: json['has_more'] == true,
      syncedAt: (json['synced_at'] as num?)?.toInt() ?? 0,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'pages': pages,
    'pulled_count': pulledCount,
    'deleted_count': deletedCount,
    'cursor': cursor,
    'from_cursor': fromCursor,
    'has_more': hasMore,
    'synced_at': syncedAt,
  };
}

/// 输入法设置与个人模型管理服务（GetIt 单例）。
///
/// 数据全部走当前节点（本机回环或全局远程节点）的 `ime_*` action：
/// 远程模式下只调用当前远程节点，远程不可用时给出明确错误状态，**不会回退到本机**。
/// 本地偏好（节点在线联想开关、皮肤、吉祥物开关）保存在 SharedPreferences。
class ImeService extends GetxService {
  ImeService(
    this._nodes, {
    ImeSharedBridge? sharedBridge,
    ImeDictionaryInstaller? dictionaryInstaller,
  }) : _sharedBridge = sharedBridge ?? ImeSharedBridge(),
       _installer = dictionaryInstaller;

  final NodeSettingsService _nodes;
  final ImeSharedBridge _sharedBridge;
  ImeDictionaryInstaller? _installer;
  final Loggers _logger = Loggers(name: '输入法服务');

  static const String prefsNodePredictEnabled = 'ime_node_predict_enabled';
  static const String prefsSkin = 'ime_skin';
  static const String prefsMascotEnabled = 'ime_mascot_enabled';
  static const String syncCursorPrefix = 'ime_sync_cursor_';
  static const String syncSummaryPrefix = 'ime_sync_summary_';

  /// 默认输入方案（P0 仅简体全拼 `luna_pinyin`）。
  static const String defaultPinyinSchema = 'luna_pinyin';
  static const int syncPageLimit = 200;
  static const int maxSyncPages = 50;

  /// 节点输入法能力状态（unknown / supported / unsupported / unauthorized / unreachable）。
  final Rx<ImeNodeStatus> nodeStatus = ImeNodeStatus.unknown.obs;

  /// 最近一次成功拉取到的词库清单；节点不可用或旧节点时为 null。
  final Rxn<ImeDictionaryManifest> manifest = Rxn<ImeDictionaryManifest>();

  /// 明确的状态文案（旧节点升级提示 / 不可达 / 授权失败）；正常时为 null。
  final Rxn<String> nodeError = Rxn<String>();

  final RxBool loadingManifest = false.obs;
  final RxBool syncing = false.obs;

  /// 词库包下载/校验/安装状态。
  final RxBool dictionarySyncing = false.obs;
  final RxDouble dictionaryProgress = 0.0.obs;
  final Rxn<ImeInstalledDictionary> installedDictionary =
      Rxn<ImeInstalledDictionary>();
  final Rxn<String> dictionaryError = Rxn<String>();

  /// 最近一次共享配置快照是否成功写入原生共享容器。
  final RxBool sharedSnapshotSynced = false.obs;

  /// 节点在线联想开关（默认开启，本地偏好）。
  final RxBool nodePredictEnabled = true.obs;

  /// 键盘皮肤（默认 SlimeWorks 协调）。
  final Rx<ImeKeyboardSkin> skin = ImeKeyboardSkin.slimeWorks.obs;

  /// 吉祥物互动开关（默认开启）。
  final RxBool mascotEnabled = true.obs;

  SharedPreferences? _prefs;
  String? _deviceId;
  bool _initialized = false;
  String? _manifestScope;

  bool get isInitialized => _initialized;

  Future<SharedPreferences> get _preferences async =>
      _prefs ??= await SharedPreferences.getInstance();

  /// 读取本地偏好（幂等）。不发起任何节点请求。
  Future<void> init() async {
    if (_initialized) return;
    _prefs = await SharedPreferences.getInstance();
    nodePredictEnabled.value = _prefs?.getBool(prefsNodePredictEnabled) ?? true;
    skin.value = ImeKeyboardSkin.fromStorage(_prefs?.getString(prefsSkin));
    mascotEnabled.value = _prefs?.getBool(prefsMascotEnabled) ?? true;
    _initialized = true;
    // 本地词库指针恢复不阻塞设置页初始化（测试/无 path_provider 环境会静默跳过）。
    unawaited(restoreInstalledDictionary());
  }

  // ── 本地偏好 ──

  Future<void> setNodePredictEnabled(bool value) async {
    nodePredictEnabled.value = value;
    final prefs = await _preferences;
    await prefs.setBool(prefsNodePredictEnabled, value);
    unawaited(refreshSharedSnapshot());
  }

  Future<void> setSkin(ImeKeyboardSkin value) async {
    skin.value = value;
    final prefs = await _preferences;
    await prefs.setString(prefsSkin, value.id);
    unawaited(refreshSharedSnapshot());
  }

  Future<void> setMascotEnabled(bool value) async {
    mascotEnabled.value = value;
    final prefs = await _preferences;
    await prefs.setBool(prefsMascotEnabled, value);
    unawaited(refreshSharedSnapshot());
  }

  // ── 节点范围与设备标识 ──

  /// 当前节点作用域：本机或具体远程节点 ID，用于隔离同步游标与摘要。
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

  /// 当前设备 ID（用于 `ime_sync_user_model` 的 device_id）。
  Future<String> currentDeviceId() async {
    final cached = _deviceId;
    if (cached != null) return cached;
    final id = await InstanceId.ensure(await _preferences);
    _deviceId = id;
    return id;
  }

  /// 清除已缓存的节点能力状态（切换节点或手动重试前调用）。
  void resetNodeState() {
    manifest.value = null;
    nodeStatus.value = ImeNodeStatus.unknown;
    nodeError.value = null;
    _manifestScope = null;
  }

  /// 调用当前节点的 `ime_*` action 并解出 `data`。
  ///
  /// 远程模式只使用 `activeNodeId` 对应的远程节点；本机模式只走本机回环。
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
          throw const ImeException('未选择远程节点', kind: ImeErrorKind.unreachable);
        }
        body = await _nodes.callNodeAction(
          nodeId: nodeId,
          action: action,
          params: params,
          silent: silent,
        );
      } else {
        // 本机回环失败时不要在节点日志/熔断状态里反复报错，由界面显示明确状态。
        body = await _nodes.callLocalNodeAction(
          action: action,
          params: params,
          silent: true,
        );
      }
      if (scope != currentScopeKey) {
        throw const ImeException('节点已切换，已丢弃过期响应', kind: ImeErrorKind.stale);
      }
      final raw = body['data'];
      if (raw is Map) {
        return raw.map((key, value) => MapEntry(key.toString(), value));
      }
      return body;
    } on ImeException {
      rethrow;
    } catch (error) {
      throw ImeException.from(error);
    }
  }

  // ── 能力探测与词库清单 ──

  /// 拉取节点词库清单并更新 [nodeStatus]。
  ///
  /// 旧节点返回 `ime_unknown_action` → [ImeNodeStatus.unsupported]；
  /// 网络/超时/熔断 → [ImeNodeStatus.unreachable]；401 → [ImeNodeStatus.unauthorized]；
  /// 正常返回 → [ImeNodeStatus.supported]（`ready=false` 表示节点尚未发布词库）。
  Future<ImeDictionaryManifest> fetchManifest({
    String schema = defaultPinyinSchema,
    String? tier,
    String? platform,
    String? arch,
  }) async {
    final scope = currentScopeKey;
    if (_manifestScope != scope) {
      manifest.value = null;
      nodeStatus.value = ImeNodeStatus.unknown;
      nodeError.value = null;
      _manifestScope = scope;
    }
    loadingManifest.value = true;
    try {
      final params = <String, dynamic>{
        'platform': platform ?? platformName(),
        'arch': arch ?? archName(),
        'schema': schema,
        'client_version': AppInfoService.version,
        'tier': ?(tier != null && tier.isNotEmpty ? tier : null),
      };
      final data = await _call(
        NodeActions.imeDictionaryManifest,
        params,
        silent: true,
      );
      final parsed = ImeDictionaryManifest.fromJson(data);
      if (scope == currentScopeKey) {
        manifest.value = parsed;
        nodeStatus.value = ImeNodeStatus.supported;
        nodeError.value = null;
      }
      return parsed;
    } on ImeException catch (error) {
      if (scope == currentScopeKey) {
        manifest.value = null;
        nodeStatus.value = switch (error.kind) {
          ImeErrorKind.unsupported => ImeNodeStatus.unsupported,
          ImeErrorKind.unauthorized => ImeNodeStatus.unauthorized,
          ImeErrorKind.unreachable => ImeNodeStatus.unreachable,
          _ => ImeNodeStatus.unreachable,
        };
        nodeError.value = error.kind == ImeErrorKind.unsupported
            ? '节点版本不支持，请升级节点'
            : error.message;
      }
      _logger.info('输入法词库清单拉取失败: ${error.kind.name}');
      rethrow;
    } finally {
      loadingManifest.value = false;
    }
  }

  // ── 词库包下载、校验与共享快照 ──

  /// 读取当前节点词库包使用的 baseUrl 与授权码明文（只用于请求头/密钥派生，禁止写日志）。
  ({String baseUrl, String authCode}) _currentNodeDownloadEndpoint() {
    if (_nodes.isRemoteMode) {
      final nodeId = _nodes.resolveNodeSelection('');
      final node = _nodes.getNodeById(nodeId);
      return (
        baseUrl: _nodes.getNodeEffectiveBaseUrl(nodeId),
        authCode: node?.authCode.trim() ?? '',
      );
    }
    return (
      baseUrl: 'http://127.0.0.1:${_nodes.localNodeEffectivePort}',
      authCode: _nodes.localNodeAuthCode.value.trim(),
    );
  }

  Future<Directory> _dictionaryRoot() async {
    final shared = await _sharedBridge.sharedContainer();
    if (shared != null) return shared;
    // 无 App Group（例如非沙盒桌面/测试环境）回退到应用支持目录下的独立子目录。
    final support = await getApplicationSupportDirectory();
    return Directory(p.join(support.path, 'ime_shared'));
  }

  ImeDictionaryInstaller _ensureInstaller() {
    return _installer ??= ImeDictionaryInstaller(
      rootProvider: _dictionaryRoot,
      downloader: DioImeDictionaryDownloader(_nodes),
    );
  }

  /// 下载并安装与当前节点/平台匹配的词库包（SHA-256 不匹配时保留旧词库）。
  Future<ImeInstalledDictionary> syncDictionary({String? tier}) {
    return _guardDictionary(() async {
      final scope = currentScopeKey;
      final manifestValue = await fetchManifest(tier: tier);
      if (nodeStatus.value != ImeNodeStatus.supported) {
        throw ImeException(
          nodeError.value ?? '节点版本不支持，请升级节点',
          kind: nodeStatus.value == ImeNodeStatus.unsupported
              ? ImeErrorKind.unsupported
              : ImeErrorKind.unreachable,
        );
      }
      if (!manifestValue.hasPackage) {
        throw const ImeException(
          '节点尚未发布词库包，请先发布后重试',
          kind: ImeErrorKind.invalidResponse,
        );
      }
      if (!isClientVersionSupported(
        clientVersion: AppInfoService.version,
        minVersion: manifestValue.minClientVersion,
      )) {
        throw ImeException(
          '节点词库要求客户端版本 ≥ ${manifestValue.minClientVersion}，请升级应用后重试',
          kind: ImeErrorKind.invalidResponse,
        );
      }
      final tierValue = manifestValue.tier.trim().isEmpty
          ? (manifestValue.platform == 'ios' ? 'lite' : 'full')
          : manifestValue.tier.trim();
      final endpoint = _currentNodeDownloadEndpoint();
      if (endpoint.baseUrl.isEmpty) {
        throw const ImeException(
          '节点地址为空，无法下载词库',
          kind: ImeErrorKind.unreachable,
        );
      }
      final Uri uri;
      try {
        uri = buildImeDictionaryUri(
          baseUrl: endpoint.baseUrl,
          downloadPath: manifestValue.downloadPath,
          tier: tierValue,
          version: manifestValue.version,
        );
      } catch (error) {
        throw ImeException(
          error is ImeDictionaryInstallException ? error.message : '词库下载地址无效',
          kind: ImeErrorKind.invalidResponse,
        );
      }
      final headers = <String, String>{};
      if (endpoint.authCode.isNotEmpty) {
        headers[NodeAuth.headerName] = NodeAuth.digest(endpoint.authCode);
      }
      final installer = _ensureInstaller();
      final installed = await installer.install(
        version: manifestValue.version,
        tier: tierValue,
        expectedSha256: manifestValue.sha256,
        expectedSizeBytes: manifestValue.sizeBytes,
        downloadUri: uri,
        headers: headers,
        onProgress: (value) => dictionaryProgress.value = value,
      );
      if (scope != currentScopeKey) {
        throw const ImeException(
          '节点已切换，词库安装结果未写入共享配置',
          kind: ImeErrorKind.stale,
        );
      }
      installedDictionary.value = installed;
      dictionaryError.value = null;
      await refreshSharedSnapshot();
      return installed;
    });
  }

  /// 回滚到上一版已安装词库，并刷新共享配置。
  Future<ImeInstalledDictionary?> rollbackDictionary({String? tier}) async {
    final current = installedDictionary.value;
    final targetTier =
        tier ?? current?.tier ?? (Platform.isIOS ? 'lite' : 'full');
    final installer = _ensureInstaller();
    final restored = await installer.rollback(targetTier);
    if (restored != null) {
      installedDictionary.value = restored;
      dictionaryError.value = null;
      await refreshSharedSnapshot();
    }
    return restored;
  }

  Future<T> _guardDictionary<T>(Future<T> Function() action) async {
    dictionarySyncing.value = true;
    dictionaryProgress.value = 0.0;
    dictionaryError.value = null;
    try {
      return await action();
    } on ImeException catch (error) {
      dictionaryError.value = error.message;
      rethrow;
    } on ImeDictionaryInstallException catch (error) {
      final kind = switch (error.kind) {
        ImeDictionaryInstallErrorKind.invalidManifest ||
        ImeDictionaryInstallErrorKind.checksumMismatch =>
          ImeErrorKind.invalidResponse,
        ImeDictionaryInstallErrorKind.downloadFailed =>
          ImeErrorKind.unreachable,
        ImeDictionaryInstallErrorKind.tooLarge ||
        ImeDictionaryInstallErrorKind.io => ImeErrorKind.invalidInput,
      };
      dictionaryError.value = error.message;
      throw ImeException(error.message, kind: kind);
    } catch (error) {
      final wrapped = ImeException.from(error);
      dictionaryError.value = wrapped.message;
      throw wrapped;
    } finally {
      dictionarySyncing.value = false;
    }
  }

  /// 组装当前非敏感共享配置（不包含授权码、密钥、输入内容或词频明细）。
  ImeSharedConfig buildSharedConfig() {
    final remote = _nodes.isRemoteMode;
    final nodeId = remote
        ? (_nodes.resolveNodeSelection('').isEmpty
              ? 'remote:unknown'
              : _nodes.resolveNodeSelection(''))
        : ImeSharedConfig.localNodeId;
    final endpoint = remote && nodeId != 'remote:unknown'
        ? _nodes.getNodeEffectiveBaseUrl(nodeId)
        : '';
    final prefs = _prefs;
    final installed = installedDictionary.value;
    final currentManifest = manifest.value;
    final skinId = skin.value.id == 'black_cat_pink'
        ? ImeSkinId.blackCatPink
        : ImeSkinId.slimeWorks;
    return ImeSharedConfig(
      nodeMode: remote ? ImeNodeMode.remote : ImeNodeMode.local,
      nodeId: nodeId,
      nodeEndpoint: endpoint,
      nodePredictEnabled: nodePredictEnabled.value,
      predictTimeoutMs: ImeSharedConfigContract.defaultPredictTimeoutMs,
      skinId: skinId,
      mascotEnabled: mascotEnabled.value,
      reduceMotion: prefs?.getBool('ime_reduce_motion') ?? false,
      dictVersion: installed?.version ?? '0.0.0',
      dictTier:
          installed?.tier ??
          currentManifest?.tier ??
          (Platform.isIOS ? 'lite' : 'full'),
      dictSha256: installed?.sha256 ?? '',
      dictInstalledAtMs: installed?.installedAtMs ?? 0,
      clipboardEnabled: prefs?.getBool('clipboard_enabled') ?? false,
      clipboardRealtime: prefs?.getBool('clipboard_realtime_enabled') ?? false,
      clipboardPollMs: ImeSharedConfigContract.defaultClipboardPollMs,
      clipboardMaxItems: (prefs?.getInt('clipboard_max_items') ?? 100).clamp(
        1,
        5000,
      ),
      clipboardRetentionDays: (prefs?.getInt('clipboard_retention_days') ?? 7)
          .clamp(1, 365),
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  /// 把当前配置写入共享容器（输入法进程读取）；原生桥不可用时静默记为未同步。
  Future<bool> refreshSharedSnapshot() async {
    final config = buildSharedConfig();
    final path = await _sharedBridge.write(config);
    sharedSnapshotSynced.value = path != null;
    return path != null;
  }

  /// 从本机安装状态与已写入的共享配置恢复（启动时调用，不发起网络请求）。
  Future<void> restoreInstalledDictionary() async {
    try {
      final installer = _ensureInstaller();
      final tier = Platform.isIOS ? 'lite' : 'full';
      var current = await installer.readCurrent(tier);
      if (current == null && tier == 'full') {
        current = await installer.readCurrent('lite');
      }
      if (current != null) installedDictionary.value = current;
    } catch (_) {
      // 本地指针损坏不应阻塞启动，安装/回滚会重新建立。
    }
  }

  // ── 个人词频模型管理（全部走当前节点，不在本地伪造结果）──

  /// 查看个人模型统计（词条数 / 选词事件数）。
  Future<ImeUserModelStats> fetchStats() async {
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'stats',
    });
    return ImeUserModelStats(
      termCount: (data['term_count'] as num?)?.toInt() ?? 0,
      eventCount: (data['event_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// 分页加载个人词条（按频次降序）。
  Future<ImeTermPage> listTerms({int limit = 50, int offset = 0}) async {
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'list',
      'limit': limit,
      'offset': offset,
    });
    final rawTerms = data['terms'];
    final terms = <ImeUserTerm>[];
    if (rawTerms is List) {
      for (final raw in rawTerms) {
        if (raw is Map) {
          terms.add(
            ImeUserTerm.fromJson(
              raw.map((key, value) => MapEntry(key.toString(), value)),
            ),
          );
        }
      }
    }
    return ImeTermPage(
      terms: terms,
      termCount: (data['term_count'] as num?)?.toInt() ?? terms.length,
      eventCount: (data['event_count'] as num?)?.toInt() ?? 0,
    );
  }

  /// 删除一条个人词条（节点写墓碑并推进同步游标）。
  Future<bool> deleteTerm({
    required String keyPinyin,
    required String text,
  }) async {
    if (keyPinyin.trim().isEmpty || text.trim().isEmpty) {
      throw const ImeException(
        '删除词条需要拼音与词条文本',
        kind: ImeErrorKind.invalidInput,
      );
    }
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'delete',
      'key_pinyin': keyPinyin,
      'text': text,
    });
    return data['deleted'] == true;
  }

  /// 置顶一条个人词条（提升词频；不传 freq 时由节点决定提升幅度）。
  Future<int> pinTerm({
    required String keyPinyin,
    required String text,
    int? freq,
  }) async {
    if (keyPinyin.trim().isEmpty || text.trim().isEmpty) {
      throw const ImeException(
        '置顶词条需要拼音与词条文本',
        kind: ImeErrorKind.invalidInput,
      );
    }
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'pin',
      'key_pinyin': keyPinyin,
      'text': text,
      'freq': ?freq,
    });
    return (data['freq'] as num?)?.toInt() ?? 0;
  }

  /// 清空个人模型词频（节点返回清除的词条数）。
  Future<int> clearUserTerms() async {
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'clear',
    });
    return (data['cleared'] as num?)?.toInt() ?? 0;
  }

  /// 读取节点排序权重配置。
  Future<ImeRankingConfig> fetchRankingConfig() async {
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'ranking_get',
    });
    final raw = data['config'];
    if (raw is Map) {
      return ImeRankingConfig.fromJson(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    throw const ImeException(
      '节点返回的排序配置格式无效',
      kind: ImeErrorKind.invalidResponse,
    );
  }

  /// 保存排序权重配置；保存前做范围校验，非法参数不会发往节点。
  Future<ImeRankingConfig> saveRankingConfig(ImeRankingConfig config) async {
    final error = config.validate();
    if (error != null) {
      throw ImeException(error, kind: ImeErrorKind.invalidInput);
    }
    final data = await _call(NodeActions.imeUserDictManage, <String, dynamic>{
      'op': 'ranking_set',
      'config': config.toJson(),
    });
    final raw = data['config'];
    if (raw is Map) {
      return ImeRankingConfig.fromJson(
        raw.map((key, value) => MapEntry(key.toString(), value)),
      );
    }
    return config;
  }

  /// 恢复默认排序参数（alpha=1.0, beta=0.6, gamma=0.25, half_life_days=30）。
  Future<ImeRankingConfig> resetRankingConfig() =>
      saveRankingConfig(ImeRankingConfig.defaults);

  // ── 手动同步个人模型 ──

  int _readCursor(SharedPreferences prefs, String scope) =>
      prefs.getInt('$syncCursorPrefix$scope') ?? 0;

  /// 当前节点作用域已同步到的游标。
  Future<int> syncCursor() async {
    final prefs = await _preferences;
    return _readCursor(prefs, currentScopeKey);
  }

  /// 当前节点作用域最近一次手动同步摘要。
  Future<ImeSyncResult?> lastSyncSummary() async {
    final prefs = await _preferences;
    final raw = prefs.getString('$syncSummaryPrefix$currentScopeKey');
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return ImeSyncResult.fromJson(
          decoded.map((key, value) => MapEntry(key.toString(), value)),
        );
      }
    } catch (_) {
      // 摘要损坏时按“从未同步”展示，不影响重新同步。
    }
    return null;
  }

  /// 触发一次手动同步：从当前节点作用域游标开始循环 `ime_sync_user_model`，
  /// 消费每页游标直到 `has_more=false`（最多 [maxSyncPages] 页防止死循环），
  /// 并把新游标与结果摘要保存到 SharedPreferences。
  Future<ImeSyncResult> syncUserModel() async {
    await init();
    if (syncing.value) {
      throw const ImeException('正在同步个人模型，请稍候');
    }
    syncing.value = true;
    final scope = currentScopeKey;
    try {
      final prefs = await _preferences;
      final fromCursor = _readCursor(prefs, scope);
      var cursor = fromCursor;
      var pulled = 0;
      var deleted = 0;
      var pages = 0;
      var hasMore = false;
      final deviceId = await currentDeviceId();
      do {
        final data = await _call(
          NodeActions.imeSyncUserModel,
          <String, dynamic>{
            'since_cursor': cursor,
            'device_id': deviceId,
            'limit': syncPageLimit,
          },
        );
        final rawEntries = data['entries'];
        final entries = rawEntries is List ? rawEntries : const <dynamic>[];
        pulled += entries.length;
        for (final raw in entries) {
          if (raw is Map && raw['deleted'] == true) deleted++;
        }
        final nextCursor = (data['cursor'] as num?)?.toInt();
        cursor = nextCursor != null && nextCursor >= cursor
            ? nextCursor
            : cursor;
        hasMore = data['has_more'] == true;
        pages++;
        if (hasMore && pages >= maxSyncPages) break;
      } while (hasMore);

      final result = ImeSyncResult(
        pages: pages,
        pulledCount: pulled,
        deletedCount: deleted,
        cursor: cursor,
        fromCursor: fromCursor,
        hasMore: hasMore,
        syncedAt: DateTime.now().millisecondsSinceEpoch ~/ 1000,
      );
      if (scope == currentScopeKey) {
        await prefs.setInt('$syncCursorPrefix$scope', cursor);
        await prefs.setString(
          '$syncSummaryPrefix$scope',
          jsonEncode(result.toJson()),
        );
      }
      return result;
    } on ImeException {
      rethrow;
    } catch (error) {
      throw ImeException.from(error);
    } finally {
      syncing.value = false;
    }
  }

  // ── 错误分类与平台信息 ──

  /// 当前平台名（传给 `ime_dictionary_manifest` 的 platform）。
  static String platformName() {
    if (Platform.isMacOS) return 'macos';
    if (Platform.isWindows) return 'windows';
    if (Platform.isIOS) return 'ios';
    if (Platform.isLinux) return 'linux';
    if (Platform.isAndroid) return 'android';
    return Platform.operatingSystem;
  }

  /// 当前 CPU 架构标识（传给 `ime_dictionary_manifest` 的 arch）。
  static String archName() {
    // 形如 macos_arm64 / windows_x64 / ios_arm64，取后缀作为节点侧 arch 口径。
    final abi = Abi.current().toString();
    final index = abi.indexOf('_');
    return index >= 0 && index + 1 < abi.length
        ? abi.substring(index + 1)
        : abi;
  }

  /// 去掉 `Exception: ` 前缀，拿到节点返回的原始错误文案。
  static String cleanErrorMessage(Object error) {
    final raw = error.toString().trim();
    const prefix = 'Exception: ';
    return raw.startsWith(prefix) ? raw.substring(prefix.length).trim() : raw;
  }

  /// 把任意节点调用异常分类为 [ImeErrorKind]。
  static ImeErrorKind classifyNodeError(Object error) {
    if (error is ImeException) return error.kind;
    final raw = cleanErrorMessage(error);
    final lower = raw.toLowerCase();
    if (lower.contains('ime_unknown_action') ||
        lower.contains('clipboard_unknown_action') ||
        lower.contains('unknown_action') ||
        lower.contains('unknown action') ||
        lower.contains('not implemented') ||
        raw.contains('不支持') ||
        raw.contains('尚未接入')) {
      return ImeErrorKind.unsupported;
    }
    if (error is DioException) {
      final status = error.response?.statusCode;
      if (status == 401 || status == 403) return ImeErrorKind.unauthorized;
      if (error.type == DioExceptionType.connectionTimeout ||
          error.type == DioExceptionType.sendTimeout ||
          error.type == DioExceptionType.receiveTimeout ||
          error.type == DioExceptionType.connectionError) {
        return ImeErrorKind.unreachable;
      }
    }
    if (error is SocketException ||
        error is TimeoutException ||
        error is HttpException ||
        error is HandshakeException) {
      return ImeErrorKind.unreachable;
    }
    if (raw.contains('节点已熔断') || raw.contains('节点不存在')) {
      return ImeErrorKind.unreachable;
    }
    if (raw.contains('授权码')) return ImeErrorKind.unauthorized;
    if (lower.contains('connection refused') ||
        lower.contains('connection closed') ||
        lower.contains('failed host lookup') ||
        lower.contains('socketexception') ||
        lower.contains('timed out') ||
        lower.contains('timeout') ||
        lower.contains('network is unreachable')) {
      return ImeErrorKind.unreachable;
    }
    return ImeErrorKind.unknown;
  }
}
