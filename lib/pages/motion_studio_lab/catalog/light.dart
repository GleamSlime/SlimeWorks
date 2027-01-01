import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.light;

final List<MotionEntry> lightEntries = [
  MotionEntry(
    id: 'border-beam',
    name: 'Border beam',
    component: 'BorderBeam',
    file: 'border_beam',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A spark runs round the edge of a card while something is working, and lights the surface as it goes.',
    approach: 'The tail is a run of short pieces cut from the outline, each thinner and fainter than the last, so it bends round corners properly. A few of them are blurred for the glow. A pool of light follows the head, clipped to the card.',
    apis: [
      'PathMetric.extractPath',
      'MaskFilter.blur',
      'Gradient.radial',
      'Ticker',
    ],
    performance: 'About forty short strokes per beam, five of them blurred. The child is not repainted. The clock stops once the beam has faded out.',
    accessibility: 'The beam is decoration: say what is happening in words too. With reduced motion it stays lit in one place.',
    keywords: ['loading', 'glow', 'card', 'ai', 'generate', 'outline', 'comet'],
    hint: 'Start and stop it',
    knobs: const [
      RangeKnob('lap', 'Lap', 3200, min: 1000, max: 7000, unit: ' ms'),
      RangeKnob('length', 'Tail', 0.34, min: 0.08, max: 0.6, decimals: 2),
      RangeKnob('beams', 'Beams', 1, min: 1, max: 3),
      RangeKnob('width', 'Width', 2, min: 1, max: 5, unit: ' px', decimals: 1),
      RangeKnob('glow', 'Glow', 14, min: 2, max: 30, unit: ' px'),
    ],
    state: 'bool _working = true;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, working, set) => BorderBeam(
        active: working,
        lap: k.ms('lap'),
        length: k.number('length'),
        beams: k.number('beams').round(),
        width: k.number('width'),
        glow: k.number('glow'),
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
          decoration: BoxDecoration(
            color: const Color(0xFF1C1822),
            borderRadius: BorderRadius.circular(24),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'A paper boat crossing a puddle at dusk, seen from very low down',
                style: TextStyle(
                  fontFamily: Fonts.serif,
                  fontSize: 20,
                  height: 1.4,
                  color: Color(0xFFF5EDE6),
                ),
              ),
              const SizedBox(height: 26),
              Align(
                alignment: Alignment.centerRight,
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(104, 48),
                    backgroundColor: working
                        ? const Color(0xFF332C3B)
                        : const Color(0xFFFFB27A),
                    foregroundColor: working
                        ? const Color(0xFFF5EDE6)
                        : const Color(0xFF2A1710),
                  ),
                  onPressed: () => set(!working),
                  child: Text(working ? 'Stop' : 'Draw it'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
BorderBeam(
  active: _working,
  lap: ${k.msCode('lap')},
  length: ${k.numCode('length', 2)},
  beams: ${k.numCode('beams')},
  width: ${k.numCode('width', 1)},
  glow: ${k.numCode('glow')},
  child: Material(
    borderRadius: BorderRadius.circular(24),
    child: ListTile(
      title: Text(_working ? 'Drawing' : 'Done'),
      onTap: () => setState(() => _working = !_working),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Draw it');
      await s.wait(4800);
      await s.tap('Stop');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'plasma-globe',
    name: 'Plasma globe',
    component: 'PlasmaGlobe',
    file: 'plasma_globe',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Threads of lightning wander inside a glass ball, and gather into a bolt wherever you touch it.',
    approach: 'A thread is a line pushed sideways by three sizes of noise that stream outwards, tied at both ends. It is drawn as light: a wide soft haze, a coloured thread and a thin white heart, all added together. Touching moves the ends of most threads under the finger; a few keep roaming.',
    apis: ['BlendMode.plus', 'MaskFilter.blur', 'Gradient.radial', 'Listener'],
    performance: 'Threads share a handful of paths, so there are only two blurred strokes per frame at any count. Runs while visible.',
    accessibility: 'Labelled as an image. Light flickers gently, by a few per cent, and never flashes. With reduced motion the threads stand still.',
    keywords: ['electric', 'lightning', 'energy', 'orb', 'tesla', 'touch'],
    hint: 'Touch the glass, with several fingers if you like',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('threads', 'Threads', 11, min: 3, max: 24),
      RangeKnob('intensity', 'Brightness', 1, min: 0.2, max: 1.5, decimals: 2),
      RangeKnob('speed', 'Restlessness', 1, min: 0, max: 2.5, decimals: 1),
      ColorKnob('thread', 'Threads', Color(0xFFFF7DB0)),
      ColorKnob('haze', 'Gas', Color(0xFF6A4DFF)),
    ],
    demo: (context, k) => PlasmaGlobe(
      threads: k.number('threads').round(),
      intensity: k.number('intensity'),
      speed: k.number('speed'),
      threadColor: k.color('thread'),
      hazeColor: k.color('haze'),
    ),
    code: (k) =>
        '''
PlasmaGlobe(
  threads: ${k.numCode('threads')},
  intensity: ${k.numCode('intensity', 2)},
  speed: ${k.numCode('speed', 1)},
  threadColor: ${k.colorCode('thread')},
  hazeColor: ${k.colorCode('haze')},
)''',
    script: (s) async {
      await s.wait(1800);
      await s.path(
        PlasmaGlobe,
        const [Offset(60, -30), Offset(120, 60)],
        at: const Alignment(-0.3, -0.35),
        ms: 900,
        settle: 300,
      );
      await s.wait(1900);
    },
  ),
  MotionEntry(
    id: 'holo-foil',
    name: 'Holographic foil',
    component: 'HoloFoil',
    file: 'holo_foil',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Turns any card into a holographic one: colours sweep as it leans and single grains flash.',
    approach: 'Colour depends on where you look from: the lean of the card shifts the phase of a smooth spectrum. A broad band near the mirror angle carries most of the light, so the picture stays readable. Every grain of glitter has one angle at which it lights up.',
    apis: ['FragmentShader', 'Matrix4', 'Ticker', 'Listener'],
    performance: 'One shader pass the size of the card. The child is not repainted. With sway at zero it stops when the card is level. Without shaders, a plain rainbow band moves across.',
    accessibility: 'The child keeps its semantics. With reduced motion the foil is still and answers only to the finger.',
    keywords: [
      'hologram',
      'trading card',
      'iridescent',
      'rainbow',
      'shader',
      'tilt',
    ],
    hint: 'Drag across the card',
    loops: true,
    knobs: const [
      ChoiceKnob('pattern', 'Stamping', FoilPattern.values, FoilPattern.scales),
      RangeKnob('intensity', 'Foil', 0.8, min: 0, max: 1.2, decimals: 2),
      RangeKnob('grain', 'Stamp size', 9, min: 3, max: 24, unit: ' px'),
      RangeKnob('lean', 'Lean', 0.3, min: 0, max: 0.6, decimals: 2),
      RangeKnob('sway', 'Sway', 1, min: 0, max: 2, decimals: 1),
    ],
    demo: (context, k) => FittedBox(
      fit: BoxFit.scaleDown,
      child: HoloFoil(
        pattern: k.choice('pattern'),
        intensity: k.number('intensity'),
        grain: k.number('grain'),
        lean: k.number('lean'),
        sway: k.number('sway'),
        child: const _TradingCard(),
      ),
    ),
    code: (k) =>
        '''
HoloFoil(
  pattern: ${k.choice<FoilPattern>('pattern')},
  intensity: ${k.numCode('intensity', 2)},
  grain: ${k.numCode('grain')},
  lean: ${k.numCode('lean', 2)},
  sway: ${k.numCode('sway', 1)},
  radius: 18,
  child: Container(
    width: 220,
    height: 310,
    decoration: BoxDecoration(
      color: const Color(0xFF1E1B52),
      borderRadius: BorderRadius.circular(18),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(1600);
      await s.path(
        HoloFoil,
        const [Offset(150, 60), Offset(130, 170), Offset(0, 140)],
        at: const Alignment(-0.7, -0.6),
        ms: 760,
        settle: 100,
      );
      await s.wait(1900);
    },
  ),
];

class _TradingCard extends StatelessWidget {
  const _TradingCard();

  @override
  Widget build(BuildContext context) => Container(
    width: 228,
    height: 322,
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: const Color(0xFF1B1740),
      borderRadius: BorderRadius.circular(18),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(9),
            child: const Scenery(2),
          ),
        ),
        const SizedBox(height: 14),
        const Text(
          'Violet Hour',
          style: TextStyle(
            fontFamily: Fonts.serif,
            fontSize: 23,
            fontWeight: FontWeight.w700,
            color: Color(0xFFFBE9E0),
          ),
        ),
        const SizedBox(height: 4),
        const Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Weather, rare',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 13, color: Color(0xFFB9AEE0)),
              ),
            ),
            Text(
              '12/40',
              style: TextStyle(fontSize: 13, color: Color(0xFFB9AEE0)),
            ),
          ],
        ),
        const SizedBox(height: 4),
      ],
    ),
  );
}
