import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/page_container.dart';

/// Markdown 文档打开中的首屏骨架：与 `buildContent` 里 document 为空时的
/// 居中提示区同结构，避免 BasePage 默认列表骨架在编辑器页闪一下。
class MarkdownDocumentSkeleton extends StatelessWidget {
  const MarkdownDocumentSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AppSkeleton(
      child: Padding(
        key: const ValueKey('markdown-document-skeleton'),
        padding: EdgeInsets.all(m.kSpace24),
        child: Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: ContentWidth.narrow.rawMaxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SkeletonLine(
                  width: scaleW(40),
                  height: scaleW(40),
                  radius: m.radius8,
                ),
                SizedBox(height: m.kSpace16),
                SkeletonLine(
                  width: scaleW(120),
                  height: m.fontSize16,
                ),
                SizedBox(height: m.kSpace12),
                SkeletonLine(
                  width: scaleW(200),
                  height: m.fontSize12,
                ),
                SizedBox(height: m.kSpace16),
                SizedBox(
                  width: m.kSpace24,
                  height: m.kSpace24,
                  child: CircularProgressIndicator(
                    strokeWidth: m.strokeRegular,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
