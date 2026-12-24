import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// Sentry 日志首屏骨架：顶部计数徽章 + 事件卡片列表。
///
/// 每张卡片保留左侧级别指示条、徽章行、两行消息、来源行与右侧删除入口，
/// 与真实 `SentryLogList` 的事件卡结构一致。
class SentryLogListSkeleton extends StatelessWidget {
  const SentryLogListSkeleton({super.key, this.itemCount = 7});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return AppSkeleton(
      child: Column(
        key: const ValueKey('sentry-log-list-skeleton'),
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
            child: Row(
              children: [
                SkeletonLine(
                  width: scaleW(64),
                  height: m.kSpace24,
                  radius: m.radius4,
                ),
                const Spacer(),
                SkeletonLine(
                  width: scaleW(72),
                  height: m.kSpace24,
                  radius: m.radiusControl,
                ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace4),
          Expanded(
            child: ListView.builder(
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
              itemCount: itemCount,
              itemBuilder: (context, index) {
                return Padding(
                  padding: EdgeInsets.only(bottom: m.kSpace6),
                  child: Container(
                    clipBehavior: Clip.antiAlias,
                    decoration: AppCard.glassDecoration(
                      context,
                      borderRadius: m.radiusCard,
                    ),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // 左侧级别指示条
                          Container(
                            width: scaleW(4),
                            color: s.surfaceSunken,
                          ),
                          Expanded(
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                m.kSpace12,
                                m.kSpace10,
                                m.kSpace8,
                                m.kSpace10,
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      SkeletonLine(
                                        width: scaleW(44),
                                        height: m.kSpace18,
                                        radius: m.radius4,
                                      ),
                                      SizedBox(width: m.kSpace6),
                                      SkeletonLine(
                                        width: scaleW(32),
                                        height: m.kSpace18,
                                        radius: m.radius4,
                                      ),
                                      const Spacer(),
                                      SkeletonLine(
                                        width: scaleW(64),
                                        height: m.fontSize10,
                                      ),
                                    ],
                                  ),
                                  SizedBox(height: m.kSpace4),
                                  SkeletonLine(
                                    width: double.infinity,
                                    height: m.kSpace12,
                                  ),
                                  SizedBox(height: m.kSpace4),
                                  FractionallySizedBox(
                                    widthFactor: 0.72,
                                    child: SkeletonLine(height: m.fontSize12),
                                  ),
                                  SizedBox(height: m.kSpace4),
                                  Row(
                                    children: [
                                      SkeletonCircle(size: m.kSpace10),
                                      SizedBox(width: m.kSpace4),
                                      SkeletonLine(
                                        width: scaleW(120),
                                        height: m.fontSize10,
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          Padding(
                            padding: EdgeInsets.only(right: m.kSpace4),
                            child: SkeletonCircle(size: m.kSpace24),
                          ),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}
