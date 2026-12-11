// Flutter 渲染树 → Figma 可编辑节点 JSON 的实验性导出器。
//
// 只依赖 rendering/painting 层：遍历真实 layout/paint 后的 RenderObject，
// 把文本、装饰盒（颜色/渐变/描边/圆角/阴影）、物理模型映射成扁平节点列表。
// 坐标统一换算到导出根节点坐标系，插件侧按顺序绝对定位即可还原层级。
//
// 这是设计稿搬运工具，不参与 App 运行，也不进入任何业务依赖。

import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';

class FigmaExportNode {
  FigmaExportNode({
    required this.id,
    required this.kind,
    required this.name,
    required this.x,
    required this.y,
    required this.width,
    required this.height,
    this.opacity = 1,
    this.text,
    this.textStyle,
    this.fill,
    this.gradient,
    this.border,
    this.radius,
    this.shadows,
    this.patch = false,
    this.imageBase64,
  });

  final String id;
  final String kind; // TEXT / RECT / IMAGE
  final String name;
  double x;
  double y;
  double width;
  double height;
  final double opacity;
  final String? text;
  final Map<String, Object?>? textStyle;
  final Map<String, Object?>? fill;
  final Map<String, Object?>? gradient;
  final Map<String, Object?>? border;
  final Object? radius; // double 或 [tl, tr, br, bl]
  final List<Object?>? shadows;

  /// IMAGE 节点表示无法可靠向量化的局部截图；普通 RECT/TEXT 为 false。
  final bool patch;
  String? imageBase64;

  Map<String, Object?> toJson() => {
    'id': id,
    'kind': kind,
    'name': name,
    'x': x,
    'y': y,
    'w': width,
    'h': height,
    'opacity': opacity,
    if (text != null) 'text': text,
    if (textStyle != null) 'textStyle': textStyle,
    if (fill != null) 'fill': fill,
    if (gradient != null) 'gradient': gradient,
    if (border != null) 'border': border,
    if (radius != null) 'radius': radius,
    if (shadows != null && shadows!.isNotEmpty) 'shadows': shadows,
    if (patch) 'patch': true,
    if (imageBase64 != null) 'imageBase64': imageBase64,
  };
}

class FigmaExportResult {
  FigmaExportResult({
    required this.name,
    required this.width,
    required this.height,
    required this.nodes,
    required this.stats,
  });

  final String name;
  final double width;
  final double height;
  final List<FigmaExportNode> nodes;
  final Map<String, int> stats;

  Map<String, Object?> toJson() => {
    'format': 'slime-figma-export/v1',
    'name': name,
    'w': width,
    'h': height,
    'nodes': nodes.map((n) => n.toJson()).toList(),
    'stats': stats,
  };
}

class FigmaTreeExporter {
  FigmaTreeExporter({this.maxNodes = 6000});

  final int maxNodes;
  final List<FigmaExportNode> _nodes = [];
  final Map<String, int> _stats = {};
  int _seq = 0;
  RenderObject? _root;
  Rect _rootRect = Rect.zero;

  FigmaExportResult export(RenderObject root, {required String name}) {
    _nodes.clear();
    _stats.clear();
    _seq = 0;
    _root = root;
    final rootSize = root is RenderBox ? root.size : (root as RenderView).size;
    // 节点坐标统一相对导出根节点；视口裁剪也必须用同一坐标系。
    _rootRect = Offset.zero & rootSize;

    _walk(root, inheritedOpacity: 1, depth: 0);

    return FigmaExportResult(
      name: name,
      width: rootSize.width,
      height: rootSize.height,
      nodes: List.of(_nodes),
      stats: Map.of(_stats),
    );
  }

  void _count(String key) => _stats[key] = (_stats[key] ?? 0) + 1;

