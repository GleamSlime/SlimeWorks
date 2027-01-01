import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.compositions;

/// Skies of [Daybreak]: before sunrise, at sunrise, in the morning.
enum Morning {
  clear(
    [Color(0xFF0A1030), Color(0xFF1C2654), Color(0xFF3C4274)],
    [Color(0xFF35457F), Color(0xFFD9758A), Color(0xFFFFB874)],
    [Color(0xFF5FA9DA), Color(0xFFAEDBE6), Color(0xFFFFF0CC)],
    Color(0xFF14384A),
  ),
  copper(
    [Color(0xFF160B22), Color(0xFF3A1A38), Color(0xFF6B2F46)],
    [Color(0xFF5B2A52), Color(0xFFC94F4A), Color(0xFFFFA24D)],
    [Color(0xFFE79A6B), Color(0xFFF7C98F), Color(0xFFFFEBC2)],
    Color(0xFF4A1F2C),
  ),
  jade(
    [Color(0xFF041B22), Color(0xFF0B3A42), Color(0xFF1F5F60)],
    [Color(0xFF0F5561), Color(0xFF6FB598), Color(0xFFF3E08C)],
    [Color(0xFF7CC9BE), Color(0xFFC4E8CC), Color(0xFFFDF6CF)],
    Color(0xFF0C3B36),
  );

  const Morning(this.night, this.dawn, this.day, this.land);
  final List<Color> night, dawn, day;
  final Color land;
}

String _list(List<Color> c) => 'const [${c.map(hex).join(', ')}]';

