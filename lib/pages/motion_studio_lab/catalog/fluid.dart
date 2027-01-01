import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.fluid;

enum Alloy {
  chrome(Color(0xFFFFFFFF), Color(0xFFE9EBEE), Color(0xFFC9B8A6)),
  gold(Color(0xFFF5BE4E), Color(0xFFF7EBD6), Color(0xFFB98B5C)),
  rose(Color(0xFFF2A592), Color(0xFFF8E6E0), Color(0xFFB5746C)),
  petrol(Color(0xFF7FC7C9), Color(0xFFD9ECEA), Color(0xFF2F6C74));

  const Alloy(this.tint, this.sky, this.floor);
  final Color tint, sky, floor;
}

final List<MotionEntry> fluidEntries = [
  MotionEntry(
    id: 'water-ripple',
    name: 'Water ripple',
    component: 'WaterRipple',
    file: 'water_ripple',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Lays water over any widget. Each touch sends out rings that bend what is underneath.',
    approach: 'The child is captured as a picture and drawn through a fragment shader. Each ring is a packet of waves whose slope moves the point that is looked up, slightly less for red and more for blue, as water does. The slope also decides where light catches.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'Listener', 'Ticker'],
    performance: 'Costs nothing until touched: the child is then painted as usual. While rings are out, one shader pass over the child, plus a fresh capture per frame if moving is set.',
    accessibility: 'The child keeps its gestures and semantics. With reduced motion touches make no rings.',
    keywords: ['refraction', 'pond', 'distortion', 'shader', 'touch', 'wave'],
    hint: 'Tap or draw on the water',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('strength', 'Bend', 16, min: 2, max: 36, unit: ' px'),
      RangeKnob('speed', 'Speed', 150, min: 60, max: 320, unit: ' px/s'),
      RangeKnob('length', 'Wave length', 30, min: 14, max: 64, unit: ' px'),
      RangeKnob('gloss', 'Gloss', 0.7, min: 0, max: 1, decimals: 2),
    ],
    demo: (context, k) => WaterRipple(
      moving: true,
      strength: k.number('strength'),
      speed: k.number('speed'),
      waveLength: k.number('length'),
      gloss: k.number('gloss'),
      child: const KoiPond(),
    ),
    code: (k) =>
        '''
WaterRipple(
  strength: ${k.numCode('strength')},
  speed: ${k.numCode('speed')},
  waveLength: ${k.numCode('length')},
  gloss: ${k.numCode('gloss', 2)},
  child: const SizedBox.expand(
    child: DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFF2E8C86), Color(0xFF0B3A41)],
        ),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(WaterRipple, at: const Alignment(-0.25, 0.1));
      await s.wait(700);
      await s.tap(WaterRipple, at: const Alignment(0.45, -0.35));
      await s.wait(900);
      await s.path(
        WaterRipple,
        const [Offset(90, -30), Offset(190, 10)],
        at: const Alignment(-0.55, 0.55),
        ms: 420,
      );
      await s.wait(2200);
    },
  ),
  MotionEntry(
    id: 'ink-water',
    name: 'Ink in water',
    component: 'InkWater',
    file: 'ink_water',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Drops of ink fall into still water, open into curls and fold through one another.',
    approach: 'Each drop is a soft cloud whose coordinates are bent by noise, which is itself bent by noise, so it folds into sheets like a real plume. Inks subtract light according to their thickness, the way pigments do, which keeps overlaps deep instead of milky.',
    apis: ['FragmentShader', 'Ticker', 'Listener', 'BlendMode.multiply'],
    performance: 'One full-area shader pass with up to seven drops. Pixels far from a drop are skipped. The clock stops when the water is clear. Without shaders, soft round clouds are drawn instead.',
    accessibility: 'Decorative: put labelled content in child. With reduced motion drops appear open and still.',
    keywords: ['smoke', 'plume', 'dye', 'shader', 'watercolour', 'drop'],
    hint: 'Tap to let a drop fall',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob('tone', 'Inks', Tone.values, Tone.berry),
      RangeKnob('spread', 'Spread', 0.42, min: 0.2, max: 0.7, decimals: 2),
      RangeKnob('swirl', 'Swirl', 1, min: 0, max: 1.5, decimals: 2),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 2.5, decimals: 1),
    ],
    demo: (context, k) {
      final tone = k.choice<Tone>('tone');
      return InkWater(
        inks: [tone.main, tone.second, tone.ground],
        spread: k.number('spread'),
        swirl: k.number('swirl'),
        speed: k.number('speed'),
      );
    },
    code: (k) {
      final tone = k.choice<Tone>('tone');
      return '''
InkWater(
  inks: const [${hex(tone.main)}, ${hex(tone.second)}, ${hex(tone.ground)}],
  spread: ${k.numCode('spread', 2)},
  swirl: ${k.numCode('swirl', 2)},
  speed: ${k.numCode('speed', 1)},
)''';
    },
    script: (s) async {
      await s.wait(1600);
      await s.tap(InkWater, at: const Alignment(0.45, -0.5));
      await s.wait(1200);
      await s.tap(InkWater, at: const Alignment(-0.5, 0.5));
      await s.wait(3000);
    },
  ),
  MotionEntry(
    id: 'liquid-metal',
    name: 'Liquid metal',
    component: 'LiquidMetal',
    file: 'liquid_metal',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Beads of mercury circle, merge and pull apart. Hold a finger down and they pour together under it.',
    approach: 'The beads form one field. Its inverse happens to describe an exact sphere around a single bead, so shading needs no guesswork and joins stay smooth. The surface reflects a studio made of a few gradients: a bright ceiling, two soft boxes and a dark horizon.',
    apis: ['FragmentShader', 'Ticker', 'Listener', 'LayoutBuilder'],
    performance: 'One full-area shader pass over eight beads, light enough for full screen. Runs while visible. Without shaders, separate shaded beads are drawn.',
    accessibility: 'Decorative: put labelled content in child. With reduced motion the beads rest where they are.',
    keywords: ['metaballs', 'mercury', 'chrome', 'gold', 'shader', 'blob'],
    hint: 'Press and hold, then let go',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob('alloy', 'Metal', Alloy.values, Alloy.chrome),
      RangeKnob('count', 'Drops', 6, min: 2, max: 8),
      RangeKnob('size', 'Size', 0.13, min: 0.07, max: 0.18, decimals: 2),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 3, decimals: 1),
    ],
    demo: (context, k) {
      final alloy = k.choice<Alloy>('alloy');
      return LiquidMetal(
        tint: alloy.tint,
        skyColor: alloy.sky,
        floorColor: alloy.floor,
        count: k.number('count').round(),
        size: k.number('size'),
        speed: k.number('speed'),
      );
    },
    code: (k) {
      final alloy = k.choice<Alloy>('alloy');
      return '''
LiquidMetal(
  tint: const ${hex(alloy.tint)},
  skyColor: const ${hex(alloy.sky)},
  floorColor: const ${hex(alloy.floor)},
  count: ${k.numCode('count')},
  size: ${k.numCode('size', 2)},
  speed: ${k.numCode('speed', 1)},
)''';
    },
    script: (s) async {
      await s.wait(1300);
      await s.path(
        LiquidMetal,
        const [Offset(0, 0), Offset(120, 60)],
        at: const Alignment(-0.3, -0.25),
        ms: 900,
        settle: 300,
      );
      await s.wait(2400);
    },
  ),
];
