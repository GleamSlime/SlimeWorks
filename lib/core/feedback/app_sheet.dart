import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;

/// 公共底部面板：iOS 风格拖拽指示器、圆角、安全区与独立内容滚动。
///
/// [builder] 只构建内容区；标题、X、底部操作由统一外壳提供。
/// 若需要提交中禁止误关，将 [barrierDismissible] 设为 false，
/// 并在 builder 内通过 PopScope(canPop: false) 控制系统返回。
class AppSheet {
  AppSheet._();

  static Future<T?> show<T>(
    BuildContext context, {
    String? title,
    String? subtitle,
    required WidgetBuilder builder,
    List<Widget>? actions,
    List<Widget> Function(BuildContext context)? actionsBuilder,
    bool showClose = true,
    bool showDragHandle = true,
    bool isScrollControlled = true,
    bool barrierDismissible = true,
    double initialChildSize = .56,
    double minChildSize = .28,
    double maxChildSize = .92,
    bool enableDrag = true,
  }) {
    return showModalBottomSheet<T>(
      context: context,
      isScrollControlled: isScrollControlled,
      isDismissible: barrierDismissible,
      enableDrag: enableDrag,
      backgroundColor: Colors.transparent,
      barrierColor: AppSemantic.of(context).scrim,
      builder: (sheetContext) => _AppSheetShell<T>(
        title: title,
        subtitle: subtitle,
        builder: builder,
        actions: actions,
        actionsBuilder: actionsBuilder,
        showClose: showClose,
        showDragHandle: showDragHandle,
        initialChildSize: initialChildSize,
        minChildSize: minChildSize,
        maxChildSize: maxChildSize,
      ),
    );
  }
}

class _AppSheetShell<T> extends StatefulWidget {
  const _AppSheetShell({
    this.title,
    this.subtitle,
    required this.builder,
    this.actions,
    this.actionsBuilder,
    required this.showClose,
    required this.showDragHandle,
    required this.initialChildSize,
    required this.minChildSize,
    required this.maxChildSize,
  });

  final String? title;
  final String? subtitle;
  final WidgetBuilder builder;
  final List<Widget>? actions;
  final List<Widget> Function(BuildContext context)? actionsBuilder;
  final bool showClose;
  final bool showDragHandle;
  final double initialChildSize;
  final double minChildSize;
  final double maxChildSize;

  @override
  State<_AppSheetShell<T>> createState() => _AppSheetShellState<T>();
}

class _AppSheetShellState<T> extends State<_AppSheetShell<T>> {
  DraggableScrollableController? _dragController;

  @override
  void initState() {
    super.initState();
    _dragController = DraggableScrollableController();
  }

  @override
  void dispose() {
    _dragController?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final media = MediaQuery.of(context);

    return Padding(
      padding: EdgeInsets.only(bottom: media.viewInsets.bottom),
      child: DraggableScrollableSheet(
        controller: _dragController,
        initialChildSize: widget.initialChildSize.clamp(
          widget.minChildSize,
          widget.maxChildSize,
        ),
        minChildSize: widget.minChildSize,
        maxChildSize: widget.maxChildSize,
        expand: false,
        builder: (context, scrollController) {
          return Container(
            decoration: BoxDecoration(
              color: s.surfaceRaised,
              borderRadius: BorderRadius.vertical(
                top: Radius.circular(scaleW(28)),
              ),
              border: Border(
                top: BorderSide(color: s.glassBorder, width: m.strokeHairline),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: .18),
                  blurRadius: scaleW(36),
                  offset: Offset(0, scaleW(-8)),
                ),
              ],
            ),
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.showDragHandle)
                    Semantics(
                      label: '拖拽或下滑关闭底部面板',
                      button: true,
                      child: GestureDetector(
                        key: const ValueKey('app-sheet-handle'),
                        behavior: HitTestBehavior.opaque,
                        onVerticalDragUpdate: (details) {
                          final size = MediaQuery.sizeOf(context).height;
                          final current =
                              _dragController?.size ?? widget.initialChildSize;
                          _dragController?.jumpTo(
                            (current - details.delta.dy / size).clamp(
                              widget.minChildSize,
                              widget.maxChildSize,
                            ),
                          );
                        },
                        onVerticalDragEnd: (details) {
                          final velocity = details.primaryVelocity ?? 0;
                          final size =
                              _dragController?.size ?? widget.initialChildSize;
                          if (velocity > 500 ||
                              size <= widget.minChildSize + .08) {
                            Navigator.of(context).pop();
                          } else if (size < widget.initialChildSize) {
                            _dragController?.animateTo(
                              widget.initialChildSize,
                              duration: const Duration(milliseconds: 220),
                              curve: Curves.easeOutCubic,
                            );
                          }
                        },
                        child: SizedBox(
                          height: scaleW(24),
                          child: Center(
                            child: Container(
                              width: scaleW(36),
                              height: scaleW(5),
                              decoration: BoxDecoration(
                                color: s.borderStrong,
                                borderRadius: m.radiusPill,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  if (widget.title != null || widget.showClose)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        m.kSpace20,
                        m.kSpace4,
                        m.kSpace12,
                        m.kSpace12,
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (widget.title != null)
                                  Text(
                                    widget.title!,
                                    style: AppTextStyles.sectionTitle(context),
                                  ),
                                if (widget.subtitle != null)
                                  Padding(
                                    padding: EdgeInsets.only(top: m.kSpace2),
                                    child: Text(
                                      widget.subtitle!,
                                      style: AppTextStyles.caption(
                                        context,
                                      ).copyWith(color: s.textSecondary),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          if (widget.showClose)
                            IconButton(
                              key: const ValueKey('app-sheet-close'),
                              tooltip: '关闭',
                              onPressed: () => Navigator.of(context).pop(),
                              icon: DrawIcon(
                                StrokeIcons.close,
                                size: m.iconSize14,
                              ),
                              visualDensity: VisualDensity.compact,
                            ),
                        ],
                      ),
                    ),
                  Flexible(
                    child: SingleChildScrollView(
                      controller: scrollController,
                      padding: EdgeInsets.fromLTRB(
                        m.kSpace20,
                        0,
                        m.kSpace20,
                        m.kSpace12,
                      ),
                      child: widget.builder(context),
                    ),
                  ),
                  if ((widget.actions?.isNotEmpty ?? false) ||
                      widget.actionsBuilder != null)
                    Builder(
                      builder: (actionContext) {
                        final actions =
                            widget.actionsBuilder?.call(actionContext) ??
                            widget.actions!;
                        if (actions.isEmpty) return const SizedBox.shrink();
                        return Padding(
                          padding: EdgeInsets.fromLTRB(
                            m.kSpace20,
                            m.kSpace8,
                            m.kSpace20,
                            m.kSpace8,
                          ),
                          child: Row(
                            spacing: m.kSpace8,
                            children: [
                              for (final action in actions)
                                Expanded(child: action),
                            ],
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
