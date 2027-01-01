import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.charts;

final List<MotionEntry> chartsEntries = [
  MotionEntry(
    id: 'morph-chart',
    name: 'Bars to line',
    component: 'MorphChart',
    file: 'morph_chart',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'Columns shrink onto their own points, and only then does a line join them. The same data, asked a different question.',
    approach: 'The change is staged: marks first, connection second, so each value can be followed from one form to the other. The scale stays fixed during the morph. When the data itself changes, values and scale travel together and the axis numbers count with them.',
    apis: [
      'ValuesBuilder',
      'TweenAnimationBuilder',
      'PathMetric',
      'TextPainter',
    ],
    performance: 'A single painter. Axis text is laid out each frame while animating, which is cheap at chart sizes.',
    accessibility: 'All values are read out with their labels. The highest one is also labelled on the chart.',
    keywords: [
      'bar chart',
      'line chart',
      'graph',
      'column',
      'data',
      'transition',
    ],
    hint: 'Change the form or the year',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 1000, min: 300, max: 2500),
      RangeKnob('bar', 'Bar width', 22, min: 8, max: 24, unit: ' px'),
      ColorKnob('color', 'Series', Color(0xFF257DE0)),
    ],
    state: 'ChartShape _shape = ChartShape.bars;',
    demo: (context, k) => Hold(
      (ChartShape.bars, 0),
      (context, v, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Visitors, ${const ['2024', '2025'][v.$2]}',
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            MorphChart(
              shape: v.$1,
              labels: const ['Jan', 'Mar', 'May', 'Jul', 'Sep', 'Nov'],
              values: const [
                [120.0, 180.0, 260.0, 390.0, 240.0, 150.0],
                [210.0, 160.0, 340.0, 560.0, 430.0, 280.0],
              ][v.$2],
              height: 190,
              barWidth: k.number('bar'),
              color: k.color('color'),
              duration: k.ms('duration'),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              children: [
                FilledButton.tonal(
                  key: const ValueKey('form'),
                  onPressed: () => set((
                    v.$1 == ChartShape.bars ? ChartShape.line : ChartShape.bars,
                    v.$2,
                  )),
                  child: Text(v.$1 == ChartShape.bars ? 'As line' : 'As bars'),
                ),
                FilledButton.tonal(
                  key: const ValueKey('year'),
                  onPressed: () => set((v.$1, 1 - v.$2)),
                  child: const Text('Other year'),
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
  onTap: () => setState(() => _shape = ChartShape.line),
  child: MorphChart(
    shape: _shape,
    labels: const ['Jan', 'Mar', 'May', 'Jul'],
    values: const [120, 180, 260, 390],
    barWidth: ${k.numCode('bar')},
    color: ${k.colorCode('color')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('form');
      await s.wait(1500);
      await s.tap('year');
      await s.wait(1400);
      await s.tap('form');
      await s.wait(1400);
      await s.tap('year');
      await s.wait(1200);
    },
  ),
  MotionEntry(
    id: 'trend-chart',
    name: 'Trend with scrubbing',
    component: 'TrendChart',
    file: 'trend_chart',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The line draws itself in the direction of time. Drag, and a marker rides it from reading to reading.',
    approach: 'The entrance reveals from left to right because that is how the x axis runs. Scrubbing moves a spring between readings, and the marker is placed on the drawn segments, so it never leaves the line. The line itself does not wobble: movement in the data would be read as data.',
    apis: [
      'AnimationController',
      'SpringBuilder',
      'Canvas.clipRect',
      'GestureDetector',
    ],
    performance: 'One painter in a RepaintBoundary. Reduce long series to about one point per two pixels.',
    accessibility: 'Acts as a slider that reads each point with its label. The readout is text, so nothing depends on seeing the line.',
    keywords: [
      'line chart',
      'stock',
      'crosshair',
      'tooltip',
      'graph',
      'time series',
    ],
    hint: 'Drag along the line',
    replayOnTune: true,
    knobs: const [
      RangeKnob.ms('draw', 'Drawing', 1100, min: 300, max: 3000),
      RangeKnob(
        'stroke',
        'Line',
        2.5,
        min: 1.5,
        max: 5,
        decimals: 1,
        unit: ' px',
      ),
      ColorKnob('color', 'Series', Color(0xFF257DE0)),
    ],
    state: 'int? _day;',
    demo: (context, k) => Sheet(
      child: TrendChart(
        values: _steps,
        minimum: 0,
        labels: [for (var i = 0; i < _steps.length; i++) 'May ${i + 1}'],
        color: k.color('color'),
        strokeWidth: k.number('stroke'),
        drawDuration: k.ms('draw'),
        semanticLabel: 'Steps per day',
        header: (context, i) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Steps, May ${i + 1}'),
            Text(
              _thousands(_steps[i]),
              style: const TextStyle(
                fontSize: 34,
                height: 1.2,
                letterSpacing: -1,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
TrendChart(
  values: const [4200, 5100, 4800, 7300, 6900, 8200],
  minimum: 0,
  labels: const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'],
  color: ${k.colorCode('color')},
  strokeWidth: ${k.numCode('stroke', 1)},
  drawDuration: ${k.msCode('draw')},
  onScrub: (i) => setState(() => _day = i),
  header: (context, i) => Text(_day == null ? 'Latest' : 'Day \${i + 1}'),
)''',
    script: (s) async {
      await s.wait(1700);
      await s.path(
        const Offset(96, 260),
        const [Offset(170, 0), Offset(60, 0), Offset(120, 0)],
        ms: 900,
        settle: 350,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'donut-chart',
    name: 'Donut chart',
    component: 'DonutChart',
    file: 'donut_chart',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Slices sweep round into place. Tap one and it steps forward, the rest recede and the middle tells you what it is.',
    approach: 'Shares animate as a list, so when data changes every boundary moves at once and the ring is never left with a hole. Selection is a second list of lifts. Gaps are cut with the same width at both radii, which keeps small slices honest.',
    apis: ['ValuesBuilder', 'Path.arcTo', 'AnimatedSwitcher', 'CustomPainter'],
    performance: 'Repaints only while animating.',
    accessibility: 'Swipe up and down to step through slices. A named legend means colour never stands alone.',
    keywords: ['pie chart', 'ring', 'share', 'percentage', 'breakdown'],
    hint: 'Tap a slice',
    knobs: const [
      RangeKnob('thickness', 'Thickness', 34, min: 14, max: 56, unit: ' px'),
      RangeKnob('lift', 'Lift', 8, min: 0, max: 16, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2400),
    ],
    state: 'int? _slice;',
    demo: (context, k) => Hold<(int?, bool)>((null, false), (context, v, set) {
      final slices = [
        for (final (i, (name, a, b, color)) in const [
          ('Solar', 42.0, 24.0, Color(0xFF257DE0)),
          ('Wind', 28.0, 46.0, Color(0xFFF47230)),
          ('Hydro', 18.0, 21.0, Color(0xFF00B894)),
          ('Grid', 12.0, 9.0, Color(0xFFF2A600)),
        ].indexed)
          if (i >= 0) DonutSlice(name, v.$2 ? b : a, color),
      ];
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DonutChart(
              slices: slices,
              selected: v.$1,
              onSelected: (i) => set((i, v.$2)),
              size: 230,
              thickness: k.number('thickness'),
              lift: k.number('lift'),
              duration: k.ms('duration'),
              semanticLabel: 'Energy sources',
              center: (context, s) => Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '${s?.value.round() ?? 100}%',
                    style: const TextStyle(
                      fontSize: 32,
                      height: 1.1,
                      letterSpacing: -1,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  Text(s?.label ?? (v.$2 ? 'Winter' : 'Summer')),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                for (final s in slices) ...[
                  Container(
                    width: 10,
                    height: 10,
                    margin: const EdgeInsets.only(right: 6, left: 12),
                    decoration: BoxDecoration(
                      color: s.color,
                      shape: BoxShape.circle,
                    ),
                  ),
                  Text(s.label),
                ],
              ],
            ),
            const SizedBox(height: 14),
            FilledButton.tonal(
              key: const ValueKey('season'),
              onPressed: () => set((v.$1, !v.$2)),
              child: Text(v.$2 ? 'Show summer' : 'Show winter'),
            ),
          ],
        ),
      );
    }),
    code: (k) =>
        '''
DonutChart(
  selected: _slice,
  onSelected: (i) => setState(() => _slice = i),
  thickness: ${k.numCode('thickness')},
  lift: ${k.numCode('lift')},
  duration: ${k.msCode('duration')},
  slices: const [
    DonutSlice('Solar', 42, Color(0xFF257DE0)),
    DonutSlice('Wind', 28, Color(0xFFF47230)),
    DonutSlice('Hydro', 18, Color(0xFF00B894)),
  ],
  center: (context, slice) => Text(slice?.label ?? 'All sources'),
)''',
    script: (s) async {
      await s.wait(1400);
      await s.tap(const Offset(270, 180));
      await s.wait(900);
      await s.tap(const Offset(130, 235));
      await s.wait(900);
      await s.tap('season');
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'radar-morph',
    name: 'Radar morph',
    component: 'RadarMorph',
    file: 'radar_morph',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A profile reshapes corner by corner, clockwise, when you switch from one subject to the next.',
    approach: 'Each axis has its own value travelling on a spring curve, started slightly after its neighbour. Overshoot is clamped at the rim and the centre, because a corner past the rim would claim a value that does not exist.',
    apis: ['ValuesBuilder', 'SpringCurve', 'Path', 'TextPainter'],
    performance: 'One small painter that repaints only during a change.',
    accessibility: 'Each axis is read with its percentage.',
    keywords: ['spider chart', 'skills', 'comparison', 'stats', 'polygon'],
    hint: 'Switch coffee',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2400),
      RangeKnob('stagger', 'Stagger', 0.35, min: 0, max: 0.8, decimals: 2),
      ColorKnob('color', 'Series', Color(0xFF257DE0)),
    ],
    state: 'bool _second = false;',
    demo: (context, k) => Hold(
      0,
      (context, i, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            RadarMorph(
              axes: const ['Body', 'Sweet', 'Fruit', 'Bitter', 'Acid', 'Aroma'],
              values: const [
                [0.4, 0.7, 0.95, 0.25, 0.85, 0.8],
                [0.95, 0.45, 0.3, 0.8, 0.3, 0.6],
                [0.65, 0.9, 0.55, 0.4, 0.5, 0.95],
              ][i],
              size: 232,
              color: k.color('color'),
              duration: k.ms('duration'),
              stagger: k.number('stagger'),
              semanticLabel: 'Taste',
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              children: [
                for (final (j, name) in const [
                  'Yirga',
                  'Mandela',
                  'Huila',
                ].indexed)
                  ChoiceChip(
                    label: Text(name),
                    showCheckmark: false,
                    selected: i == j,
                    onSelected: (_) => set(j),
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
  onTap: () => setState(() => _second = !_second),
  child: RadarMorph(
    axes: const ['Body', 'Sweet', 'Fruit', 'Bitter', 'Acid'],
    values: _second ? const [0.9, 0.4, 0.3, 0.8, 0.3] : const [0.4, 0.7, 0.9, 0.2, 0.8],
    color: ${k.colorCode('color')},
    duration: ${k.msCode('duration')},
    stagger: ${k.numCode('stagger', 2)},
  ),
)''',
    script: (s) async {
      await s.wait(1300);
      await s.tap('Mandela');
      await s.wait(1400);
      await s.tap('Huila');
      await s.wait(1400);
      await s.tap('Yirga');
      await s.wait(1200);
    },
  ),
  MotionEntry(
    id: 'heat-grid',
    name: 'Heat grid',
    component: 'HeatGrid',
    file: 'heat_grid',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Months of activity fill in as a diagonal wave. Drag over it and each day steps up to be read.',
    approach: 'The wave is a function of row plus column, computed inside one painter from one controller. Cells arrive in the empty tone and take their shade a moment later. Shades run through one hue from light to dark, and an empty day has a tone of its own.',
    apis: [
      'CustomPainter',
      'AnimationController',
      'GestureDetector.onPanUpdate',
    ],
    performance: 'Hundreds of cells in one painter, with no widget per cell.',
    accessibility: 'Summarised as active days out of all days. Inspecting shows the amount as text.',
    keywords: ['contributions', 'calendar', 'activity', 'heatmap', 'streak'],
    hint: 'Drag over the days',
    replayOnTune: true,
    knobs: const [
      RangeKnob.ms('duration', 'Wave', 1100, min: 300, max: 3000),
      RangeKnob('gap', 'Gap', 4, min: 1, max: 6, unit: ' px'),
      RangeKnob('radius', 'Corners', 5, min: 0, max: 9, unit: ' px'),
    ],
    state: 'int? _day;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, day, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              day == null
                  ? 'Practice, 13 weeks'
                  : 'Week ${day ~/ 7 + 1}, ${const ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'][day % 7]}',
            ),
            Text(
              day == null
                  ? '${_practice.where((v) => v > 0).length} days'
                  : '${(_practice[day] * 60).round()} min',
              style: const TextStyle(
                fontSize: 30,
                height: 1.25,
                letterSpacing: -0.8,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            HeatGrid(
              values: _practice,
              onInspect: set,
              duration: k.ms('duration'),
              gap: k.number('gap'),
              radius: k.number('radius'),
              semanticLabel: 'Practice',
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  children: [
    Text(_day == null ? 'Practice' : 'Day \${_day! + 1}'),
    HeatGrid(
      values: List.generate(91, (i) => i % 5 / 4),
      duration: ${k.msCode('duration')},
      gap: ${k.numCode('gap')},
      radius: ${k.numCode('radius')},
      onInspect: (i) => setState(() => _day = i),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(1700);
      await s.path(
        const Offset(80, 210),
        const [Offset(80, 30), Offset(150, -10), Offset(190, 60)],
        ms: 900,
        settle: 350,
      );
      await s.wait(700);
    },
  ),
];

const _steps = [
  5200.0, 6100.0, 4800.0, 7400.0, 8900.0, 6700.0, 5900.0, 7800.0, 9600.0, //
  8400.0, 7100.0, 10200.0, 11800.0, 9300.0, 8700.0, 10900.0, 12400.0,
];

String _thousands(double v) {
  final n = v.round();
  return n < 1000
      ? '$n'
      : '${n ~/ 1000},${(n % 1000).toString().padLeft(3, '0')}';
}

final _practice = () {
  final random = math.Random(11);
  return [
    for (var i = 0; i < 91; i++)
      random.nextDouble() < 0.26
          ? 0.0
          : (0.15 + 0.5 * i / 91 + 0.35 * random.nextDouble()).clamp(0.0, 1.0),
  ];
}();