final List<MotionEntry> compositionsEntries = [
  MotionEntry(
    id: 'daybreak',
    name: 'Daybreak',
    component: 'Daybreak',
    file: 'daybreak',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A valley from the last stars to full morning: the sun clears the ridge, light falls through the mist and a flock goes by.',
    approach: 'Beginning: stars over a sleeping valley. Middle: the sky warms from the horizon up and the sun climbs out from behind the ridge, throwing shafts of light. End: a clear morning that lives on. Six ridges with firs and banks of mist between them take their colour from the air, and each moves by its own distance when you look around.',
    apis: ['CustomPainter', 'FragmentShader', 'Gradient.radial', 'Ticker'],
    performance: 'Ridges are built once per size. Every frame fills six paths and about twenty gradients, then one shader pass for the shafts. Runs while visible.',
    accessibility: 'A backdrop: give the content on top its own contrast in both dark and light. With reduced motion it is morning from the start.',
    keywords: [
      'sunrise',
      'landscape',
      'parallax',
      'mountains',
      'mist',
      'onboarding',
      'scene',
    ],
    hint: 'Drag to look around',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob('sky', 'Sky', Morning.values, Morning.clear),
      RangeKnob('mist', 'Mist', 1, min: 0, max: 1.6, decimals: 1),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 3, decimals: 1),
    ],
    demo: (context, k) {
      final sky = k.choice<Morning>('sky');
      return Daybreak(
        night: sky.night,
        dawn: sky.dawn,
        day: sky.day,
        landColor: sky.land,
        mist: k.number('mist'),
        speed: k.number('speed'),
      );
    },
    code: (k) {
      final sky = k.choice<Morning>('sky');
      return '''
Daybreak(
  night: ${_list(sky.night)},
  dawn: ${_list(sky.dawn)},
  day: ${_list(sky.day)},
  landColor: const ${hex(sky.land)},
  mist: ${k.numCode('mist', 1)},
  speed: ${k.numCode('speed', 1)},
  child: const Center(child: Text('Good morning')),
)''';
    },
    script: (s) async {
      await s.wait(9200);
      await s.drag(
        Daybreak,
        const Offset(-120, -20),
        at: const Alignment(0.3, 0.4),
        ms: 700,
      );
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'genesis',
    name: 'Genesis',
    component: 'Genesis',
    file: 'genesis',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A spark draws matter in, bursts, and its fragments gather into a glowing solid that later goes up as dust.',
    approach: 'Beginning: particles spiral in and the core heats up. Middle: they are thrown out, braked and stirred by noise, then called back one by one to a place on an edge or a face. End: edges draw themselves, panes catch the light in turn, and the body comes apart from the top. Positions follow from the time alone, so any moment can be drawn.',
    apis: [
      'Canvas.drawRawAtlas',
      'BlendMode.plus',
      'GestureDetector',
      'Ticker',
    ],
    performance: 'All particles are one draw call. Placing 2,600 of them takes most of the time: halve the number for modest phones. Without loop it stays at the finished solid and keeps turning.',
    accessibility: 'The burst brightens once and fades within a second. With reduced motion the finished solid is shown, and it turns with the finger.',
    keywords: [
      'explosion',
      'particles',
      'polyhedron',
      '3d',
      'intro',
      'logo',
      'big bang',
    ],
    hint: 'Turn it at any time',
    fullBleed: true,
    loops: true,
    knobs: const [
      ChoiceKnob(
        'solid',
        'Solid',
        GenesisSolid.values,
        GenesisSolid.icosahedron,
      ),
      RangeKnob('particles', 'Particles', 2600, min: 400, max: 5000),
      RangeKnob('intensity', 'Brightness', 1, min: 0.3, max: 1.6, decimals: 1),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 2.5, decimals: 1),
      SwitchKnob('loop', 'Start again', initial: true),
    ],
    demo: (context, k) => Genesis(
      solid: k.choice('solid'),
      particles: k.number('particles').round(),
      intensity: k.number('intensity'),
      speed: k.number('speed'),
      loop: k.flag('loop'),
    ),
    code: (k) =>
        '''
Genesis(
  solid: ${k.choice<GenesisSolid>('solid')},
  particles: ${k.numCode('particles')},
  intensity: ${k.numCode('intensity', 1)},
  speed: ${k.numCode('speed', 1)},
  loop: ${k.flag('loop')},
)''',
    script: (s) async {
      await s.wait(6100);
      await s.drag(
        Genesis,
        const Offset(130, 30),
        at: const Alignment(-0.35, 0.1),
        ms: 420,
        flick: true,
      );
      await s.wait(4300);
    },
  ),
  MotionEntry(
    id: 'title-sequence',
    name: 'Title sequence',
    component: 'TitleSequence',
    file: 'title_sequence',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'An opening title: every word gets a scene of its own, fields of colour cut between them, and all of them end up in one block.',
    approach: 'Beginning: letters climb out of a line. Middle: rows of the next word slide past each other and close up on one, then a word flies in from in front, trailing echoes. End: blades of colour go by and the words lock into a block of equal width. The next field always arrives over the end of the scene before it, so the picture never stops.',
    apis: ['TextPainter', 'Canvas.clipPath', 'Matrix4', 'Ticker'],
    performance: 'Words are laid out once and only painted after that. The clock stops on the last frame.',
    accessibility: 'Announced once as a sentence. Colours cut less than three times a second. With reduced motion only the final block is shown.',
    keywords: [
      'intro',
      'splash',
      'typography',
      'kinetic',
      'poster',
      'film',
      'launch',
    ],
    fullBleed: true,
    knobs: const [
      ChoiceKnob('reel', 'Colours', _Reel.values, _Reel.primary),
      RangeKnob.ms('beat', 'Scene length', 1500, min: 700, max: 3000),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 2.5, decimals: 1),
    ],
    demo: (context, k) => TitleSequence(
      words: const ['Leave', 'the', 'path'],
      style: const TextStyle(
        fontFamily: Fonts.text,
        fontWeight: FontWeight.w900,
        letterSpacing: -4,
      ),
      fields: k.choice<_Reel>('reel').fields,
      inks: k.choice<_Reel>('reel').inks,
      beat: k.ms('beat'),
      speed: k.number('speed'),
    ),
    code: (k) {
      final reel = k.choice<_Reel>('reel');
      return '''
TitleSequence(
  words: const ['Leave', 'the', 'path'],
  style: const TextStyle(fontWeight: FontWeight.w900, letterSpacing: -4),
  fields: ${_list(reel.fields)},
  inks: ${_list(reel.inks)},
  beat: ${k.msCode('beat')},
  speed: ${k.numCode('speed', 1)},
)''';
    },
    script: (s) => s.wait(8000),
  ),
  MotionEntry(
    id: 'planet-dance',
    name: 'Planet dance',
    component: 'PlanetDance',
    file: 'planet_dance',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Two planets circle a sun and leave a thread between them at every step, until a flower of light closes.',
    approach: 'Beginning: a dial and two orbits open. Middle: the planets run at 8 to 13 laps, near the ratio of Earth and Venus, and the threads between them slowly give away a figure with five petals. End: it closes, light runs through all the threads in the order they were spun, and the planets sail on.',
    apis: [
      'Canvas.drawRawPoints',
      'BlendMode.plus',
      'Gradient.radial',
      'Ticker',
    ],
    performance: 'Threads are computed once per size and drawn in 24 calls, however many there are. Runs while visible.',
    accessibility:
        'Decorative. With reduced motion the finished figure is shown.',
    keywords: [
      'orbit',
      'venus',
      'rose',
      'spirograph',
      'geometry',
      'generative',
      'orrery',
    ],
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('outer', 'Outer laps', 8, min: 1, max: 12),
      RangeKnob('inner', 'Inner laps', 13, min: 2, max: 24),
      RangeKnob(
        'radius',
        'Inner orbit',
        0.62,
        min: 0.2,
        max: 0.95,
        decimals: 2,
      ),
      RangeKnob('lines', 'Threads', 620, min: 120, max: 1400),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 4, decimals: 1),
      ChoiceKnob('tone', 'Colours', _Dusk.values, _Dusk.violet),
    ],
    demo: (context, k) => PlanetDance(
      outerLaps: k.number('outer').round(),
      innerLaps: k.number('inner').round(),
      innerRadius: k.number('radius'),
      lines: k.number('lines').round(),
      speed: k.number('speed'),
      colors: k.choice<_Dusk>('tone').colors,
      groundColor: k.choice<_Dusk>('tone').ground,
    ),
    code: (k) =>
        '''
PlanetDance(
  outerLaps: ${k.numCode('outer')},
  innerLaps: ${k.numCode('inner')},
  innerRadius: ${k.numCode('radius', 2)},
  lines: ${k.numCode('lines')},
  speed: ${k.numCode('speed', 1)},
  colors: ${_list(k.choice<_Dusk>('tone').colors)},
  groundColor: const ${hex(k.choice<_Dusk>('tone').ground)},
)''',
    script: (s) => s.wait(13600),
  ),
  MotionEntry(
    id: 'deep-field',
    name: 'Deep field',
    component: 'DeepField',
    file: 'deep_field',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A flight through stretching stars that slows down in front of a ringed planet as its sun comes round.',
    approach: 'Beginning: full speed, every star a line as long as the way it moved. Middle: the ship brakes, clouds of gas open and the planet drifts in. End: the sun comes round and the planet and its ring throw shadows on each other. Gas, stars and planet are three layers at their own depths, which you feel when you look around.',
    apis: [
      'FragmentShader',
      'Canvas.drawRawPoints',
      'GestureDetector',
      'Ticker',
    ],
    performance: 'The heaviest piece here: two full-area shader passes with layered noise, plus six draws for the stars. Best alone on a screen. Without shaders, a plain planet on a soft gradient is drawn.',
    accessibility: 'Fast motion for the first two seconds. With reduced motion the ship has already arrived and nothing moves by itself.',
    keywords: [
      'space',
      'stars',
      'galaxy',
      'nebula',
      'saturn',
      'warp',
      'cosmos',
    ],
    hint: 'Drag to look around',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('stars', 'Stars', 420, min: 80, max: 1000),
      RangeKnob('speed', 'Speed', 1, min: 0.3, max: 2.5, decimals: 1),
      ColorKnob('gas', 'Bright gas', Color(0xFFE0567A)),
      ColorKnob('void', 'Thin gas', Color(0xFF3553C8)),
      ColorKnob('air', 'Air', Color(0xFF6FB2FF)),
    ],
    demo: (context, k) => DeepField(
      stars: k.number('stars').round(),
      speed: k.number('speed'),
      gasColor: k.color('gas'),
      voidColor: k.color('void'),
      airColor: k.color('air'),
    ),
    code: (k) =>
        '''
DeepField(
  stars: ${k.numCode('stars')},
  speed: ${k.numCode('speed', 1)},
  gasColor: ${k.colorCode('gas')},
  voidColor: ${k.colorCode('void')},
  airColor: ${k.colorCode('air')},
)''',
    script: (s) async {
      await s.wait(8000);
      await s.drag(
        DeepField,
        const Offset(-130, -30),
        at: const Alignment(0.2, 0.2),
        ms: 700,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'tide-change',
    name: 'Sea change',
    component: 'TideChange',
    file: 'tide_change',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Water rises over one moving scene and turns it into another, which sways into focus as the flood settles.',
    approach: 'Beginning: two waves come up from below, one behind the other. Middle: the next scene is already under water, bent by the surface, tinted by depth, with bubbles and a net of light. End: the water clears until only the scene is left. Both scenes go on moving the whole time.',
    apis: ['FragmentShader', 'OffsetLayer.toImageSync', 'AnimationController'],
    performance: 'One shader pass over the arriving scene, and a capture per frame while live is set. Nothing runs between changes. Without shaders, a plain wave carries the new scene in.',
    accessibility: 'The old scene leaves the semantics at once. With reduced motion scenes are swapped.',
    keywords: [
      'flood',
      'wave',
      'transition',
      'underwater',
      'morph',
      'liquid',
      'scene',
    ],
    hint: 'Turn the tide',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('swell', 'Swell', 1, min: 0, max: 2, decimals: 1),
      RangeKnob.ms('duration', 'Duration', 3200, min: 1200, max: 7000),
      ColorKnob('water', 'Water', Color(0xFF0E6E8C)),
    ],
    state: '''
static const _places = [Color(0xFFE88A6A), Color(0xFF12464F)];
int _place = 0;''',
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => Stack(
        fit: StackFit.expand,
        children: [
          TideChange(
            live: true,
            swell: k.number('swell'),
            duration: k.ms('duration'),
            waterColor: k.color('water'),
            child: i.isEven
                ? const Murmuration(key: ValueKey('air'), child: DuskSky())
                : const KoiPond(key: ValueKey('water')),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFFFFAF0),
                  foregroundColor: const Color(0xFF12303B),
                  minimumSize: const Size(0, 48),
                ),
                onPressed: () => set(i + 1),
                child: const Text('Turn the tide'),
              ),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
TideChange(
  swell: ${k.numCode('swell', 1)},
  duration: ${k.msCode('duration')},
  waterColor: ${k.colorCode('water')},
  child: GestureDetector(
    key: ValueKey(_place),
    onTap: () => setState(() => _place = (_place + 1) % _places.length),
    child: ColoredBox(color: _places[_place]),
  ),
)''',
    script: (s) async {
      await s.wait(1300);
      await s.tap('Turn the tide');
      await s.wait(4700);
      await s.tap('Turn the tide');
      await s.wait(4300);
    },
  ),
];

enum _Reel {
  primary(
    [Color(0xFFE23D28), Color(0xFFF4B731), Color(0xFF1F4FD8)],
    [Color(0xFFF6EFE0), Color(0xFF17161C), Color(0xFFF6EFE0)],
  ),
  garden(
    [Color(0xFF0F5C4A), Color(0xFFF3B6C4), Color(0xFFDDE26A)],
    [Color(0xFFF7F3E3), Color(0xFF13302A), Color(0xFF13302A)],
  ),
  night(
    [Color(0xFF3B2BB8), Color(0xFFFF8A65), Color(0xFF13866F)],
    [Color(0xFFF4F0FF), Color(0xFF170F33), Color(0xFFF4F0FF)],
  );

  const _Reel(this.fields, this.inks);
  final List<Color> fields, inks;
}

enum _Dusk {
  violet([
    Color(0xFF6C7BFF),
    Color(0xFFE879A6),
    Color(0xFFFFC470),
  ], Color(0xFF0D0B1E)),
  sea([
    Color(0xFF2FB8C6),
    Color(0xFF7BE0A8),
    Color(0xFFF7F0A8),
  ], Color(0xFF04161D)),
  copper([
    Color(0xFFB8453A),
    Color(0xFFF08A4B),
    Color(0xFFFFE0A8),
  ], Color(0xFF170A0C));

  const _Dusk(this.colors, this.ground);
  final List<Color> colors;
  final Color ground;
}
