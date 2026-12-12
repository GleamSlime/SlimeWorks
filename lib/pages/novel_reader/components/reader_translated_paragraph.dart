import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 翻译后的段落widget，带有hover显示的重试图标
class ReaderTranslatedParagraph extends StatefulWidget {
  final dynamic element;
  final String originalText;
  final double fontSize;
  final double lineHeight;
  final VoidCallback onRetry;

  const ReaderTranslatedParagraph({
    super.key,
    required this.element,
    required this.originalText,
    required this.fontSize,
    required this.lineHeight,
    required this.onRetry,
  });

  @override
  State<ReaderTranslatedParagraph> createState() =>
      ReaderTranslatedParagraphState();
}

class ReaderTranslatedParagraphState extends State<ReaderTranslatedParagraph> {
  bool _isHovering = false;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return MouseRegion(
      onEnter: (_) => setState(() => _isHovering = true),
      onExit: (_) => setState(() => _isHovering = false),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 重试图标（hover时显示）
          AnimatedOpacity(
            opacity: _isHovering ? 1.0 : 0.0,
            duration: AppMotion.fast,
            child: GestureDetector(
              onTap: widget.onRetry,
              child: Padding(
                padding: EdgeInsets.only(
                  right: AppTheme.metrics.kSpace4,
                  top: AppTheme.metrics.kSpace2,
                ),
                child: DrawIcon(
                  StrokeIcons.refresh,
                  size: widget.fontSize * 0.9,
                  color: _isHovering ? s.accent : s.textTertiary,
                ),
              ),
            ),
          ),
          // 段落文本内容
          Expanded(
            child: SelectableText(
              widget.element.text,
              style: AppTextStyles.role(
                context,
                fontSize: widget.fontSize,
                color: s.textPrimary,
                height: widget.lineHeight,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
