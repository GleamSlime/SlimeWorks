import 'dart:io';
import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'package:slime_works/core/utils/breakpoints.dart';

/// 视口与设计稿的换算结果，全站 scaleW/scaleH/scaleS 的唯一系数出处。
///
/// 系数 = 历史补偿系数 × (视口 / 设计稿)，再钳制到 [min, max]：窄窗口不至于把
/// 控件缩到看不清，超宽屏/平板不至于把控件撑到一行放不下。
class ScreenMetrics {
  ScreenMetrics._();

  static Size _viewport = const Size(375, 815);
  static Size _design = const Size(375, 815);

  /// 系数上限：再大就变成"为放大而放大"，一行放不下几个卡片。
  static const double _maxScale = 1.35;

  /// 系数下限：移动端设计稿（375）再缩就点不准；桌面端设计稿（1920）按窄窗口
  /// 算会掉到 0.36，文字和图标直接糊掉，所以给到 0.60。
  static const double _mobileMinScale = 0.94;
  static const double _desktopMinScale = 0.60;

  /// 桌面端设计稿的高度下限：窗口矮于这个高度时不再等比缩，否则竖向被压扁。
  static const double _minViewportHeight = 700;

  /// 当前视口（逻辑像素）。
  static Size get viewport => _viewport;

  /// 视口还没拿到真实尺寸时（首帧、测试里没设 physicalSize）按设计稿算，系数恒 1。
  static void apply({required Size viewport, required Size design}) {
    _design = design;
    _viewport = viewport.isEmpty ? design : viewport;
  }

  /// 宽度方向的补偿系数：设计稿按大屏画、实机偏小时整体收一档，反之略放。
  static double _adaptiveFactor(double width) {
    if (width <= 0) {
      return 1.0;
    }
    if (Platform.isIOS || Platform.isAndroid || isPhoneWidth(width)) {
      if (width >= 430) {
        return 0.94;
      }
      if (width >= 390) {
        return 0.96;
      }
      return 1.0;
    }
    if (width >= 1920) {
      return 1.08;
    }
    if (width >= 1600) {
      return 1.10;
    }
    if (width >= 1366) {
      return 1.12;
    }
    return 1.14;
  }

  /// 文字再压一档：整体放大时字不能跟着等比涨，否则一屏放不下几行。
  static double _adaptiveFontFactor(double width) {
    final double factor = _adaptiveFactor(width);
    if (factor > 1.0) {
      return 1.0 + ((factor - 1.0) * 0.7);
    }
    if (factor < 1.0) {
      return 1.0 - ((1.0 - factor) * 0.6);
    }
    return 1.0;
  }

  static double get _minScale =>
      isPhoneWidth(_design.width) ? _mobileMinScale : _desktopMinScale;

  static double _clamp(double value) => value.clamp(_minScale, _maxScale);

  static double get widthScale =>
      _clamp(_adaptiveFactor(_viewport.width) * _viewport.width / _design.width);

  /// 高度系数只钳上限、不钳下限：竖向空间本来就稀缺，窗口矮的时候再往上抬只会
  /// 把内容顶出屏幕（横屏 iPhone 尤其明显），可读性由宽度方向的钳制兜底。
  static double get heightScale {
    final double viewportHeight = isPhoneWidth(_design.width)
        ? _viewport.height
        : math.max(_viewport.height, _minViewportHeight);
    return (_adaptiveFactor(_viewport.width) * viewportHeight / _design.height)
        .clamp(0.0, _maxScale);
  }

  /// 文字系数按宽度走（与旧实现一致）：字阶只跟行宽有关，不跟窗口高度走。
  static double get textScale =>
      _clamp(_adaptiveFontFactor(_viewport.width) * _viewport.width / _design.width);

  /// 圆角系数：宽高两个方向取比例较小的一档再乘宽度比例，窗口比例变形时
  /// 不会把圆角压成一条线。
  static double get radiusScale {
    final double widthRatio = _viewport.width / _design.width;
    final double heightRatio = _viewport.height / _design.height;
    return _clamp(
      _adaptiveFactor(_viewport.width) *
          widthRatio *
          (widthRatio < heightRatio ? widthRatio : heightRatio),
    );
  }
}

/// 把视口尺寸灌进 [ScreenMetrics] 的唯一入口，包在 MaterialApp 之上。
///
/// 走 [FlutterView] 的物理尺寸而不是 MediaQuery：本层在 MaterialApp 之外，
/// MediaQuery 未必已就绪，而测试里 `tester.view` 可以直接改尺寸。
class ScreenMetricsScope extends StatefulWidget {
  const ScreenMetricsScope({
    super.key,
    required this.designSize,
    this.builder,
    this.child,
  });

  final Size designSize;

  /// 与旧的 ScreenUtilInit 保持同一签名，迁移时不用改 builder 体。
  final Widget Function(BuildContext context, Widget? child)? builder;
  final Widget? child;

  @override
  State<ScreenMetricsScope> createState() => _ScreenMetricsScopeState();
}

class _ScreenMetricsScopeState extends State<ScreenMetricsScope>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // 窗口尺寸变了必须整棵子树重排，否则 scaleW 还停在旧系数上
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final view = View.of(context);
    ScreenMetrics.apply(
      viewport: view.physicalSize / view.devicePixelRatio,
      design: widget.designSize,
    );
    return widget.builder?.call(context, widget.child) ??
        widget.child ??
        const SizedBox.shrink();
  }
}
