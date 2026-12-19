import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 状态页演示：加载、空态、错误重试与骨架屏。
class StateLabSection extends StatefulWidget {
  const StateLabSection({super.key});

  @override
  State<StateLabSection> createState() => _StateLabSectionState();
}

class _StateLabSectionState extends State<StateLabSection> {
  int _retryCount = 0;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return LabPageBody(
      children: [
        LabCard(
          title: '加载与空状态',
          subtitle: 'AppLoading / EmptyState',
          children: [
            const LabPreviewBox(
              height: 116,
              child: AppLoading(message: '正在加载（AppLoading）'),
            ),
            SizedBox(height: m.kSpace12),
            LabPreviewBox(
              child: EmptyState(
                title: '暂无内容',
                description: 'EmptyState 空状态示例',
                icon: StrokeIcons.inbox,
                compact: true,
                action: OutlinedButton(
                  key: const ValueKey('lab-state-empty-action'),
                  onPressed: () => AppFeedback.info('点击了空状态操作'),
                  child: const Text('新建内容'),
                ),
              ),
            ),
          ],
        ),
        LabCard(
          title: '错误态与重试',
          subtitle: 'AsyncErrorView / AppError',
          children: [
            LabPreviewBox(
              child: AsyncErrorView(
                error: const AppError(
                  kind: AppErrorKind.timeout,
                  message: '模拟请求超时，点击重试',
                ),
                compact: true,
                title: '模拟错误态',
                onRetry: () {
                  setState(() => _retryCount++);
                  AppFeedback.info('已触发重试');
                },
              ),
            ),
            SizedBox(height: m.kSpace8),
            Text(
              _retryCount == 0 ? '尚未重试' : '已重试 $_retryCount 次',
              key: const ValueKey('lab-state-retry-count'),
              style: AppTextStyles.caption(context),
            ),
          ],
        ),
        LabCard(
          title: '骨架屏',
          subtitle: 'AppSkeleton / SkeletonCard / SkeletonLine',
          children: const [
            LabPreviewBox(
              padding: EdgeInsets.zero,
              child: AppSkeleton(
                child: SkeletonCard(height: 112),
              ),
            ),
          ],
        ),
      ],
    );
  }
}
