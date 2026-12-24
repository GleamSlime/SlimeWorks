import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 米家用电统计首屏骨架：设备胶囊 → 汇总指标网格 → 电量卡 → 趋势卡 → 对比卡。
class MijiaStatsSkeleton extends StatelessWidget {
  const MijiaStatsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: SingleChildScrollView(
        key: const ValueKey('mijia-stats-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: mobileContentPadding(context, EdgeInsets.all(m.kSpace16)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Wrap(
              spacing: m.kSpace8,
              runSpacing: m.kSpace8,
              children: [
                for (var i = 0; i < 3; i++)
                  SkeletonLine(
                    width: scaleW(88),
                    height: m.kSpace32,
                    radius: m.radiusPill,
                  ),
              ],
            ),
            SizedBox(height: m.kSpace12),
            LayoutBuilder(
              builder: (context, constraints) {
                final spacing = m.kSpace10;
                var columns =
                    ((constraints.maxWidth + spacing) /
                            (scaleW(132) + spacing))
                        .floor();
                if (columns < 2) columns = 2;
                if (columns > 6) columns = 6;
                final rows = <Widget>[];
                for (var i = 0; i < 6; i += columns) {
                  rows.add(
                    Padding(
                      padding: EdgeInsets.only(
                        bottom: i + columns < 6 ? spacing : 0,
                      ),
                      child: Row(
                        children: [
                          for (var c = 0; c < columns; c++) ...[
                            if (c > 0) SizedBox(width: spacing),
                            Expanded(
                              child: i + c < 6
                                  ? SkeletonCard(
                                      height: scaleW(84),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          SkeletonLine(
                                            width: m.kSpace40,
                                            height: m.kSpace10,
                                          ),
                                          SizedBox(height: m.kSpace10),
                                          SkeletonLine(
                                            width: m.kSpace64,
                                            height: m.kSpace18,
                                          ),
                                          Spacer(),
                                          SkeletonLine(
                                            width: m.kSpace48,
                                            height: scaleW(9),
                                          ),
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
            SizedBox(height: m.kSpace12),
            SkeletonCard(
              key: const ValueKey('mijia-stats-skeleton-energy'),
              height: scaleW(220),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: scaleW(88), height: scaleW(13)),
                      Spacer(),
                      SkeletonLine(
                        width: m.kSpace64,
                        height: m.kSpace24,
                      ),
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
            SkeletonCard(
              key: const ValueKey('mijia-stats-skeleton-trend'),
              height: scaleW(240),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(width: scaleW(88), height: scaleW(13)),
                      Spacer(),
                      SkeletonLine(
                        width: m.kSpace48,
                        height: m.kSpace20,
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace16),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        for (var i = 0; i < 10; i++) ...[
                          if (i > 0) SizedBox(width: m.kSpace5),
                          Expanded(
                            child: FractionallySizedBox(
                              heightFactor: 0.25 + (i % 4) * 0.18,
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
            SkeletonCard(
              key: const ValueKey('mijia-stats-skeleton-compare'),
              height: scaleW(200),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SkeletonLine(width: scaleW(88), height: scaleW(13)),
                  SizedBox(height: m.kSpace16),
                  SkeletonLine(
                    width: double.infinity,
                    height: m.kSpace12,
                  ),
                  SizedBox(height: m.kSpace10),
                  SkeletonLine(
                    width: double.infinity,
                    height: m.kSpace12,
                  ),
                  SizedBox(height: m.kSpace10),
                  SkeletonLine(width: scaleW(160), height: m.kSpace12),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
