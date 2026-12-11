import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';

/// 隐私模式下统一使用的不可读占位文案。
///
/// 不截取原标题、不用书名生成假标题，也不显示作者、路径、标签等元数据。
const String kPrivacyHiddenText = '隐私内容';

/// 响应式隐私文字。
///
/// 用于书卡、文件夹、集合和详情元数据等“列表上不该被旁人读到”的内容。
/// [visible] 仅供详情页的“临时查看”使用；它只影响当前页面，不修改全局开关。
class PrivateText extends StatelessWidget {
  const PrivateText(
    this.text, {
    super.key,
    this.style,
    this.maxLines = 1,
    this.overflow = TextOverflow.ellipsis,
    this.visible = false,
    this.textAlign,
  });

  final String text;
  final TextStyle? style;
  final int? maxLines;
  final TextOverflow? overflow;
  final bool visible;
  final TextAlign? textAlign;

  @override
  Widget build(BuildContext context) {
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt<MediaPrefsService>()
        : null;
    if (prefs == null) return _text(text);
    return Obx(() {
      final hidden = prefs.privacyMode.value && !visible;
      return _text(hidden ? kPrivacyHiddenText : text);
    });
  }

  Widget _text(String value) => Text(
    value,
    style: style,
    maxLines: maxLines,
    overflow: overflow,
    textAlign: textAlign,
  );
}

/// 读取当前是否处于全局隐私模式；未注册偏好服务时视为关闭。
bool privacyModeEnabled() =>
    getIt.isRegistered<MediaPrefsService>() &&
    getIt<MediaPrefsService>().privacyMode.value;

/// 重命名会把原名称回填到可编辑输入框，隐私态下不能直接打开。
/// 返回是否允许继续；拒绝时给出统一提示，避免各入口各写一套文案。
bool ensurePrivateNameEditingAllowed(BuildContext context) {
  if (!privacyModeEnabled()) return true;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('隐私模式下不显示原名称；请先关闭隐私模式再重命名')));
  return false;
}
