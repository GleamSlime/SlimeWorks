import 'dart:math' as math;

/// 书库封面解码宽度：按实际显示像素计算，并受预览宽度上限约束。
///
/// [previewWidth] 与媒体设置一致，0 表示按原图解码；传 null 表示没有用户上限，
/// 但仍按实际显示尺寸解码。返回 null 时不附加 ResizeImage。
/// 显示尺寸尚未量出时退回 [fallbackWidth]，避免首帧按原图解码。
int? libraryCoverDecodeWidth({
  required double logicalWidth,
  required double devicePixelRatio,
  required num? previewWidth,
  int fallbackWidth = 480,
  int minWidth = 48,
}) {
  if (previewWidth == 0) return null;

  const quantum = 32;
  final limit = previewWidth != null && previewWidth > 0 ? previewWidth.round() : null;
  var width = fallbackWidth;
  if (logicalWidth > 0 && logicalWidth.isFinite) {
    final dpr = devicePixelRatio > 0 ? devicePixelRatio : 1.0;
    width = math.max(minWidth, (logicalWidth * dpr).ceil());
  }
  // 窗口拖动时避免每个像素都生成新的 ResizeImage key。
  width = ((width + quantum - 1) ~/ quantum) * quantum;
  if (limit != null && width > limit) return limit;
  return width;
}
