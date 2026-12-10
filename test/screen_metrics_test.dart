import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 度量系数：窄窗口不能把控件缩到看不清，超宽屏 / 平板不能把控件撑到一行放不下。
///
/// 断言按「主机是桌面平台」写（CI 与本地都是），移动平台上 `_adaptiveFactor` 走的是
/// 另一条分支，本组用例不覆盖。
void main() {
  const phone = Size(375, 815);
  const desktop = Size(1920, 1080);

  void use(Size viewport, Size design) =>
      ScreenMetrics.apply(viewport: viewport, design: design);

  group('手机设计稿', () {
    test('同尺寸视口系数恒为 1', () {
      use(phone, phone);
      expect(ScreenMetrics.widthScale, 1.0);
      expect(ScreenMetrics.textScale, 1.0);
      expect(ScreenMetrics.radiusScale, 1.0);
    });

    test('大屏手机只是略放，不等比撑大', () {
      use(const Size(430, 932), phone);
      expect(ScreenMetrics.widthScale, closeTo(0.94 * 430 / 375, 1e-9));
      expect(ScreenMetrics.widthScale, lessThan(1.35));
    });

    test('iPad 全屏与分屏都钳在上限，不再等比放大成巨块', () {
      for (final viewport in <Size>[
        Size(768, 1024),
        Size(1024, 1366),
        Size(1366, 1024),
      ]) {
        use(viewport, phone);
        expect(ScreenMetrics.widthScale, 1.35, reason: '$viewport');
        expect(ScreenMetrics.textScale, 1.35, reason: '$viewport');
      }
    });

    test('高度系数不钳下限：矮窗口再往上抬只会把内容顶出屏幕', () {
      use(const Size(375, 700), phone);
      expect(ScreenMetrics.heightScale, closeTo(700 / 815, 1e-9));
    });
  });

  group('桌面设计稿', () {
    test('设计稿尺寸本身略放一档', () {
      use(desktop, desktop);
      expect(ScreenMetrics.widthScale, closeTo(1.08, 1e-9));
    });

    test('4K 钳在上限', () {
      use(const Size(3840, 2160), desktop);
      expect(ScreenMetrics.widthScale, 1.35);
      expect(ScreenMetrics.textScale, 1.35);
    });

    test('窄窗口钳在下限，文字和图标不会糊掉', () {
      use(const Size(800, 600), desktop);
      expect(ScreenMetrics.widthScale, 0.60);
    });

    test('矮窗口按 700 高度兜底，不把竖向压扁', () {
      use(const Size(1920, 500), desktop);
      expect(ScreenMetrics.heightScale, closeTo(1.08 * 700 / 1080, 1e-9));
    });
  });

  group('换算函数', () {
    test('scaleW / scaleS / scaleR 走各自的系数', () {
      use(const Size(1920, 1080), desktop);
      expect(scaleW(100), closeTo(100 * ScreenMetrics.widthScale, 1e-9));
      expect(scaleS(14), closeTo(14 * ScreenMetrics.textScale, 1e-9));
      expect(scaleR(12), closeTo(12 * ScreenMetrics.radiusScale, 1e-9));
      expect(scaleH(40), closeTo(40 * ScreenMetrics.heightScale, 1e-9));
    });
  });
}
