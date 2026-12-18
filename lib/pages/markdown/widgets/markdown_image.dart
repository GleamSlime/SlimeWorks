import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';

import '../../../core/services/markdown_library_service.dart';
import '../../../core/theme/app_semantics.dart';
import '../../../core/theme/app_theme.dart';
import '../../../core/widgets/page_container.dart';
import '../../../core/utils/size_utils.dart';
import '../../../components/icons/draw_icon.dart';
import '../../../components/icons/stroke_icons.g.dart';
import '../models/markdown_models.dart';

class MarkdownAssetImageProvider
    extends ImageProvider<MarkdownAssetImageProvider> {
  const MarkdownAssetImageProvider({
    required this.service,
    required this.documentId,
    required this.ref,
    this.maxWidth = 1440,
    this.scope = '',
  });

  final MarkdownLibraryService service;
  final String documentId;
  final String ref;
  final int maxWidth;
  final String scope;

  @override
  Future<MarkdownAssetImageProvider> obtainKey(
    ImageConfiguration configuration,
  ) async {
    final width = configuration.size?.width ?? 720;
    final ratio = configuration.devicePixelRatio ?? 1;
    final cacheWidth = (width * ratio).clamp(140, 1440).round();
    return MarkdownAssetImageProvider(
      service: service,
      documentId: documentId,
      ref: ref,
      maxWidth: cacheWidth,
      scope: '${service.generation}:${service.nodeId}',
    );
  }

  @override
  ImageStreamCompleter loadImage(
    MarkdownAssetImageProvider key,
    ImageDecoderCallback decode,
  ) {
    return MultiFrameImageStreamCompleter(
      codec: _loadAsync(key, decode),
      scale: 1,
      debugLabel: 'markdown-asset:$documentId/$ref',
    );
  }

  Future<ui.Codec> _loadAsync(
    MarkdownAssetImageProvider key,
    ImageDecoderCallback decode,
  ) async {
    return service.withImageFile(
      documentId: documentId,
      ref: ref,
      read: (file) async {
        if (await file.length() == 0) throw StateError('图片为空');
        final buffer = await ui.ImmutableBuffer.fromFilePath(file.path);
        return decode(
          buffer,
          getTargetSize: (intrinsicWidth, intrinsicHeight) {
            if (intrinsicWidth <= key.maxWidth) {
              return const ui.TargetImageSize();
            }
            final height = (intrinsicHeight * key.maxWidth / intrinsicWidth)
                .round();
            return ui.TargetImageSize(width: key.maxWidth, height: height);
          },
        );
      },
    );
  }

  @override
  bool operator ==(Object other) =>
      other is MarkdownAssetImageProvider &&
      other.documentId == documentId &&
      other.ref == ref &&
      other.maxWidth == maxWidth &&
      other.scope == scope;

  @override
  int get hashCode => Object.hash(documentId, ref, maxWidth, scope);
}

class MarkdownDocumentImage extends StatelessWidget {
  const MarkdownDocumentImage({
    super.key,
    required this.documentId,
    required this.ref,
    required this.service,
  });

  final String documentId;
  final String ref;
  final MarkdownLibraryService service;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ConstrainedBox(
      constraints: BoxConstraints(maxWidth: ContentWidth.medium.rawMaxWidth),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(
          AppTheme.metrics.radiusCard.topLeft.x,
        ),
        child: Image(
          image: MarkdownAssetImageProvider(
            service: service,
            documentId: documentId,
            ref: ref,
          ),
          fit: BoxFit.contain,
          loadingBuilder: (context, child, progress) {
            if (progress == null) return child;
            return Container(
              height: scaleW(140),
              color: s.surfaceSunken,
              child: const Center(child: CircularProgressIndicator()),
            );
          },
          errorBuilder: (context, error, stackTrace) => Container(
            height: scaleW(96),
            color: s.surfaceSunken,
            padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(StrokeIcons.imageNotSupported, color: s.textTertiary),
                SizedBox(width: AppTheme.metrics.kSpace8),
                Flexible(
                  child: Text(
                    '图片无法加载：$ref',
                    style: TextStyle(color: s.textSecondary),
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

String? resolveMarkdownAssetRef(String? src) {
  if (src == null) return null;
  final trimmed = src.trim();
  final uri = Uri.tryParse(trimmed);
  if (uri == null) return null;
  if (uri.hasScheme ||
      uri.hasQuery ||
      uri.hasFragment ||
      trimmed.startsWith('/')) {
    return null;
  }
  final segments = uri.pathSegments;
  if (segments.length == 1 && segments.first == 'assets') return null;
  if (segments.length == 1) {
    // 兼容只写附件名的旧草稿，但生成的标准引用始终带 assets/。
    return isMarkdownAssetRef(segments.first)
        ? Uri.decodeComponent(segments.first)
        : null;
  }
  if (segments.length != 2 || segments.first != 'assets') return null;
  final ref = Uri.decodeComponent(segments.last);
  return isMarkdownAssetRef(ref) ? ref : null;
}

String? resolveMarkdownImageRef(String? src) {
  final ref = resolveMarkdownAssetRef(src);
  return ref != null && isMarkdownImageRef(ref) ? ref : null;
}
