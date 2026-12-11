import 'package:material_ui/material_ui.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/services/markdown_library_service.dart';
import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import 'markdown_image.dart';

class MarkdownRenderer extends StatelessWidget {
  const MarkdownRenderer({
    super.key,
    required this.data,
    required this.documentId,
    required this.service,
  });

  final String data;
  final String documentId;
  final MarkdownLibraryService service;

  Future<void> _openLink(String? href) async {
    final uri = Uri.tryParse((href ?? '').trim());
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final base = m.fontSize14;
    final body = AppTextStyles.role(
      context,
      fontSize: base,
      color: s.textPrimary,
      height: 1.75,
    );
    final heading = body.copyWith(fontWeight: FontWeight.w700, height: 1.35);
    final code = AppTextStyles.mono(
      context,
      size: base - 1,
      color: s.accentText,
    );

    return MarkdownBody(
      data: data,
      selectable: true,
      shrinkWrap: true,
      onTapLink: (_, href, _) => _openLink(href),
      imageBuilder: (uri, title, alt) {
        final ref = resolveMarkdownImageRef(uri.toString());
        if (ref != null) {
          return MarkdownDocumentImage(
            documentId: documentId,
            ref: ref,
            service: service,
          );
        }
        if (uri.scheme == 'http' || uri.scheme == 'https') {
          return ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 720),
            child: Image.network(
              uri.toString(),
              errorBuilder: (context, error, stackTrace) =>
                  const SizedBox.shrink(),
            ),
          );
        }
        return const SizedBox.shrink();
      },
      styleSheet: MarkdownStyleSheet(
        p: body,
        listBullet: body,
        checkbox: body,
        a: body.copyWith(
          color: s.accentText,
          decoration: TextDecoration.underline,
        ),
        strong: body.copyWith(fontWeight: FontWeight.w700),
        em: body.copyWith(fontStyle: FontStyle.italic),
        del: body.copyWith(decoration: TextDecoration.lineThrough),
        code: code.copyWith(backgroundColor: s.surfaceSunken),
        codeblockDecoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radiusCard,
          border: Border.all(color: s.hairline),
        ),
        codeblockPadding: EdgeInsets.all(m.kSpace16),
        h1: heading.copyWith(fontSize: base + 12),
        h2: heading.copyWith(fontSize: base + 8),
        h3: heading.copyWith(fontSize: base + 5),
        h4: heading.copyWith(fontSize: base + 2),
        h5: heading,
        h6: heading.copyWith(color: s.textSecondary),
        blockquote: body.copyWith(color: s.textSecondary),
        blockquoteDecoration: BoxDecoration(
          border: Border(left: BorderSide(color: s.accent, width: 3)),
        ),
        blockquotePadding: EdgeInsets.only(left: m.kSpace16),
        tableHead: body.copyWith(fontWeight: FontWeight.w600),
        tableBody: body,
        tableBorder: TableBorder.all(color: s.border, width: 0.6),
        tableCellsPadding: EdgeInsets.symmetric(
          horizontal: m.kSpace12,
          vertical: m.kSpace8,
        ),
        blockSpacing: m.kSpace12,
        listIndent: m.kSpace20,
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: s.hairline)),
        ),
      ),
    );
  }
}