  bool _shouldCapturePatch(RenderObject object, Rect rect) {
    // RenderParagraph/装饰盒已经有原生映射；只处理会自绘或贴图的 render object。
    if (object is! RenderCustomPaint && object is! RenderImage) return false;
    // 大面积 CustomPaint 通常是背景/裁剪容器，若它没有子节点且接近整页，
    // 只保留截图参考，避免产生巨大且无意义的位图层。
    final area = rect.width * rect.height;
    return area >= 64 && area < _rootRect.width * _rootRect.height * 0.72;
  }

  void _walk(
    RenderObject object, {
    required double inheritedOpacity,
    required int depth,
  }) {
    if (_nodes.length >= maxNodes) return;

    // Offstage 子树不参与可见界面。
    if (object is RenderOffstage && object.offstage) return;

    double opacity = inheritedOpacity;
    if (object is RenderOpacity) {
      opacity *= object.opacity;
    }

    Rect? rect;
    if (object is RenderBox && object.hasSize) {
      final size = object.size;
      if (size.width > 0.05 && size.height > 0.05) {
        final topLeft = object.localToGlobal(Offset.zero, ancestor: _root);
        rect = topLeft & size;
        // 只保留与导出视口相交的节点，ListView 缓存区的离屏项不搬。
        if (!rect.overlaps(_rootRect.inflate(24))) rect = null;
      }
    }

    if (rect != null && opacity > 0.01) {
      _emit(object, rect, opacity);
      if (_shouldCapturePatch(object, rect)) {
        final hasChildren = <RenderObject>[];
        object.visitChildren(hasChildren.add);
        // 长封面、图表和地图可能只有一部分位于屏幕内。截图只能取可见区域，
        // 节点尺寸也必须同步裁到该区域，否则 Figma 会把截图压缩进完整布局高度。
        final patchRect = rect.intersect(_rootRect);
        if (hasChildren.isEmpty &&
            patchRect.width >= 1 &&
            patchRect.height >= 1) {
          _add(
            FigmaExportNode(
              id: 'n${_seq++}',
              kind: 'IMAGE',
              name: object is RenderImage ? '图片截图' : '自绘图形截图',
              x: patchRect.left,
              y: patchRect.top,
              width: patchRect.width,
              height: patchRect.height,
              opacity: opacity,
              patch: true,
            ),
          );
          _count('patch');
        }
      }
    }

    object.visitChildren((child) {
      _walk(child, inheritedOpacity: opacity, depth: depth + 1);
    });
  }

  void _emit(RenderObject object, Rect rect, double opacity) {
    if (object is RenderParagraph) {
      final text = object.text.toPlainText();
      if (text.trim().isEmpty) return;
      final style = _firstStyle(object.text);
      final fontSize = style?.fontSize ?? 14;
      _add(
        FigmaExportNode(
          id: 'n${_seq++}',
          kind: 'TEXT',
          name: _textName(text),
          x: rect.left,
          y: rect.top,
          width: rect.width,
          height: rect.height,
          opacity: opacity,
          text: text,
          textStyle: {
            'fontFamily': _fontFamily(style?.fontFamily),
            'fontSize': fontSize,
            'fontWeight': style?.fontWeight?.value ?? 400,
            'color': _color(style?.color ?? const Color(0xFF000000)),
            'height': style?.height,
            'letterSpacing': style?.letterSpacing,
            'align': object.textAlign.name,
            if (style?.fontStyle == FontStyle.italic) 'italic': true,
          },
        ),
      );
      _count('text');
      return;
    }

    if (object is RenderDecoratedBox && object.decoration is BoxDecoration) {
      final decoration = object.decoration as BoxDecoration;
      // position.foreground 的装饰应画在子节点之上；当前按先父后子顺序输出，
      // 前景描边少见，先跳过避免被孩子盖住后视觉完全错误。
      if (object.position == DecorationPosition.foreground) return;
      final node = _decorationNode(rect, decoration, opacity, 'decoration');
      if (node != null) {
        _add(node);
        _count('decorated');
      }
      return;
    }

    if (object is RenderPhysicalModel || object is RenderPhysicalShape) {
      try {
        final dynamic physical = object;
        final color = physical.color as Color?;
        final elevation = (physical.elevation as num?)?.toDouble() ?? 0;
        final shadowColor = physical.shadowColor as Color?;
        BorderRadius? borderRadius;
        if (object is RenderPhysicalModel) {
          borderRadius = object.borderRadius;
        }
        final shadows = elevation > 0 && shadowColor != null
            ? [
                {
                  'color': _color(shadowColor.withValues(alpha: 0.28)),
                  'offset': {'x': 0, 'y': elevation / 2},
                  'blur': elevation,
                  'spread': 0,
                },
              ]
            : null;
        _add(
          FigmaExportNode(
            id: 'n${_seq++}',
            kind: 'RECT',
            name: 'surface',
            x: rect.left,
            y: rect.top,
            width: rect.width,
            height: rect.height,
            opacity: opacity,
            fill: color == null ? null : {'color': _color(color)},
            radius: _radius(borderRadius),
            shadows: shadows,
          ),
        );
        _count('physical');
      } catch (_) {
        // 不同 Flutter 版本物理模型字段有差异，忽略无法读取的节点。
      }
    }
  }

