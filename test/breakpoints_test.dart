import 'package:flutter_test/flutter_test.dart';

import 'package:slime_works/core/utils/breakpoints.dart';

/// 断点常量的边界：600 / 1024 这两个数字全仓只有这一处定义，
/// 各页面结论必须一致，窗口正好落在边界上时尤其不能互相打架。
void main() {
  group('断点边界', () {
    test('600 归手机档，601 起归平板档', () {
      expect(isPhoneWidth(600), isTrue);
      expect(isPhoneWidth(601), isFalse);
      expect(isTabletWidth(600), isFalse);
      expect(isTabletWidth(601), isTrue);
    });

    test('1024 归平板档，1025 起归桌面档', () {
      expect(isTabletWidth(1024), isTrue);
      expect(isTabletWidth(1025), isFalse);
      expect(isPhoneWidth(1025), isFalse);
    });
  });

  group('网格列数按宽度选档', () {
    int columns(double width) =>
        gridColumnsFor(width, phone: 3, tablet: 5, desktop: 6);

    test('手机档', () {
      expect(columns(390), 3);
      expect(columns(600), 3);
    });

    test('平板档（iPad 全屏 / 分屏）', () {
      expect(columns(601), 5);
      expect(columns(768), 5);
      expect(columns(1024), 5);
    });

    test('桌面档', () {
      expect(columns(1025), 6);
      expect(columns(1920), 6);
    });
  });
}
