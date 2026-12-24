import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 镂空卡的一套几何
///
/// 卡片分两段：上面是封面（按 [mediaRatio] 横幅），下面是实色文字区。
/// 网格的 `childAspectRatio`、框选的命中矩形、瀑布流的格子高度都必须和
/// 卡片自己排出来的尺寸同源，所以这三处一律从这里取数，不再各写一份字面量。
abstract final class MediaCutoutGeometry {
  /// 封面宽高比
  static const double mediaRatio = 1.5;

  /// 描边宽：层次主要靠这一圈实心描边拉开，投影只负责"离地一点点"
  static const double edge = 1.0;

  /// 浏览网格一格的宽度上限：网格排布和框选命中都按它算列数
  static double get maxCellWidth => scaleW(220);

  static double get pad => appMetrics.kSpace12;
  static double get titleGap => appMetrics.kSpace4;
  static double get blockGap => appMetrics.kSpace10;

  /// 左下标签：只有右上角是圆的，另外两条直边直接长到图的边界上
  static double get labelRadius => scaleW(10);
  static double get labelPadX => appMetrics.kSpace10;
  static double get labelPadY => appMetrics.kSpace6;

  /// 右上标签
  static double get tagRadius => scaleW(8);
  static double get tagPadX => appMetrics.kSpace8;
  static double get tagPadY => appMetrics.kSpace4;

  /// 接缝上的内凹垫角：白色那两块接标签的直边，深色那两块接标签的另一头
  static double get labelFlare => scaleW(16);
  static double get tagFlare => scaleW(12);

  /// 页脚那一行：图标底 + 名称 + 右读数
  static double get avatarSize => scaleW(22);
  static double get avatarIcon => scaleW(12);
  static double get trailingSize => scaleW(26);
  static double get trailingInset => appMetrics.kSpace10;

  /// 静止时封面底部那层"白纱"的浓度
  static const double scrimAlpha = 0.36;

  /// 标题 / 正文行高系数：与 `AppTextStyles.cardTitle`（1.45）、
  /// `caption`（1.5）及等宽正文 `mono`（1.55）保持同源，正文取最大档
  /// 避免正则正文的第二行被行高差裁掉。
  static const double titleLineHeight = 1.45;
  static const double bodyLineHeight = 1.55;

  /// 系统文字缩放系数（相对当前 metrics 字号）。
  ///
  /// `Text` 会按 MediaQuery.textScaler 放大字号，文字区高度必须同步放大，
  /// 否则系统字号调到 1.2× 时第二行会被固定高度截断。
  static double textScaleOf(BuildContext context) {
    final scaler = MediaQuery.maybeTextScalerOf(context) ?? TextScaler.noScaling;
    final base = appMetrics.fontSize13;
    if (base <= 0) return 1;
    final scaled = scaler.scale(base);
    return scaled > 0 ? scaled / base : 1;
  }

  /// 文字区高度：和内容区实际排的三段同源，网格按它反推卡片总高
  ///
  /// 字号一律吃字号族（含用户字号比例），并叠加系统文字缩放，否则用户把
  /// 字号调大后按宽度族算出来的高度会把文字挤出格子。
  static double contentExtent({
    bool withFoot = true,
    int titleLines = 1,
    double textScale = 1.0,
  }) {
    final m = appMetrics;
    final scale = textScale > 0 ? textScale : 1.0;
    final title = m.fontSize13 * titleLineHeight * titleLines * scale;
    final body = m.fontSize11 * bodyLineHeight * (withFoot ? 2 : 1) * scale;
    if (!withFoot) return pad * 2 + title + titleGap + body;
    final foot = math.max(avatarSize, m.fontSize13 * 1.4 * scale);
    return pad * 2 + title + titleGap + body + blockGap + m.kSpace1 + blockGap + foot;
  }

  /// 定宽网格：按真实格宽反推卡片总高
  ///
  /// 文字区高度是定值（[contentExtent]），封面才是随格子伸缩的那一段。
  /// 网格只有拿到真实格宽才能把封面排成 [mediaRatio]，所以布局侧一律走这里。
  static double aspectFor(
    double cellWidth, {
    bool withFoot = true,
    int titleLines = 1,
    double textScale = 1.0,
  }) {
    if (cellWidth <= 0) return 1;
    return cellWidth /
        (cellWidth / mediaRatio +
            contentExtent(
              withFoot: withFoot,
              titleLines: titleLines,
              textScale: textScale,
            ));
  }

  /// 浏览网格按视口宽度推出的列数与格宽（复刻 SliverGridDelegateWithMaxCrossAxisExtent
  /// 的取整方式，含 kSpace12 内边距）。
  ///
  /// 网格 delegate、框选命中、拖拽高亮都按同一份数算列：两边各写一份字面量时
  /// 窗口一窄就差出一列，选中样式会落到隔壁卡片上。
  static (int columns, double cellWidth) gridColumnsFor(double viewportWidth) {
    final spacing = appMetrics.kSpace12;
    final gridWidth = viewportWidth - 2 * spacing;
    if (gridWidth <= 0) return (0, 0);
    final columns = math.max(1, (gridWidth / (maxCellWidth + spacing)).ceil());
    final usable = math.max(0.0, gridWidth - spacing * (columns - 1));
    return (columns, usable / columns);
  }
}