  void _add(FigmaExportNode node) {
    if (_nodes.length >= maxNodes) return;
    // 完全相同的叠层（同位置、同尺寸、同填充）通常是 Container/DecoratedBox
    // 双重包裹，保留最上面一份即可，避免图层爆炸。
    if (_nodes.isNotEmpty) {
      final last = _nodes.last;
      if (last.kind == node.kind &&
          last.x == node.x &&
          last.y == node.y &&
          last.width == node.width &&
          last.height == node.height &&
          last.kind == 'RECT' &&
          jsonEncode(last.toJson()['fill']) ==
              jsonEncode(node.toJson()['fill']) &&
          jsonEncode(last.toJson()['gradient']) ==
              jsonEncode(node.toJson()['gradient']) &&
          last.radius == node.radius) {
        return;
      }
    }
    _nodes.add(node);
  }

  FigmaExportNode? _decorationNode(
    Rect rect,
    BoxDecoration decoration,
    double opacity,
    String name,
  ) {
    final color = decoration.color;
    final gradient = decoration.gradient;
    final border = decoration.border;
    final shadows = decoration.boxShadow
        ?.map(
          (s) => {
            'color': _color(s.color),
            'offset': {'x': s.offset.dx, 'y': s.offset.dy},
            'blur': s.blurRadius,
            'spread': s.spreadRadius,
          },
        )
        .toList();

    if (color == null &&
        gradient == null &&
        border == null &&
        (shadows == null || shadows.isEmpty)) {
      return null;
    }

    return FigmaExportNode(
      id: 'n${_seq++}',
      kind: 'RECT',
      name: gradient != null ? 'gradient' : (border != null ? 'border' : name),
      x: rect.left,
      y: rect.top,
      width: rect.width,
      height: rect.height,
      opacity: opacity,
      fill: color == null ? null : {'color': _color(color)},
      gradient: gradient == null ? null : _gradient(gradient, rect),
      border: border == null ? null : _border(border),
      radius: decoration.shape == BoxShape.circle
          ? (rect.width / 2)
          : _radius(decoration.borderRadius),
      shadows: shadows,
    );
  }

  Map<String, Object?>? _gradient(Gradient gradient, Rect rect) {
    final colors = gradient.colors.map(_color).toList();
    final stops =
        gradient.stops ??
        [for (var i = 0; i < colors.length; i++) i / (colors.length - 1)];
    if (gradient is RadialGradient) {
      final center = _alignmentPoint(gradient.center);
      final focal = gradient.focal == null
          ? null
          : _alignmentPoint(gradient.focal!);
      return {
        'type': 'RADIAL',
        'colors': colors,
        'stops': stops,
        'center': center,
        'focal': ?focal,
        'radius': gradient.radius,
      };
    }
    if (gradient is! LinearGradient) return null;
    final begin = _alignmentPoint(gradient.begin);
    final end = _alignmentPoint(gradient.end);
    return {
      'type': 'LINEAR',
      'colors': colors,
      'stops': stops,
      'begin': begin,
      'end': end,
    };
  }

