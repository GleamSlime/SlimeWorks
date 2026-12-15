import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/logger.dart';

enum SystemNotificationCategory {
  taskComplete,
  taskFailure,
  nodeAlert,
  security,
  update,
}

enum SupportedNotificationPlatform { macOS, windows, iOS, unsupported }

@immutable
class SystemNotificationRequest {
  const SystemNotificationRequest({
    required this.id,
    required this.category,
    required this.title,
    this.body,
    this.route,
    this.silent = false,
  });

  /// 同分类 + 实体的稳定 ID，供系统通知更新/合并。
  final int id;
  final SystemNotificationCategory category;
  final String title;
  final String? body;
  final String? route;
  final bool silent;
}

abstract interface class SystemNotificationSender {
  Future<void> initialize({required ValueChanged<String?> onTap});
  Future<String?> launchRoute() async => null;

  Future<bool> requestPermission();
  Future<void> show(SystemNotificationRequest request);
}

/// 系统通知唯一准入层。业务不得直接调用本地通知插件。
///
/// 前台默认只进入应用内通知中心；只有后台/失焦且重要的事件才走系统通知。
/// 同分类同实体在去重窗口内只展示一次，设置按分类持久化。
class SystemNotificationService extends ChangeNotifier {
  SystemNotificationService({
    required SystemNotificationSender sender,
    SupportedNotificationPlatform? platform,
    SharedPreferences? prefs,
    this.dedupWindow = const Duration(minutes: 5),
  }) : _sender = sender,
       _prefs = prefs,
       platform = platform ?? _detectPlatform();

  static const String _enabledPrefix = 'system_notification_enabled_';
  static const String _soundKey = 'system_notification_sound';
  static const int _idBase = 210000;
  static const int _idSpan = 900;

  final SystemNotificationSender _sender;
  SharedPreferences? _prefs;
  Future<SharedPreferences>? _prefsFuture;
  final SupportedNotificationPlatform platform;
  final Duration dedupWindow;
  final Map<String, DateTime> _lastShown = {};
  final Map<SystemNotificationCategory, bool> _enabled = {
    for (final category in SystemNotificationCategory.values) category: true,
  };

  bool _initialized = false;
  Future<void>? _initializing;
  bool _foreground = true;
  bool _soundEnabled = true;

  Map<SystemNotificationCategory, bool> get enabledCategories =>
      Map.unmodifiable(_enabled);
  bool get soundEnabled => _soundEnabled;
  bool get isSupported => platform != SupportedNotificationPlatform.unsupported;

  Future<SharedPreferences> _preferences() {
    return _prefsFuture ??= () async {
      final prefs = _prefs ?? await SharedPreferences.getInstance();
      _prefs = prefs;
      return prefs;
    }();
  }

  Future<void> init() {
    if (_initialized || !isSupported) return Future.value();
    return _initializing ??= _init()
        .catchError((Object error) {
          // 未获权限或平台实现缺失时保留应用内通知，不向业务调用方抛出。
          logger.info('系统通知初始化失败（${error.runtimeType}）');
        })
        .whenComplete(() => _initializing = null);
  }

  Future<void> _init() async {
    if (_initialized) return;
    final prefs = await _preferences();
    for (final category in SystemNotificationCategory.values) {
      _enabled[category] =
          prefs.getBool('$_enabledPrefix${category.name}') ?? true;
    }
    _soundEnabled = prefs.getBool(_soundKey) ?? true;
    await _sender.initialize(onTap: _handleTap);
    final launchRoute = await _sender.launchRoute();
    if (launchRoute != null) _handleTap(launchRoute);
    _initialized = true;
    notifyListeners();
  }

  void setAppForeground(bool foreground) {
    if (_foreground == foreground) return;
    _foreground = foreground;
  }

  Future<bool> requestPermission() async {
    if (!isSupported) return false;
    await init();
    return _sender.requestPermission();
  }

  Future<void> setCategoryEnabled(
    SystemNotificationCategory category,
    bool enabled,
  ) async {
    _enabled[category] = enabled;
    final prefs = await _preferences();
    await prefs.setBool('$_enabledPrefix${category.name}', enabled);
    notifyListeners();
  }

  Future<void> setSoundEnabled(bool enabled) async {
    _soundEnabled = enabled;
    final prefs = await _preferences();
    await prefs.setBool(_soundKey, enabled);
    notifyListeners();
  }

