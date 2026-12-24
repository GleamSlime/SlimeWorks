import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

/// Markdown 文档/文件夹行的主体布局。
///
/// 真实行与骨架都使用这一组件，保证 36px 图标、标题/副标题、右侧操作位和
/// 垂直内边距只有一份定义。
class MarkdownLibraryTile extends StatelessWidget {
  const MarkdownLibraryTile({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.onOpen,
    this.trailing,
    this.encrypted = false,
    this.locked = false,
    this.placeholder = false,
  });

  final String title;
  final String subtitle;
  final StrokeIcon icon;
  final VoidCallback? onOpen;
  final Widget? trailing;
  final bool encrypted;
  final bool locked;

  /// 首屏骨架：保留真实文字排版，只把绘制内容换成加载色块。
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return InkWell(
      onTap: onOpen,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace16,
          vertical: m.kSpace10,
        ),
        child: Row(
          children: [
            Container(
              width: scaleW(36),
              height: scaleW(36),
              decoration: BoxDecoration(
                color: s.surfaceSunken,
                borderRadius: m.radiusControl,
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  DrawIcon(icon, color: s.accentText),
                  if (encrypted)
                    Positioned(
                      right: m.kSpace1,
                      bottom: m.kSpace1,
                      child: Icon(
                        locked ? Icons.lock_outline : Icons.lock_open_outlined,
                        size: scaleW(12),
                        color: s.accentText,
                      ),
                    ),
                ],
              ),
            ),
            SizedBox(width: m.kSpace12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (placeholder)
                    SkeletonMask(
                      widthFactor: 0.62,
                      placeholder: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(context).textTheme.bodyLarge,
                      ),
                    )
                  else
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                  SizedBox(height: scaleW(2)),
                  if (placeholder)
                    SkeletonMask(
                      widthFactor: 0.82,
                      placeholder: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: Theme.of(
                          context,
                        ).textTheme.bodySmall?.copyWith(color: s.textTertiary),
                      ),
                    )
                  else
                    Text(
                      subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(
                        context,
                      ).textTheme.bodySmall?.copyWith(color: s.textTertiary),
                    ),
                ],
              ),
            ),
            trailing ??
                SizedBox(width: m.kSpace48, height: m.kSpace48),
          ],
        ),
      ),
    );
  }
}

/// 顶部搜索按钮及其 Overlay；切换目录或销毁按钮时自动移除浮层。
class MarkdownLibrarySearchButton extends StatefulWidget {
  const MarkdownLibrarySearchButton({
    super.key,
    required this.query,
    required this.folderId,
    required this.onChanged,
  });

  final String query;
  final String folderId;
  final ValueChanged<String> onChanged;

  @override
  State<MarkdownLibrarySearchButton> createState() =>
      _MarkdownLibrarySearchButtonState();
}

class _MarkdownLibrarySearchButtonState
    extends State<MarkdownLibrarySearchButton> {
  final GlobalKey _buttonKey = GlobalKey();
  OverlayEntry? _overlay;

  @override
  void didUpdateWidget(MarkdownLibrarySearchButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.folderId != widget.folderId) _close();
  }

  @override
  void dispose() {
    _remove();
    super.dispose();
  }

  void _remove() {
    _overlay?.remove();
    _overlay = null;
  }

  void _close() {
    if (!mounted) return;
    _remove();
  }

  void _toggle() {
    if (_overlay != null) {
      _close();
      return;
    }
    final button = _buttonKey.currentContext?.findRenderObject() as RenderBox?;
    if (button == null) return;
    final origin = button.localToGlobal(Offset.zero);
    final screenWidth = MediaQuery.sizeOf(context).width;
    final width = screenWidth < 600 ? screenWidth - scaleW(24) : scaleW(380);
    final buttonRight = screenWidth - origin.dx - button.size.width;
    _overlay = OverlayEntry(
      builder: (context) => Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: _close,
            ),
          ),
          Positioned(
            top: origin.dy + button.size.height + scaleW(8),
            right: buttonRight.clamp(
              scaleW(12),
              screenWidth - width - scaleW(12),
            ),
            width: width,
            child: MarkdownLibrarySearchOverlay(
              initialQuery: widget.query,
              onChanged: widget.onChanged,
              onClose: _close,
            ),
          ),
        ],
      ),
    );
    Overlay.of(context).insert(_overlay!);
  }

  @override
  Widget build(BuildContext context) {
    return IconButton(
      key: _buttonKey,
      tooltip: '搜索当前目录',
      isSelected: widget.query.isNotEmpty,
      onPressed: _toggle,
      icon: const DrawIcon(StrokeIcons.search),
    );
  }
}

/// 顶部搜索按钮弹出的输入浮层。
class MarkdownLibrarySearchOverlay extends StatefulWidget {
  const MarkdownLibrarySearchOverlay({
    super.key,
    required this.initialQuery,
    required this.onChanged,
    required this.onClose,
  });

  final String initialQuery;
  final ValueChanged<String> onChanged;
  final VoidCallback onClose;

