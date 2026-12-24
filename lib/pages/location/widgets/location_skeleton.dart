import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 虚拟定位首屏骨架。
///
/// 与 [LocationBody] 的真实工作区共用同一套断点（1080）、左右栏宽度
/// （310 / 280）、地图高度（360）与间距，避免加载完成时地图和两侧面板跳动。
class LocationSkeleton extends StatelessWidget {
  const LocationSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 1080;
          if (wide) {
            return Padding(
              padding: EdgeInsets.all(m.kSpace16),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  SizedBox(
                    width: scaleW(310),
                    child: const SingleChildScrollView(
                      physics: NeverScrollableScrollPhysics(),
                      child: _ControlPanelSkeleton(),
                    ),
                  ),
                  SizedBox(width: m.kSpace16),
                  const Expanded(flex: 3, child: _MapSkeleton()),
                  SizedBox(width: m.kSpace16),
                  SizedBox(
                    width: scaleW(280),
                    child: const SingleChildScrollView(
                      physics: NeverScrollableScrollPhysics(),
                      child: _HistoryPanelSkeleton(),
                    ),
                  ),
                ],
              ),
            );
          }
          return SingleChildScrollView(
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.all(m.kSpace12),
            child: Column(
              children: [
                const SizedBox(height: 360, child: _MapSkeleton()),
                SizedBox(height: m.kSpace12),
                const _ControlPanelSkeleton(),
                SizedBox(height: m.kSpace12),
                const _HistoryPanelSkeleton(),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _MapSkeleton extends StatelessWidget {
  const _MapSkeleton();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      key: const ValueKey('location-map-skeleton'),
      clipBehavior: Clip.antiAlias,
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius16),
      child: Stack(
        fit: StackFit.expand,
        children: [
          const SkeletonLine(
            width: double.infinity,
            height: double.infinity,
            radius: BorderRadius.zero,
          ),
          Positioned(
            left: m.kSpace12,
            right: m.kSpace12,
            top: m.kSpace12,
            child: Container(
              height: m.kSpace44,
              padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
              decoration: BoxDecoration(
                color: s.surfaceRaised,
                borderRadius: BorderRadius.circular(scaleR(12)),
                border: Border.all(color: s.border),
              ),
              child: Row(
                children: [
                  SkeletonCircle(size: m.iconSize18),
                  SizedBox(width: m.kSpace8),
                  Expanded(
                    child: SkeletonLine(
                      width: double.infinity,
                      height: m.kSpace12,
                    ),
                  ),
                  SizedBox(width: m.kSpace8),
                  SkeletonCircle(size: m.iconSize18),
                ],
              ),
            ),
          ),
          Positioned(
            right: m.kSpace10,
            bottom: m.kSpace8,
            child: SkeletonLine(
              width: scaleW(128),
              height: m.fontSize10,
              radius: m.radius4,
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlPanelSkeleton extends StatelessWidget {
  const _ControlPanelSkeleton();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('location-controls-skeleton'),
      padding: EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SkeletonLine(width: scaleW(96), height: m.fontSize15),
          SizedBox(height: m.kSpace12),
          SkeletonLine(
            width: double.infinity,
            height: m.kSpace44,
            radius: m.radiusControl,
          ),
          SizedBox(height: m.kSpace8),
          Row(
            children: [
              SkeletonLine(
                width: scaleW(96),
                height: m.kSpace40,
                radius: m.radiusControl,
              ),
              SizedBox(width: m.kSpace8),
              SkeletonLine(
                width: scaleW(96),
                height: m.kSpace40,
                radius: m.radiusControl,
              ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          SkeletonLine(width: double.infinity, height: m.fontSize12),
          SizedBox(height: m.kSpace4),
          FractionallySizedBox(
            widthFactor: 0.72,
            child: SkeletonLine(height: m.fontSize12),
          ),
          SizedBox(height: m.kSpace16),
          Row(
            children: [
              Expanded(
                child: SkeletonLine(
                  width: double.infinity,
                  height: m.kSpace44,
                  radius: m.radiusControl,
                ),
              ),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: SkeletonLine(
                  width: double.infinity,
                  height: m.kSpace44,
                  radius: m.radiusControl,
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace8),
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
          SizedBox(height: m.kSpace16),
          for (var i = 0; i < 3; i++) ...[
            SkeletonLine(
              width: double.infinity,
              height: m.kSpace40,
              radius: m.radiusControl,
            ),
            if (i < 2) SizedBox(height: m.kSpace8),
          ],
          SizedBox(height: m.kSpace12),
          Row(
            children: [
              SkeletonCircle(size: scaleS(10)),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: SkeletonLine(
                  width: double.infinity,
                  height: scaleW(11),
                ),
              ),
            ],
          ),
          SizedBox(height: m.kSpace12),
          SkeletonLine(width: double.infinity, height: m.fontSize11),
          SizedBox(height: m.kSpace4),
          FractionallySizedBox(
            widthFactor: 0.82,
            child: SkeletonLine(height: m.fontSize11),
          ),
        ],
      ),
    );
  }
}

class _HistoryPanelSkeleton extends StatelessWidget {
  const _HistoryPanelSkeleton();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Container(
      key: const ValueKey('location-history-skeleton'),
      padding: EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: SkeletonLine(width: scaleW(96), height: m.fontSize15),
              ),
              SizedBox(width: m.kSpace8),
              SkeletonCircle(size: m.iconSize24),
            ],
          ),
          SizedBox(height: m.kSpace8),
          for (var i = 0; i < 4; i++)
            Padding(
              padding: EdgeInsets.symmetric(vertical: m.kSpace6),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonLine(width: scaleW(112), height: m.fontSize13),
                        SizedBox(height: m.kSpace6),
                        SkeletonLine(width: scaleW(84), height: m.fontSize11),
                      ],
                    ),
                  ),
                  SizedBox(width: m.kSpace8),
                  SkeletonCircle(size: m.iconSize22),
                  SizedBox(width: m.kSpace4),
                  SkeletonCircle(size: m.iconSize22),
                ],
              ),
            ),
        ],
      ),
    );
  }
}
