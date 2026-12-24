import 'package:material_ui/material_ui.dart';

import 'app_semantics.dart';

/// 全局下拉/弹出菜单样式的唯一来源：面板颜色、形状、裁剪与菜单项水洗圆角。
class AppMenuStyle {
  const AppMenuStyle._();

  /// 不在面板层裁剪，保留圆角投影；菜单项水洗层自身按胶囊圆角裁剪。
  static const Clip clipBehavior = Clip.none;

  /// 菜单面板背景色。
  static Color panelColor(AppSemantic s) => s.surfaceRaised;

  /// 菜单面板外形。
  static ShapeBorder panelShape({
    required AppSemantic s,
    required BorderRadius radius,
    required double hairline,
  }) {
    return RoundedRectangleBorder(
      borderRadius: radius,
      side: BorderSide(color: s.glassBorder, width: hairline),
    );
  }

  /// 菜单项悬停/水洗层圆角（胶囊），与面板圆角保持内包关系。
  static BorderRadius itemRadius(BorderRadius pill) => pill;

  /// 菜单项悬停水洗色，统一走语义层，禁止调用点手写黑色透明遮罩。
  static Color itemHoverColor(AppSemantic s) => s.surfaceHover;
}
