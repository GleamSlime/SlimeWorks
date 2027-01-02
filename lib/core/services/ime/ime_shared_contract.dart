import 'dart:convert';

/// 输入法共享配置契约（版本化 JSON，主应用写入、输入法进程只读）。
///
/// 复用系统小组件的 App Group（`WidgetBridgeContract.appGroup`），不另起 App Group 名；
/// 文件只保存**非敏感**运行配置：节点标识/地址、开关、主题、词库版本与剪切板开关。
/// 授权码明文、剪切板解密密钥、输入内容与词频明细绝不写入共享文件：
/// 授权只保存 Keychain 引用名（`auth_ref`），由输入法进程通过共享 Keychain 组自行读取。
class ImeSharedConfigContract {
  const ImeSharedConfigContract._();

  /// 当前共享配置 schema 版本；不兼容变更必须递增并保留旧版解码或明确提示更新。
  static const int schemaVersion = 1;

  /// App Group 内共享配置文件名（与 widget_snapshots.json 同级）。
  static const String fileName = 'ime_config.json';

  /// Keychain 中节点授权码的引用名规则；共享配置只存这个名字，不存摘要或明文。
  static const String authRefPrefix = 'ime_node_auth_';

  /// 联想请求默认硬超时（PRD：150–200ms）。
  static const int defaultPredictTimeoutMs = 160;
  static const int minPredictTimeoutMs = 80;
  static const int maxPredictTimeoutMs = 500;

  /// 实时剪切板短轮询默认间隔（PRD：1–2 秒）。
  static const int defaultClipboardPollMs = 1500;
  static const int minClipboardPollMs = 500;
  static const int maxClipboardPollMs = 5000;

  /// 长句纠错（本地 Ollama / 兼容云拼音网关）超时与默认模型。
  static const int defaultLlmTimeoutMs = 3000;
  static const int minLlmTimeoutMs = 500;
  static const int maxLlmTimeoutMs = 10000;
  static const String defaultLlmModel = 'qwen2.5:7b';

  /// 按节点 ID 生成授权码的 Keychain 引用名，保证切换节点后引用互不覆盖。
  static String authRefForNode(String nodeId) => '$authRefPrefix$nodeId';
}

/// 输入法运行模式：本机内置节点或远程节点。
enum ImeNodeMode {
  local,
  remote;

  static ImeNodeMode parse(Object? raw) {
    return raw == 'remote' ? ImeNodeMode.remote : ImeNodeMode.local;
  }
}

/// 输入法皮肤标识；具体 Token 由独立皮肤 JSON 文件定义，这里只保存选择。
enum ImeSkinId {
  slimeWorks('slime_works'),
  blackCatPink('black_cat_pink');

  const ImeSkinId(this.id);
  final String id;

  static ImeSkinId parse(Object? raw) {
    for (final value in ImeSkinId.values) {
      if (value.id == raw) return value;
    }
    return ImeSkinId.slimeWorks;
  }
}

/// 输入法共享配置（非敏感字段）。
class ImeSharedConfig {
  const ImeSharedConfig({
    required this.nodeMode,
    required this.nodeId,
    required this.nodeEndpoint,
    required this.nodePredictEnabled,
    required this.predictTimeoutMs,
    required this.skinId,
    required this.mascotEnabled,
    required this.reduceMotion,
    required this.dictVersion,
    required this.dictTier,
    required this.dictSha256,
    required this.dictInstalledAtMs,
    required this.clipboardEnabled,
    required this.clipboardRealtime,
    required this.clipboardPollMs,
    required this.clipboardMaxItems,
    required this.clipboardRetentionDays,
    required this.updatedAtMs,
    this.llmCorrectEnabled = false,
    this.llmEndpoint = '',
    this.llmModel = ImeSharedConfigContract.defaultLlmModel,
    this.llmTimeoutMs = ImeSharedConfigContract.defaultLlmTimeoutMs,
  });

  final ImeNodeMode nodeMode;

  /// 当前节点 ID；本机模式约定为 [localNodeId]。
  final String nodeId;

  /// 远程节点基址（仅远程模式有值；本机模式为空串，由输入法连接本地回环端口）。
  final String nodeEndpoint;

  final bool nodePredictEnabled;
  final int predictTimeoutMs;
  final ImeSkinId skinId;
  final bool mascotEnabled;
  final bool reduceMotion;

  final String dictVersion;
  final String dictTier;
  final String dictSha256;
  final int dictInstalledAtMs;

  final bool clipboardEnabled;
  final bool clipboardRealtime;
  final int clipboardPollMs;
  final int clipboardMaxItems;
  final int clipboardRetentionDays;

