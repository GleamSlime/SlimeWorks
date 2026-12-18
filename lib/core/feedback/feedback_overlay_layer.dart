import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/page_container.dart';

import 'feedback_animated_list.dart';
import 'feedback_cards.dart';
import 'feedback_center.dart';

/// Message 的内容签名，用于判断同 key 原位更新时是否需要播放状态切换动画。
String feedbackMessageRevision(FeedbackMessage message) {
  final actions = message.actions
      .map((action) => '${action.id}:${action.label}')
      .join(',');
  return [
    message.tone.name,
    message.title,
    message.body ?? '\u0000',
    message.dismissible,
    actions,
  ].join('|');
}

/// Toast 的内容签名，用于判断去重合并或内容更新时是否需要播放状态切换动画。
String feedbackToastRevision(FeedbackToast toast) {
  final action = toast.action;
  return [
    toast.tone.name,
    toast.title,
    toast.body ?? '\u0000',
    toast.repeatCount,
    action == null ? '\u0000' : '${action.id}:${action.label}',
  ].join('|');
}

/// 全局 Message / Toast 的唯一浮层容器。
///
/// 在扣除顶部安全区、底部安全区（含系统导航栏）与键盘占用后的可用区域内
/// 垂直居中；内容超出可用高度时可滚动，不会顶出屏幕或压到键盘下方。
class GlobalFeedbackOverlay extends StatelessWidget {
  const GlobalFeedbackOverlay({super.key, required this.center});

  final FeedbackCenter center;

  @override
  Widget build(BuildContext context) {
    final media = MediaQuery.of(context);
    final topInset = math.max(media.padding.top, media.viewPadding.top);
    final bottomInset = math.max(
      media.viewInsets.bottom,
      math.max(media.padding.bottom, media.viewPadding.bottom),
    );
    final leftInset = math.max(scaleW(16), media.padding.left);
    final rightInset = math.max(scaleW(16), media.padding.right);
    final spacing = scaleW(8);

    final ids = <String>[];
    final children = <String, Widget>{};
    final revisions = <String, Object?>{};

    for (final message in center.messages) {
      final id = 'message:${message.key}';
      ids.add(id);
      children[id] = FeedbackMessageCard(
        key: ValueKey('global-message-${message.key}'),
        message: message,
        global: true,
        onClose: () => center.clearMessage(message.key),
      );
      revisions[id] = feedbackMessageRevision(message);
    }
    if (center.globalFoldedMessageCount > 0) {
      const id = 'folded-messages';
      ids.add(id);
      children[id] = FeedbackFoldedButton(
        count: center.globalFoldedMessageCount,
        label: '条消息已折叠',
        onTap: () => center.setNotificationOpen(true),
      );
      revisions[id] = center.globalFoldedMessageCount;
    }

    for (final toast in center.toasts) {
      final id = 'toast:${toast.id}';
      ids.add(id);
      children[id] = FeedbackToastCard(
        key: ValueKey('toast-card-${toast.id}'),
        toast: toast,
        center: center,
      );
      revisions[id] = feedbackToastRevision(toast);
    }
    if (center.foldedToastCount > 0) {
      const id = 'folded-toasts';
      ids.add(id);
      children[id] = FeedbackFoldedButton(
        count: center.foldedToastCount,
        label: '条提示已折叠',
        onTap: () => center.setNotificationOpen(true),
      );
      revisions[id] = center.foldedToastCount;
    }

    return Positioned.fill(
      child: Padding(
        padding: EdgeInsets.only(
          top: topInset,
          bottom: bottomInset,
          left: leftInset,
          right: rightInset,
        ),
        child: Center(
          child: SingleChildScrollView(
            // 顶部补一份与末项相同的间距，抵消列表末项底部间距对视觉中心的偏移。
            padding: EdgeInsets.only(top: spacing),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: ContentWidth.medium.rawMaxWidth,
              ),
              child: FeedbackAnimatedList(
                ids: ids,
                children: children,
                revisions: revisions,
                spacing: spacing,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
