import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.scenes;

/// A full picture with a title and a button to the next.
Widget _card(int i, VoidCallback next) {
  const titles = ['Ember Coast', 'Fern Hollow', 'Violet Hour', 'Rose Flats'];
  return Scenery(
    i % 4,
    child: SizedBox.expand(
      child: Padding(
        padding: const EdgeInsets.all(22),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              titles[i % 4],
              style: const TextStyle(
                fontFamily: Fonts.serif,
                fontSize: 38,
                height: 1.05,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF22202B),
                minimumSize: const Size(0, 48),
              ),
              onPressed: next,
              child: const Text('Next place'),
            ),
          ],
        ),
      ),
    ),
  );
}

const _state = '''
static const _places = [Color(0xFFE0633C), Color(0xFF2A7468), Color(0xFF43398A)];
int _place = 0;''';

const _childCode = '''
  child: GestureDetector(
    key: ValueKey(_place),
    onTap: () => setState(() => _place = (_place + 1) % _places.length),
    child: ColoredBox(color: _places[_place]),
  ),''';

final List<MotionEntry> scenesEntries = [
  MotionEntry(
    id: 'iris-shutter',
    name: 'Iris shutter',
    component: 'IrisShutter',
    file: 'iris_shutter',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary:
        'Blades of a camera iris swing shut on one scene and open on the next.',
    approach: 'The opening is a polygon that shrinks and turns. Each blade is the area beyond one of its edges, so they always meet exactly, down to a point. Every blade catches the light at its own angle, and the scene behind draws in and settles like a lens.',
    apis: ['CustomPainter', 'LinearGradient', 'AnimationController'],
    performance: 'One gradient fill per blade. Scenes are not captured or repainted by it, and nothing runs at rest.',
    accessibility: 'The old scene leaves the semantics at once. With reduced motion scenes are swapped.',
    keywords: ['camera', 'aperture', 'transition', 'photo', 'reveal', 'wipe'],
    hint: 'Go to the next place',
    fullBleed: true,
    knobs: const [
      RangeKnob('blades', 'Blades', 8, min: 3, max: 14),
      RangeKnob('twist', 'Twist', 1.1, min: 0, max: 3, decimals: 1),
      RangeKnob.ms('duration', 'Duration', 1500, min: 500, max: 4000),
      ColorKnob('edge', 'Edge light', Color(0xFFE9B872)),
    ],
    state: _state,
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => IrisShutter(
        focus: const Alignment(-0.3, -0.28),
        blades: k.number('blades').round(),
        twist: k.number('twist'),
        duration: k.ms('duration'),
        edgeColor: k.color('edge'),
        child: KeyedSubtree(
          key: ValueKey(i),
          child: _card(i, () => set(i + 1)),
        ),
      ),
    ),
    code: (k) =>
        '''
IrisShutter(
  focus: const Alignment(-0.3, -0.28),
  blades: ${k.numCode('blades')},
  twist: ${k.numCode('twist', 1)},
  duration: ${k.msCode('duration')},
  edgeColor: ${k.colorCode('edge')},
$_childCode
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Next place');
      await s.wait(2100);
      await s.tap('Next place');
      await s.wait(2100);
    },
  ),
  MotionEntry(
    id: 'tile-turn',
    name: 'Turning wall',
    component: 'TileTurn',
    file: 'tile_turn',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A picture turns over tile by tile, in a wave from where you touched, with the next picture on the back.',
    approach: 'Both scenes are captured once and cut into tiles. A tile turns about an axis square to the direction the wave comes from, rises a little and darkens as it stands on edge. Standing tiles are drawn after flat ones, so they pass over them.',
    apis: ['OffsetLayer.toImageSync', 'Canvas.drawImageRect', 'Matrix4'],
    performance: 'One image draw per tile: about 50 at the default size on a phone card, 80 full screen. Nothing runs at rest.',
    accessibility: 'The old scene leaves the semantics at once. With reduced motion scenes are swapped.',
    keywords: ['mosaic', 'flip', 'grid', 'transition', 'board', 'reveal'],
    hint: 'Go to the next place',
    fullBleed: true,
    knobs: const [
      RangeKnob('tile', 'Tile', 60, min: 28, max: 140, unit: ' px'),
      RangeKnob('spread', 'Spread', 0.6, min: 0, max: 0.9, decimals: 2),
      RangeKnob.ms('duration', 'Duration', 1500, min: 500, max: 4000),
    ],
    state: _state,
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => TileTurn(
        origin: i.isEven ? Alignment.topRight : Alignment.bottomLeft,
        tile: k.number('tile'),
        spread: k.number('spread'),
        duration: k.ms('duration'),
        child: KeyedSubtree(
          key: ValueKey(i),
          child: _card(i, () => set(i + 1)),
        ),
      ),
    ),
    code: (k) =>
        '''
TileTurn(
  origin: Alignment.bottomLeft,
  tile: ${k.numCode('tile')},
  spread: ${k.numCode('spread', 2)},
  duration: ${k.msCode('duration')},
$_childCode
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Next place');
      await s.wait(2100);
      await s.tap('Next place');
      await s.wait(2100);
    },
  ),
  MotionEntry(
    id: 'burn-through',
    name: 'Burn through',
    component: 'BurnThrough',
    file: 'burn_through',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The old scene burns away like paper: it browns, chars and glows along a ragged edge, and the new one lies behind.',
    approach: 'Noise says how thin the paper is, so the hole spreads unevenly from one point. Everything follows from the distance the fire still has to go: shimmer, scorch, char, a thin line of flame. Just behind it, the new scene is lit by the glow.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'AnimationController'],
    performance: 'One shader pass over the old scene, captured once. Nothing runs at rest. Without shaders, a glowing round hole opens instead.',
    accessibility: 'The old scene leaves the semantics at once. With reduced motion scenes are swapped.',
    keywords: ['fire', 'paper', 'dissolve', 'transition', 'shader', 'ember'],
    hint: 'Go to the next place',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 2600, min: 1000, max: 6000),
      ColorKnob('ember', 'Ember', Color(0xFFFF7A2B)),
    ],
    state: _state,
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => BurnThrough(
        origin: i.isEven
            ? const Alignment(0.3, -0.1)
            : const Alignment(-0.6, 0.3),
        duration: k.ms('duration'),
        emberColor: k.color('ember'),
        child: KeyedSubtree(
          key: ValueKey(i),
          child: _card(i, () => set(i + 1)),
        ),
      ),
    ),
    code: (k) =>
        '''
BurnThrough(
  origin: const Alignment(0.3, -0.1),
  duration: ${k.msCode('duration')},
  emberColor: ${k.colorCode('ember')},
$_childCode
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Next place');
      await s.wait(3100);
      await s.tap('Next place');
      await s.wait(3100);
    },
  ),
];
