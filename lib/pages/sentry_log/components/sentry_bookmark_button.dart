import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/view_models/sentry_log/sentry_log_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 事件书签按钮：随 ViewModel 书签状态切换图标。
class SentryBookmarkButton extends StatelessWidget {
  final SentryLogViewModel viewModel;
  final String eventId;
  final double iconSize;
  final BoxConstraints? constraints;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry margin;

  const SentryBookmarkButton({
    super.key,
    required this.viewModel,
    required this.eventId,
    this.iconSize = 20,
    this.constraints,
    this.padding,
    this.margin = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Obx(() {
      final marked = eventId.isNotEmpty && viewModel.isBookmarked(eventId);
      return Padding(
        padding: margin,
        child: IconButton(
          icon: DrawIcon(
            marked ? StrokeIcons.star : StrokeIcons.starBorder,
            size: iconSize,
            color: marked ? s.warning.color : s.textTertiary,
          ),
          onPressed: eventId.isEmpty ? null : () => viewModel.toggleBookmark(eventId),
          tooltip: marked ? '取消标记重要日志' : '标记重要日志',
          visualDensity: VisualDensity.compact,
          constraints: constraints,
          padding: padding,
        ),
      );
    });
  }
}