  final int updatedAtMs;

  /// 长句纠错（P1）：开启后输入法在本地组词候选之外，向 Ollama `/api/generate`
  /// 或兼容云拼音网关请求整句纠正；未配置 endpoint / 未开完全访问时自动跳过。
  final bool llmCorrectEnabled;
  final String llmEndpoint;
  final String llmModel;
  final int llmTimeoutMs;

  /// 本机模式固定使用的节点标识。
  static const String localNodeId = 'local';

  /// 授权码在共享 Keychain 中的引用名（不包含授权码本身）。
  String get authRef => ImeSharedConfigContract.authRefForNode(nodeId);

  /// 默认配置：已连接节点前由输入法使用内置最小词库离线工作。
  factory ImeSharedConfig.defaults({int nowMs = 0}) => ImeSharedConfig(
    nodeMode: ImeNodeMode.local,
    nodeId: localNodeId,
    nodeEndpoint: '',
    nodePredictEnabled: true,
    predictTimeoutMs: ImeSharedConfigContract.defaultPredictTimeoutMs,
    skinId: ImeSkinId.slimeWorks,
    mascotEnabled: true,
    reduceMotion: false,
    dictVersion: '0.0.0',
    dictTier: 'full',
    dictSha256: '',
    dictInstalledAtMs: 0,
    clipboardEnabled: false,
    clipboardRealtime: false,
    clipboardPollMs: ImeSharedConfigContract.defaultClipboardPollMs,
    clipboardMaxItems: 100,
    clipboardRetentionDays: 7,
    updatedAtMs: nowMs,
    llmCorrectEnabled: false,
    llmEndpoint: '',
    llmModel: ImeSharedConfigContract.defaultLlmModel,
    llmTimeoutMs: ImeSharedConfigContract.defaultLlmTimeoutMs,
  );

  /// 切换节点后旧词库/个人权重不得带入新节点：按节点 ID 判断是否需要重载。
  bool needsNodeReloadComparedTo(ImeSharedConfig previous) =>
      previous.nodeId != nodeId || previous.nodeMode != nodeMode;

