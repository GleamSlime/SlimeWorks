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
            const _PowerStatsCardSkeleton(
              key: ValueKey('power-stats-skeleton-hero'),
              height: 168,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: 64, height: 11),
                      Spacer(),
                      SkeletonLine(width: 52, height: 20),
                    ],
                  ),
                  SizedBox(height: 16),
                  SkeletonLine(width: 132, height: 28),
                  SizedBox(height: 12),
                  SkeletonLine(width: double.infinity, height: 32),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            const _PowerStatsCardSkeleton(
              key: ValueKey('power-stats-skeleton-status'),
              height: 72,
              child: Row(
                children: [
                  Expanded(child: SkeletonLine(width: double.infinity, height: 12)),
                  SizedBox(width: 14),
                  SkeletonLine(width: 56, height: 26),
                  SizedBox(width: 14),
                  SkeletonLine(width: 56, height: 26),
                  SizedBox(width: 14),
                  SkeletonLine(width: 56, height: 26),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            const _PowerStatsCardSkeleton(
              key: ValueKey('power-stats-skeleton-live'),
              height: 230,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: 88, height: 13),
                      Spacer(),
                      SkeletonLine(width: 72, height: 24),
                    ],
                  ),
                  SizedBox(height: 16),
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
              height: 220,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: 88, height: 11),
                      Spacer(),
                      SkeletonLine(width: 40, height: 18),
                      SizedBox(width: 6),
                      SkeletonLine(width: 40, height: 18),
                    ],
                  ),
                  SizedBox(height: 14),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < 12; i++) ...[
                          if (i > 0) const SizedBox(width: 4),
                          Expanded(
                            child: FractionallySizedBox(
                              heightFactor: 0.25 + (i % 5) * 0.14,
                              child: const SkeletonLine(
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
              height: 120,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: 88, height: 11),
                  SizedBox(height: 12),
                  Expanded(
                    child: Row(
                      children: [
                        for (var i = 0; i < 5; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          const Expanded(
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
                                  ? const _PowerStatsCardSkeleton(
                                      height: 104,
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SkeletonLine(width: 48, height: 11),
                                          SizedBox(height: 12),
                                          SkeletonLine(width: 72, height: 18),
                                          Spacer(),
                                          SkeletonLine(width: 56, height: 10),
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
            const _PowerStatsCardSkeleton(
              key: ValueKey('power-stats-skeleton-config'),
              height: 180,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: 88, height: 13),
                  SizedBox(height: 16),
                  SkeletonLine(width: double.infinity, height: 40),
                  SizedBox(height: 10),
                  SkeletonLine(width: double.infinity, height: 40),
                  SizedBox(height: 10),
                  SkeletonLine(width: 120, height: 24),
                ],
              ),
            ),
            SizedBox(height: m.kSpace12),
            const _PowerStatsCardSkeleton(
              key: ValueKey('power-stats-skeleton-log'),
              height: 160,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: 88, height: 13),
                  SizedBox(height: 16),
                  SkeletonLine(width: double.infinity, height: 11),
                  SizedBox(height: 8),
                  SkeletonLine(width: double.infinity, height: 11),
                  SizedBox(height: 8),
                  SkeletonLine(width: 160, height: 11),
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
