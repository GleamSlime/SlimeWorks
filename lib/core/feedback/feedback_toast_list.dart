import 'package:material_ui/material_ui.dart';

import '../theme/app_motion.dart';

/// Toast 列表的插入、删除与重排动画。
///
/// 删除项会短暂保留在原来的位置并收起高度，后续卡片随之平滑移动；
/// 新项从上方轻微下落、缩放并展开。全局与局部 Toast 共用此组件。
class FeedbackToastList extends StatefulWidget {
  const FeedbackToastList({
    super.key,
    required this.ids,
    required this.children,
  });

  /// 当前仍在 FeedbackCenter 中的 Toast ID，顺序即展示顺序。
  final List<String> ids;

  /// 每个 ID 对应的最新卡片；退场项使用删除前最后一帧的卡片。
  final Map<String, Widget> children;

  @override
  State<FeedbackToastList> createState() => _FeedbackToastListState();
}

class _FeedbackToastListState extends State<FeedbackToastList> {
  final List<_ToastListEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    for (final id in widget.ids) {
      final child = widget.children[id];
      if (child != null) {
        _entries.add(_ToastListEntry(id: id, child: child));
      }
    }
  }

  @override
  void didUpdateWidget(covariant FeedbackToastList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcileEntries();
  }

  void _reconcileEntries() {
    final old = List<_ToastListEntry>.from(_entries);
    final byId = {for (final entry in old) entry.id: entry};
    final activeIds = widget.ids.toSet();
    final result = <_ToastListEntry>[];
    final placed = <String>{};

    // 删除项留在旧位置：例如删除第一条时，它应在顶部收起，
    // 而不是先跳到列表末尾再消失。
    void flushRemovedBefore(String anchorId) {
      for (final entry in old) {
        if (entry.id == anchorId) break;
        if (placed.contains(entry.id) || activeIds.contains(entry.id)) continue;
        entry.leaving = true;
        result.add(entry);
        placed.add(entry.id);
      }
    }

    for (final id in widget.ids) {
      final existing = byId[id];
      if (existing == null) {
        final child = widget.children[id];
        if (child != null) result.add(_ToastListEntry(id: id, child: child));
        continue;
      }

      flushRemovedBefore(id);
      existing
        ..leaving = false
        ..child = widget.children[id] ?? existing.child;
      result.add(existing);
      placed.add(id);
    }

    for (final entry in old) {
      if (placed.contains(entry.id) || activeIds.contains(entry.id)) continue;
      entry.leaving = true;
      result.add(entry);
      placed.add(entry.id);
    }

    _entries
      ..clear()
      ..addAll(result);
  }

  void _removeEntry(_ToastListEntry entry) {
    if (!mounted) return;
    setState(() {
      _entries.removeWhere((item) => identical(item, entry));
    });
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (final entry in _entries)
          _AnimatedToastEntry(
            key: ValueKey('animated-toast-${entry.id}'),
            leaving: entry.leaving,
            onRemoved: () => _removeEntry(entry),
            child: entry.child,
          ),
      ],
    );
  }
}

class _ToastListEntry {
  _ToastListEntry({required this.id, required this.child});

  final String id;
  Widget child;
  bool leaving = false;
}

class _AnimatedToastEntry extends StatefulWidget {
  const _AnimatedToastEntry({
    super.key,
    required this.child,
    required this.leaving,
    required this.onRemoved,
  });

  final Widget child;
  final bool leaving;
  final VoidCallback onRemoved;

  @override
  State<_AnimatedToastEntry> createState() => _AnimatedToastEntryState();
}

class _AnimatedToastEntryState extends State<_AnimatedToastEntry>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.springSettle,
    reverseDuration: AppMotion.fast,
  );
  late final Animation<double> _animation = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.decelerate,
    reverseCurve: AppMotion.accelerate,
  );
  bool _initialized = false;
  bool _removeScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
    } else {
      _controller.forward();
    }
    _controller.addStatusListener(_onStatus);
  }

  void _onStatus(AnimationStatus status) {
    if (status == AnimationStatus.dismissed && widget.leaving) {
      widget.onRemoved();
    }
  }

  @override
  void didUpdateWidget(covariant _AnimatedToastEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.leaving == widget.leaving) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      if (widget.leaving) _scheduleImmediateRemoval();
      return;
    }
    if (widget.leaving) {
      _controller.reverse();
    } else {
      _controller.forward();
    }
  }

  void _scheduleImmediateRemoval() {
    if (_removeScheduled) return;
    _removeScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) widget.onRemoved();
    });
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // 删除提示后业务状态已失效，退场动画期间不能再次点击操作按钮或关闭按钮。
    return IgnorePointer(
      ignoring: widget.leaving,
      child: ExcludeFocus(
        excluding: widget.leaving,
        child: ExcludeSemantics(
          excluding: widget.leaving,
          child: SizeTransition(
            sizeFactor: _animation,
            alignment: Alignment.topCenter,
            child: AnimatedBuilder(
              animation: _animation,
              builder: (context, child) {
                final t = _animation.value.clamp(0.0, 1.0);
                return Opacity(
                  opacity: t,
                  child: Transform.scale(
                    scale: 0.96 + 0.04 * t,
                    alignment: Alignment.topCenter,
                    child: FractionalTranslation(
                      translation: Offset(0, -0.08 * (1 - t)),
                      child: child,
                    ),
                  ),
                );
              },
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
