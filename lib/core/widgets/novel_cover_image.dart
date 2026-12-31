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
    this.handoffWidth,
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

  /// 降级交接档位：提供时先用该档位封面垫在上方（通常传列表档——
  /// 来源卡片刚展示过、已解码缓存，秒出），真实档位首帧到达后交叉淡入
  /// 替换。首次打开详情页时 480 档缩略图多半还没生成，resolveCoverSource
  /// 回退原图全尺寸解码，封面和模糊背景会空等数秒；交接层把这段空白吃掉。
  final int? handoffWidth;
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

  /// 已确认首帧渲染完成的真实档位来源：交接层（handoffWidth）在
  /// 真实来源首帧到达前垫在上方，到达后交叉淡入隐藏。
  String? _handoffReadyFor;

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
        final handoffWidth = widget.handoffWidth;
        final needsHandoff =
            handoffWidth != null && source != _handoffReadyFor;
        // 交接层激活时监听真实封面首帧：到达后淡出交接层。
        final ImageFrameBuilder? frameBuilder = needsHandoff
            ? (context, child, frame, wasSynchronouslyLoaded) {
                if (wasSynchronouslyLoaded || frame != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted && _handoffReadyFor != source) {
                      setState(() => _handoffReadyFor = source);
                    }
                  });
                }
                return child;
              }
            : null;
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
            frameBuilder: frameBuilder,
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
            frameBuilder: frameBuilder,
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
            frameBuilder: frameBuilder,
            errorBuilder: (context, _, _) => _fallback(context),
          );
        }
        Widget result;
        if (handoffWidth != null) {
          // 降级交接：交接层（低档位、已缓存）盖在真实档位上方，真实档位
          // 首帧到达后 220ms 交叉淡入。交接层不响应语义（与底图重复）。
          result = Stack(
            fit: StackFit.expand,
            children: [
              Positioned.fill(child: image),
              Positioned.fill(
                child: IgnorePointer(
                  child: ExcludeSemantics(
                    child: AnimatedOpacity(
                      opacity: needsHandoff ? 1.0 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOut,
                      child: NovelCoverImage(
                        novel: widget.novel,
                        coverWidth: handoffWidth,
                        fit: widget.fit,
                        fallbackBuilder: widget.fallbackBuilder,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        } else {
          result = image;
        }
        final label = widget.semanticsLabel;
        if (label == null || label.isEmpty) return result;
        return Semantics(label: label, image: true, child: result);
      },
    );
  }
}
