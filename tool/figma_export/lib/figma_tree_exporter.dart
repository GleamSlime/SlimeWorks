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

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_card.dart';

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
    this.cornerRadius,
    this.shadows,
    this.patch = false,
    this.imageBase64,
    this.icon,
    this.paths,
    this.strokeWidth,
    this.viewBox,
    this.color,
    this.component,
    this.componentProperties,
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
  final double? cornerRadius;
  List<Object?>? shadows;

  /// IMAGE 节点表示无法可靠向量化的局部截图；普通 RECT/TEXT 为 false。
  final bool patch;
  String? imageBase64;

  /// ICON 的原始 SVG 几何；插件按 icon 名称创建/复用 Figma 矢量组件。
  final String? icon;
  final List<Map<String, Object?>>? paths;
  final double? strokeWidth;
  final double? viewBox;
  final Map<String, Object?>? color;

  /// 语义组件标识，例如 button.primary / input.text；由 Element 归属得到。
  final String? component;
  Map<String, Object?>? componentProperties;

  /// 仅用于导出后处理的来源渲染对象，不写入 JSON。
  RenderObject? sourceObject;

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
    if (cornerRadius != null) 'cornerRadius': cornerRadius,
    if (shadows != null && shadows!.isNotEmpty) 'shadows': shadows,
    if (patch) 'patch': true,
    if (imageBase64 != null) 'imageBase64': imageBase64,
    if (icon != null) 'icon': icon,
    if (paths != null) 'paths': paths,
    if (strokeWidth != null) 'strokeWidth': strokeWidth,
    if (viewBox != null) 'viewBox': viewBox,
    if (color != null) 'color': color,
    if (component != null) 'component': component,
    if (componentProperties != null) 'componentProperties': componentProperties,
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
  RenderObject? _currentObject;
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
    _mergeNestedCardSurfaces();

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
    // RenderParagraph/装饰盒通常已有原生映射；未映射的 Icon 段落需要位图补丁。
    final isUnmappedIconParagraph =
        object is RenderParagraph &&
        _iconWidgetOf(object)?.icon != null &&
        _mappedIcon(_iconWidgetOf(object)!.icon!) == null;
    if (object is! RenderCustomPaint &&
        object is! RenderImage &&
        !isUnmappedIconParagraph) {
      return false;
    }
    // 大面积 CustomPaint 通常是背景/裁剪容器，若它没有子节点且接近整页，
    // 只保留截图参考，避免产生巨大且无意义的位图层。
    final area = rect.width * rect.height;
    return area >= 64 && area < _rootRect.width * _rootRect.height * 0.72;
  }

  void _walk(
    RenderObject object, {
    required double inheritedOpacity,
    required int depth,
    bool insideAction = false,
  }) {
    _currentObject = object;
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

    var emittedButton = false;
    var emittedSurface = false;
    var emittedAction = false;
    var preserveContents = insideAction;
    if (rect != null && opacity > 0.01) {
      // 同一渲染对象只归属于一种组件语义。优先识别项目按钮，再处理通用点击
      // 容器；父级背景要求保留内容时，内部装饰盒只作为普通 RECT 导出。
      final isTransientStateLayer = _isTransparentAppCardStateLayer(object);
      final glassCard = !isTransientStateLayer && _isGlassCardObject(object);
      final animated = glassCard
          ? (emitted: false, preserveContents: false)
          : _emitAnimatedButton(object, rect, opacity);
      final standard = glassCard || animated.emitted
          ? (emitted: false, preserveContents: false)
          : _emitButton(object, rect, opacity);
      final input = glassCard || animated.emitted || standard.emitted
          ? (emitted: false, preserveContents: false)
          : _emitInput(object, rect, opacity);
      final action =
          glassCard ||
              animated.emitted ||
              standard.emitted ||
              input.emitted ||
              insideAction ||
              isTransientStateLayer
          ? (emitted: false, preserveContents: false)
          : _emitClickableContainer(object, rect, opacity);
      final surface =
          isTransientStateLayer ||
              animated.emitted ||
              standard.emitted ||
              input.emitted ||
              action.emitted ||
              insideAction
          ? false
          : _emitSurfaceCard(object, rect, opacity);
      emittedSurface = surface;
      emittedAction =
          action.emitted ||
          animated.emitted ||
          standard.emitted ||
          input.emitted;
      emittedButton =
          animated.emitted ||
          standard.emitted ||
          input.emitted ||
          action.emitted ||
          emittedSurface;
      if (animated.emitted) {
        preserveContents = animated.preserveContents;
      } else if (standard.emitted) {
        preserveContents = standard.preserveContents;
      } else if (input.emitted) {
        preserveContents = true;
      } else if (action.emitted) {
        preserveContents = action.preserveContents;
      }
      final emittedIcon = !emittedButton && _emitIcon(object, rect, opacity);
      if (!emittedButton && !emittedIcon) {
        _emit(object, rect, opacity, decorationAsSurface: insideAction);
      }
      if (!emittedButton && !emittedIcon && _shouldCapturePatch(object, rect)) {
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

    // Card/Input 始终继续遍历；只有纯 Label 按钮会用组件文本替代子树。
    // 进入已识别的动作背景后，后代不再重复识别成按钮/卡片。
    final continueChildren =
        !emittedButton || preserveContents || emittedSurface;
    if (continueChildren) {
      final childrenInsideAction = insideAction || emittedAction;
      object.visitChildren((child) {
        _walk(
          child,
          inheritedOpacity: opacity,
          depth: depth + 1,
          insideAction: childrenInsideAction,
        );
      });
    }
  }

  ({bool emitted, bool preserveContents}) _emitClickableContainer(
    RenderObject object,
    Rect rect,
    double opacity, {
    bool forceBackground = false,
  }) {
    if (object is! RenderDecoratedBox || object.decoration is! BoxDecoration) {
      return (emitted: false, preserveContents: false);
    }
    final element = _creatorElement(object);
    if (element == null || !_hasTapAncestor(element)) {
      return (emitted: false, preserveContents: false);
    }
    final decoration = object.decoration as BoxDecoration;
    final radius = decoration.borderRadius?.resolve(TextDirection.ltr);
    final labels = <String>[];
    final icons = <String>[];
    var paragraphCount = 0;
    var hasComplexContent = false;
    void collect(RenderObject child) {
      if (child is RenderParagraph) {
        // Material 图标也是 RenderParagraph，私用区码点不能算按钮文案。
        if (_iconWidgetOf(child) != null) return;
        paragraphCount++;
        final text = child.text.toPlainText().trim();
        if (text.isNotEmpty && labels.length < 4) labels.add(text);
      }
      if (child is RenderEditable || child is RenderSliver) {
        hasComplexContent = true;
      }
      final icon = _drawIconOf(child);
      if (icon != null && icons.length < 4) icons.add(icon.icon.name);
      final iconWidget = _iconWidgetOf(child);
      final mapped = iconWidget?.icon == null
          ? null
          : _mappedIcon(iconWidget!.icon!);
      if (mapped != null && icons.length < 4) icons.add(mapped.name);
      child.visitChildren(collect);
    }

    object.visitChildren(collect);
    if (hasComplexContent || paragraphCount > 3) {
      return (emitted: false, preserveContents: false);
    }
    final label = labels.join(' / ');
    final isCard = paragraphCount == 2 && rect.height > 72;
    final component = isCard ? 'card.clickable' : 'action.control';
    final backgroundOnly =
        forceBackground || icons.isNotEmpty || paragraphCount > 1;
    final border = decoration.border;
    BorderSide? side;
    if (border is Border && border.top.width > 0) side = border.top;
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'BUTTON',
        name: component,
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: decoration.color == null ? null : _color(decoration.color!),
        cornerRadius: _clampRadius(radius?.topLeft.x, rect),
        radius: _clampRadiusGeometry(radius, rect),
        component: component,
        componentProperties: {
          'label': label,
          'labels': labels,
          'icons': icons,
          'contentMode': backgroundOnly ? 'background' : 'label',
          if (side != null) 'borderColor': _color(side.color),
          if (side != null) 'borderWidth': side.width,
        },
      ),
    );
    _count('action');
    return (emitted: true, preserveContents: backgroundOnly);
  }

  double? _clampRadius(double? value, Rect rect) {
    if (value == null) return null;
    final maxRadius = (rect.width < rect.height ? rect.width : rect.height) / 2;
    return value.clamp(0, maxRadius).toDouble();
  }

  Object? _clampRadiusGeometry(BorderRadius? radius, Rect rect) {
    if (radius == null) return null;
    final tl = _clampRadius(radius.topLeft.x, rect)!;
    final tr = _clampRadius(radius.topRight.x, rect)!;
    final br = _clampRadius(radius.bottomRight.x, rect)!;
    final bl = _clampRadius(radius.bottomLeft.x, rect)!;
    if (tl == tr && tr == br && br == bl) return tl;
    return [tl, tr, br, bl];
  }

  InputDecorator? _inputDecoratorOf(RenderObject object) {
    final element = _creatorElement(object);
    InputDecorator? decorator;
    var depth = 0;
    element?.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is InputDecorator) {
        decorator = widget;
        return false;
      }
      depth++;
      return depth <= 18;
    });
    return decorator;
  }

  ({bool emitted, bool preserveContents}) _emitInput(
    RenderObject object,
    Rect rect,
    double opacity,
  ) {
    // Material 输入框的边框/填充由 _BorderContainer 内的 CustomPaint 绘制。
    // 只在这一层生成，避免 EditableText、前缀图标和多个容器重复建组件。
    if (object is! RenderCustomPaint) {
      return (emitted: false, preserveContents: false);
    }
    final decorator = _inputDecoratorOf(object);
    if (decorator == null) return (emitted: false, preserveContents: false);
    final context = _creatorElement(object);
    if (context == null) return (emitted: false, preserveContents: false);
    final theme = Theme.of(context).inputDecorationTheme;
    final decoration = decorator.decoration.applyDefaults(theme);
    final border = decoration.enabledBorder ?? decoration.border;
    BorderRadius? radius;
    if (border is OutlineInputBorder) {
      radius = border.borderRadius;
    }
    final side = border?.borderSide;
    final label = decoration.hintText ?? decoration.labelText ?? '';
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'INPUT',
        name: 'input:text',
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: decoration.fillColor == null
            ? null
            : _color(decoration.fillColor!),
        cornerRadius: _clampRadius(radius?.topLeft.x, rect),
        radius: _clampRadiusGeometry(radius, rect),
        component: 'input.text',
        componentProperties: {
          'label': label,
          'placeholder': decoration.hintText ?? '',
          if (decoration.labelText != null)
            'floatingLabel': decoration.labelText,
          'state': decorator.isFocused ? 'focused' : 'default',
          if (decoration.errorText != null) 'state': 'error',
          if (side != null && side.width > 0) 'borderColor': _color(side.color),
          if (side != null) 'borderWidth': side.width,
        },
      ),
    );
    _count('input');
    return (emitted: true, preserveContents: true);
  }

  bool _emitSurfaceCard(RenderObject object, Rect rect, double opacity) {
    if (object is! RenderDecoratedBox || object.decoration is! BoxDecoration) {
      return false;
    }
    // 只识别有明确背景和圆角的较大容器；小徽标、分割线、选中条仍由普通
    // RECT 表达。含输入框/滚动列表/多个点击后代的大容器可能是面板而不是
    // 卡片，交给内部真实组件，避免卡片实例套卡片实例。
    final decoration = object.decoration as BoxDecoration;
    if (decoration.borderRadius == null) return false;
    if (object.position == DecorationPosition.foreground) return false;
    final isGlassCard = _isGlassCardObject(object);
    if (!isGlassCard &&
        (decoration.color == null || rect.width < 120 || rect.height < 72)) {
      return false;
    }
    if (isGlassCard && (rect.width < 40 || rect.height < 40)) return false;
    var editableOrScrollable = false;
    var paragraphCount = 0;
    void inspect(RenderObject child) {
      if (child is RenderEditable || child is RenderSliver) {
        editableOrScrollable = true;
      }
      if (child is RenderParagraph && _iconWidgetOf(child) == null) {
        paragraphCount++;
      }
      child.visitChildren(inspect);
    }

    object.visitChildren(inspect);
    if (editableOrScrollable || (!isGlassCard && paragraphCount > 6)) {
      return false;
    }
    final radius = decoration.borderRadius!.resolve(TextDirection.ltr);
    final border = decoration.border;
    BorderSide? side;
    if (border is Border && border.top.width > 0) side = border.top;
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'CARD',
        name: 'card:surface',
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: _color(decoration.color!),
        cornerRadius: _clampRadius(radius.topLeft.x, rect),
        radius: _clampRadiusGeometry(radius, rect),
        shadows: decoration.boxShadow
            ?.map(
              (s) => {
                'color': _color(s.color),
                'offset': {'x': s.offset.dx, 'y': s.offset.dy},
                'blur': s.blurRadius,
                'spread': s.spreadRadius,
              },
            )
            .toList(),
        component: 'card.surface',
        componentProperties: {
          'contentMode': 'background',
          if (side != null) 'borderColor': _color(side.color),
          if (side != null) 'borderWidth': side.width,
        },
      ),
    );
    _count('card');
    return true;
  }

  bool _isGlassCardObject(RenderObject object) {
    return object is RenderDecoratedBox &&
        object.position != DecorationPosition.foreground &&
        object.decoration is GlassDecoration &&
        (object.decoration as GlassDecoration).color != null;
  }

  bool _isTransparentAppCardStateLayer(RenderObject object) {
    if (object is! RenderDecoratedBox ||
        object.decoration is! BoxDecoration ||
        object.position == DecorationPosition.foreground) {
      return false;
    }
    final decoration = object.decoration as BoxDecoration;
    if ((decoration.color?.a ?? 0) != 0 ||
        decoration.border != null ||
        (decoration.boxShadow?.isNotEmpty ?? false)) {
      return false;
    }
    final element = _creatorElement(object);
    if (element == null) return false;
    var result = false;
    var depth = 0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      final ancestorDecoration = switch (widget) {
        DecoratedBox(:final decoration) => decoration,
        AnimatedContainer(:final decoration) => decoration,
        _ => null,
      };
      // 已经进入 AppCard 的内容子树；内部独立按钮不属于 Hoverable 状态层。
      if (ancestorDecoration is GlassDecoration) return false;
      if (widget is Hoverable) {
        result = true;
        return false;
      }
      depth++;
      return depth <= 24;
    });
    return result;
  }

  bool _hasTapAncestor(Element element) {
    var found = false;
    var depth = 0;
    element.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      final tappable =
          widget is GestureDetector &&
              (widget.onTap != null || widget.onTapUp != null) ||
          widget is InkWell && widget.onTap != null;
      if (tappable) {
        found = true;
        return false;
      }
      depth++;
      return depth <= 18;
    });
    return found;
  }

  AnimatedButton? _animatedButtonOf(RenderObject object) {
    final element = _creatorElement(object);
    AnimatedButton? button;
    var depth = 0;
    element?.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is AnimatedButton) {
        button = widget;
        return false;
      }
      depth++;
      return depth <= 40;
    });
    return button;
  }

  ({bool emitted, bool preserveContents}) _emitAnimatedButton(
    RenderObject object,
    Rect rect,
    double opacity,
  ) {
    final button = _animatedButtonOf(object);
    if (button == null ||
        object is! RenderDecoratedBox ||
        object.decoration is! BoxDecoration) {
      return (emitted: false, preserveContents: false);
    }
    final decoration = object.decoration as BoxDecoration;
    final radius = decoration.borderRadius?.resolve(TextDirection.ltr);
    final border = decoration.border;
    BorderSide? side;
    if (border is Border && border.top.width > 0) side = border.top;
    final textStyle = button.textStyle;
    final preserveContents = button.icon != null;
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'BUTTON',
        name: 'button:animated',
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: decoration.color == null ? null : _color(decoration.color!),
        cornerRadius: _clampRadius(radius?.topLeft.x, rect),
        radius: _clampRadiusGeometry(radius, rect),
        component: 'button.animated',
        componentProperties: {
          'label': button.label ?? '',
          if (side != null) 'borderColor': _color(side.color),
          if (side != null) 'borderWidth': side.width,
          if (textStyle?.fontSize != null) 'fontSize': textStyle!.fontSize,
          if (button.icon != null) 'icon': button.icon!.name,
          'contentMode': preserveContents ? 'background' : 'label',
        },
      ),
    );
    _count('button');
    return (emitted: true, preserveContents: preserveContents);
  }

  ButtonStyleButton? _buttonOf(RenderObject object) {
    final element = _creatorElement(object);
    ButtonStyleButton? button;
    var depth = 0;
    element?.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is ButtonStyleButton) {
        button = widget;
        return false;
      }
      depth++;
      return depth <= 10;
    });
    return button;
  }

  String _buttonKind(ButtonStyleButton button) {
    if (button is FilledButton) return 'filled';
    if (button is ElevatedButton) return 'elevated';
    if (button is OutlinedButton) return 'outlined';
    if (button is TextButton) return 'text';
    return 'standard';
  }

  ({bool emitted, bool preserveContents}) _emitButton(
    RenderObject object,
    Rect rect,
    double opacity,
  ) {
    final button = _buttonOf(object);
    if (button == null) return (emitted: false, preserveContents: false);
    // 只在按钮最外层的 Material 上生成一个组件节点；内部 Ink/Text 全部跳过。
    if (object is! RenderPhysicalModel && object is! RenderPhysicalShape) {
      return (emitted: false, preserveContents: false);
    }
    final context = _creatorElement(object);
    if (context == null) {
      return (emitted: false, preserveContents: false);
    }
    // themeStyleOf/defaultStyleOf 是框架 @protected 成员，不能从导出器直接
    // 调用。主题样式用公开的 ThemeData 扩展读取；未显式配置的默认值由真实
    // RenderPhysicalModel/形状兜底，颜色缺失时不伪造主题色。
    final theme = Theme.of(context);
    final ButtonStyle? themeStyle = switch (button) {
      ElevatedButton() => theme.elevatedButtonTheme.style,
      FilledButton() => theme.filledButtonTheme.style,
      OutlinedButton() => theme.outlinedButtonTheme.style,
      TextButton() => theme.textButtonTheme.style,
      _ => null,
    };
    const defaultStyle = ButtonStyle();
    final widgetStyle = button.style;
    T? resolve<T>(WidgetStateProperty<T>? Function(ButtonStyle style) pick) {
      return pick(widgetStyle ?? const ButtonStyle())?.resolve({}) ??
          pick(themeStyle ?? const ButtonStyle())?.resolve({}) ??
          pick(defaultStyle)?.resolve({});
    }

    final shape = resolve<OutlinedBorder?>((style) => style.shape);
    BorderRadius? radius;
    if (shape is RoundedRectangleBorder) {
      radius = shape.borderRadius.resolve(TextDirection.ltr);
    } else if (shape is StadiumBorder) {
      radius = BorderRadius.circular(rect.height / 2);
    }
    final background = resolve<Color?>((style) => style.backgroundColor);
    final foreground = resolve<Color?>((style) => style.foregroundColor);
    final border = resolve<BorderSide?>((style) => style.side);
    final textStyle = resolve<TextStyle?>((style) => style.textStyle);
    // ButtonStyleButton 的默认样式方法是 protected；未在 widget/theme 显式
    // 设置的颜色和形状仍可从实际 Material 渲染对象读取，不能统一填 8px。
    Color? effectiveBackground = background;
    BorderRadius? effectiveRadius = radius;
    if (object is RenderPhysicalModel) {
      effectiveBackground ??= object.color;
      effectiveRadius ??= object.borderRadius;
    } else if (object is RenderPhysicalShape) {
      effectiveBackground ??= object.color;
      final clipper = object.clipper;
      if (clipper is ShapeBorderClipper) {
        final physicalShape = clipper.shape;
        if (physicalShape is RoundedRectangleBorder) {
          effectiveRadius ??= physicalShape.borderRadius.resolve(
            TextDirection.ltr,
          );
        } else if (physicalShape is StadiumBorder) {
          effectiveRadius ??= BorderRadius.circular(rect.height / 2);
        }
      }
    }
    final label = _buttonLabel(button.child);
    // 纯 Text 由组件属性承载；Row/自定义内容保留真实文字和图标图层，避免
    // 为了合并按钮而丢失内容。后代装饰盒会按普通背景导出，不再重复建按钮。
    final preserveContents = button.child is! Text;
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'BUTTON',
        name: 'button:${_buttonKind(button)}',
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: effectiveBackground == null ? null : _color(effectiveBackground),
        cornerRadius: _clampRadius(effectiveRadius?.topLeft.x, rect),
        radius: _clampRadiusGeometry(effectiveRadius, rect),
        component: 'button.${_buttonKind(button)}',
        componentProperties: {
          'label': label,
          if (foreground != null) 'foreground': _color(foreground),
          if (border != null) 'borderColor': _color(border.color),
          if (border != null) 'borderWidth': border.width,
          if (textStyle?.fontSize != null) 'fontSize': textStyle!.fontSize,
          'contentMode': preserveContents ? 'background' : 'label',
        },
      ),
    );
    _count('button');
    return (emitted: true, preserveContents: preserveContents);
  }

  String _buttonLabel(Widget? child) {
    if (child is Text) return child.data ?? child.textSpan?.toPlainText() ?? '';
    if (child is Row) {
      for (final item in child.children) {
        final label = _buttonLabel(item);
        if (label.isNotEmpty) return label;
      }
    }
    return '';
  }

  Element? _creatorElement(RenderObject object) {
    Object? creator;
    try {
      creator = (object as dynamic).debugCreator as Object?;
    } catch (_) {
      return null;
    }
    if (creator is DebugCreator) return creator.element;
    return null;
  }

  DrawIcon? _drawIconOf(RenderObject object) {
    final element = _creatorElement(object);
    DrawIcon? icon;
    var depth = 0;
    element?.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is DrawIcon) {
        icon = widget;
        return false;
      }
      depth++;
      return depth <= 18;
    });
    return icon;
  }

  Icon? _iconWidgetOf(RenderObject object) {
    final element = _creatorElement(object);
    Icon? icon;
    var depth = 0;
    element?.visitAncestorElements((ancestor) {
      final widget = ancestor.widget;
      if (widget is Icon) {
        icon = widget;
        return false;
      }
      depth++;
      return depth <= 12;
    });
    return icon;
  }

  StrokeIcon? _mappedIcon(IconData data) {
    if (data.fontFamily == 'CupertinoIcons') {
      return kCupertinoStrokeIcons[data.codePoint];
    }
    return kMaterialStrokeIcons[data.codePoint];
  }

  bool _emitIcon(RenderObject object, Rect rect, double opacity) {
    final drawIcon = object is RenderCustomPaint ? _drawIconOf(object) : null;
    final iconWidget = _iconWidgetOf(object);
    final mappedIcon = iconWidget?.icon == null
        ? null
        : _mappedIcon(iconWidget!.icon!);
    if (drawIcon == null && mappedIcon == null) return false;
    // Icon 是 RenderParagraph，只在该层替换字形；DrawIcon 仍取自绘
    // CustomPaint，避免祖先查找让多个后代重复输出同一图标。
    if (drawIcon == null && object is! RenderParagraph) return false;
    final icon = drawIcon?.icon ?? mappedIcon!;
    final color =
        drawIcon?.color ??
        iconWidget?.color ??
        IconTheme.of(_creatorElement(object)!).color ??
        const Color(0xFF6E6C66);
    final strokeWidth = drawIcon?.weight ?? 2.0;
    _add(
      FigmaExportNode(
        id: 'n${_seq++}',
        kind: 'ICON',
        name: 'icon:${icon.name}',
        x: rect.left,
        y: rect.top,
        width: rect.width,
        height: rect.height,
        opacity: opacity,
        color: _color(color),
        icon: icon.name,
        viewBox: icon.viewBox,
        paths: [
          for (final path in icon.paths) {'d': path.d, 'filled': path.solid},
        ],
        strokeWidth: strokeWidth,
      ),
    );
    _count('icon');
    return true;
  }

  void _emit(
    RenderObject object,
    Rect rect,
    double opacity, {
    bool decorationAsSurface = false,
  }) {
    if (object is RenderParagraph) {
      final text = object.text.toPlainText();
      if (text.trim().isEmpty) return;
      // Icon 使用私有字体码点，不能作为普通文本导出。已识别的在 ICON 分支
      // 替换为 SVG；未映射的由调用方生成局部截图，避免出现缺字方框。
      if (_iconWidgetOf(object) != null) return;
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
      final node = _decorationNode(
        rect,
        decoration,
        opacity,
        decorationAsSurface ? 'surface' : 'decoration',
      );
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

  bool _sameCardSubtree(RenderObject? a, RenderObject? b) {
    if (a == null || b == null) return false;
    if (identical(a, b)) return true;
    bool isAncestor(RenderObject ancestor, RenderObject node) {
      RenderObject? current = node;
      for (var depth = 0; current != null && depth < 40; depth++) {
        if (identical(current, ancestor)) return true;
        current = current.parent;
      }
      return false;
    }

    // 只合并祖先/后代装饰；Stack 中两个独立兄弟卡片互不合并。
    return isAncestor(a, b) || isAncestor(b, a);
  }

  /// 合并同一卡片外层/内容层产生的多个等价 surface。
  ///
  /// 一些通用 Card 由“透明装饰 + 真实白底阴影 + 前景边框”三层组成，它们
  /// 的几何完全一致。只保留一个实例，并把实际可见的颜色、边框和阴影合并
  /// 到该节点；不同位置或不同不透明底色的卡片绝不按坐标猜测合并。
  void _mergeNestedCardSurfaces() {
    bool isTransparent(FigmaExportNode node) {
      final alpha = (node.color?['a'] as num?) ?? 0;
      return alpha == 0;
    }

    bool sameGeometry(FigmaExportNode a, FigmaExportNode b) {
      // Border.all 会让内层装饰的 Rect 四边各缩进一个边框宽度；真实页面
      // 还存在 0.56/1.12 的缩放边框，允许最多 2px 的单层内缩。
      final inset = (a.x - b.x).abs();
      final sameInset =
          inset <= 2 &&
          (a.y - b.y).abs() <= inset + 0.75 &&
          ((a.width - b.width).abs() - 2 * inset).abs() <= 1.5 &&
          ((a.height - b.height).abs() - 2 * inset).abs() <= 1.5;
      return sameInset &&
          jsonEncode(a.radius ?? a.cornerRadius) ==
              jsonEncode(b.radius ?? b.cornerRadius);
    }

    var index = 0;
    while (index < _nodes.length) {
      final current = _nodes[index];
      if (current.component != 'card.surface') {
        index++;
        continue;
      }
      final matchedIndices = <int>[];
      for (
        var otherIndex = index + 1;
        otherIndex < _nodes.length;
        otherIndex++
      ) {
        final other = _nodes[otherIndex];
        if (other.component == 'card.surface' &&
            sameGeometry(current, other) &&
            _sameCardSubtree(current.sourceObject, other.sourceObject)) {
          matchedIndices.add(otherIndex);
        }
      }
      if (matchedIndices.isNotEmpty) {
        final matches = [current, ...matchedIndices.map((i) => _nodes[i])];
        final visible = matches.where((node) => !isTransparent(node)).toList();
        final colors = visible.map((node) => jsonEncode(node.color)).toSet();
        if (colors.length <= 1) {
          final preferred = visible.isNotEmpty
              ? visible.firstWhere(
                  (node) =>
                      (node.shadows?.isNotEmpty ?? false) ||
                      node.componentProperties?['borderWidth'] != null,
                  orElse: () => visible.first,
                )
              : current;
          preferred.shadows ??= current.shadows;
          preferred.componentProperties ??= Map<String, Object?>.from(
            current.componentProperties ?? const {},
          );
          for (final node in matches) {
            if (identical(node, preferred)) continue;
            preferred.shadows ??= node.shadows;
            final props = preferred.componentProperties!;
            final otherProps = node.componentProperties;
            if (!props.containsKey('borderColor') &&
                otherProps?['borderColor'] != null) {
              props['borderColor'] = otherProps!['borderColor'];
              props['borderWidth'] = otherProps['borderWidth'];
            }
          }
          final removeSet = matches
              .where((node) => !identical(node, preferred))
              .toSet();
          _nodes.removeWhere(removeSet.contains);
          if (!identical(preferred, current)) {
            final preferredIndex = _nodes.indexOf(preferred);
            if (preferredIndex != index) {
              _nodes.removeAt(preferredIndex);
              _nodes.insert(index, preferred);
            }
          }
        }
      }
      index++;
    }
  }

  void _add(FigmaExportNode node, {RenderObject? sourceObject}) {
    node.sourceObject = sourceObject ?? _currentObject;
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