  Future<void> notifyTaskFinished({
    required String taskId,
    required String title,
    String? body,
    required bool failed,
    String? route,
  }) {
    return _emit(
      entityId: taskId,
      category: failed
          ? SystemNotificationCategory.taskFailure
          : SystemNotificationCategory.taskComplete,
      title: title,
      body: body,
      route: route,
    );
  }

  Future<void> notifyNodeUnavailable({
    required String nodeId,
    required String nodeName,
  }) {
    return _emit(
      entityId: nodeId,
      category: SystemNotificationCategory.nodeAlert,
      title: '节点连接中断',
      body: '$nodeName 暂时无法访问，恢复后会自动继续同步。',
      route: '/settings',
    );
  }

  Future<void> notifySecurityAlert({required String title, String? body}) {
    return _emit(
      entityId: title,
      category: SystemNotificationCategory.security,
      title: title,
      body: body,
      route: '/settings',
    );
  }

  Future<void> notifyUpdateReady({required String version}) {
    return _emit(
      entityId: version,
      category: SystemNotificationCategory.update,
      title: '新版本已准备好',
      body: 'SlimeWorks $version 可在空闲时安装。',
      route: '/settings',
    );
  }

  Future<void> _emit({
    required String entityId,
    required SystemNotificationCategory category,
    required String title,
    String? body,
    String? route,
  }) async {
    if (!isSupported || _foreground) return;
    final dedupKey = '${category.name}:$entityId';
    final now = DateTime.now();
    final last = _lastShown[dedupKey];
    if (last != null && now.difference(last) < dedupWindow) return;
    if (_lastShown.length > 120) {
      _lastShown.removeWhere((_, time) => now.difference(time) > dedupWindow);
    }

    final id = _stableId(category, entityId);
    try {
      await init();
      if (!(_enabled[category] ?? false)) return;
      await _sender.show(
        SystemNotificationRequest(
          id: id,
          category: category,
          title: title,
          body: _safeBody(body),
          route: route,
          silent: !_soundEnabled,
        ),
      );
      _lastShown[dedupKey] = now;
    } catch (error) {
      // 系统权限/平台异常不能反向影响任务或节点业务；下次事件允许重试。
      logger.info('系统通知展示失败（${error.runtimeType}）');
    }
  }

  int _stableId(SystemNotificationCategory category, String entityId) {
    // FNV-1a 32 位稳定哈希；不能用 Dart hashCode（进程间会变化）。
    // 每个分类保留 900 个 ID 槽位，冲突时由 5 分钟去重和通知标题共同兜底。
    var hash = 0x811c9dc5;
    for (final unit in entityId.codeUnits) {
      hash ^= unit;
      hash = (hash * 0x01000193) & 0xffffffff;
    }
    return _idBase + category.index * 1000 + hash % _idSpan;
  }

  void _handleTap(String? route) {
    if (route == null || (route != '/settings' && route != '/notifications')) {
      return;
    }
    if (onOpenRoute == null) {
      pendingRoute = route;
    } else {
      onOpenRoute?.call(route);
    }
  }

  ValueChanged<String>? onOpenRoute;
  String? pendingRoute;

  /// 根路由就绪后调用；冷启动点击与监听器注册之间不丢事件。
  void flushPendingRoute() {
    final route = pendingRoute;
    if (route == null || onOpenRoute == null) return;
    pendingRoute = null;
    onOpenRoute?.call(route);
  }

  static String? _safeBody(String? body) {
    if (body == null) return null;
    // 系统通知可能出现在锁屏/通知中心，不展示 URL、绝对路径或异常原文。
    var safe = body.replaceAll(RegExp(r'https?://\S+'), '[地址已隐藏]');
    safe = safe.replaceAll(
      RegExp(r'(?:/Users/|/Volumes/|[A-Za-z]:\\)[^\s]+'),
      '[路径已隐藏]',
    );
    if (safe.length > 160) safe = '${safe.substring(0, 157)}…';
    return safe;
  }

  static SupportedNotificationPlatform _detectPlatform() {
    if (Platform.isMacOS) return SupportedNotificationPlatform.macOS;
    if (Platform.isWindows) return SupportedNotificationPlatform.windows;
    if (Platform.isIOS) return SupportedNotificationPlatform.iOS;
    return SupportedNotificationPlatform.unsupported;
  }
}