  @override
  State<MarkdownLibrarySearchOverlay> createState() =>
      _MarkdownLibrarySearchOverlayState();
}

class _MarkdownLibrarySearchOverlayState
    extends State<MarkdownLibrarySearchOverlay> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialQuery,
  );
  late final FocusNode _focusNode = FocusNode();

  @override
  void initState() {
    super.initState();
    _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _clear() {
    _controller.clear();
    widget.onChanged('');
    _focusNode.requestFocus();
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Shortcuts(
      shortcuts: {
        LogicalKeySet(LogicalKeyboardKey.escape): const DismissIntent(),
      },
      child: Actions(
        actions: {
          DismissIntent: CallbackAction<DismissIntent>(
            onInvoke: (_) {
              widget.onClose();
              return null;
            },
          ),
        },
        child: Material(
          key: const ValueKey('markdown-library-search-overlay'),
          elevation: 8,
          color: s.surfaceRaised,
          shadowColor: Colors.black.withValues(alpha: 0.2),
          borderRadius: m.radiusCard,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace12,
              vertical: m.kSpace8,
            ),
            child: Row(
              children: [
                DrawIcon(StrokeIcons.search, color: s.textSecondary),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: AppTextField(
                    key: const ValueKey('markdown-library-search-input'),
                    controller: _controller,
                    focusNode: _focusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.search,
                    onChanged: (value) {
                      widget.onChanged(value);
                      setState(() {});
                    },
                    decoration: const InputDecoration(
                      hintText: '搜索当前目录的文档标题',
                      border: InputBorder.none,
                      isDense: true,
                    ),
                  ),
                ),
                if (_controller.text.isNotEmpty)
                  IconButton(
                    key: const ValueKey('markdown-library-search-clear'),
                    tooltip: '清除搜索',
                    onPressed: _clear,
                    icon: const Icon(Icons.close),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 面包屑按钮与首屏骨架共用的尺寸定义。
class MarkdownBreadcrumbButton extends StatelessWidget {
  const MarkdownBreadcrumbButton({
    super.key,
    required this.label,
    required this.current,
    this.onTap,
    this.placeholder = false,
  });

  final String label;
  final bool current;
  final VoidCallback? onTap;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final buttonChild = placeholder
        ? SkeletonMask(
            widthFactor: 1,
            placeholder: Text(
              label,
              style: TextStyle(
                color: current ? s.textPrimary : s.textSecondary,
                fontWeight: current ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
          )
        : Text(
            label,
            style: TextStyle(
              color: current ? s.textPrimary : s.textSecondary,
              fontWeight: current ? FontWeight.w600 : FontWeight.w400,
            ),
          );
    return TextButton(
      onPressed: placeholder || current ? null : onTap,
      style: TextButton.styleFrom(
        minimumSize: Size(scaleW(32), scaleW(32)),
        padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace8),
      ),
      child: buttonChild,
    );
  }
}

/// 文件夹树节点与首屏骨架共用的布局。
class MarkdownTreeTile extends StatelessWidget {
  const MarkdownTreeTile({
    super.key,
    required this.label,
    required this.icon,
    this.selected = false,
    this.depth = 0,
    this.onTap,
    this.placeholder = false,
  });

  final String label;
  final StrokeIcon icon;
  final bool selected;
  final int depth;
  final VoidCallback? onTap;
  final bool placeholder;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(left: scaleW(depth * 12), bottom: scaleW(2)),
      child: Material(
        color: selected ? s.accentContainer : Colors.transparent,
        borderRadius: m.radiusControl,
        child: InkWell(
          borderRadius: m.radiusControl,
          onTap: placeholder ? null : onTap,
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace10,
              vertical: m.kSpace8,
            ),
            child: Row(
              children: [
                DrawIcon(
                  icon,
                  size: m.iconSize18,
                  color: selected ? s.accentText : s.textSecondary,
                ),
                SizedBox(width: m.kSpace8),
                Expanded(
                  child: placeholder
                      ? SkeletonMask(
                          widthFactor: 0.82,
                          placeholder: Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodyMedium
                                ?.copyWith(
                                  color: selected
                                      ? s.accentText
                                      : s.textPrimary,
                                  fontWeight: selected ? FontWeight.w600 : null,
                                ),
                          ),
                        )
                      : Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: Theme.of(context).textTheme.bodyMedium
                              ?.copyWith(
                                color: selected ? s.accentText : s.textPrimary,
                                fontWeight: selected ? FontWeight.w600 : null,
                              ),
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

/// 真实文档行的只读预览，供骨架尺寸回归测试复用。
class MarkdownDocumentTilePreview extends StatelessWidget {
  const MarkdownDocumentTilePreview({
    super.key,
    required this.title,
    required this.subtitle,
  });

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return MarkdownLibraryTile(
      title: title,
      subtitle: subtitle,
      icon: StrokeIcons.description,
      trailing: SizedBox(width: m.kSpace48, height: m.kSpace48),
    );
  }
}
