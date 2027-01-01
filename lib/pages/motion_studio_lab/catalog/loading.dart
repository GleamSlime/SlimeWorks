import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.loading;

final List<MotionEntry> loadingEntries = [
  MotionEntry(
    id: 'skeleton-shimmer',
    name: 'Skeleton shimmer',
    component: 'SkeletonShimmer',
    file: 'skeleton_shimmer',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.explicit,
    summary: 'One band of light crosses the whole placeholder, then the skeleton dissolves into the real content.',
    approach: 'A ShaderMask lays a single moving gradient over the entire group, so every shape is lit by the same light. When loading ends, the same widget cross-fades to its child and stops its ticker.',
    apis: [
      'ShaderMask',
      'LinearGradient',
      'AnimationController',
      'AnimatedSwitcher',
    ],
    performance: 'One mask and one ticker per group, not per box. Wrap a screenful, not each row.',
    accessibility: 'The group announces Loading once and its boxes are hidden. Reduced motion shows a still placeholder.',
    loops: true,
    keywords: ['placeholder', 'loading', 'shimmer'],
    hint: 'Load the content',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('period', 'Sweep', 1500, min: 600, max: 4000),
      RangeKnob('angle', 'Slant', 0.35, min: 0, max: 1, decimals: 2),
    ],
    state: 'bool _loading = true;',
    demo: (context, k) => Hold(
      true,
      (context, loading, set) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          children: [
            DemoBar(
              'Tonight',
              trailing: TextButton(
                key: const ValueKey('load'),
                onPressed: () => set(!loading),
                child: Text(loading ? 'Load' : 'Reset'),
              ),
            ),
            Expanded(
              child: SkeletonShimmer(
                loading: loading,
                period: k.ms('period'),
                angle: k.number('angle'),
                skeleton: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: [
                      const SkeletonBox(height: 124, radius: 20),
                      const SizedBox(height: 18),
                      for (final w in const [150.0, 190.0, 120.0])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Row(
                            children: [
                              const SkeletonBox.circle(46),
                              const SizedBox(width: 14),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  SkeletonBox(width: w),
                                  const SizedBox(height: 8),
                                  SkeletonBox(width: w * 0.6, height: 11),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 20),
                  child: Column(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: const SizedBox(
                          height: 124,
                          width: double.infinity,
                          child: Scenery(0),
                        ),
                      ),
                      const SizedBox(height: 18),
                      for (final (i, name, note) in const [
                        (1, 'Lena Falk', 'Doors at eight'),
                        (2, 'Kofi and the Night Bus', 'Main stage'),
                        (4, 'Theo Marsh', 'Late set'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(bottom: 16),
                          child: Row(
                            children: [
                              ClipOval(
                                child: SizedBox.square(
                                  dimension: 46,
                                  child: Portrait(i),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    style: const TextStyle(
                                      height: 1.25,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    note,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      height: 1.3,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
SkeletonShimmer(
  loading: _loading,
  period: ${k.msCode('period')},
  angle: ${k.numCode('angle', 2)},
  skeleton: const Row(
    children: [
      SkeletonBox.circle(46),
      SizedBox(width: 14),
      SkeletonBox(width: 160),
    ],
  ),
  child: const ListTile(title: Text('Lena Falk')),
)''',
    script: (s) async {
      await s.wait(2600);
      await s.tap('load');
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'wave-progress',
    name: 'Wave progress',
    component: 'WaveProgress',
    file: 'wave_progress',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Liquid fills a round vessel. It gets choppy while the level moves, and the number changes colour at the waterline.',
    approach: 'Two sine surfaces at different phases are used as clip paths. The label is painted twice, once dry and once inside the liquid clip, which is what splits its colour exactly at the wave.',
    apis: [
      'CustomClipper',
      'AnimationController',
      'Listenable.merge',
      'ClipOval',
    ],
    performance: 'Two clipped fills of 48 segments each, isolated by a RepaintBoundary. Avoid dozens on one screen.',
    accessibility: 'Reports the target percentage. Reduced motion stops the waves and jumps to the level.',
    loops: true,
    keywords: ['liquid', 'water', 'percent', 'fill'],
    hint: 'Pour some in',
    knobs: const [
      ColorKnob('color', 'Liquid', Color(0xFF2C5FD6)),
      RangeKnob.ms('period', 'Wave period', 2200, min: 700, max: 5000),
      RangeKnob.ms('level', 'Fill time', 1200, min: 300, max: 3000),
    ],
    state: 'double _progress = 0.4;',
    demo: (context, k) => Hold(
      0.35,
      (context, value, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          WaveProgress(
            key: ValueKey((k.ms('period'), k.ms('level'))),
            value: value,
            size: 220,
            color: k.color('color'),
            backgroundColor: Theme.of(context).colorScheme.surface,
            period: k.ms('period'),
            levelDuration: k.ms('level'),
          ),
          const SizedBox(height: 22),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FilledButton.tonal(
                onPressed: () => set((value - 0.3).clamp(0, 1)),
                child: const Text('Drain'),
              ),
              const SizedBox(width: 8),
              FilledButton(
                onPressed: () => set((value + 0.3).clamp(0, 1)),
                child: const Text('Pour'),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
WaveProgress(
  value: _progress,
  size: 220,
  color: ${k.colorCode('color')},
  period: ${k.msCode('period')},
  levelDuration: ${k.msCode('level')},
)''',
    script: (s) async {
      await s.wait(1700);
      await s.tap('Pour');
      await s.wait(1700);
      await s.tap('Drain');
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'liquid-pull-to-refresh',
    name: 'Liquid pull to refresh',
    component: 'LiquidRefresh',
    file: 'liquid_refresh',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pulling stretches a drop from the top edge until it breaks off and becomes the spinner.',
    approach: 'Scroll notifications give the overscroll distance, which shapes the neck of the drop. On release past the threshold a controller holds the list open, and the held gap and the shrinking overscroll are blended so the list never jumps.',
    apis: [
      'ScrollNotification',
      'BouncingScrollPhysics',
      'CustomPainter',
      'ValueNotifier',
    ],
    performance: 'The painter listens to a notifier, so pulling does not rebuild the list.',
    accessibility: 'Announces refreshing as a live region. A gesture alone is not discoverable, so offer a refresh button too.',
    keywords: ['refresh indicator', 'drop', 'reload', 'list'],
    hint: 'Pull the list down',
    fullBleed: true,
    knobs: const [
      RangeKnob('trigger', 'Trigger', 90, min: 60, max: 140, unit: ' px'),
      ColorKnob('color', 'Liquid', Color(0xFF9A6100)),
    ],
    demo: (context, k) => ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: LiquidRefresh(
        triggerDistance: k.number('trigger'),
        color: k.color('color'),
        indicatorColor: Colors.white,
        onRefresh: () =>
            Future<void>.delayed(const Duration(milliseconds: 1400)),
        child: ListView.builder(
          padding: const EdgeInsets.all(16),
          itemCount: 9,
          itemBuilder: (context, i) => Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(14),
                  child: SizedBox.square(dimension: 60, child: Scenery(i)),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        const ['Tide tables', 'Wind report', 'Harbour log'][i %
                            3],
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text('Updated ${i + 1} h ago'),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
LiquidRefresh(
  triggerDistance: ${k.numCode('trigger')},
  color: ${k.colorCode('color')},
  onRefresh: () => Future<void>.delayed(const Duration(seconds: 2)),
  child: ListView.builder(
    itemBuilder: (context, index) => ListTile(title: Text('Row \$index')),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.drag(const Offset(180, 90), const Offset(0, 290), ms: 1000);
      await s.wait(2700);
    },
  ),
  MotionEntry(
    id: 'gooey-loader',
    name: 'Gooey loader',
    component: 'GooeyLoader',
    file: 'gooey_loader',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Drops orbit a centre, merging and splitting like mercury in a loop with no seam.',
    approach: 'Every pair of nearby drops is joined by a neck of two Bézier curves that leave each circle along its tangent and narrow as the drops part. The usual blur-and-threshold trick looks pixelated on Impeller, which blurs at reduced resolution; real outlines stay sharp everywhere.',
    apis: ['CustomPainter', 'Path.cubicTo', 'AnimationController.repeat'],
    performance: 'One path fill per frame inside a RepaintBoundary, with no blur and no offscreen layer. Work grows with the square of the drop count, which only matters far beyond six.',
    accessibility: 'Labelled Loading. Reduced motion holds a still frame.',
    loops: true,
    keywords: ['metaball', 'spinner', 'blob', 'mercury'],
    knobs: const [
      RangeKnob('size', 'Size', 200, min: 60, max: 260, unit: ' px'),
      RangeKnob('drops', 'Drops', 3, min: 1, max: 6),
      RangeKnob('viscosity', 'Viscosity', 1, min: 0.3, max: 2, decimals: 1),
      RangeKnob.ms('period', 'Loop', 2400, min: 1000, max: 6000),
    ],
    demo: (context, k) => GooeyLoader(
      size: k.number('size'),
      drops: k.number('drops').round(),
      viscosity: k.number('viscosity'),
      period: k.ms('period'),
    ),
    code: (k) =>
        '''
GooeyLoader(
  size: ${k.numCode('size')},
  drops: ${k.numCode('drops')},
  viscosity: ${k.numCode('viscosity', 1)},
  period: ${k.msCode('period')},
)''',
    script: (s) => s.wait(4800),
  ),
  MotionEntry(
    id: 'flow-progress-bar',
    name: 'Flow progress bar',
    component: 'FlowProgressBar',
    file: 'flow_progress_bar',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Stripes run through the bar while work is under way, a label rides its tip, and it turns green when finished.',
    approach: 'The fill and colour are implicit tweens. A controller moves the stripes and is stopped at 100%, so movement always means that something is still happening.',
    apis: ['TweenAnimationBuilder', 'CustomPainter', 'AnimationController'],
    performance: 'Stripes are painted inside a RepaintBoundary, so the label and layout are untouched between updates.',
    accessibility: 'Reports a label and percentage. Reduced motion stops the stripes and jumps to each value.',
    loops: true,
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['linear', 'upload', 'download', 'stripes'],
    hint: 'Advance the upload',
    knobs: const [
      RangeKnob('height', 'Height', 16, min: 6, max: 28, unit: ' px'),
      RangeKnob.ms('duration', 'Fill time', 700, min: 200, max: 2000),
      SwitchKnob('label', 'Show label', initial: true),
    ],
    state: 'double _progress = 0.3;',
    demo: (context, k) => Hold(
      0.3,
      (context, value, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Uploading 14 photos',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 18),
            FlowProgressBar(
              value: value,
              height: k.number('height'),
              duration: k.ms('duration'),
              showLabel: k.flag('label'),
              color: const Color(0xFF2C5FD6),
            ),
            const SizedBox(height: 18),
            FilledButton.tonal(
              onPressed: () => set(value > 0.99 ? 0.3 : value + 0.35),
              child: const Text('Advance'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
FlowProgressBar(
  value: _progress,
  height: ${k.numCode('height')},
  duration: ${k.msCode('duration')},
  showLabel: ${k.flag('label')},
)''',
    script: (s) async {
      await s.wait(1100);
      await s.tap('Advance');
      await s.wait(1100);
      await s.tap('Advance');
      await s.wait(1500);
    },
  ),
];
