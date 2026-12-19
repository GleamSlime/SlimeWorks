import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/page_container.dart';
import 'package:slime_works/core/widgets/section_header.dart';

/// 自测实验室单个分组的滚动容器。
class LabPageBody extends StatelessWidget {
  const LabPageBody({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ContentContainer(
      width: ContentWidth.regular,
      padding: mobileContentPadding(
        context,
        EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace20),
      ),
      scrollable: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}

/// 自测实验室分组卡片：复用 AppCard 与全局标题样式。
class LabCard extends StatelessWidget {
  const LabCard({
    super.key,
    required this.title,
    this.subtitle,
    required this.children,
  });

  final String title;
  final String? subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace16),
      child: AppCard(
        fullWidth: true,
        hoverable: false,
        padding: EdgeInsets.all(m.kSpace16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionBadgeTitle(title),
            if (subtitle != null) ...[
              SizedBox(height: m.kSpace4),
              Text(
                subtitle!,
                style: AppTextStyles.caption(context).copyWith(
                  color: s.textSecondary,
                ),
              ),
            ],
            SizedBox(height: m.kSpace12),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// 单个演示按钮及其调用的公共方法名，方便对照排查。
class LabAction extends StatelessWidget {
  const LabAction({
    super.key,
    required this.label,
    required this.method,
    required this.onPressed,
    this.buttonKey,
    this.filled = false,
  });

  final String label;
  final String method;
  final VoidCallback? onPressed;
  final Key? buttonKey;
  final bool filled;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final button = filled
        ? FilledButton(
            key: buttonKey,
            onPressed: onPressed,
            child: Text(label),
          )
        : OutlinedButton(
            key: buttonKey,
            onPressed: onPressed,
            child: Text(label),
          );
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: scaleW(220)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          button,
          SizedBox(height: m.kSpace2),
          Text(
            method,
            style: AppTextStyles.caption(context).copyWith(
              color: s.textTertiary,
              fontSize: m.fontSize10,
            ),
          ),
        ],
      ),
    );
  }
}

/// 状态类演示的小块预览底板，使用全局语义色。
class LabPreviewBox extends StatelessWidget {
  const LabPreviewBox({
    super.key,
    required this.child,
    this.height,
    this.padding,
  });

  final Widget child;
  final double? height;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      height: height,
      width: double.infinity,
      padding: padding ?? EdgeInsets.all(m.kSpace12),
      decoration: BoxDecoration(
        color: s.surfaceSunken,
        borderRadius: m.radiusCard,
        border: Border.all(color: s.hairline),
      ),
      child: child,
    );
  }
}
