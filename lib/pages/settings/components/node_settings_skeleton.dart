import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 节点设置首屏骨架：本机节点玻璃卡 + 远程节点玻璃行。
///
/// 内边距、卡片圆角、行高与真实 `NodeSettingsTab` 保持一致，加载完成后
/// 不会从通用列表卡跳成设置页的玻璃分区。
class NodeSettingsSkeleton extends StatelessWidget {
  const NodeSettingsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: SingleChildScrollView(
        key: const ValueKey('node-settings-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: mobileContentPadding(
          context,
          EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace16),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                SkeletonLine(
                  width: m.kSpace16,
                  height: m.kSpace16,
                  radius: m.radius4,
                ),
                SizedBox(width: m.kSpace6),
                SkeletonLine(width: scaleW(64), height: m.fontSize13),
              ],
            ),
            SizedBox(height: m.kSpace12),
            // 本机节点服务卡片
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(m.kSpace16),
              decoration: AppCard.glassDecoration(
                context,
                borderRadius: m.radius12,
              ),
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
                      SizedBox(width: m.kSpace10),
                      Expanded(
                        child: SkeletonLine(
                          width: double.infinity,
                          height: m.kSpace14,
                        ),
                      ),
                      SkeletonLine(
                        width: m.kSpace40,
                        height: m.kSpace24,
                        radius: m.radiusPill,
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace12),
                  SkeletonLine(
                    width: double.infinity,
                    height: m.kSpace44,
                    radius: m.radiusControl,
                  ),
                  SizedBox(height: m.kSpace8),
                  SkeletonLine(
                    width: double.infinity,
                    height: m.kSpace44,
                    radius: m.radiusControl,
                  ),
                  SizedBox(height: m.kSpace12),
                  SkeletonLine(width: scaleW(96), height: m.fontSize13),
                  SizedBox(height: m.kSpace8),
                  SkeletonLine(
                    width: double.infinity,
                    height: m.kSpace44,
                    radius: m.radiusControl,
                  ),
                ],
              ),
            ),
            SizedBox(height: m.kSpace16),
            // 远程节点区标题
            Row(
              children: [
                Expanded(
                  child: SkeletonLine(width: scaleW(96), height: m.fontSize15),
                ),
                SizedBox(width: m.kSpace8),
                SkeletonLine(
                  width: m.kSpace32,
                  height: m.kSpace32,
                  radius: m.radius8,
                ),
              ],
            ),
            SizedBox(height: m.kSpace12),
            for (var i = 0; i < 3; i++) ...[
              Container(
                margin: EdgeInsets.only(bottom: m.kSpace8),
                decoration: AppCard.glassDecoration(
                  context,
                  borderRadius: m.radius12,
                ),
                child: ClipRRect(
                  borderRadius: m.radius12,
                  child: Row(
                    children: [
                      // 左侧状态色条
                      SkeletonLine(
                        width: m.kSpace4,
                        height: scaleH(72),
                        radius: BorderRadius.zero,
                      ),
                      Expanded(
                        child: Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: m.kSpace16,
                            vertical: m.kSpace12,
                          ),
                          child: Row(
                            children: [
                              SkeletonLine(
                                width: m.kSpace44,
                                height: m.kSpace24,
                                radius: m.radiusPill,
                              ),
                              SizedBox(width: m.kSpace12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Expanded(
                                          child: SkeletonLine(
                                            width: double.infinity,
                                            height: m.fontSize14,
                                          ),
                                        ),
                                        SizedBox(width: m.kSpace8),
                                        SkeletonLine(
                                          width: scaleW(56),
                                          height: m.kSpace20,
                                          radius: m.radiusPill,
                                        ),
                                      ],
                                    ),
                                    SizedBox(height: m.kSpace6),
                                    FractionallySizedBox(
                                      widthFactor: 0.68,
                                      child: SkeletonLine(
                                        height: m.fontSize12,
                                      ),
                                    ),
                                    SizedBox(height: m.kSpace4),
                                    FractionallySizedBox(
                                      widthFactor: 0.44,
                                      child: SkeletonLine(
                                        height: m.fontSize12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              SizedBox(width: m.kSpace8),
                              SkeletonCircle(size: m.kSpace24),
                              SizedBox(width: m.kSpace4),
                              SkeletonCircle(size: m.kSpace24),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
