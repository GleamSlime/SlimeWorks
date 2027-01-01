import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.touch;

final List<MotionEntry> touchEntries = [
  MotionEntry(
    id: 'light-painting',
    name: 'Light painting',
    component: 'LightPainting',
    file: 'light_painting',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Draw in the dark with light. Ribbons glow, shed sparks and slowly cool, and every finger has its own.',
    approach: 'A stroke is filled in along a curve between the reported points, wider where the finger was slow. It is drawn as three strips that fade out sideways: halo, colour and a white heart, all added together. Points carry their age, so a ribbon cools from its beginning.',
    apis: ['Canvas.drawVertices', 'BlendMode.plus', 'Listener', 'Ticker'],
    performance: 'Three meshes per ribbon and no blur. The clock stops when everything has faded.',
    accessibility: 'For play: do not put anything that matters behind it. With reduced motion strokes stay still until the next one.',
    keywords: ['draw', 'trail', 'neon', 'multi-touch', 'glow', 'finger'],
    hint: 'Draw with one finger or several',
    fullBleed: true,
    knobs: const [
      ChoiceKnob('tone', 'Colours', _Torch.values, _Torch.carnival),
      RangeKnob('width', 'Width', 15, min: 4, max: 34, unit: ' px'),
      RangeKnob('life', 'Fades in', 3600, min: 800, max: 9000, unit: ' ms'),
      SwitchKnob('sparks', 'Sparks', initial: true),
    ],
    demo: (context, k) => LightPainting(
      colors: k.choice<_Torch>('tone').colors,
      width: k.number('width'),
      life: k.ms('life'),
      sparks: k.flag('sparks'),
    ),
    code: (k) =>
        '''
LightPainting(
  colors: const [${k.choice<_Torch>('tone').colors.map(hex).join(', ')}],
  width: ${k.numCode('width')},
  life: ${k.msCode('life')},
  sparks: ${k.flag('sparks')},
)''',
    script: (s) async {
      // A loose knot, then a flourish under it.
      await s.path(
        LightPainting,
        [
          for (var i = 1; i <= 72; i++)
            Offset.fromDirection(
                  i / 72 * math.pi * 4 - 0.9,
                  30 + 92 * math.sin(i / 72 * math.pi * 10).abs(),
                ) +
                // Counted from where the finger lands.
                Offset.fromDirection(-0.9, -30),
        ],
        at: const Alignment(0.1, -0.24),
        ms: 34,
        settle: 40,
      );
      await s.path(
        LightPainting,
        [
          for (var i = 1; i <= 26; i++)
            Offset(i * 9.4, -26 * math.sin(i / 26 * math.pi * 3)),
        ],
        at: const Alignment(-0.66, 0.76),
        ms: 30,
        settle: 40,
      );
      await s.wait(2600);
    },
  ),
  MotionEntry(
    id: 'elastic-picture',
    name: 'Elastic picture',
    component: 'ElasticPicture',
    file: 'elastic_picture',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Anything you put in it turns to rubber: pull, and it stretches and wobbles back.',
    approach: 'A sheet of 361 knots, each tied to its neighbours and to its place by springs. A finger drags the knots around it along. The picture of the child is stretched over the sheet, and its slopes are lit as if it stood proud where it is pulled.',
    apis: [
      'Canvas.drawVertices',
      'ImageShader',
      'OffsetLayer.toImageSync',
      'Ticker',
    ],
    performance: 'The child is captured once per pull, not per frame. The springs are solved four times a frame. At rest the child is painted as usual and nothing runs.',
    accessibility: 'The child keeps its gestures and semantics. With reduced motion it follows the finger and returns without wobbling.',
    keywords: ['rubber', 'mesh', 'warp', 'jelly', 'squash', 'image', 'cloth'],
    hint: 'Pull the picture and let go',
    fullBleed: true,
    knobs: const [
      RangeKnob('stiffness', 'Tension', 1, min: 0.2, max: 3, decimals: 1),
      RangeKnob('wobble', 'Wobble', 0.7, min: 0, max: 1, decimals: 2),
      RangeKnob('reach', 'Pinch', 0.26, min: 0.1, max: 0.6, decimals: 2),
      RangeKnob('shading', 'Folds', 0.6, min: 0, max: 1, decimals: 2),
    ],
    demo: (context, k) => ElasticPicture(
      stiffness: k.number('stiffness'),
      wobble: k.number('wobble'),
      reach: k.number('reach'),
      shading: k.number('shading'),
      child: const StillLife(),
    ),
    code: (k) =>
        '''
ElasticPicture(
  stiffness: ${k.numCode('stiffness', 1)},
  wobble: ${k.numCode('wobble', 2)},
  reach: ${k.numCode('reach', 2)},
  shading: ${k.numCode('shading', 2)},
  child: const ColoredBox(
    color: Color(0xFF2E8C9E),
    child: Center(child: Icon(Icons.pets, size: 160)),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.drag(
        ElasticPicture,
        const Offset(105, -95),
        at: const Alignment(0.15, -0.02),
        ms: 620,
      );
      await s.wait(1500);
      await s.drag(
        ElasticPicture,
        const Offset(-100, 70),
        at: const Alignment(-0.2, 0.25),
        ms: 520,
      );
      await s.wait(1900);
    },
  ),
  MotionEntry(
    id: 'string-harp',
    name: 'String harp',
    component: 'StringHarp',
    file: 'string_harp',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Strum across the strings: each bends, slips off the finger, and rings with light until it is still.',
    approach: 'A held string is two lines meeting under the finger. Let go, it swings in the first three ways a real string can, mixed by where it was plucked, slowed down so that you can see it. The soft shape around it is the blur of the whole swing.',
    apis: ['CustomPainter', 'Listener', 'MaskFilter.blur', 'Ticker'],
    performance:
        'Only ringing strings have a blur. The clock stops when all are still.',
    accessibility: 'Silent by itself. Give people another way to do what a string does. With reduced motion a touched string lights up without swinging.',
    keywords: ['music', 'instrument', 'guitar', 'pluck', 'vibration', 'strum'],
    hint: 'Strum the strings',
    fullBleed: true,
    knobs: const [
      RangeKnob('strings', 'Strings', 12, min: 3, max: 20),
      RangeKnob('sustain', 'Sustain', 1900, min: 400, max: 5000, unit: ' ms'),
      RangeKnob('give', 'Give', 26, min: 8, max: 60, unit: ' px'),
    ],
    state: 'int _plucks = 0;',
    demo: (context, k) => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      child: StringHarp(
        strings: k.number('strings').round(),
        sustain: k.ms('sustain'),
        give: k.number('give'),
      ),
    ),
    code: (k) =>
        '''
Column(
  children: [
    Expanded(
      child: StringHarp(
        strings: ${k.numCode('strings')},
        sustain: ${k.msCode('sustain')},
        give: ${k.numCode('give')},
        // Play a note here.
        onPluck: (string, force) => setState(() => _plucks++),
      ),
    ),
    Text('\$_plucks notes'),
  ],
)''',
    script: (s) async {
      await s.wait(300);
      await s.path(
        StringHarp,
        const [Offset(170, 30), Offset(320, -30)],
        at: const Alignment(-0.95, 0),
        ms: 620,
        settle: 60,
      );
      await s.wait(1100);
      await s.path(
        StringHarp,
        const [Offset(-120, -40), Offset(-200, 40)],
        at: const Alignment(0.5, -0.1),
        ms: 480,
        settle: 60,
      );
      await s.wait(2500);
    },
  ),
];

enum _Torch {
  carnival([
    Color(0xFFFF5D73),
    Color(0xFFFFB347),
    Color(0xFF4FD6C2),
    Color(0xFF7B8CFF), //
  ]),
  embers([Color(0xFFFF4B2B), Color(0xFFFF9A3D), Color(0xFFFFD27A)]),
  deep([Color(0xFF2FE0C8), Color(0xFF2E8BFF), Color(0xFF7A5BFF)]);

  const _Torch(this.colors);
  final List<Color> colors;
}
