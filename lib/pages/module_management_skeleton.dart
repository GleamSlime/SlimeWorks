import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 模块管理首屏骨架：与真实 `_buildModuleCard` 的 Card 结构一致。
///
/// 每张卡包含左侧模块图标、名称/状态徽章/版本、右上菜单，三列信息项，
/// 以及底部操作按钮；列表 padding 和卡片间距与真实列表相同。
class ModuleManagementSkeleton extends StatelessWidget {
  const ModuleManagementSkeleton({super.key, this.itemCount = 4});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: ListView.builder(
        key: const ValueKey('module-management-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.all(m.kSpace16),
        itemCount: itemCount,
        itemBuilder: (context, index) {
          return Card(
            margin: EdgeInsets.only(bottom: m.kSpace12),
            child: Padding(
              padding: EdgeInsets.all(m.kSpace16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SkeletonLine(
                        width: m.kSpace32,
                        height: m.kSpace32,
                        radius: m.radius8,
                      ),
                      SizedBox(width: m.kSpace12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                SkeletonLine(
                                  width: scaleW(112),
                                  height: m.fontSize15,
                                ),
                                SizedBox(width: m.kSpace8),
                                SkeletonLine(
                                  width: scaleW(44),
                                  height: m.kSpace20,
                                  radius: m.radiusPill,
                                ),
                              ],
                            ),
                            SizedBox(height: m.kSpace4),
                            SkeletonLine(
                              width: scaleW(72),
                              height: m.fontSize12,
                            ),
                          ],
                        ),
                      ),
                      SizedBox(width: m.kSpace8),
                      SkeletonCircle(size: m.kSpace24),
                    ],
                  ),
                  SizedBox(height: m.kSpace12),
                  Row(
                    children: [
                      for (var i = 0; i < 3; i++) ...[
                        if (i > 0) SizedBox(width: m.kSpace12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              SkeletonLine(
                                width: scaleW(36),
                                height: m.fontSize10,
                              ),
                              SizedBox(height: m.kSpace4),
                              FractionallySizedBox(
                                widthFactor: 0.72,
                                child: SkeletonLine(height: m.fontSize12),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                  SizedBox(height: m.kSpace12),
                  Row(
                    children: [
                      SkeletonLine(
                        width: scaleW(88),
                        height: m.kSpace32,
                        radius: m.radiusControl,
                      ),
                      SizedBox(width: m.kSpace8),
                      SkeletonLine(
                        width: scaleW(88),
                        height: m.kSpace32,
                        radius: m.radiusControl,
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
