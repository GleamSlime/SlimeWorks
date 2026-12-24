import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

import 'privacy_content.dart';

/// 媒体查看器的严格隐私门。
///
/// [locked] 为 true 时不构建 [child]，因此调用方可以把图片解码、原图请求和
/// 视频初始化放在 child 内，而不是先加载再盖一层模糊。返回、翻页等查看器
/// 外层控件不应放在 child 中，锁定时仍可操作。
class PrivacyMediaGate extends StatelessWidget {
  const PrivacyMediaGate({super.key, required this.locked, required this.onReveal, required this.child});

  final bool locked;
  final VoidCallback onReveal;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (!locked) return child;
    final m = AppTheme.metrics;
    return ColoredBox(
      color: const Color(0xFF111113),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.lock_outline, color: Colors.white70, size: scaleS(36)),
            SizedBox(height: m.kSpace16),
            Text(
              kPrivacyHiddenText,
              style: AppTextStyles.role(context, color: Colors.white, fontSize: AppTheme.metrics.fontSize15),
            ),
            SizedBox(height: m.kSpace8),
            Text(
              '当前图片/视频未加载，临时查看仅对这一项有效',
              textAlign: TextAlign.center,
              style: AppTextStyles.role(context, color: Colors.white60, fontSize: AppTheme.metrics.fontSize12),
            ),
            SizedBox(height: m.kSpace20),
            AnimatedButton(
              key: const ValueKey('privacy-reveal-media'),
              onTap: onReveal,
              icon: StrokeIcons.visibility,
              label: '临时查看这一项',
            ),
          ],
        ),
      ),
    );
  }
}
