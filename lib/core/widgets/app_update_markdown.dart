import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:url_launcher/url_launcher.dart';

/// 应用更新说明的统一 Markdown 渲染。
///
/// GitHub Release 正文和提交清单本身是 Markdown；关于页与更新弹窗共用这一份
/// 样式，避免把 `##`、`**`、反引号直接展示给用户。
class AppUpdateMarkdown extends StatelessWidget {
  const AppUpdateMarkdown({super.key, required this.data, this.fontSize});

  final String data;
  final double? fontSize;

  /// 更新弹窗不重复展示版本标题和文末的各平台下载方式。
  static String dialogContent(String data) {
    final headingPattern = RegExp(r'^\s{0,3}(#{1,6})\s+(.+?)\s*#*\s*$');
    final titlePattern = RegExp(r'^SlimeWorks\s+v', caseSensitive: false);
    final lines = data.split('\n');
    final kept = <String>[];
    var skippingDownloads = false;

    for (final line in lines) {
      final heading = headingPattern.firstMatch(line);
      if (heading != null) {
        final level = heading.group(1)!.length;
        final text = heading
            .group(2)!
            .replaceAll(RegExp(r'[*_`~]'), '')
            .trim();
        if (level <= 3 && text == '下载') {
          skippingDownloads = true;
          continue;
        }
        if (level <= 3) skippingDownloads = false;
        if (!skippingDownloads && level <= 2 && titlePattern.hasMatch(text)) {
          continue;
        }
      }
      if (!skippingDownloads) kept.add(line);
    }
    return kept.join('\n').trim();
  }

  Future<void> _openLink(String href) async {
    final uri = Uri.tryParse(href.trim());
    // 更新正文来自网络，只允许网页链接；自定义 scheme / file: 不交给系统，
    // 避免 release note 被篡改后变成唤起其他应用的入口。
    if (uri == null ||
        !uri.hasScheme ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host.isEmpty) {
      return;
    }
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final baseSize = fontSize ?? m.fontSize12;
    final body = AppTextStyles.role(
      context,
      fontSize: baseSize,
      color: s.textSecondary,
      height: 1.55,
    );
    final heading = AppTextStyles.role(
      context,
      fontSize: baseSize + 2,
      weight: FontWeight.w600,
      color: s.textPrimary,
      height: 1.4,
    );
    final code = AppTextStyles.mono(
      context,
      size: baseSize - 1,
      color: s.accentText,
    );

    return MarkdownBody(
      data: data,
      selectable: true,
      shrinkWrap: true,
      onTapLink: (_, href, _) {
        if (href != null) _openLink(href);
      },
      styleSheet: MarkdownStyleSheet(
        p: body,
        listBullet: body,
        checkbox: body,
        a: body.copyWith(
          color: s.accentText,
          decoration: TextDecoration.underline,
          decorationColor: s.accentContainerBorder,
        ),
        strong: body.copyWith(
          color: s.textPrimary,
          fontWeight: FontWeight.w600,
        ),
        em: body.copyWith(fontStyle: FontStyle.italic),
        code: code.copyWith(backgroundColor: s.surfaceSunken),
        codeblockDecoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radius8,
          border: Border.all(color: s.hairline),
        ),
        h1: heading.copyWith(fontSize: baseSize + 6),
        h2: heading.copyWith(fontSize: baseSize + 4),
        h3: heading,
        h4: heading.copyWith(fontSize: baseSize + 1),
        h5: heading,
        h6: heading,
        blockSpacing: m.kSpace8,
        listIndent: m.kSpace16,
        horizontalRuleDecoration: BoxDecoration(
          border: Border(top: BorderSide(color: s.hairline)),
        ),
      ),
    );
  }
}
