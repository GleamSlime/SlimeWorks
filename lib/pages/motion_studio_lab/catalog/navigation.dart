import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

part 'navigation_p1.dart';
part 'navigation_p2.dart';

const _c = MotionCategory.navigation;

final List<MotionEntry> navigationEntries = [
  ..._navigationEntriesP1,
  ..._navigationEntriesP2,
];

/// Page content behind the navigation bars.
class _Pages extends StatelessWidget {
  const _Pages({required this.index});
  final int index;

  @override
  Widget build(BuildContext context) => Center(
    child: AnimatedSwitcher(
      duration: Motion.duration(context, const Duration(milliseconds: 320)),
      child: Text(
        const ['Home', 'Search', 'Saved', 'You', 'More'][index],
        key: ValueKey(index),
        style: TextStyle(
          fontSize: 48,
          letterSpacing: -2,
          fontWeight: FontWeight.w800,
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.32),
        ),
      ),
    ),
  );
}

class _Tiles extends StatelessWidget {
  const _Tiles();

  @override
  Widget build(BuildContext context) => GridView.count(
    crossAxisCount: 2,
    padding: const EdgeInsets.all(16),
    mainAxisSpacing: 12,
    crossAxisSpacing: 12,
    physics: const NeverScrollableScrollPhysics(),
    children: [
      for (var i = 0; i < 4; i++)
        ClipRRect(borderRadius: BorderRadius.circular(18), child: Scenery(i)),
    ],
  );
}

/// First page and trigger shared by the route demos.
class _RouteDemo extends StatelessWidget {
  const _RouteDemo({required this.open, this.round = false});
  final void Function(
    BuildContext context,
    WidgetBuilder page,
    BuildContext trigger,
  )
  open;
  final bool round;

  @override
  Widget build(BuildContext context) {
    Widget page(BuildContext context) => _Detail(
      seed: 1,
      title: 'Morning ferry',
      onBack: () => Navigator.of(context).pop(),
    );
    final trigger = Builder(
      builder: (trigger) => round
          ? FloatingActionButton(
              heroTag: null,
              shape: const CircleBorder(),
              elevation: 2,
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Theme.of(context).colorScheme.onPrimary,
              tooltip: 'Open',
              onPressed: () => open(context, page, trigger),
              child: const Icon(Icons.arrow_forward_rounded),
            )
          : FilledButton(
              style: FilledButton.styleFrom(minimumSize: const Size(120, 50)),
              onPressed: () => open(context, page, trigger),
              child: const Text('Open'),
            ),
    );
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const DemoBar('Departures'),
              for (final (time, place) in const [
                ('06:40', 'Harbour'),
                ('07:15', 'North pier'),
                ('08:05', 'Lighthouse'),
                ('09:30', 'Old town'),
              ])
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 11, 20, 11),
                  child: Row(
                    children: [
                      Text(
                        time,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(width: 18),
                      Expanded(
                        child: Text(
                          place,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          Align(alignment: const Alignment(0.88, 0.88), child: trigger),
        ],
      ),
    );
  }
}

class _Detail extends StatelessWidget {
  const _Detail({
    required this.seed,
    required this.title,
    required this.onBack,
  });
  final int seed;
  final String title;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).colorScheme.surface,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          height: math.min(230, MediaQuery.sizeOf(context).height * 0.58),
          child: Stack(
            children: [
              Positioned.fill(child: Scenery(seed)),
              Padding(
                padding: const EdgeInsets.all(10),
                child: Material(
                  color: Colors.white.withValues(alpha: 0.9),
                  shape: const CircleBorder(),
                  child: BackButton(color: Colors.black, onPressed: onBack),
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 26,
                  letterSpacing: -0.7,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 6),
              const Text(
                'Bring a jumper. The top deck is colder than it looks, and the good seats go early.',
              ),
            ],
          ),
        ),
      ],
    ),
  );
}
