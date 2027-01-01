import 'package:material_ui/material_ui.dart';

import 'theme.dart';
import 'catalog/entry.dart';
import 'catalog/motion_script.dart';

/// Logical size every demo is designed for.
const stageSize = Size(360, 400);

/// The canvas on which a component is previewed.
///
/// It is a small app of its own: theme, navigator and overlay are local, so
/// dialogs and routes open inside the stage. It scales to any size.
class MotionStage extends StatefulWidget {
  const MotionStage({
    super.key,
    required this.entry,
    required this.knobs,
    this.touch,
    this.canvasKey,
    this.radius = 28,
    this.size,
  });

  final MotionEntry entry;
  final KnobValues knobs;

  /// Finger to draw during autoplay.
  final ValueNotifier<TouchPoint?>? touch;

  /// Identifies the design canvas for [MotionScript.stage].
  final GlobalKey? canvasKey;
  final double radius;

  /// Canvas to design for instead of [stageSize]. Shown without scaling.
  final Size? size;

  @override
  State<MotionStage> createState() => _MotionStageState();
}

class _MotionStageState extends State<MotionStage> {
  final HeroController _heroes = MaterialApp.createMaterialHeroController();
  // The navigator keeps its first route for life, so knob changes reach the
  // demo through a listenable instead of a rebuild.
  late final ValueNotifier<KnobValues> _knobs = ValueNotifier(widget.knobs);

  @override
  void didUpdateWidget(MotionStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.knobs, widget.knobs)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _knobs.value = widget.knobs;
      });
    }
  }

  @override
  void dispose() {
    _heroes.dispose();
    _knobs.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final ambient = Theme.of(context).brightness;
    final brightness = entry.category.alwaysDark ? Brightness.dark : ambient;
    final backdrop = entry.category.backdrop(ambient);
    final theme = stageTheme(entry.category.accent, brightness);
    final media = MediaQuery.of(context);

    final canvas = widget.size ?? stageSize;

    return AspectRatio(
      aspectRatio: canvas.aspectRatio,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(widget.radius),
        child: ColoredBox(
          color: backdrop,
          child: FittedBox(
            child: SizedBox.fromSize(
              key: widget.canvasKey,
              size: canvas,
              child: MediaQuery(
                data: media.copyWith(
                  size: canvas,
                  padding: EdgeInsets.zero,
                  viewPadding: EdgeInsets.zero,
                  viewInsets: EdgeInsets.zero,
                ),
                child: Theme(
                  data: theme,
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: HeroControllerScope(
                          controller: _heroes,
                          child: Navigator(
                            onGenerateRoute: (_) => PageRouteBuilder<void>(
                              pageBuilder: (context, _, _) => Material(
                                color: backdrop,
                                child: ValueListenableBuilder(
                                  valueListenable: _knobs,
                                  builder: (context, knobs, _) =>
                                      entry.fullBleed
                                      ? entry.demo(context, knobs)
                                      : Center(
                                          child: Padding(
                                            padding: const EdgeInsets.all(28),
                                            child: entry.demo(context, knobs),
                                          ),
                                        ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (widget.touch != null)
                        Positioned.fill(
                          child: IgnorePointer(child: _Finger(widget.touch!)),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Shows where the script is touching.
class _Finger extends StatelessWidget {
  const _Finger(this.touch);
  final ValueNotifier<TouchPoint?> touch;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
    valueListenable: touch,
    builder: (context, point, _) {
      if (point == null) return const SizedBox();
      return Stack(
        children: [
          Positioned(
            left: point.position.dx - 22,
            top: point.position.dy - 22,
            child: AnimatedScale(
              duration: const Duration(milliseconds: 120),
              scale: point.down ? 0.8 : 1.15,
              child: Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: ink.withValues(alpha: point.down ? 0.3 : 0.12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.85),
                    width: 2,
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
