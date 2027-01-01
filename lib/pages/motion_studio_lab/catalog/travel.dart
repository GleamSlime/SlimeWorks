import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.travel;

final List<MotionEntry> travelEntries = [
  MotionEntry(
    id: 'route-trace',
    name: 'Route trace',
    component: 'RouteTrace',
    file: 'route_trace',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'The route fills in behind a marker that leans into every bend and closes the ring at its destination.',
    approach: 'Waypoints become a smooth path through Catmull-Rom tangents. A tween moves the distance covered; the covered part, the marker and its heading are all read from the same PathMetric, so they cannot drift apart. Heading is averaged over a short window to stop it twitching.',
    apis: [
      'PathMetric.getTangentForOffset',
      'PathMetric.extractPath',
      'TweenAnimationBuilder',
    ],
    performance: 'The map sits behind its own RepaintBoundary and is not repainted while the marker moves.',
    accessibility: 'Reports the share of the route covered.',
    keywords: [
      'map',
      'navigation',
      'gps',
      'ride',
      'taxi',
      'trip',
      'directions',
    ],
    hint: 'Start the trip',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Trip', 2600, min: 800, max: 6000),
      RangeKnob('smooth', 'Smoothness', 1, min: 0, max: 1, decimals: 2),
      RangeKnob('stroke', 'Line', 7, min: 3, max: 12, unit: ' px'),
    ],
    state: 'double _progress = 0;',
    demo: (context, k) => Hold(
      0.0,
      (context, at, set) => Stack(
        children: [
          Positioned.fill(
            child: RouteTrace(
              progress: at,
              duration: k.ms('duration'),
              smoothness: k.number('smooth'),
              strokeWidth: k.number('stroke'),
              points: const [
                Offset(0.14, 0.72),
                Offset(0.33, 0.66),
                Offset(0.38, 0.44),
                Offset(0.58, 0.41),
                Offset(0.66, 0.2),
                Offset(0.86, 0.16),
              ],
              child: const CityMap(),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.92),
            child: FilledButton(
              key: const ValueKey('trip'),
              onPressed: () => set(at == 0 ? 1 : 0),
              child: Text(at == 0 ? 'Start trip' : 'Go back'),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
RouteTrace(
  progress: _progress,
  duration: ${k.msCode('duration')},
  smoothness: ${k.numCode('smooth', 2)},
  strokeWidth: ${k.numCode('stroke')},
  points: const [
    Offset(0.14, 0.78),
    Offset(0.38, 0.44),
    Offset(0.66, 0.2),
    Offset(0.86, 0.16),
  ],
  // Your map widget goes here.
  child: GestureDetector(onTap: () => setState(() => _progress = 1)),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('trip');
      await s.wait(3000);
      await s.tap('trip');
      await s.wait(2800);
    },
  ),
  MotionEntry(
    id: 'map-pin',
    name: 'Map pin',
    component: 'MapPin',
    file: 'map_pin',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Pins fall under gravity, squash as they hit the map and send out a ripple. Tap one and its head opens into a label.',
    approach: 'One controller covers delay, fall, rebound and ripple. The shadow tightens as the pin nears the ground, which is what sells the height. Selection is a separate spring that widens the head, so it can be interrupted while the pin is still landing.',
    apis: ['AnimationController', 'SpringBuilder', 'Align.widthFactor'],
    performance: 'Each pin animates once and then holds no active ticker.',
    accessibility:
        'The label is always read, open or not. The head is at least 44 px.',
    keywords: ['marker', 'location', 'map', 'poi', 'place'],
    hint: 'Tap a pin',
    fullBleed: true,
    replayOnTune: true,
    knobs: const [
      RangeKnob('drop', 'Drop height', 120, min: 20, max: 240, unit: ' px'),
      RangeKnob.ms('duration', 'Landing', 820, min: 400, max: 2000),
      RangeKnob('size', 'Size', 44, min: 44, max: 60, unit: ' px'),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, open, set) => Stack(
        fit: StackFit.expand,
        children: [
          const CityMap(),
          for (final (i, (x, y, icon, name, color)) in const [
            (
              0.26,
              0.4,
              Icons.local_cafe_rounded,
              'Cafe Lumen',
              Color(0xFFB24A1F),
            ),
            (0.7, 0.34, Icons.museum_rounded, 'City museum', Color(0xFF6546C4)),
            (0.46, 0.74, Icons.hotel_rounded, 'Hotel Faro', Color(0xFF0B6A9E)),
          ].indexed)
            Positioned(
              left: 360 * x,
              top: 400 * y,
              child: FractionalTranslation(
                translation: const Offset(-0.5, -1),
                child: MapPin(
                  label: name,
                  icon: icon,
                  color: color,
                  foregroundColor: Colors.white,
                  size: k.number('size'),
                  dropHeight: k.number('drop'),
                  duration: k.ms('duration'),
                  delay: Duration(milliseconds: 160 * i),
                  selected: open == i,
                  onTap: () => set(open == i ? null : i),
                ),
              ),
            ),
        ],
      ),
    ),
    code: (k) =>
        '''
MapPin(
  label: 'Cafe Lumen',
  icon: Icons.local_cafe,
  selected: _open,
  onTap: () => setState(() => _open = !_open),
  size: ${k.numCode('size')},
  dropHeight: ${k.numCode('drop')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(1500);
      await s.tap(Icons.local_cafe_rounded);
      await s.wait(900);
      await s.tap(Icons.hotel_rounded);
      await s.wait(900);
      await s.tap(Icons.hotel_rounded);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'marker-cluster',
    name: 'Marker cluster',
    component: 'MarkerCluster',
    file: 'marker_cluster',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A counted bubble bursts into the places inside it, each tied back to the centre by a line that thins and lets go.',
    approach: 'Every marker has its own spring from the centre to its place. Later ones are slightly slower, which makes the burst ripple. On the way back the bounce is removed, so nothing overshoots into its neighbours.',
    apis: [
      'SpringBuilder',
      'SpringDescription.withDurationAndBounce',
      'CustomPainter',
    ],
    performance: 'One spring per marker. Clusters of up to about twenty are comfortable.',
    accessibility: 'The bubble announces how many places it holds. Markers become readable only once they are visible.',
    keywords: ['map', 'zoom', 'markers', 'group', 'places'],
    hint: 'Tap the cluster, then the map',
    fullBleed: true,
    knobs: const [
      RangeKnob('bounce', 'Bounce', 0.32, min: 0, max: 0.6, decimals: 2),
      RangeKnob.ms('duration', 'Spring', 480, min: 200, max: 1200),
      SwitchKnob('links', 'Links', initial: true),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold(
      false,
      (context, open, set) => GestureDetector(
        onTap: () => set(false),
        excludeFromSemantics: true,
        child: Stack(
          fit: StackFit.expand,
          children: [
            const CityMap(),
            Center(
              child: MarkerCluster(
                expanded: open,
                onExpand: () => set(true),
                bounce: k.number('bounce'),
                duration: k.ms('duration'),
                showLinks: k.flag('links'),
                markers: [
                  for (final (i, o) in const [
                    Offset(-104, -52),
                    Offset(-18, -112),
                    Offset(88, -74),
                    Offset(112, 34),
                    Offset(24, 96),
                    Offset(-84, 70),
                  ].indexed)
                    ClusterMarker(
                      offset: o,
                      label: 'Viewpoint ${i + 1}',
                      onTap: () {},
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 3),
                          boxShadow: const [
                            BoxShadow(
                              color: Color(0x33000000),
                              blurRadius: 8,
                              offset: Offset(0, 3),
                            ),
                          ],
                        ),
                        child: ClipOval(child: Scenery(i)),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
MarkerCluster(
  expanded: _open,
  onExpand: () => setState(() => _open = true),
  bounce: ${k.numCode('bounce', 2)},
  duration: ${k.msCode('duration')},
  showLinks: ${k.flag('links')},
  markers: const [
    ClusterMarker(offset: Offset(-80, -50), label: 'Pier', child: Icon(Icons.sailing)),
    ClusterMarker(offset: Offset(76, -64), label: 'Park', child: Icon(Icons.park)),
    ClusterMarker(offset: Offset(10, 84), label: 'Cafe', child: Icon(Icons.local_cafe)),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(MarkerCluster);
      await s.wait(1500);
      await s.tap(const Offset(40, 360));
      await s.wait(1200);
    },
  ),
  MotionEntry(
    id: 'split-flap',
    name: 'Split-flap board',
    component: 'SplitFlap',
    file: 'split_flap',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A departure board clatters through the alphabet, letter by letter, until every flap has landed.',
    approach: 'Each cell gets a route through the reel, always forward as on the real machine, joined late when the way is long. One controller drives the row. A falling flap shows the old letter until it passes level, then the back of the flap with the lower half of the new one, with shading that follows its angle.',
    apis: [
      'CustomPainter',
      'TextPainter',
      'Canvas.clipRRect',
      'AnimationController',
    ],
    performance: 'Each glyph is laid out once and reused. One painter draws the whole row.',
    accessibility: 'Only the final text is exposed, as a live region. Reduced motion changes it at once.',
    keywords: ['airport', 'departures', 'flight', 'train', 'solari', 'clock'],
    hint: 'Next departure',
    knobs: const [
      RangeKnob.ms('flip', 'Flap', 90, min: 40, max: 240),
      RangeKnob('max', 'Letters passed', 9, min: 1, max: 30),
      RangeKnob.ms('stagger', 'Stagger', 45, min: 0, max: 160),
    ],
    state: "String _city = 'LISBON';",
    demo: (context, k) => Hold(0, (context, i, set) {
      Widget row(String text, int columns, [Color? color]) => SplitFlap(
        text: text,
        columns: columns,
        flipDuration: k.ms('flip'),
        maxFlips: k.number('max').round(),
        stagger: k.ms('stagger'),
        textColor: color ?? const Color(0xFFF7F2E4),
      );
      final (city, time, gate) = const [
        ('Lisbon', '14:05', 'B12'),
        ('Reykjavik', '14:40', 'A3'),
        ('Kyoto', '15:25', 'C27'),
      ][i % 3];
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF0B0D11),
              borderRadius: BorderRadius.circular(20),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                row(city, 9),
                const SizedBox(height: 10),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Row(
                    children: [
                      row(time, 5, const Color(0xFFFFC94D)),
                      const SizedBox(width: 32),
                      row(gate, 3),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          FilledButton(
            key: const ValueKey('flap'),
            onPressed: () => set(i + 1),
            child: const Text('Next departure'),
          ),
        ],
      );
    }),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _city = 'KYOTO'),
  child: SplitFlap(
    text: _city,
    columns: 9,
    flipDuration: ${k.msCode('flip')},
    maxFlips: ${k.numCode('max')},
    stagger: ${k.msCode('stagger')},
  ),
)''',
    script: (s) async {
      await s.wait(500);
      for (var i = 0; i < 3; i++) {
        await s.tap('flap');
        await s.wait(1700);
      }
    },
  ),
  MotionEntry(
    id: 'compass-dial',
    name: 'Compass dial',
    component: 'CompassDial',
    file: 'compass_dial',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The card swings past north and settles, letters staying upright, and the destination glows when you face it.',
    approach: 'New headings are unwrapped to the nearest equivalent angle before they reach the spring, so crossing north never spins the long way round. The spring keeps its speed between sensor readings, which smooths noisy input without adding lag.',
    apis: ['SpringBuilder', 'CustomPainter', 'TextPainter'],
    performance:
        'Repaints only while turning. Four letters are laid out per frame.',
    accessibility: 'Reports the heading in degrees and as a compass point.',
    keywords: ['direction', 'heading', 'bearing', 'north', 'sensor', 'qibla'],
    hint: 'Turn around',
    knobs: const [
      RangeKnob('bounce', 'Swing', 0.42, min: 0, max: 0.7, decimals: 2),
      RangeKnob.ms('duration', 'Settle', 760, min: 200, max: 1800),
      RangeKnob('size', 'Size', 230, min: 140, max: 260, unit: ' px'),
    ],
    state: 'double _heading = 320;',
    demo: (context, k) => Hold(
      320.0,
      (context, heading, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CompassDial(
              heading: heading,
              bearing: 64,
              size: k.number('size'),
              bounce: k.number('bounce'),
              duration: k.ms('duration'),
            ),
            const SizedBox(height: 22),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton.filledTonal(
                  tooltip: 'Turn left',
                  onPressed: () => set(heading - 52),
                  icon: const Icon(Icons.rotate_left_rounded),
                ),
                const SizedBox(width: 12),
                IconButton.filledTonal(
                  tooltip: 'Turn right',
                  onPressed: () => set(heading + 52),
                  icon: const Icon(Icons.rotate_right_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _heading += 45),
  child: CompassDial(
    heading: _heading,
    bearing: 64,
    size: ${k.numCode('size')},
    bounce: ${k.numCode('bounce', 2)},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(Icons.rotate_right_rounded);
      await s.wait(900);
      await s.tap(Icons.rotate_right_rounded);
      await s.wait(1300);
      await s.tap(Icons.rotate_left_rounded);
      await s.wait(160);
      await s.tap(Icons.rotate_left_rounded);
      await s.wait(1300);
    },
  ),
];

/// A small invented city: river, park, blocks and streets.
class CityMap extends StatelessWidget {
  const CityMap({super.key});

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _MapPainter(Theme.of(context).brightness == Brightness.dark),
    child: const SizedBox.expand(),
  );
}

class _MapPainter extends CustomPainter {
  _MapPainter(this.dark);
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final land = dark ? const Color(0xFF232A35) : const Color(0xFFF2EEE4);
    final street = dark ? const Color(0xFF35404F) : Colors.white;
    final water = dark ? const Color(0xFF1C3A52) : const Color(0xFFA9D6EC);
    final park = dark ? const Color(0xFF24423A) : const Color(0xFFC9E3BE);
    final block = dark ? const Color(0xFF2B3340) : const Color(0xFFE6E0D2);
    canvas
      ..clipRect(Offset.zero & size)
      ..drawRect(Offset.zero & size, Paint()..color = land)
      ..translate(w * 0.5, h * 0.5)
      ..rotate(-0.16)
      ..translate(-w * 0.5, -h * 0.5);
    final random = math.Random(3);
    const step = 62.0;
    for (var x = -80.0; x < w + 80; x += step) {
      for (var y = -80.0; y < h + 80; y += step * 0.8) {
        final inset = 5 + random.nextDouble() * 5;
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, step, step * 0.8).deflate(inset),
            const Radius.circular(5),
          ),
          Paint()..color = random.nextInt(7) == 0 ? park : block,
        );
      }
    }
    Paint line(Color c, double width) => Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = width
      ..color = c;
    canvas
      ..drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.66, h * 0.44, 118, 92),
          const Radius.circular(14),
        ),
        Paint()..color = park,
      )
      ..drawLine(
        Offset(-80, h * 0.36),
        Offset(w + 80, h * 0.36),
        line(street, 11),
      )
      ..drawLine(
        Offset(w * 0.6, -80),
        Offset(w * 0.6, h + 80),
        line(street, 11),
      )
      ..drawPath(
        Path()
          ..moveTo(-80, h * 0.98)
          ..cubicTo(w * 0.25, h * 0.72, w * 0.55, h * 1.02, w * 0.78, h * 0.84)
          ..cubicTo(w * 0.95, h * 0.7, w, h * 0.78, w + 90, h * 0.66),
        line(water, 40),
      );
  }

  @override
  bool shouldRepaint(_MapPainter old) => old.dark != dark;
}
