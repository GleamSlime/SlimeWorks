library;

import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';

/// 轻提示兼容入口。
///
/// 新代码优先使用 `AppFeedback`：全局可直接调用，局部可通过
/// `AppFeedback.of(context)` 限定作用域。这里保留旧签名，避免一次性
/// 重写全部页面；普通错误已进入统一顶部 Toast 队列。
class AppToast {
  AppToast._();

  /// 错误轻提示
  static void error(BuildContext context, String message, {Duration? duration}) {
    AppFeedback.error(
      message,
      duration: duration ?? const Duration(seconds: 8),
    );
  }

  /// 错误提示条本体。
  ///
  /// 仅保留给已经跨过异步间隙、仍持有 SnackBarAction 的旧调用点；
  /// 新代码不要继续创建 SnackBar，改用 AppFeedback。
  static SnackBar errorBar(
    AppSemantic s,
    String message, {
    Duration? duration,
    SnackBarAction? action,
  }) => _bar(
    s,
    s.danger.color,
    StrokeIcons.errorOutline,
    message,
    duration ?? AppMotion.dwellLong,
    action: action,
  );

  static SnackBar _bar(
    AppSemantic s,
    Color color,
    StrokeIcon icon,
    String message,
    Duration duration, {
    SnackBarAction? action,
  }) {
    return SnackBar(
      duration: duration,
      action: action,
      // 一条提示只说一件事，读不完的就截断，别让它变成第二个错误详情页
      content: Row(
        children: [
          DrawIcon(icon, size: AppTheme.metrics.iconSize16, color: color),
          SizedBox(width: AppTheme.metrics.kSpace8),
          Expanded(
            child: Text(message, maxLines: 3, overflow: TextOverflow.ellipsis),
          ),
        ],
      ),
    );
  }
}