  Map<String, double> _alignmentPoint(AlignmentGeometry alignment) {
    final resolved = alignment.resolve(TextDirection.ltr);
    return {'x': (resolved.x + 1) / 2, 'y': (resolved.y + 1) / 2};
  }

  Map<String, Object?>? _border(BoxBorder border) {
    if (border is! Border) return null;
    final sides = [border.top, border.right, border.bottom, border.left];
    final visible = sides.where((s) => s.width > 0 && s.color.a > 0).toList();
    if (visible.isEmpty) return null;
    final first = visible.first;
    final uniform = sides.every(
      (s) =>
          s.width == first.width &&
          s.color == first.color &&
          s.style == first.style,
    );
    if (!uniform) {
      // 非统一边框先按最常见的上下边近似，后续可拆成四条矩形。
      final top = border.top.width > 0 ? border.top : border.bottom;
      return {
        'color': _color(top.color),
        'width': top.width,
        'style': top.style.name,
        'approx': true,
      };
    }
    return {
      'color': _color(first.color),
      'width': first.width,
      'style': first.style.name,
    };
  }

  Object? _radius(BorderRadiusGeometry? geometry) {
    if (geometry == null) return null;
    if (geometry is! BorderRadius) return null;
    final tl = geometry.topLeft.x;
    final tr = geometry.topRight.x;
    final br = geometry.bottomRight.x;
    final bl = geometry.bottomLeft.x;
    if (tl == tr && tr == br && br == bl) return tl;
    return [tl, tr, br, bl];
  }

  Map<String, int> _color(Color color) => {
    'r': (color.r * 255).round().clamp(0, 255),
    'g': (color.g * 255).round().clamp(0, 255),
    'b': (color.b * 255).round().clamp(0, 255),
    'a': (color.a * 255).round().clamp(0, 255),
  };

  String _fontFamily(String? family) {
    // 侧栏部分文字使用 'monospace' 平台兜底；Figma 没有这个 family，
    // 直接保留会落到不含中文的字体上。统一映射到中文可用字族。
    if (family == null || family.isEmpty || family == 'monospace') {
      return 'PingFang SC';
    }
    return family;
  }

  TextStyle? _firstStyle(InlineSpan span) {
    if (span.style != null && span.style!.fontSize != null) return span.style;
    if (span is TextSpan) {
      final children = span.children;
      if (children != null) {
        for (final child in children) {
          final found = _firstStyle(child);
          if (found != null) return found;
        }
      }
    }
    return span.style;
  }

  String _textName(String text) {
    final oneLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    return oneLine.length <= 24 ? oneLine : '${oneLine.substring(0, 24)}…';
  }
}

/// 把导出结果写到 build/figma_export，返回文件路径。
Future<File> writeFigmaExport(FigmaExportResult result, String fileName) async {
  final dir = Directory('build/figma_export');
  await dir.create(recursive: true);
  final file = File('${dir.path}/$fileName.json');
  await file.writeAsString(
    const JsonEncoder.withIndent('  ').convert(result.toJson()),
  );
  return file;
}

/// 截取整个导出区域的 PNG，作为复杂自绘节点的对照底图（可选）。
Future<File?> captureRootPng(
  RenderRepaintBoundary boundary,
  String fileName, {
  double pixelRatio = 1,
}) async {
  try {
    final image = await boundary.toImage(pixelRatio: pixelRatio);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    image.dispose();
    if (bytes == null) return null;
    final dir = Directory('build/figma_export');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$fileName.png');
    await file.writeAsBytes(bytes.buffer.asUint8List());
    return file;
  } catch (_) {
    return null;
  }
}
