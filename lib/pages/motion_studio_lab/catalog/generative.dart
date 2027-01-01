import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.generative;

final List<MotionEntry> generativeEntries = [
  MotionEntry(
    id: 'flow-lines',
    name: 'Flow lines',
    component: 'FlowLines',
    file: 'flow_lines',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A pen draws a current parting around two stones. Each tap draws it again with different bends.',
    approach: 'The course around a stone is the exact solution for a stream passing a cylinder, bent by smooth noise. Lines are traced through it with the Jobard-Lefer method: every new line starts one spacing away from a finished one and stops when it gets too close to another, which gives the even hatching. Each becomes a filled shape that thins where lines crowd.',
    apis: ['CustomPainter', 'Path', 'PictureRecorder', 'AnimationController'],
    performance: 'Tracing happens once per seed and size and is the costly part: halving the spacing means four times the work. Growing lines are rebuilt each frame. The finished drawing is one cached picture and nothing runs.',
    accessibility: 'Decorative and hidden from screen readers. With reduced motion the finished drawing appears at once.',
    keywords: ['streamlines', 'line art', 'zen', 'noise', 'hatching', 'river'],
    hint: 'Tap for a new current',
    fullBleed: true,
    knobs: const [
      RangeKnob('spacing', 'Line spacing', 7, min: 5, max: 14, unit: ' px'),
      RangeKnob('turbulence', 'Turbulence', 0.6, min: 0, max: 1, decimals: 2),
      ColorKnob('line', 'Ink', Color(0xFF1D2B4F)),
      RangeKnob.ms('duration', 'Drawing', 2600, min: 800, max: 6000),
    ],
    state: 'int _seed = 3;',
    demo: (context, k) => Hold<int>(
      3,
      (context, seed, set) => Semantics(
        button: true,
        label: 'Draw another',
        child: GestureDetector(
          onTap: () => set(seed + 1),
          child: FlowLines(
            seed: seed,
            spacing: k.number('spacing'),
            turbulence: k.number('turbulence'),
            lineColor: k.color('line'),
            duration: k.ms('duration'),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _seed++),
  child: FlowLines(
    seed: _seed,
    spacing: ${k.numCode('spacing', 1)},
    turbulence: ${k.numCode('turbulence', 2)},
    lineColor: ${k.colorCode('line')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(3000);
      await s.tap(FlowLines, at: const Alignment(-0.1, -0.5));
      await s.wait(3100);
    },
  ),
  MotionEntry(
    id: 'living-contours',
    name: 'Living contours',
    component: 'LivingContours',
    file: 'living_contours',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A survey map of land that never quite settles. Press anywhere to push up a mountain.',
    approach: 'Heights come from three-dimensional noise, with time as the third axis, so hills rise in place without scrolling. Marching squares finds where each level crosses each cell. Summits are placed between grid points by fitting a parabola, which keeps their labels gliding.',
    apis: ['CustomPainter', 'Canvas.drawRawPoints', 'Vertices.raw', 'Ticker'],
    performance: 'About 6,000 heights per frame at phone size, drawn with one mesh and two line calls. Runs for as long as it is on screen unless the speed is zero.',
    accessibility: 'Decorative and hidden from screen readers. With reduced motion the land holds still and a press raises the hill at once.',
    keywords: ['topographic', 'map', 'terrain', 'marching squares', 'noise'],
    hint: 'Press and drag to raise the ground',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('levels', 'Levels', 15, min: 6, max: 26),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 4, decimals: 1),
      RangeKnob('lift', 'Mountain height', 0.55, min: 0, max: 1.2, decimals: 2),
      ColorKnob('line', 'Lines', Color(0xFFB4713C)),
    ],
    demo: (context, k) => LivingContours(
      levels: k.number('levels').round(),
      speed: k.number('speed'),
      lift: k.number('lift'),
      lineColor: k.color('line'),
      labelStyle: const TextStyle(
        fontFamily: Fonts.text,
        fontSize: 11,
        fontWeight: FontWeight.w600,
      ),
    ),
    code: (k) =>
        '''
LivingContours(
  levels: ${k.numCode('levels')},
  speed: ${k.numCode('speed', 1)},
  lift: ${k.numCode('lift', 2)},
  lineColor: ${k.colorCode('line')},
)''',
    script: (s) async {
      await s.wait(900);
      await s.path(
        LivingContours,
        const [Offset(110, -60), Offset(150, 60)],
        at: const Alignment(-0.45, 0.3),
        ms: 1000,
        settle: 200,
      );
      await s.wait(1900);
    },
  ),
  MotionEntry(
    id: 'turning-tiles',
    name: 'Turning tiles',
    component: 'TurningTiles',
    file: 'turning_tiles',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Tiles turn a quarter at a time and their ribbons join up differently: circles, then waves, then a maze.',
    approach: 'All tiles are the same: two quarter bends, after Sébastien Truchet. Because ribbons always meet the edge at its middle, every arrangement connects. A turning tile shrinks by exactly the amount its corners need to clear the neighbours.',
    apis: ['CustomPainter', 'Canvas.clipRect', 'Ticker', 'Cubic'],
    performance:
        'A few circles per tile. The clock stops when the last tile clicks in.',
    accessibility: 'A labelled button when it reacts to taps. With reduced motion the pattern changes without turning.',
    keywords: ['truchet', 'tessellation', 'pattern', 'mosaic', 'geometric'],
    hint: 'Tap a tile',
    fullBleed: true,
    knobs: const [
      ChoiceKnob('tone', 'Palette', Tone.values, Tone.sunset),
      RangeKnob('columns', 'Tiles across', 5, min: 3, max: 9),
      RangeKnob.ms('turn', 'Turn', 620, min: 250, max: 1400),
      RangeKnob.ms('stagger', 'Spread', 110, min: 0, max: 260),
    ],
    state: 'TilePattern _pattern = TilePattern.circles;',
    demo: (context, k) {
      final tone = k.choice<Tone>('tone');
      return Hold<int>(
        0,
        (context, i, set) => TurningTiles(
          pattern: TilePattern.values[i % 3],
          columns: k.number('columns').round(),
          turnDuration: k.ms('turn'),
          stagger: k.ms('stagger'),
          colors: [tone.ground, tone.main, tone.pale],
          backgroundColor: tone.second,
          onTap: () => set(i + 1),
        ),
      );
    },
    code: (k) {
      final tone = k.choice<Tone>('tone');
      return '''
TurningTiles(
  pattern: _pattern,
  onTap: () => setState(() {
    _pattern = TilePattern.values[(_pattern.index + 1) % 3];
  }),
  columns: ${k.numCode('columns')},
  turnDuration: ${k.msCode('turn')},
  stagger: ${k.msCode('stagger')},
  colors: const [${hex(tone.ground)}, ${hex(tone.main)}, ${hex(tone.pale)}],
  backgroundColor: const ${hex(tone.second)},
)''';
    },
    script: (s) async {
      await s.wait(500);
      await s.tap(TurningTiles, at: const Alignment(-0.6, 0.6));
      await s.wait(1700);
      await s.tap(TurningTiles, at: const Alignment(0.6, -0.4));
      await s.wait(1700);
      await s.tap(TurningTiles, at: const Alignment(0, 0.2));
      await s.wait(1500);
    },
  ),
];
