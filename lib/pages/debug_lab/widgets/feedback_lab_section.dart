import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 实验室常驻消息键，离开页面时统一清理，避免停留到其他页面。
const List<String> kLabMessageKeys = <String>[
  'lab-message-info',
  'lab-message-success',
  'lab-message-warning',
  'lab-message-error',
  'lab-message-actions',
  'lab-message-sticky',
];

/// 反馈浮层演示：Toast 与 Message 的公共入口。
class FeedbackLabSection extends StatelessWidget {
  const FeedbackLabSection({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final gap = SizedBox(height: m.kSpace12);
    return LabPageBody(
      children: [
        LabCard(
          title: 'Toast 类型',
          subtitle: 'AppFeedback.success / error / warning / info',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-toast-success'),
                  label: '成功 Toast',
                  method: 'AppFeedback.success',
                  onPressed: () => AppFeedback.success(
                    '操作成功',
                    body: '保存已完成（模拟）',
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-error'),
                  label: '失败 Toast',
                  method: 'AppFeedback.error',
                  onPressed: () => AppFeedback.error(
                    '操作失败',
                    body: '请稍后重试（模拟）',
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-warning'),
                  label: '警告 Toast',
                  method: 'AppFeedback.warning',
                  onPressed: () => AppFeedback.warning(
                    '注意风险',
                    body: '当前设置可能影响性能（模拟）',
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-info'),
                  label: '信息 Toast',
                  method: 'AppFeedback.info',
                  onPressed: () => AppFeedback.info(
                    '提示信息',
                    body: '普通信息提示（模拟）',
                  ),
                ),
              ],
            ),
          ],
        ),
        LabCard(
          title: 'Toast 变体',
          subtitle: '长文案、多行、带操作与连续叠加',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-toast-long'),
                  label: '长文案 Toast',
                  method: 'AppFeedback.info(body: 长文案)',
                  onPressed: () => AppFeedback.info(
                    '这是一条较长的提示标题，用于检查文本换行与布局是否稳定',
                    body: '这是一段较长的提示正文，包含更多说明文字，用于观察 Toast 的'
                        '宽度限制、换行和省略表现是否正常，不应溢出或遮挡操作区。',
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-multiline'),
                  label: '多行 Toast',
                  method: 'AppFeedback.info(body: 含 \\n)',
                  onPressed: () => AppFeedback.info(
                    '多行提示',
                    body: '第一行：解析完成\n第二行：校验通过\n第三行：等待确认',
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-action'),
                  label: '带操作 Toast',
                  method: 'AppFeedback.info(action: FeedbackAction)',
                  onPressed: () => AppFeedback.info(
                    '可撤销操作',
                    body: '点击右侧按钮测试操作回调',
                    action: FeedbackAction(
                      id: 'lab-toast-undo',
                      label: '撤销',
                      onPressed: () async {
                        AppFeedback.success('已撤销');
                      },
                    ),
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-toast-stack'),
                  label: '连续叠加 Toast',
                  method: 'AppFeedback.info × 5',
                  onPressed: () {
                    for (var i = 0; i < 5; i++) {
                      AppFeedback.info('连续叠加 ${i + 1}');
                    }
                  },
                ),
              ],
            ),
          ],
        ),
        LabCard(
          title: 'Message 类型',
          subtitle: 'AppFeedback.showMessage / clearMessage',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-message-info'),
                  label: '信息 Message',
                  method: 'AppFeedback.showMessage(info)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-info',
                    title: 'Message 信息',
                    body: '带副标题的常驻消息说明',
                    tone: FeedbackTone.info,
                    duration: null,
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-message-success'),
                  label: '成功 Message',
                  method: 'AppFeedback.showMessage(success)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-success',
                    title: 'Message 成功',
                    body: '同步已完成（模拟）',
                    tone: FeedbackTone.success,
                    duration: null,
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-message-warning'),
                  label: '警告 Message',
                  method: 'AppFeedback.showMessage(warning)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-warning',
                    title: 'Message 警告',
                    body: '存储空间不足（模拟）',
                    tone: FeedbackTone.warning,
                    duration: null,
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-message-error'),
                  label: '失败 Message',
                  method: 'AppFeedback.showMessage(error)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-error',
                    title: 'Message 失败',
                    body: '请求未完成（模拟）',
                    tone: FeedbackTone.error,
                    duration: null,
                  ),
                ),
              ],
            ),
            gap,
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              children: [
                LabAction(
                  buttonKey: const ValueKey('lab-message-actions'),
                  label: '可关闭 + 取消 Message',
                  method: 'AppFeedback.showMessage(dismissible, actions)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-actions',
                    title: 'Message 带关闭与取消',
                    body: '点击右上角关闭或底部取消',
                    tone: FeedbackTone.info,
                    duration: null,
                    actions: [
                      FeedbackAction(
                        id: 'lab-message-cancel',
                        label: '取消',
                        onPressed: () async {
                          AppFeedback.clearMessage('lab-message-actions');
                          AppFeedback.info('已取消消息');
                        },
                      ),
                    ],
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-message-sticky'),
                  label: '不可关闭 Message',
                  method: 'AppFeedback.showMessage(dismissible: false)',
                  onPressed: () => AppFeedback.showMessage(
                    key: 'lab-message-sticky',
                    title: 'Message 不可关闭',
                    body: '只能通过操作按钮关闭',
                    tone: FeedbackTone.warning,
                    duration: null,
                    dismissible: false,
                    actions: [
                      FeedbackAction(
                        id: 'lab-message-ack',
                        label: '知道了',
                        onPressed: () async {
                          AppFeedback.clearMessage('lab-message-sticky');
                        },
                      ),
                    ],
                  ),
                ),
                LabAction(
                  buttonKey: const ValueKey('lab-message-clear'),
                  label: '清除全部 Message',
                  method: 'AppFeedback.clearMessage',
                  onPressed: () {
                    for (final key in kLabMessageKeys) {
                      AppFeedback.clearMessage(key);
                    }
                  },
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