  ImeSharedConfig copyWith({
    ImeNodeMode? nodeMode,
    String? nodeId,
    String? nodeEndpoint,
    bool? nodePredictEnabled,
    int? predictTimeoutMs,
    ImeSkinId? skinId,
    bool? mascotEnabled,
    bool? reduceMotion,
    String? dictVersion,
    String? dictTier,
    String? dictSha256,
    int? dictInstalledAtMs,
    bool? clipboardEnabled,
    bool? clipboardRealtime,
    int? clipboardPollMs,
    int? clipboardMaxItems,
    int? clipboardRetentionDays,
    int? updatedAtMs,
    bool? llmCorrectEnabled,
    String? llmEndpoint,
    String? llmModel,
    int? llmTimeoutMs,
  }) {
    return ImeSharedConfig(
      nodeMode: nodeMode ?? this.nodeMode,
      nodeId: nodeId ?? this.nodeId,
      nodeEndpoint: nodeEndpoint ?? this.nodeEndpoint,
      nodePredictEnabled: nodePredictEnabled ?? this.nodePredictEnabled,
      predictTimeoutMs: predictTimeoutMs ?? this.predictTimeoutMs,
      skinId: skinId ?? this.skinId,
      mascotEnabled: mascotEnabled ?? this.mascotEnabled,
      reduceMotion: reduceMotion ?? this.reduceMotion,
      dictVersion: dictVersion ?? this.dictVersion,
      dictTier: dictTier ?? this.dictTier,
      dictSha256: dictSha256 ?? this.dictSha256,
      dictInstalledAtMs: dictInstalledAtMs ?? this.dictInstalledAtMs,
      clipboardEnabled: clipboardEnabled ?? this.clipboardEnabled,
      clipboardRealtime: clipboardRealtime ?? this.clipboardRealtime,
      clipboardPollMs: clipboardPollMs ?? this.clipboardPollMs,
      clipboardMaxItems: clipboardMaxItems ?? this.clipboardMaxItems,
      clipboardRetentionDays:
          clipboardRetentionDays ?? this.clipboardRetentionDays,
      updatedAtMs: updatedAtMs ?? this.updatedAtMs,
      llmCorrectEnabled: llmCorrectEnabled ?? this.llmCorrectEnabled,
      llmEndpoint: llmEndpoint ?? this.llmEndpoint,
      llmModel: llmModel ?? this.llmModel,
      llmTimeoutMs: llmTimeoutMs ?? this.llmTimeoutMs,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'schema_version': ImeSharedConfigContract.schemaVersion,
    'node_mode': nodeMode.name,
    'node_id': nodeId,
    'node_endpoint': nodeEndpoint,
    'auth_ref': authRef,
    'node_predict_enabled': nodePredictEnabled,
    'predict_timeout_ms': predictTimeoutMs,
    'skin_id': skinId.id,
    'mascot_enabled': mascotEnabled,
    'reduce_motion': reduceMotion,
    'dict_version': dictVersion,
    'dict_tier': dictTier,
    'dict_sha256': dictSha256,
    'dict_installed_at_ms': dictInstalledAtMs,
    'clipboard_enabled': clipboardEnabled,
    'clipboard_realtime': clipboardRealtime,
    'clipboard_poll_ms': clipboardPollMs,
    'clipboard_max_items': clipboardMaxItems,
    'clipboard_retention_days': clipboardRetentionDays,
    'updated_at_ms': updatedAtMs,
    'llm_correct_enabled': llmCorrectEnabled,
    'llm_endpoint': llmEndpoint,
    'llm_model': llmModel,
    'llm_timeout_ms': llmTimeoutMs,
  };

  String encode() => jsonEncode(toJson());

  /// 解析共享配置：版本不兼容、必填字段类型错误一律返回 null（调用方提示重新同步）。
  static ImeSharedConfig? decode(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  static ImeSharedConfig? fromJson(Map<String, dynamic> json) {
    if (json['schema_version'] != ImeSharedConfigContract.schemaVersion) {
      return null;
    }
    final nodeMode = ImeNodeMode.parse(json['node_mode']);
    final nodeId = json['node_id'];
    if (nodeId is! String || nodeId.trim().isEmpty) return null;
    final timeout = _intInRange(
      json['predict_timeout_ms'],
      ImeSharedConfigContract.defaultPredictTimeoutMs,
      ImeSharedConfigContract.minPredictTimeoutMs,
      ImeSharedConfigContract.maxPredictTimeoutMs,
    );
    final poll = _intInRange(
      json['clipboard_poll_ms'],
      ImeSharedConfigContract.defaultClipboardPollMs,
      ImeSharedConfigContract.minClipboardPollMs,
      ImeSharedConfigContract.maxClipboardPollMs,
    );
    return ImeSharedConfig(
      nodeMode: nodeMode,
      nodeId: nodeId,
      nodeEndpoint: _string(json['node_endpoint']),
      nodePredictEnabled: _bool(json['node_predict_enabled'], true),
      predictTimeoutMs: timeout,
      skinId: ImeSkinId.parse(json['skin_id']),
      mascotEnabled: _bool(json['mascot_enabled'], true),
      reduceMotion: _bool(json['reduce_motion'], false),
      dictVersion: _string(json['dict_version'], '0.0.0'),
      dictTier: _string(json['dict_tier'], 'full'),
      dictSha256: _string(json['dict_sha256']),
      dictInstalledAtMs: _int(json['dict_installed_at_ms']),
      clipboardEnabled: _bool(json['clipboard_enabled'], false),
      clipboardRealtime: _bool(json['clipboard_realtime'], false),
      clipboardPollMs: poll,
      clipboardMaxItems: _intInRange(json['clipboard_max_items'], 100, 1, 5000),
      clipboardRetentionDays: _intInRange(
        json['clipboard_retention_days'],
        7,
        1,
        365,
      ),
      updatedAtMs: _int(json['updated_at_ms']),
      llmCorrectEnabled: _bool(json['llm_correct_enabled'], false),
      llmEndpoint: _string(json['llm_endpoint']),
      llmModel: _string(
        json['llm_model'],
        ImeSharedConfigContract.defaultLlmModel,
      ).trim().isEmpty
          ? ImeSharedConfigContract.defaultLlmModel
          : _string(json['llm_model']).trim(),
      llmTimeoutMs: _intInRange(
        json['llm_timeout_ms'],
        ImeSharedConfigContract.defaultLlmTimeoutMs,
        ImeSharedConfigContract.minLlmTimeoutMs,
        ImeSharedConfigContract.maxLlmTimeoutMs,
      ),
    );
  }

  static String _string(Object? raw, [String fallback = '']) =>
      raw is String ? raw : fallback;

  static bool _bool(Object? raw, bool fallback) => raw is bool ? raw : fallback;

  static int _int(Object? raw) => raw is int && raw >= 0 ? raw : 0;

  static int _intInRange(Object? raw, int fallback, int min, int max) {
    if (raw is! int) return fallback;
    return raw.clamp(min, max);
  }
}
