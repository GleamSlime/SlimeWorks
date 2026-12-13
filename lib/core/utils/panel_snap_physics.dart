import 'package:flutter/physics.dart';

/// 面板松手后的统一选档规则。
///
/// [detents] 按面板顶边在屏幕空间从上到下排列，坐标严格递增
/// （例如高档 29、中档 235、低档 375 应传 `[29, 235, 375]`）。
/// 手势 `dy` 向下为正，因此下标越大、面板越低。
/// 先按抛掷速度预测终点，再吸附到最近停点，
/// 因此一次足够快的甩动可以跨越多档，而不是每个页面固定只跳一档。
int resolvePanelDetent({
  required double position,
  required double velocity,
  required List<double> detents,
  double frictionDrag = 0.135,
}) {
  if (detents.isEmpty) {
    throw ArgumentError.value(detents, 'detents', '至少需要一个停点');
  }
  for (var i = 1; i < detents.length; i++) {
    if (detents[i] <= detents[i - 1]) {
      throw ArgumentError.value(detents, 'detents', '顶边坐标必须严格递增');
    }
  }
  if (velocity == 0) return nearestPanelDetent(position, detents);

  final simulation = FrictionSimulation(frictionDrag, position, velocity);
  final projected = simulation.finalX.clamp(detents.first, detents.last);
  return nearestPanelDetent(projected.toDouble(), detents);
}

/// 返回距离 [position] 最近的停点下标；距离相同时取较高的一档（下标更小）。
/// 调用方需保证 [detents] 按顶边坐标严格递增。
int nearestPanelDetent(double position, List<double> detents) {
  if (detents.isEmpty) {
    throw ArgumentError.value(detents, 'detents', '至少需要一个停点');
  }
  for (var i = 1; i < detents.length; i++) {
    if (detents[i] <= detents[i - 1]) {
      throw ArgumentError.value(detents, 'detents', '顶边坐标必须严格递增');
    }
  }
  var best = 0;
  var bestDistance = (position - detents.first).abs();
  for (var i = 1; i < detents.length; i++) {
    final distance = (position - detents[i]).abs();
    if (distance < bestDistance) {
      best = i;
      bestDistance = distance;
    }
  }
  return best;
}

/// 弹簧参数：临界阻尼附近保留少量回弹，避免面板像弹窗一样硬停。
SpringDescription panelSpringDescription() =>
    SpringDescription.withDampingRatio(mass: 1, stiffness: 320, ratio: 0.92);
