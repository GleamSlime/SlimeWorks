import 'package:flutter/widgets.dart';
import 'package:get_it/get_it.dart';

import 'feedback_center.dart';

/// 全局反馈服务定位。
///
/// 业务 Service / ViewModel 不持有 BuildContext，统一从这里取单例；
/// Widget 测试可用 [overrideForTest] 注入独立实例。
class FeedbackStore {
  FeedbackStore._();

  static FeedbackCenter? _override;

  static FeedbackCenter get instance {
    final override = _override;
    if (override != null) return override;
    if (GetIt.instance.isRegistered<FeedbackCenter>()) {
      return GetIt.instance<FeedbackCenter>();
    }
    // 隔离页面 / 未完成 getIt 初始化的测试仍可使用全局兜底。
    return _fallback ??= FeedbackCenter();
  }

  static FeedbackCenter? _fallback;

  @visibleForTesting
  static void overrideForTest(FeedbackCenter? center) {
    _override = center;
  }

  /// 应用退出时释放兜底实例；GetIt 注册实例由容器统一释放。
  static void resetFallback() {
    _fallback?.dispose();
    _fallback = null;
  }
}

/// 局部作用域：后代的 AppToast / AppMessage 只更新同一个 owner。
///
/// owner 默认使用 StatefulWidget 的 State 或卡片自定义 token；
/// 相同 owner 的多个局部区域才会共享消息，不会串到其他页面。
class FeedbackScopeHost extends InheritedWidget {
  const FeedbackScopeHost({
    super.key,
    required this.owner,
    required super.child,
  });

  final Object owner;

  static Object? maybeOwnerOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<FeedbackScopeHost>()?.owner;

  @override
  bool updateShouldNotify(covariant FeedbackScopeHost oldWidget) => owner != oldWidget.owner;
}
