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
  /// 原生液态玻璃导航的紧凑图标尺寸，保持系统玻璃栏原有比例。
  static const double tabBarIconSize = 10;

  /// 原生标签字号交由系统统一控制：插件在传入自定义 `labelFontSize` 后会给每个
  /// 标签开启 `adjustsFontSizeToFitWidth`，部分标签被缩到 70% 导致同一栏字号不一致。
  static const double? tabBarLabelFontSize = null;

  static const MethodChannel _channel = MethodChannel('cupertino_native');
  static const String _liquidGlassContainerViewType =
      'CupertinoNativeLiquidGlassContainer';

  static Future<bool>? _pending;
  static final ValueNotifier<bool> _enabled = ValueNotifier<bool>(false);
  static bool _probed = false;

  static final ValueNotifier<bool> _liquidGlassContainer =
      ValueNotifier<bool>(false);
  static Future<bool>? _liquidGlassContainerPending;
  static bool _liquidGlassContainerProbed = false;

  /// 探测结果的可监听版本：导航在探测完成后从 Flutter 外观切到原生玻璃。
  static ValueListenable<bool> get enabled => _enabled;

  /// 探测结果；未探测或失败都是 false。
  static bool get available => _enabled.value;

  /// 通用原生玻璃容器 `LiquidGlassContainer` 的能力探测结果。
  ///
  /// 与 [enabled] 只证明插件通道存在不同：旧 OTA 壳可能能返回平台版本，
  /// 却没有注册 `CupertinoNativeLiquidGlassContainer` 平台视图工厂。
  static ValueListenable<bool> get liquidGlassContainer =>
      _liquidGlassContainer;

  /// 通用原生玻璃容器是否可用；只有完整探测通过才会为 true。
  static bool get liquidGlassContainerAvailable =>
      _liquidGlassContainer.value;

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
    _liquidGlassContainer.value = false;
    _liquidGlassContainerProbed = true;
    _liquidGlassContainerPending = null;
  }

  /// 探测通用原生玻璃容器 `LiquidGlassContainer` 是否可用。
  ///
  /// 在确认插件通道与 iOS 版本（26+）之后，再向引擎发起一次平台视图创建
  /// 探测并立即释放，只有 `CupertinoNativeLiquidGlassContainer` 工厂真实
  /// 注册才算可用；任何一步失败都永久回落 Flutter 自绘玻璃，避免旧 OTA
  /// 壳在创建视图时白屏或抛异常。
  static Future<bool> probeLiquidGlassContainer() {
    if (_liquidGlassContainerProbed) {
      return Future<bool>.value(liquidGlassContainerAvailable);
    }
    return _liquidGlassContainerPending ??= _doProbeLiquidGlassContainer();
  }

  static Future<bool> _doProbeLiquidGlassContainer() async {
    try {
      if (!await probe()) {
        return await _finishLiquidGlassContainer(false);
      }
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) {
        return await _finishLiquidGlassContainer(false);
      }
      final majorVersion = await _probeIOSMajorVersion();
      if (majorVersion == null || majorVersion < 26) {
        return await _finishLiquidGlassContainer(false);
      }
      final registered = await _probeLiquidGlassContainerView();
      return await _finishLiquidGlassContainer(registered);
    } catch (_) {
      return await _finishLiquidGlassContainer(false);
    }
  }

  static Future<int?> _probeIOSMajorVersion() async {
    try {
      final major = await _channel
          .invokeMethod<int>('getMajorOSVersion')
          .timeout(const Duration(seconds: 2));
      if (major != null) return major;
    } catch (_) {
      // 旧壳未必有 getMajorOSVersion，继续尝试从版本字符串解析。
    }
    try {
      final version = await _channel
          .invokeMethod<String>('getPlatformVersion')
          .timeout(const Duration(seconds: 2));
      if (version == null) return null;
      final match = RegExp(r'\d+').firstMatch(version);
      return match == null ? null : int.tryParse(match.group(0)!);
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _probeLiquidGlassContainerView() async {
    final id = platformViewsRegistry.getNextPlatformViewId();
    try {
      await SystemChannels.platform_views
          .invokeMethod<void>('create', <String, dynamic>{
            'id': id,
            'viewType': _liquidGlassContainerViewType,
            // 与插件 UiKitView 的默认手势策略保持一致，避免探测参数缺失。
            'gestureBlockingPolicy': 'fallbackToPluginDefault',
          })
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // unregistered_view_type / MissingPluginException / 超时都视为不可用。
      return false;
    }
    try {
      // iOS 平台视图 dispose 的参数就是裸 viewId，与 UiKitViewController 一致。
      await SystemChannels.platform_views
          .invokeMethod<void>('dispose', id)
          .timeout(const Duration(seconds: 2));
    } catch (_) {
      // 释放失败不影响能力结论，引擎会回收或忽略未知 id。
    }
    return true;
  }

  static Future<bool> _finishLiquidGlassContainer(bool value) async {
    // 探测期间若插件被上报不可用，迟到的成功结果也必须丢弃。
    final effective = value && _enabled.value;
    _liquidGlassContainer.value = effective;
    _liquidGlassContainerProbed = true;
    _liquidGlassContainerPending = null;
    return effective;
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
      // 图标保持紧凑；标签字号留空走系统原生字号，避免各标签被分别缩放后大小不一致。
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

  /// 通用原生玻璃容器：可用时返回原生 `LiquidGlassContainer`，否则返回 null，
  /// 由调用方回退现有 Flutter 玻璃实现。
  ///
  /// 原生容器只提供玻璃底层，[child] 仍由 Flutter 绘制在玻璃之上；交互始终
  /// 交给 Flutter 内容层，避免原生视图拦截按钮点击。
  static Widget? buildLiquidGlassContainer({
    required Widget child,
    required double cornerRadius,
    required Color tint,
  }) {
    if (!liquidGlassContainerAvailable) return null;
    return LiquidGlassContainer(
      config: LiquidGlassConfig(
        effect: CNGlassEffect.regular,
        shape: CNGlassEffectShape.rect,
        cornerRadius: cornerRadius,
        tint: tint,
        interactive: false,
        appearance: CNGlassAppearance.adaptive,
      ),
      // 弹窗/全屏路由出现时由已注册的 CNTabBarRouteObserver 通知隐藏原生视图。
      autoHideOnModal: true,
      child: child,
    );
  }

  @visibleForTesting
  static void debugSetAvailable(bool value) {
    _enabled.value = value;
    _probed = true;
    _pending = null;
  }

  @visibleForTesting
  static void debugSetLiquidGlassContainerAvailable(bool value) {
    _liquidGlassContainer.value = value;
    _liquidGlassContainerProbed = true;
    _liquidGlassContainerPending = null;
  }

  @visibleForTesting
  static void debugReset() {
    _pending = null;
    _enabled.value = false;
    _probed = false;
    _liquidGlassContainer.value = false;
    _liquidGlassContainerPending = null;
    _liquidGlassContainerProbed = false;
  }
}

/// 原生 tab 需要的最小条目描述（不依赖项目的 StrokeIcon 类型）。
class NativeGlassTabItem {
  const NativeGlassTabItem({required this.label, required this.sfSymbol});

  final String label;
  final String sfSymbol;
}
