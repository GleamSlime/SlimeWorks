part of 'ime_service.dart';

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

