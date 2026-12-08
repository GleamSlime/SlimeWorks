/// 布局断点的唯一出处。
///
/// `600` 这个阈值原本散落在布局提供者、阅读器、视频播放条等十余处，比较符也
/// 不统一（`<` / `<=` / `>` 混用），窗口正好 600 宽时各页面结论会互相打架。
/// 统一为「宽度 ≤ [kPhoneMaxWidth] 即手机档」，其余位置一律走 [isPhoneWidth]。
const double kPhoneMaxWidth = 600;

/// 宽度是否落在手机档（移动布局 / 移动缩放基准 / 单列排布）。
bool isPhoneWidth(double width) => width <= kPhoneMaxWidth;
