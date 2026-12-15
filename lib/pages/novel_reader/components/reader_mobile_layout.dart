import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 移动端横竖屏共用的正文布局参数。
@immutable
class ReaderMobileLayout {
  const ReaderMobileLayout({
    required this.columns,
    required this.padding,
    required this.columnSpacing,
  });

  final int columns;
  final EdgeInsets padding;
  final double columnSpacing;

  bool get isTwoColumns => columns > 1;

  double columnWidth(double availableWidth) {
    final contentWidth = availableWidth - padding.horizontal;
    return math.max(
      0,
      (contentWidth - columnSpacing * (columns - 1)) / columns,
    );
  }

  /// 手机无论横竖屏都使用移动布局；桌面窄窗口也沿用同一套规则。
  static bool usesMobileLayout(double width, {bool? platformIsMobile}) =>
      (platformIsMobile ?? PlatformUtil.isMobile) || isPhoneWidth(width);

  /// 仿真纸张卷曲只用于触屏移动平台。桌面窄窗/悬浮窗仍保留移动布局，
  /// 但使用普通横向翻页，避免鼠标拖动出现右下角书角。
  static bool supportsCurlPageTurn({TargetPlatform? targetPlatform}) {
    final platform = targetPlatform ?? defaultTargetPlatform;
    return platform == TargetPlatform.android || platform == TargetPlatform.iOS;
  }

  static int resolveColumns({
    required bool isDesktop,
    bool hasImages = false,
    required double width,
  }) {
    if (!width.isFinite) return 1;
    // 桌面宽屏从 1000 起双栏，与本机阅读器原阈值一致；手机横屏 700 起双栏。
    return width >= (isDesktop ? 1000 : 700) ? 2 : 1;
  }

  static EdgeInsets resolvePadding(
    MediaQueryData media, {
    required double baseHorizontal,
    required double top,
    required double bottom,
  }) {
    return EdgeInsets.fromLTRB(
      math.max(baseHorizontal, media.padding.left),
      media.padding.top + top,
      math.max(baseHorizontal, media.padding.right),
      media.padding.bottom + bottom,
    );
  }
}

/// 沉浸模式下仅保留页码，贴底并降低存在感；非沉浸模式由完整翻页胶囊显示。
class ReaderPageIndicator extends StatelessWidget {
  const ReaderPageIndicator({
    super.key,
    required this.page,
    required this.pageCount,
    required this.immersive,
    required this.safeBottom,
    this.safeLeft = 0,
    this.safeRight = 0,
    required this.bottom,
    required this.fontSize,
    required this.color,
    required this.background,
    required this.onPrevious,
    required this.onNext,
    this.indicatorKey = const ValueKey<String>('reader-page-indicator'),
  });

  final int page;
  final int pageCount;
  final bool immersive;
  final double safeBottom;
  final double safeLeft;
  final double safeRight;
  final double bottom;
  final double fontSize;
  final Color color;
  final Color background;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final Key indicatorKey;

  @override
  Widget build(BuildContext context) {
    if (pageCount <= 0) return const SizedBox.shrink();
    final label = Text(
      '$page/$pageCount',
      key: indicatorKey,
      style: TextStyle(
        fontSize: fontSize,
        height: immersive ? 1 : null,
        color: color,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
    );
    if (immersive) {
      return Positioned(
        left: math.max(16, safeLeft),
        bottom: safeBottom + 2,
        child: IgnorePointer(child: Opacity(opacity: 0.45, child: label)),
      );
    }
    return Positioned(
      right: math.max(16, safeRight),
      bottom: bottom,
      child: Material(
        color: background,
        borderRadius: BorderRadius.circular(12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: '上一页',
              onPressed: onPrevious,
              icon: DrawIcon(StrokeIcons.chevronLeft),
            ),
            label,
            IconButton(
              tooltip: '下一页',
              onPressed: onNext,
              icon: DrawIcon(StrokeIcons.chevronRight),
            ),
          ],
        ),
      ),
    );
  }
}
