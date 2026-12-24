import 'package:material_ui/material_ui.dart';

import '../theme/app_motion.dart';

/// 反馈浮层通用的插入、删除、重排与状态切换动画列表。
///
/// 删除项会短暂保留在原来的位置并收起高度，后续卡片随之平滑移动；
/// 新项从上方轻微下落、缩放并展开；同一 ID 内容变化时触发一次轻微脉冲。
class FeedbackAnimatedList extends StatefulWidget {
  const FeedbackAnimatedList({
    super.key,
    required this.ids,
    required this.children,
    this.revisions = const {},
    this.spacing = 0,
  });

  /// 当前仍在 FeedbackCenter 中的条目 ID，顺序即展示顺序。
  final List<String> ids;

  /// 每个 ID 对应的最新卡片；退场项使用删除前最后一帧的卡片。
  final Map<String, Widget> children;

  /// 每个 ID 的内容签名；签名变化时播放状态切换动画。
  final Map<String, Object?> revisions;

  /// 每个条目底部保留的间距，随条目高度一起展开和收起。
  final double spacing;

  @override
  State<FeedbackAnimatedList> createState() => _FeedbackAnimatedListState();
}

class _FeedbackAnimatedListState extends State<FeedbackAnimatedList> {
  final List<_AnimatedListEntry> _entries = [];

  @override
  void initState() {
    super.initState();
    for (final id in widget.ids) {
      final child = widget.children[id];
      if (child != null) {
        _entries.add(_AnimatedListEntry(id: id, child: child));
      }
    }
  }

  @override
  void didUpdateWidget(covariant FeedbackAnimatedList oldWidget) {
    super.didUpdateWidget(oldWidget);
    _reconcileEntries();
  }

  void _reconcileEntries() {
    final old = List<_AnimatedListEntry>.from(_entries);
    final byId = {for (final entry in old) entry.id: entry};
    final activeIds = widget.ids.toSet();
    final result = <_AnimatedListEntry>[];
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
        if (child != null) result.add(_AnimatedListEntry(id: id, child: child));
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

  void _removeEntry(_AnimatedListEntry entry) {
    if (!mounted) return;
    setState(() {
      _entries.removeWhere((item) => identical(item, entry));
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_entries.isEmpty) return const SizedBox.shrink();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (final entry in _entries)
          _AnimatedFeedbackEntry(
            key: ValueKey('animated-feedback-${entry.id}'),
            id: entry.id,
            leaving: entry.leaving,
            revision: widget.revisions[entry.id] ?? entry.id,
            spacing: widget.spacing,
            onRemoved: () => _removeEntry(entry),
            child: entry.child,
          ),
      ],
    );
  }
}

class _AnimatedListEntry {
  _AnimatedListEntry({required this.id, required this.child});

  final String id;
  Widget child;
  bool leaving = false;
}

class _AnimatedFeedbackEntry extends StatefulWidget {
  const _AnimatedFeedbackEntry({
    super.key,
    required this.id,
    required this.child,
    required this.revision,
    required this.spacing,
    required this.leaving,
    required this.onRemoved,
  });

  final String id;
  final Widget child;
  final Object? revision;
  final double spacing;
  final bool leaving;
  final VoidCallback onRemoved;

  @override
  State<_AnimatedFeedbackEntry> createState() => _AnimatedFeedbackEntryState();
}

class _AnimatedFeedbackEntryState extends State<_AnimatedFeedbackEntry>
    with TickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.springSettle,
    reverseDuration: AppMotion.fast,
  );
  late final AnimationController _changeController = AnimationController(
    vsync: this,
    duration: AppMotion.base,
    value: 1,
  );
  late final Animation<double> _animation = CurvedAnimation(
    parent: _controller,
    curve: AppMotion.decelerate,
    reverseCurve: AppMotion.accelerate,
  );
  late final Listenable _motion = Listenable.merge([_animation, _changeController]);
  bool _initialized = false;
  bool _removeScheduled = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_initialized) return;
    _initialized = true;
    if (MediaQuery.disableAnimationsOf(context)) {
      _controller.value = 1;
      _changeController.value = 1;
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
  void didUpdateWidget(covariant _AnimatedFeedbackEntry oldWidget) {
    super.didUpdateWidget(oldWidget);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    if (oldWidget.revision != widget.revision && !widget.leaving) {
      if (reduceMotion) {
        _changeController.value = 1;
      } else {
        _changeController.forward(from: 0);
      }
    }
    if (oldWidget.leaving == widget.leaving) return;
    if (reduceMotion) {
      if (widget.leaving) {
        _scheduleImmediateRemoval();
      } else {
        _controller.value = 1;
      }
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
      if (mounted && widget.leaving) widget.onRemoved();
    });
  }

  @override
  void dispose() {
    _controller.removeStatusListener(_onStatus);
    _controller.dispose();
    _changeController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    // 删除提示后业务状态已失效，退场动画期间不能再次点击操作按钮或关闭按钮。
    return IgnorePointer(
      ignoring: widget.leaving,
      child: ExcludeFocus(
        excluding: widget.leaving,
        child: ExcludeSemantics(
          excluding: widget.leaving,
          child: _NoClipSizeTransition(
            key: ValueKey('feedback-entry-size-${widget.id}'),
            sizeFactor: _animation,
            alignment: Alignment.topCenter,
            child: AnimatedBuilder(
              animation: _motion,
              builder: (context, child) {
                final t = _animation.value.clamp(0.0, 1.0);
                final pulse = _changeController.value.clamp(0.0, 1.0);
                final scale = (0.96 + 0.04 * t) * (0.97 + 0.03 * pulse);
                final opacity = (t * (0.88 + 0.12 * pulse)).clamp(0.0, 1.0);
                return Opacity(
                  opacity: opacity,
                  child: Transform.scale(
                    key: ValueKey('feedback-entry-scale-${widget.id}'),
                    scale: scale,
                    alignment: Alignment.topCenter,
                    child: FractionalTranslation(
                      translation: Offset(0, -0.08 * (1 - t)),
                      child: child,
                    ),
                  ),
                );
              },
              child: Padding(
                padding: EdgeInsets.only(bottom: widget.spacing),
                child: AnimatedSize(
                  duration: reduceMotion ? Duration.zero : AppMotion.base,
                  curve: AppMotion.decelerate,
                  alignment: Alignment.topCenter,
                  clipBehavior: Clip.none,
                  child: widget.child,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 保留纵向展开动画但不加 ClipRect，避免裁掉条目卡片向外扩散的阴影。
class _NoClipSizeTransition extends SizeTransition {
  const _NoClipSizeTransition({super.key, required super.sizeFactor, super.alignment, super.child});

  @override
  Widget build(BuildContext context) {
    final factor = sizeFactor.value;
    return Align(
      alignment: alignment ?? AlignmentDirectional.centerStart,
      heightFactor: factor < 0 ? 0 : factor,
      child: child,
    );
  }
}
