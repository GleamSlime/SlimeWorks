import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/dashboard_screen.dart';

void main() {
  group('概览指标卡宽窗排版', () {
    test('手机窄窗保持两列，避免卡片被压成一列长卷', () {
      expect(dashboardMetricColumns(350), 2);
      expect(dashboardMetricColumns(700), 2);
    });

    test('宽窗改为四列，不再让两张 300px 卡片占一行后留白', () {
      expect(dashboardMetricColumns(1100), 4);
      expect(dashboardMetricColumns(1600), 4);
    });

    test('卡片宽度吃掉本行剩余空间并扣除列间距', () {
      expect(dashboardMetricCardWidth(1100, 4, 12), 266);
      expect(dashboardMetricCardWidth(350, 2, 12), 169);
    });
  });
}
