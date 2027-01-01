import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.particles;

const _figures = <Figure>[
  Figure.text(
    'Hello',
    style: TextStyle(fontFamily: Fonts.text, fontWeight: FontWeight.w900),
  ),
  Figure.path(heartPath),
  Figure.path(moonPath),
];

final List<MotionEntry> particlesEntries = [
  MotionEntry(
    id: 'particle-figure',
    name: 'Particle figures',
    component: 'ParticleFigure',
    file: 'particle_figure',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Two thousand points stream into a word, then a heart, then the moon. Brush through them and they find their way back.',
    approach: 'The figure is drawn once at thumbnail size and read back. Points are spread over it with a low-discrepancy sequence, which covers a shape evenly. Points and places are both sorted round the centre, so neighbours travel together and a change looks like a current. Every point is on its own spring in a field of noise.',
    apis: ['Canvas.drawRawAtlas', 'Image.toByteData', 'Ticker', 'TextPainter'],
    performance: 'All points are one draw call from flat arrays, with no allocation per frame. Runs while visible, since the points keep breathing.',
    accessibility: 'Give semanticLabel when the figure means something. With reduced motion points jump to their places.',
    keywords: ['text', 'morph', 'logo', 'swarm', 'dots', 'springs'],
    hint: 'Tap below for the next figure, brush through the points',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('count', 'Points', 2200, min: 400, max: 5000),
      RangeKnob('size', 'Point size', 2.6, min: 1, max: 6, decimals: 1),
      RangeKnob('reach', 'Finger reach', 62, min: 20, max: 140, unit: ' px'),
      ChoiceKnob('shape', 'Look', ParticleShape.values, ParticleShape.dot),
    ],
    state: 'bool _heart = false;',
    demo: (context, k) => Hold<int>(
      0,
      (context, i, set) => Stack(
        children: [
          Positioned.fill(
            bottom: 60,
            child: ParticleFigure(
              figure: _figures[i % 3],
              count: k.number('count').round(),
              particleSize: k.number('size'),
              reach: k.number('reach'),
              shape: k.choice('shape'),
            ),
          ),
          Align(
            alignment: Alignment.bottomCenter,
            child: Padding(
              padding: const EdgeInsets.only(bottom: 18),
              child: TextButton(
                onPressed: () => set(i + 1),
                child: const Text('Next figure'),
              ),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onDoubleTap: () => setState(() => _heart = !_heart),
  child: ParticleFigure(
    figure: Figure.text(_heart ? 'Bye' : 'Hello'),
    count: ${k.numCode('count')},
    particleSize: ${k.numCode('size', 1)},
    reach: ${k.numCode('reach')},
    shape: ${k.choice<ParticleShape>('shape')},
  ),
)''',
    script: (s) async {
      await s.wait(1900);
      await s.path(
        ParticleFigure,
        const [Offset(110, -30), Offset(220, 20)],
        at: const Alignment(-0.62, 0.1),
        ms: 420,
      );
      await s.wait(700);
      await s.tap('Next figure');
      await s.wait(1900);
      await s.tap('Next figure');
      await s.wait(1900);
      await s.tap('Next figure');
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'disintegrate',
    name: 'Disintegrate',
    component: 'Disintegrate',
    file: 'disintegrate',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Any widget crumbles into dust of its own colours and blows away. Undo gathers it up again.',
    approach: 'The child is captured once and cut into a grid. The picture itself serves as the sprite sheet, so each grain is a real piece of it. A ragged front sweeps against the wind, and noise carries grains in shared swirls, which reads as air and not as an explosion.',
    apis: [
      'Canvas.drawRawAtlas',
      'OffsetLayer.toImageSync',
      'AnimationController',
    ],
    performance: 'One capture, then one draw call per frame. Grains are capped at about 9,000 whatever the size. The child paints normally before and after.',
    accessibility: 'The child leaves the semantics tree when gone. With reduced motion it disappears at once.',
    keywords: ['dust', 'delete', 'snap', 'dissolve', 'remove', 'sand', 'undo'],
    hint: 'Delete the card, then bring it back',
    knobs: const [
      RangeKnob(
        'grain',
        'Grain',
        2.5,
        min: 1.5,
        max: 9,
        unit: ' px',
        decimals: 1,
      ),
      RangeKnob('distance', 'Distance', 130, min: 40, max: 260, unit: ' px'),
      RangeKnob('turbulence', 'Turbulence', 1, min: 0, max: 2, decimals: 1),
      RangeKnob.ms('duration', 'Duration', 1700, min: 600, max: 3600),
    ],
    state: 'bool _gone = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, gone, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Disintegrate(
                gone: gone,
                grain: k.number('grain'),
                distance: k.number('distance'),
                turbulence: k.number('turbulence'),
                duration: k.ms('duration'),
                child: Container(
                  width: 232,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF7F0E2),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: const Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SizedBox(
                        height: 176,
                        width: double.infinity,
                        child: Scenery(1),
                      ),
                      Padding(
                        padding: EdgeInsets.fromLTRB(4, 12, 4, 4),
                        child: Text(
                          'The ridge, 6 a.m.',
                          style: TextStyle(
                            fontFamily: Fonts.serif,
                            fontSize: 17,
                            color: Color(0xFF3A2F28),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),
              TextButton(
                onPressed: () => set(!gone),
                child: Text(gone ? 'Bring it back' : 'Delete'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _gone = true),
  child: Disintegrate(
    gone: _gone,
    grain: ${k.numCode('grain', 1)},
    distance: ${k.numCode('distance')},
    turbulence: ${k.numCode('turbulence', 1)},
    duration: ${k.msCode('duration')},
    // Remove the item from your list here.
    onGone: () {},
    child: const Card(
      child: Padding(
        padding: EdgeInsets.all(32),
        child: Text('Tap to delete'),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Delete');
      await s.wait(2000);
      await s.tap('Bring it back');
      await s.wait(2200);
    },
  ),
  MotionEntry(
    id: 'murmuration',
    name: 'Murmuration',
    component: 'Murmuration',
    file: 'murmuration',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A flock of starlings folds, stretches and pours across an evening sky. Your finger is the hawk.',
    approach: 'Each bird follows three rules about its nearest neighbours: keep apart, line up, stay together. A grid finds those neighbours without comparing every pair. The flock is truly three-dimensional, so it darkens where it turns edge on, and banking birds show more wing.',
    apis: ['Canvas.drawRawPoints', 'Ticker', 'Float32List', 'Listener'],
    performance: 'About nine neighbours per bird and four draw calls in all. Work grows in step with the number of birds. Runs while visible.',
    accessibility:
        'Decorative. With reduced motion the flock hangs still in mid-turn.',
    keywords: [
      'boids',
      'birds',
      'flock',
      'starlings',
      'swarm',
      'sky',
      'nature',
    ],
    hint: 'Chase the flock',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('count', 'Birds', 900, min: 60, max: 1600),
      RangeKnob('speed', 'Speed', 1, min: 0.2, max: 2, decimals: 1),
      RangeKnob('size', 'Wing', 3.6, min: 2, max: 10, unit: ' px', decimals: 1),
      RangeKnob('together', 'Togetherness', 1, min: 0, max: 2, decimals: 1),
    ],
    demo: (context, k) => Murmuration(
      count: k.number('count').round(),
      speed: k.number('speed'),
      birdSize: k.number('size'),
      togetherness: k.number('together'),
      child: const DuskSky(),
    ),
    code: (k) =>
        '''
Murmuration(
  count: ${k.numCode('count')},
  speed: ${k.numCode('speed', 1)},
  birdSize: ${k.numCode('size', 1)},
  togetherness: ${k.numCode('together', 1)},
  child: const ColoredBox(color: Color(0xFFF0B99A)),
)''',
    script: (s) async {
      await s.wait(2200);
      await s.path(
        Murmuration,
        const [Offset(120, 20), Offset(60, 70)],
        at: const Alignment(-0.3, -0.35),
        ms: 700,
        settle: 200,
      );
      await s.wait(2600);
    },
  ),
  MotionEntry(
    id: 'fireflies',
    name: 'Fireflies',
    component: 'Fireflies',
    file: 'fireflies',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Fireflies start out twinkling at random and slowly fall into step, until the meadow pulses as one.',
    approach: 'Every firefly has its own clock. Seeing a flash moves its clock forward a little, more so when it was about to flash anyway. That one rule, worked out by Mirollo and Strogatz, always ends in unison. A tap resets those nearby and the wave spreads from there.',
    apis: ['Canvas.drawRawAtlas', 'BlendMode.plus', 'Ticker', 'Listener'],
    performance: 'Two draw calls. Each flash looks at every other firefly, so stay below about 300. Runs while visible.',
    accessibility: 'Decorative. Light rises and fades softly and stays local. With reduced motion some glow steadily.',
    keywords: [
      'night',
      'glow',
      'sync',
      'kuramoto',
      'nature',
      'lights',
      'ambient',
    ],
    hint: 'Tap to startle a few',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('count', 'Fireflies', 90, min: 10, max: 240),
      RangeKnob('harmony', 'Harmony', 1, min: 0, max: 2.5, decimals: 1),
      RangeKnob('glow', 'Glow', 46, min: 16, max: 90, unit: ' px'),
      ColorKnob('color', 'Light', Color(0xFFE6F26B)),
    ],
    demo: (context, k) => Fireflies(
      count: k.number('count').round(),
      harmony: k.number('harmony'),
      glow: k.number('glow'),
      color: k.color('color'),
      child: const NightMeadow(),
    ),
    code: (k) =>
        '''
Fireflies(
  count: ${k.numCode('count')},
  harmony: ${k.numCode('harmony', 1)},
  glow: ${k.numCode('glow')},
  color: ${k.colorCode('color')},
  child: const ColoredBox(color: Color(0xFF10292F)),
)''',
    script: (s) async {
      await s.wait(4200);
      await s.tap(Fireflies, at: const Alignment(-0.2, 0.35));
      await s.wait(2600);
    },
  ),
];
