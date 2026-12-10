import 'dart:io';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';

class PlatformUtil {
  static bool get isDesktop => Platform.isMacOS || Platform.isWindows;

  static bool get isMobile => Platform.isIOS || Platform.isAndroid;
}

/// 宽度方向的尺寸：按设计稿宽度换算并钳制，系数见 [ScreenMetrics]。
double scaleW(double w, {bool large = false}) => w * ScreenMetrics.widthScale;

/// 高度方向的尺寸：按设计稿高度换算并钳制。
double scaleH(double h, {bool large = false}) => h * ScreenMetrics.heightScale;

/// 字号：按宽度换算并钳制。
double scaleS(double fontSize, {bool large = false}) =>
    fontSize * ScreenMetrics.textScale;

/// 字号再乘用户自己在设置里选的字阶（用户字阶不参与钳制）。
double scaleSWithUserFont(double fontSize) =>
    fontSize * ScreenMetrics.textScale * AppTheme.fontScaleObs.value;

/// 圆角：宽高比例取较小的一档，窗口比例变形时不把圆角压扁。
double scaleR(double r) => r * ScreenMetrics.radiusScale;
