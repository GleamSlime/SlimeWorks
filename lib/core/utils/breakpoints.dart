/// 布局断点的唯一出处。
///
/// `600` 这个阈值原本散落在布局提供者、阅读器、视频播放条等十余处，比较符也
/// 不统一（`<` / `<=` / `>` 混用），窗口正好 600 宽时各页面结论会互相打架。
/// 统一为「宽度 ≤ [kPhoneMaxWidth] 即手机档」，其余位置一律走 [isPhoneWidth]。
const double kPhoneMaxWidth = 600;

/// 宽度是否落在手机档（移动布局 / 移动缩放基准 / 单列排布）。
bool isPhoneWidth(double width) => width <= kPhoneMaxWidth;

/// 平板档上限：超过即桌面档。
const double kTabletMaxWidth = 1024;

/// 宽度是否落在平板档（iPad 全屏 / 分屏 / 横屏大屏手机）。
bool isTabletWidth(double width) => width > kPhoneMaxWidth && width <= kTabletMaxWidth;

/// 网格列数按可用宽度选档。
///
/// 列数原本按 `PlatformUtil.isDesktop` 分叉，iPad 全屏和横屏 iPhone 只能拿到手机档，
/// 卡片被拉得巨大；改成按宽度后各档只看视口，不再看平台。
int gridColumnsFor(
  double width, {
  required int phone,
  required int tablet,
  required int desktop,
}) {
  if (isPhoneWidth(width)) return phone;
  if (isTabletWidth(width)) return tablet;
  return desktop;
}
