import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/widgets.dart';
import 'package:slime_works/core/services/novel_cover_cache_service.dart';
import 'package:slime_works/core/utils/novel_cover_cache_paths.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart' show NovelMetadata;

/// 书库统一封面组件：本地缩略图 / 远程磁盘缓存 / 回退源图共用同一档位与解码宽度。
///
/// 通过 [NovelCoverCacheService.revision] 只重建受影响的封面（而不是整页），
/// `cacheWidth` 与生成/URL 档位一致（列表 240、详情 480），避免各页面各自解码原图。
class NovelCoverImage extends StatefulWidget {
  const NovelCoverImage({
    super.key,
    required this.novel,
    this.coverWidth = kNovelCoverListWidth,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.alignment = Alignment.center,
    this.gaplessPlayback = false,
    this.fallbackBuilder,
    this.semanticsLabel,
  });

  final NovelMetadata novel;

  /// 固定档位：列表/首页/历史/搜索用 [kNovelCoverListWidth]，
  /// 详情用 [kNovelCoverDetailWidth]。
  final int coverWidth;
  final BoxFit fit;
  final double? width;
  final double? height;
  final Alignment alignment;
  final bool gaplessPlayback;

  /// 无封面/加载失败时的占位（书籍文字封面等）。
  final WidgetBuilder? fallbackBuilder;
  final String? semanticsLabel;

  @override
  State<NovelCoverImage> createState() => _NovelCoverImageState();
}

class _NovelCoverImageState extends State<NovelCoverImage> {
  String? _dataSource;
  Uint8List? _dataBytes;

  Uint8List? _decodeDataUri(String source) {
    if (_dataSource == source && _dataBytes != null) return _dataBytes;
    try {
      final comma = source.indexOf(',');
      if (comma < 0) return null;
      final bytes = base64Decode(source.substring(comma + 1));
      _dataSource = source;
      _dataBytes = bytes;
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Widget _fallback(BuildContext context) {
    return widget.fallbackBuilder?.call(context) ?? const SizedBox.shrink();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: NovelCoverCacheService.instance.revision,
      builder: (context, _, _) {
        final source = NovelCoverCacheService.instance.resolveCoverSource(
          widget.novel,
          widget.coverWidth,
        );
        if (source == null || source.isEmpty) {
          return _fallback(context);
        }
        final cacheWidth = NovelCoverCachePaths.clampWidth(widget.coverWidth) == 0
            ? kNovelCoverListWidth
            : NovelCoverCachePaths.clampWidth(widget.coverWidth);
        Widget image;
        if (source.startsWith('data:')) {
          final bytes = _decodeDataUri(source);
          if (bytes == null || bytes.isEmpty) return _fallback(context);
          image = Image.memory(
            bytes,
            fit: widget.fit,
            width: widget.width,
            height: widget.height,
            alignment: widget.alignment,
            gaplessPlayback: widget.gaplessPlayback,
            errorBuilder: (context, _, _) => _fallback(context),
          );
        } else if (source.startsWith('http://') ||
            source.startsWith('https://')) {
          image = Image.network(
            source,
            fit: widget.fit,
            width: widget.width,
            height: widget.height,
            alignment: widget.alignment,
            cacheWidth: cacheWidth,
            gaplessPlayback: widget.gaplessPlayback,
            errorBuilder: (context, _, _) => _fallback(context),
          );
        } else {
          image = Image.file(
            File(source),
            key: ValueKey<String>(source),
            fit: widget.fit,
            width: widget.width,
            height: widget.height,
            alignment: widget.alignment,
            cacheWidth: cacheWidth,
            gaplessPlayback: widget.gaplessPlayback,
            errorBuilder: (context, _, _) => _fallback(context),
          );
        }
        final label = widget.semanticsLabel;
        if (label == null || label.isEmpty) return image;
        return Semantics(label: label, image: true, child: image);
      },
    );
  }
}
