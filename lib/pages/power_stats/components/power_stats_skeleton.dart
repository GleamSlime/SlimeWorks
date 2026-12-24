import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 电力统计首屏骨架：按真实页面的卡片顺序与高度排布。
///
/// Hero 余额卡 → 状态条 → 实时电表卡 → 分时段柱状带 → 峰值时段 →
/// 维度网格（2 列）→ 配置卡 → 日志卡，外层 padding 与真实滚动区一致。
class PowerStatsSkeleton extends StatelessWidget {
  const PowerStatsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: SingleChildScrollView(
        key: const ValueKey('power-stats-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: mobileContentPadding(context, EdgeInsets.all(m.kSpace16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-hero'),
              height: scaleW(168),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: m.kSpace64, height: scaleW(11)),
                      const Spacer(),
                      SkeletonLine(width: scaleW(52), height: m.kSpace20),
                    ],
                  ),
                  SizedBox(height: m.kSpace16),
                  SkeletonLine(width: scaleW(132), height: scaleW(28)),
                  SizedBox(height: m.kSpace12),
                  SkeletonLine(width: double.infinity, height: m.kSpace32),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-status'),
              height: scaleW(72),
              child: Row(
                children: [
                  Expanded(child: SkeletonLine(width: double.infinity, height: m.kSpace12)),
                  SizedBox(width: m.kSpace14),
                  SkeletonLine(width: m.kSpace56, height: scaleW(26)),
                  SizedBox(width: m.kSpace14),
                  SkeletonLine(width: m.kSpace56, height: scaleW(26)),
                  SizedBox(width: m.kSpace14),
                  SkeletonLine(width: m.kSpace56, height: scaleW(26)),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-live'),
              height: scaleW(230),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: scaleW(88), height: scaleW(13)),
                      const Spacer(),
                      SkeletonLine(width: scaleW(72), height: m.kSpace24),
                    ],
                  ),
                  SizedBox(height: m.kSpace16),
                  Expanded(
                    child: SkeletonLine(
                      width: double.infinity,
                      height: double.infinity,
                      radius: BorderRadius.zero,
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-tape'),
              height: scaleW(220),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: scaleW(88), height: scaleW(11)),
                      const Spacer(),
                      SkeletonLine(width: m.kSpace40, height: m.kSpace18),
                      SizedBox(width: m.kSpace6),
                      SkeletonLine(width: m.kSpace40, height: m.kSpace18),
                    ],
                  ),
                  SizedBox(height: m.kSpace14),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < 12; i++) ...[
                          if (i > 0) SizedBox(width: m.kSpace4),
                          Expanded(
                            child: FractionallySizedBox(
                              heightFactor: 0.25 + (i % 5) * 0.14,
                              child: SkeletonLine(
                                width: double.infinity,
                                height: double.infinity,
                                radius: BorderRadius.zero,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-top-slots'),
              height: scaleW(120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: scaleW(88), height: scaleW(11)),
                  SizedBox(height: m.kSpace12),
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 0; i < 5; i++) ...[
                          if (i > 0) SizedBox(width: m.kSpace8),
                          Expanded(
                            child: SkeletonLine(
                              width: double.infinity,
                              height: double.infinity,
                              radius: BorderRadius.zero,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace16),
            LayoutBuilder(
              builder: (context, constraints) {
                final columns = constraints.maxWidth >= scaleW(560) ? 3 : 2;
                final rows = <Widget>[];
                for (var i = 0; i < 6; i += columns) {
                  rows.add(
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i + columns < 6 ? m.kSpace12 : 0,
                      ),
                      child: Row(
                        children: [
                          for (var c = 0; c < columns; c++) ...[
                            if (c > 0) SizedBox(width: m.kSpace12),
                            Expanded(
                              child: i + c < 6
                                  ? _PowerStatsCardSkeleton(
                                      height: scaleW(104),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SkeletonLine(width: m.kSpace48, height: scaleW(11)),
                                          SizedBox(height: m.kSpace12),
                                          SkeletonLine(width: scaleW(72), height: m.kSpace18),
                                          const Spacer(),
                                          SkeletonLine(width: m.kSpace56, height: m.kSpace10),
                                        ],
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ],
                      ),
                    ),
                  );
                }
                return Column(children: rows);
              },
            ),
            SizedBox(height: m.kSpace16),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-config'),
              height: scaleW(180),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: scaleW(88), height: scaleW(13)),
                  SizedBox(height: m.kSpace16),
                  SkeletonLine(width: double.infinity, height: m.kSpace40),
                  SizedBox(height: m.kSpace10),
                  SkeletonLine(width: double.infinity, height: m.kSpace40),
                  SizedBox(height: m.kSpace10),
                  SkeletonLine(width: scaleW(120), height: m.kSpace24),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            _PowerStatsCardSkeleton(
              key: const ValueKey('power-stats-skeleton-log'),
              height: scaleW(160),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: scaleW(88), height: scaleW(13)),
                  SizedBox(height: m.kSpace16),
                  SkeletonLine(width: double.infinity, height: scaleW(11)),
                  SizedBox(height: m.kSpace8),
                  SkeletonLine(width: double.infinity, height: scaleW(11)),
                  SizedBox(height: m.kSpace8),
                  SkeletonLine(width: scaleW(160), height: scaleW(11)),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PowerStatsCardSkeleton extends StatelessWidget {
  const _PowerStatsCardSkeleton({
    super.key,
    required this.height,
    required this.child,
  });

  final double height;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return SkeletonCard(height: height, child: child);
  }
}
