import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/panel_snap_physics.dart';

void main() {
  const detents = [29.0, 235.0, 375.0];

  test('低速拖动按当前位置选择最近停点', () {
    expect(resolvePanelDetent(position: 300, velocity: 0, detents: detents), 1);
    expect(
      resolvePanelDetent(position: 360, velocity: 100, detents: detents),
      2,
    );
  });

  test('快速上甩按预测终点可跨多个停点，而不是固定只进一档', () {
    final target = resolvePanelDetent(
      position: 350,
      velocity: -2600,
      detents: detents,
    );
    expect(target, 0);
  });

  test('反向抛掷选择反方向停点并限制在边界内', () {
    expect(
      resolvePanelDetent(position: 230, velocity: 2600, detents: detents),
      2,
    );
    expect(
      resolvePanelDetent(position: 40, velocity: -4000, detents: detents),
      0,
    );
  });

  test('非法停点顺序和空列表被拒绝', () {
    expect(() => nearestPanelDetent(10, const []), throwsArgumentError);
    expect(
      () => nearestPanelDetent(10, const [20, 10]),
      throwsArgumentError,
      reason: '统一要求顶边坐标递增，避免各页面自行解释方向',
    );
  });
}
