import 'dart:async';

import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter/services.dart';

/// 原生液态玻璃能力层（唯一允许知道 `cupertino_native_better` 存在的地方）。
///
/// OTA 热更新只能替换 Dart 代码，替换不到 iOS 壳里的插件。因此不能因为
/// Dart 侧依赖存在就直接创建 `CNTabBar` / 原生玻璃容器：旧壳没有插件实现，
/// 平台视图会白屏或抛 `MissingPluginException`。启动时探一次通道，
/// 失败即本进程永久回落 Flutter 玻璃，避免每个页面各自重试。
abstract final class NativeGlass {
  /// 主导航的紧凑视觉尺寸，原生栏与 Flutter 回退共用。
  static const double tabBarIconSize = 10;
  static const double tabBarLabelFontSize = 9;

  static const MethodChannel _channel = MethodChannel('cupertino_native');

  static Future<bool>? _pending;
  static final ValueNotifier<bool> _enabled = ValueNotifier<bool>(false);
  static bool _probed = false;

  /// 探测结果的可监听版本：导航在探测完成后从 Flutter 外观切到原生玻璃。
  static ValueListenable<bool> get enabled => _enabled;

  /// 探测结果；未探测或失败都是 false。
  static bool get available => _enabled.value;

  /// 启动时调用。重复调用复用同一个 Future。
  static Future<bool> probe() {
    if (_probed) return Future<bool>.value(available);
    return _pending ??= _doProbe();
  }

  static Future<bool> _doProbe() async {
    try {
      // 插件只在 iOS 注册；其他平台直接视为不可用，不做无意义的通道往返。
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
        return await _finish(false);
      }
      final version = await _channel
          .invokeMethod<String>('getPlatformVersion')
          .timeout(const Duration(seconds: 2));
      // 只证明"插件在壳里"，系统版本是否支持 Liquid Glass 由插件自己判断；
      // 低版本会回退成 Cupertino 外观，不需要我们再维护一份系统版本表。
      return await _finish(version != null && version.isNotEmpty);
    } on MissingPluginException {
      return _finish(false);
    } on TimeoutException {
      return _finish(false);
    } on PlatformException {
      return _finish(false);
    } catch (_) {
      return _finish(false);
    }
  }

  static Future<bool> _finish(bool value) async {
    _enabled.value = value;
    _probed = true;
    _pending = null;
    return value;
  }

  /// 原生视图创建阶段失败时由组件上报：此后不再尝试平台视图。
  static Future<void> reportViewUnavailable() async {
    _enabled.value = false;
    _probed = true;
    _pending = null;
  }

  /// 路由观察器只负责在弹窗 / 全屏路由出现时藏起原生 tab bar。
  /// 插件不在壳里时它只是个普通 NavigatorObserver，不会发起通道调用。
  static NavigatorObserver createRouteObserver() => CNTabBarRouteObserver();

  /// 可用时返回原生 `UITabBar`，否则返回 null，由调用方使用 Flutter 回退。
  ///
  /// [symbols] 是 SF Symbols 名：自有描边图标没有字形映射，原生栏只能用
  /// 系统符号；Flutter 回退仍使用项目自己的图标。
  static Widget? buildTabBar({
    required int currentIndex,
    required ValueChanged<int> onTap,
    required List<NativeGlassTabItem> items,
    Color? tint,
  }) {
    if (!available) return null;
    return CNTabBar(
      currentIndex: currentIndex,
      onTap: onTap,
      tint: tint,
      // 比系统默认更收敛：四个中文标签 + 线性图标不再抢占正文视觉重量。
      iconSize: tabBarIconSize,
      labelFontSize: tabBarLabelFontSize,
      // 全局栏固定在 Shell 的 Navigator 外，切页时不能再随新页面隐藏/重现；
      // 弹窗与全屏路由的 autoHideOnModal 仍保留。
      autoHideOnPageTransition: false,
      items: [
        for (final item in items)
          CNTabBarItem(
            label: item.label,
            icon: CNSymbol(item.sfSymbol, size: tabBarIconSize),
          ),
      ],
    );
  }

  @visibleForTesting
  static void debugReset() {
    _pending = null;
    _enabled.value = false;
    _probed = false;
  }
}

/// 原生 tab 需要的最小条目描述（不依赖项目的 StrokeIcon 类型）。
class NativeGlassTabItem {
  const NativeGlassTabItem({required this.label, required this.sfSymbol});

  final String label;
  final String sfSymbol;
}
