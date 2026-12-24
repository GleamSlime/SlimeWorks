import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 高密度设置行使用的紧凑开关。
///
/// Material 3 的开关含点击区内边距约为 52×48，放在桌面设置行里会比 36px
/// 输入框和按钮高出一截。这里只统一缩小视觉与布局，不改变开关状态、回调
/// 和语义；颜色由 [SwitchThemeData] 统一提供，禁止各业务页再染 thumb。
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;

  @override
  Widget build(BuildContext context) {
    final isMobile = switch (Theme.of(context).platform) {
      TargetPlatform.android || TargetPlatform.iOS => true,
      _ => false,
    };
    final control = FittedBox(
      fit: BoxFit.contain,
      child: Switch(
        value: value,
        onChanged: onChanged,
        materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: EdgeInsets.zero,
      ),
    );
    final m = AppTheme.metrics;
    if (isMobile) {
      // 视觉可以紧凑，但触屏命中区不能跟着缩到 44px 以下。
      return SizedBox(
        width: m.kSpace48,
        height: m.kSpace48,
        child: Center(
          child: SizedBox(width: scaleW(42), height: scaleW(28), child: control),
        ),
      );
    }
    return SizedBox(width: scaleW(42), height: scaleW(28), child: control);
  }
}
