import 'dart:async';

import 'package:flutter/foundation.dart';

/// 阅读页分页键：包含影响分页结果的全部排版信息与视口尺寸。
///
/// [sameLayoutAs] 只在视口尺寸变化时返回 true，用于识别窗口拖动、系统贴靠、
/// 窗口最大化动画等连续布局变化；章节、正文、栏数、字号、行距、缩放或 HTML
/// 形态变化都视为结构性变化，必须立即重新分页。
@immutable
class ReaderPaginationLayout {
  const ReaderPaginationLayout({
    required this.chapter,
    required this.text,
    required this.columns,
    required this.width,
    required this.height,
    required this.fontSize,
    required this.lineHeight,
    required this.textScale,
    required this.hasImages,
  });

  final int chapter;
  final String text;
  final int columns;
  final double width;
  final double height;
  final double fontSize;
  final double lineHeight;
  final double textScale;
  final bool hasImages;

  /// 除宽高外排版输入是否一致。
  bool sameLayoutAs(ReaderPaginationLayout other) =>
      chapter == other.chapter &&
      text == other.text &&
      columns == other.columns &&
      fontSize == other.fontSize &&
      lineHeight == other.lineHeight &&
      textScale == other.textScale &&
      hasImages == other.hasImages;

  @override
  bool operator ==(Object other) =>
      other is ReaderPaginationLayout &&
      sameLayoutAs(other) &&
      width == other.width &&
      height == other.height;

  @override
  int get hashCode => Object.hash(
    chapter,
    text,
    columns,
    width,
    height,
    fontSize,
    lineHeight,
    textScale,
    hasImages,
  );
}

/// 阅读页分页重排合并器。
///
/// 窗口拖动、贴靠/最大化动画、DPI 切换等场景会按帧改布局约束；若每次构建都
/// 同步把整章重新分页，一次 200ms 的窗口变化就会触发几十次整章测量。这里把
/// 连续的「仅视口变化」合并到布局稳定后再重排一次，避免重复分页与闪烁。
class ReaderPaginationCoalescer {
  ReaderPaginationCoalescer({
    this.settleDelay = const Duration(milliseconds: 80),
  });

  /// 布局最后一次变化后等待多久再重排。
  final Duration settleDelay;

  Timer? _timer;

  /// 合并连续重排请求；[onSettled] 在布局稳定后回调一次，用于触发重建。
  void schedule(VoidCallback onSettled) {
    _timer?.cancel();
    _timer = Timer(settleDelay, () {
      _timer = null;
      onSettled();
    });
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() => cancel();
}
