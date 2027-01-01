import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.backdrops;

enum Cloth {
  ember([
    Color(0xFF20314F), Color(0xFF3E5C76), Color(0xFFF2A65A), //
    Color(0xFF7A2E4D), Color(0xFFE4572E), Color(0xFFF7D08A),
    Color(0xFF2A1A3E), Color(0xFF9C2F4F), Color(0xFFF08A4B),
  ]),
  lagoon([
    Color(0xFF0B3C49), Color(0xFF13747D), Color(0xFFB8E0C8), //
    Color(0xFF0E5E6F), Color(0xFF3FA796), Color(0xFFF4F1BB),
    Color(0xFF082D3A), Color(0xFF1C7C7D), Color(0xFFF5C27A),
  ]),
  orchard([
    Color(0xFFF6EFDD), Color(0xFFF4C4A8), Color(0xFFE88D8D), //
    Color(0xFFDDE5C0), Color(0xFFF7DDB4), Color(0xFFF2A07B),
    Color(0xFF9FBF8F), Color(0xFFDCE2B6), Color(0xFFF6D9A8),
  ]);

  const Cloth(this.colors);
  final List<Color> colors;
}

final List<MotionEntry> backdropsEntries = [
  MotionEntry(
    id: 'northern-lights',
    name: 'Northern lights',
    component: 'NorthernLights',
    file: 'northern_lights',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Curtains of green and violet light fold across the stars and shimmer in a still lake.',
    approach: 'Four curtains hang from rails that fold slowly. Each is sharp along its hem and fades upwards, from one colour into the other. Fine rays are laid along the fold instead of straight across, so they bunch up at the turns. The lake looks up the same sky, squeezed and shivering.',
    apis: ['FragmentShader', 'Ticker', 'ShaderCanvas'],
    performance: 'One full-area shader pass without textures. It runs while visible: lower activity slows it, zero stops the clock. Without shaders, a still sky with a band of light is drawn.',
    accessibility: 'Decorative. Changes are slow and never flash. With reduced motion the sky is still.',
    keywords: [
      'aurora',
      'sky',
      'night',
      'stars',
      'reflection',
      'shader',
      'login',
    ],
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('intensity', 'Brightness', 1, min: 0, max: 1.6, decimals: 2),
      RangeKnob('activity', 'Restlessness', 1, min: 0, max: 5, decimals: 1),
      ColorKnob('low', 'Hem', Color(0xFF4BE3A0)),
      ColorKnob('high', 'Tops', Color(0xFF7A5BD6)),
    ],
    demo: (context, k) => NorthernLights(
      intensity: k.number('intensity'),
      activity: k.number('activity'),
      lowColor: k.color('low'),
      highColor: k.color('high'),
      child: const LakeShore(horizon: 0.74),
    ),
    code: (k) =>
        '''
NorthernLights(
  intensity: ${k.numCode('intensity', 2)},
  activity: ${k.numCode('activity', 1)},
  lowColor: ${k.colorCode('low')},
  highColor: ${k.colorCode('high')},
  child: const Center(child: Text('Good night')),
)''',
    script: (s) => s.wait(6600),
  ),
  MotionEntry(
    id: 'silk-gradient',
    name: 'Silk gradient',
    component: 'SilkGradient',
    file: 'silk_gradient',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Nine colours pinned to a loose cloth that folds in slow water. New colours dye it gradually, and a finger pulls at it.',
    approach: 'Colours sit on the knots of a grid. Between them they are eased and mixed as light, which avoids both visible seams and grey middles. Knots drift, those on the rim only along it, and a travelling wave bends the mesh and lights its folds.',
    apis: ['Canvas.drawVertices', 'Vertices.raw', 'Ticker', 'Listener'],
    performance: 'One mesh of 729 points per frame and no shader or blur, so it is safe at full screen on slow devices. The clock stops when speed or drift is zero.',
    accessibility: 'Check the contrast of text against the lightest colour. With reduced motion the cloth is still and new colours appear at once.',
    keywords: ['mesh gradient', 'background', 'hero', 'onboarding', 'fluid'],
    hint: 'Pull at the cloth, or change its colours',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob('cloth', 'Colours', Cloth.values, Cloth.ember),
      RangeKnob('drift', 'Drift', 0.6, min: 0, max: 1, decimals: 2),
      RangeKnob('speed', 'Speed', 1, min: 0, max: 4, decimals: 1),
      RangeKnob('sheen', 'Sheen', 0.5, min: 0, max: 1, decimals: 2),
    ],
    state: '''
static const _day = [
  Color(0xFFF6EFDD), Color(0xFFF4C4A8), Color(0xFFE88D8D),
  Color(0xFF9FBF8F), Color(0xFFDCE2B6), Color(0xFFF6D9A8),
];
static const _dusk = [
  Color(0xFF20314F), Color(0xFF3E5C76), Color(0xFFF2A65A),
  Color(0xFF2A1A3E), Color(0xFF9C2F4F), Color(0xFFF08A4B),
];
bool _night = false;''',
    demo: (context, k) => Hold<int>(0, (context, turn, set) {
      final cloth =
          Cloth.values[(k.choice<Cloth>('cloth').index + turn) %
              Cloth.values.length];
      final ink = cloth == Cloth.orchard
          ? const Color(0xFF3B2A25)
          : Colors.white;
      return SilkGradient(
        colors: cloth.colors,
        drift: k.number('drift'),
        speed: k.number('speed'),
        sheen: k.number('sheen'),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(26, 0, 26, 26),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AnimatedDefaultTextStyle(
                duration: const Duration(milliseconds: 900),
                style: TextStyle(
                  fontFamily: Fonts.text,
                  fontSize: 40,
                  height: 1.02,
                  letterSpacing: -1.4,
                  fontWeight: FontWeight.w800,
                  color: ink,
                ),
                child: const Text('Make room\nfor evening'),
              ),
              const SizedBox(height: 16),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: ink,
                  foregroundColor: cloth == Cloth.orchard
                      ? Colors.white
                      : const Color(0xFF241A2E),
                  minimumSize: const Size(0, 48),
                ),
                onPressed: () => set(turn + 1),
                child: const Text('Change the light'),
              ),
            ],
          ),
        ),
      );
    }),
    code: (k) =>
        '''
SilkGradient(
  colors: _night ? _dusk : _day,
  drift: ${k.numCode('drift', 2)},
  speed: ${k.numCode('speed', 1)},
  sheen: ${k.numCode('sheen', 2)},
  child: Center(
    child: Switch(
      value: _night,
      onChanged: (v) => setState(() => _night = v),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(1100);
      await s.path(
        SilkGradient,
        const [Offset(120, 40), Offset(30, 110)],
        at: const Alignment(-0.2, -0.6),
        ms: 750,
      );
      await s.wait(500);
      await s.tap('Change the light');
      await s.wait(1900);
      await s.tap('Change the light');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'light-shafts',
    name: 'Light shafts',
    component: 'LightShafts',
    file: 'light_shafts',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Sun falls through a canopy in slowly shifting shafts, and dust lights up as it drifts across.',
    approach: 'Brightness depends mostly on the angle to the light: two rows of gaps slide past each other like leaves on different branches. It is drawn with coverage equal to its brightness, so it can lie over any picture. Dust drifts in smooth noise and flashes as it turns.',
    apis: ['FragmentShader', 'Canvas.drawRawAtlas', 'Ticker'],
    performance: 'One light shader pass and one draw call for the dust. The picture below is not repainted. Runs while visible. Without shaders, one soft pool of light is drawn.',
    accessibility: 'Decorative and does not take touches. With reduced motion the light is still.',
    keywords: ['god rays', 'sunbeam', 'forest', 'volumetric', 'dust', 'shader'],
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('intensity', 'Brightness', 0.9, min: 0, max: 1.6, decimals: 2),
      RangeKnob('beams', 'Fineness', 5, min: 2, max: 12, decimals: 1),
      RangeKnob('dust', 'Dust', 70, min: 0, max: 200),
      ColorKnob('color', 'Light', Color(0xFFFFE2A3)),
    ],
    demo: (context, k) => LightShafts(
      intensity: k.number('intensity'),
      beams: k.number('beams'),
      dust: k.number('dust').round(),
      color: k.color('color'),
      child: const Woodland(),
    ),
    code: (k) =>
        '''
LightShafts(
  intensity: ${k.numCode('intensity', 2)},
  beams: ${k.numCode('beams', 1)},
  dust: ${k.numCode('dust')},
  color: ${k.colorCode('color')},
  child: const ColoredBox(color: Color(0xFF1D3F38)),
)''',
    script: (s) => s.wait(6600),
  ),
];
