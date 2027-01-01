import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.kinetic;

final List<MotionEntry> kineticEntries = [
  MotionEntry(
    id: 'weight-wave',
    name: 'Weight wave',
    component: 'WeightWave',
    file: 'weight_wave',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Heavy type breathes: weight rolls through the letters while each line keeps its exact width. Your finger makes letters bold.',
    approach: 'Every letter sits at its own point on the weight axis of a variable font. Whatever width the thin letters give up is shared out as space, so both edges of the block stay ruler straight. Letters are laid out once for each of about fifty weights and reused.',
    apis: ['FontVariation', 'TextPainter', 'CustomPainter', 'Ticker'],
    performance: 'After the first second no text is laid out any more, only painted. Runs while visible unless speed is zero.',
    accessibility: 'Read out once as plain text. With reduced motion letters keep still and only answer to the finger.',
    keywords: [
      'variable font',
      'headline',
      'poster',
      'typography',
      'lettering',
    ],
    hint: 'Drag across the letters',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('min', 'Lightest', 400, min: 400, max: 700),
      RangeKnob('max', 'Heaviest', 900, min: 600, max: 900),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 3, decimals: 1),
      RangeKnob('waves', 'Waves', 1, min: 0.3, max: 3, decimals: 1),
      ColorKnob('color', 'Colour', Color(0xFFC8202F)),
    ],
    demo: (context, k) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
      child: WeightWave(
        'soft\nand\nloud',
        style: TextStyle(
          fontFamily: Fonts.text,
          color: Theme.of(context).brightness == Brightness.dark
              ? Color.lerp(k.color('color'), Colors.white, 0.3)
              : k.color('color'),
        ),
        minWeight: k.number('min'),
        maxWeight: k.number('max'),
        speed: k.number('speed'),
        waves: k.number('waves'),
      ),
    ),
    code: (k) =>
        '''
WeightWave(
  'soft\\nand\\nloud',
  // Any variable font with a weight axis.
  style: const TextStyle(
    fontFamily: 'Schibsted Grotesk',
    color: ${k.colorCode('color').replaceFirst('const ', '')},
  ),
  minWeight: ${k.numCode('min')},
  maxWeight: ${k.numCode('max')},
  speed: ${k.numCode('speed', 1)},
  waves: ${k.numCode('waves', 1)},
)''',
    script: (s) async {
      await s.wait(3000);
      await s.path(
        WeightWave,
        const [Offset(210, 0), Offset(180, 130), Offset(-10, 130)],
        at: const Alignment(-0.7, -0.35),
        ms: 620,
        settle: 200,
      );
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'sliced-text',
    name: 'Sliced headline',
    component: 'SlicedText',
    file: 'sliced_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A headline is cut into strips that shoot apart, and the next one slides together in their place.',
    approach: 'Old and new words are painted once per strip through a slanted window. Strips alternate direction and start one after another. The slant follows the speed, so letters lean as they fly and stand upright as they stop.',
    apis: ['TextPainter', 'Canvas.clipPath', 'Matrix4', 'AnimationController'],
    performance: 'Two pieces of text per strip while it changes. One, and no clock, at rest.',
    accessibility: 'Announced as plain text, updated when it changes. With reduced motion the words are swapped.',
    keywords: ['split', 'title', 'poster', 'headline', 'kinetic', 'typography'],
    hint: 'Tap for the next word',
    fullBleed: true,
    knobs: const [
      RangeKnob('slices', 'Strips', 7, min: 2, max: 16),
      RangeKnob('lean', 'Lean', 0.35, min: 0, max: 1, decimals: 2),
      RangeKnob('stagger', 'Stagger', 0.35, min: 0, max: 0.7, decimals: 2),
      RangeKnob.ms('duration', 'Duration', 900, min: 400, max: 2400),
    ],
    state: '''
static const _words = ['LOUDER', 'FASTER', 'NOW'];
int _word = 0;''',
    demo: (context, k) => Hold<int>(0, (context, i, set) {
      const words = ['LOUDER', 'CLOSER', 'FASTER', 'NOW'];
      final dark = Theme.of(context).brightness == Brightness.dark;
      final red = dark ? const Color(0xFFFF6B6E) : _c.accent;
      Widget line(int offset, Color color) => SlicedText(
        words[(i + offset) % words.length],
        slices: k.number('slices').round(),
        lean: k.number('lean'),
        stagger: k.number('stagger'),
        duration: k.ms('duration'),
        style: TextStyle(
          fontFamily: Fonts.text,
          fontSize: 86,
          height: 0.98,
          letterSpacing: -4,
          fontWeight: FontWeight.w900,
          color: color,
        ),
      );
      return Semantics(
        button: true,
        label: 'Next word',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => set(i + 1),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: SizedBox(
                width: 332,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    line(0, red),
                    line(1, dark ? Colors.white : const Color(0xFF1D1A1A)),
                    line(2, red.withValues(alpha: 0.28)),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _word = (_word + 1) % _words.length),
  child: SlicedText(
    _words[_word],
    slices: ${k.numCode('slices')},
    lean: ${k.numCode('lean', 2)},
    stagger: ${k.numCode('stagger', 2)},
    duration: ${k.msCode('duration')},
    style: const TextStyle(fontSize: 86, fontWeight: FontWeight.w900),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(const Offset(180, 200));
      await s.wait(1300);
      await s.tap(const Offset(180, 200));
      await s.wait(1300);
      await s.tap(const Offset(180, 200));
      await s.wait(1300);
      await s.tap(const Offset(180, 200));
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'text-ring',
    name: 'Text ring',
    component: 'TextRing',
    file: 'text_ring',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A band of words orbits an object, passing behind it and in front again. Flick to send it round.',
    approach: 'Each letter is placed on a cylinder and drawn with the real foreshortening of that spot: its sideways axis is the tangent of the ring. The far half is painted under the child, the near half over it. The words are repeated and stretched a hair so that the band closes.',
    apis: ['TextPainter', 'Matrix4', 'GestureDetector', 'Ticker'],
    performance: 'One text draw per letter in two painters. Keep it to about a hundred letters. Without spin it stops when settled.',
    accessibility: 'Announced once as plain text. With reduced motion it only turns with the finger.',
    keywords: ['circular', 'orbit', 'marquee', 'cylinder', '3d', 'product'],
    hint: 'Spin the words',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('radius', 'Radius', 0.36, min: 0.2, max: 0.44, decimals: 2),
      RangeKnob('tilt', 'Tilt', 0.32, min: -0.6, max: 0.9, decimals: 2),
      RangeKnob('spin', 'Idle spin', 0.7, min: -2, max: 2, decimals: 1),
      RangeKnob('rings', 'Rings', 1, min: 1, max: 3),
      ColorKnob('color', 'Colour', Color(0xFFC8202F)),
    ],
    demo: (context, k) => TextRing(
      'thrown by hand',
      radius: k.number('radius'),
      tilt: k.number('tilt'),
      spin: k.number('spin'),
      rings: k.number('rings').round(),
      style: TextStyle(
        fontFamily: Fonts.text,
        fontSize: 40,
        letterSpacing: -0.5,
        fontWeight: FontWeight.w900,
        color: Theme.of(context).brightness == Brightness.dark
            ? Color.lerp(k.color('color'), Colors.white, 0.35)
            : k.color('color'),
      ),
      child: const SizedBox(
        width: 150,
        height: 220,
        child: Vase(Color(0xFF2F6E73)),
      ),
    ),
    code: (k) =>
        '''
TextRing(
  'thrown by hand',
  radius: ${k.numCode('radius', 2)},
  tilt: ${k.numCode('tilt', 2)},
  spin: ${k.numCode('spin', 1)},
  rings: ${k.numCode('rings')},
  style: const TextStyle(
    fontSize: 40,
    fontWeight: FontWeight.w900,
    color: ${k.colorCode('color').replaceFirst('const ', '')},
  ),
  child: const Icon(Icons.local_florist, size: 120),
)''',
    script: (s) async {
      await s.wait(2000);
      await s.drag(
        TextRing,
        const Offset(170, 20),
        at: const Alignment(-0.45, 0.1),
        ms: 360,
        flick: true,
      );
      await s.wait(3200);
    },
  ),
];
