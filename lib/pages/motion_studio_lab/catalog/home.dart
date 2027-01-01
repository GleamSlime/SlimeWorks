import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.home;

final List<MotionEntry> homeEntries = [
  MotionEntry(
    id: 'thermostat-dial',
    name: 'Thermostat dial',
    component: 'ThermostatDial',
    file: 'thermostat_dial',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'Turn the ring and marks rise under your finger. The face glows warm when heating and blue when cooling.',
    approach: 'Dragging adds up turns, so you can grab the ring anywhere without the value jumping. The marks between room and target are lit, which shows how much work is left. Springs carry the pointer when the value is changed from elsewhere.',
    apis: [
      'SpringBuilder',
      'TweenAnimationBuilder',
      'CustomPainter',
      'GestureDetector',
    ],
    performance: 'About a hundred short lines, repainted only on change.',
    accessibility: 'A slider that reads target, mode and room temperature. The mode is written out as well as coloured.',
    keywords: ['temperature', 'heating', 'climate', 'nest', 'knob', 'iot'],
    hint: 'Turn the ring',
    knobs: const [
      RangeKnob('size', 'Size', 280, min: 180, max: 300, unit: ' px'),
      ColorKnob('warm', 'Heating', Color(0xFFEE5A24)),
      ColorKnob('cold', 'Cooling', Color(0xFF2F7DE1)),
    ],
    state: 'double _target = 21;',
    demo: (context, k) => Hold(
      19.0,
      (context, target, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: ThermostatDial(
          target: target,
          current: 19,
          onChanged: set,
          size: k.number('size'),
          warmColor: k.color('warm'),
          coldColor: k.color('cold'),
        ),
      ),
    ),
    code: (k) =>
        '''
ThermostatDial(
  target: _target,
  current: 19,
  onChanged: (t) => setState(() => _target = t),
  size: ${k.numCode('size')},
  warmColor: ${k.colorCode('warm')},
  coldColor: ${k.colorCode('cold')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.path(
        const Offset(170, 82),
        const [
          Offset(70, 20),
          Offset(116, 76),
          Offset(60, 16),
          Offset(-64, 24),
          Offset(-104, 92),
        ],
        ms: 620,
        settle: 200,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'pull-lamp',
    name: 'Pull-cord lamp',
    component: 'PullLamp',
    file: 'pull_lamp',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pull the cord until it clicks. The light warms up, the cord springs back and the whole lamp sways, light and all.',
    approach: 'Two pendulums: a heavy lamp and a light cord hanging from it. Your pull drags the lamp, and letting go releases the stretch. The light cone is painted in the lamp\'s own frame, so it swings with it. Simulation runs in fixed steps and sleeps when still.',
    apis: [
      'Ticker',
      'GestureDetector.onPan',
      'RadialGradient',
      'Canvas.rotate',
    ],
    performance: 'Two gradients and a few paths, in a layer of their own above your content.',
    accessibility: 'A switch for screen readers. A tap works too, so no pulling is required.',
    keywords: ['light', 'switch', 'toggle', 'dark mode', 'rope', 'physics'],
    hint: 'Pull the cord',
    fullBleed: true,
    knobs: const [
      RangeKnob('brightness', 'Brightness', 1, min: 0.2, max: 1, decimals: 2),
      RangeKnob('swing', 'Swing', 1, min: 0, max: 2.5, decimals: 1),
      ColorKnob('shade', 'Shade', Color(0xFF1F6B57)),
    ],
    state: 'bool _on = false;',
    demo: (context, k) => Hold(
      false,
      (context, on, set) => TweenAnimationBuilder<double>(
        tween: Tween(end: on ? 1 : 0),
        duration: Motion.duration(context, const Duration(milliseconds: 350)),
        builder: (context, t, child) => ColoredBox(
          color: Color.lerp(
            const Color(0xFF20242E),
            const Color(0xFF3B3A38),
            t,
          )!,
          child: child,
        ),
        child: PullLamp(
          on: on,
          onChanged: set,
          brightness: k.number('brightness'),
          swing: k.number('swing'),
          shadeColor: k.color('shade'),
          cordColor: const Color(0xFFA9B0BC),
        ),
      ),
    ),
    code: (k) =>
        '''
SizedBox(
  height: 400,
  child: PullLamp(
    on: _on,
    onChanged: (v) => setState(() => _on = v),
    brightness: ${k.numCode('brightness', 2)},
    swing: ${k.numCode('swing', 1)},
    shadeColor: ${k.colorCode('shade')},
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.path(
        const Offset(218, 234),
        const [Offset(14, 48)],
        ms: 420,
        settle: 140,
      );
      await s.wait(2300);
      await s.path(
        const Offset(218, 234),
        const [Offset(-26, 46)],
        ms: 420,
        settle: 140,
      );
      await s.wait(1900);
    },
  ),
  MotionEntry(
    id: 'window-blinds',
    name: 'Window blinds',
    component: 'WindowBlinds',
    file: 'window_blinds',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'Slats turn one after another to let the view in. Drag, and the rail gathers them up from the bottom.',
    approach: 'Every slat hangs at its own height until the rail reaches it, then rides along in the stack. Tilt is a list of values with a stagger, so the turn runs down the window. Slat height is the cosine of its angle, which is how it would really look from the front.',
    apis: ['ValuesBuilder', 'SpringBuilder', 'CustomPainter', 'LinearGradient'],
    performance:
        'The view sits in its own layer and is never repainted by the blinds.',
    accessibility: 'A slider reported as a percentage down.',
    keywords: ['shutter', 'curtain', 'shade', 'reveal', 'window', 'louver'],
    hint: 'Tilt, or drag the blinds up',
    knobs: const [
      RangeKnob('slats', 'Slats', 12, min: 6, max: 18),
      RangeKnob('stagger', 'Stagger', 0.35, min: 0, max: 0.8, decimals: 2),
      RangeKnob.ms('duration', 'Tilt', 900, min: 300, max: 2200),
    ],
    state: 'double _lowered = 1;',
    demo: (context, k) => Hold(
      (1.0, 0.0),
      (context, v, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                height: 256,
                child: WindowBlinds(
                  lowered: v.$1,
                  tilt: v.$2,
                  onLoweredChanged: (d) => set((d, v.$2)),
                  slats: k.number('slats').round(),
                  stagger: k.number('stagger'),
                  tiltDuration: k.ms('duration'),
                  child: const Scenery(1),
                ),
              ),
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('tilt'),
                onPressed: () => set((v.$1, v.$2 > 0.5 ? 0 : 1)),
                child: Text(v.$2 > 0.5 ? 'Close slats' : 'Open slats'),
              ),
              FilledButton.tonal(
                key: const ValueKey('raise'),
                onPressed: () => set((v.$1 > 0.5 ? 0 : 1, v.$2)),
                child: Text(v.$1 > 0.5 ? 'Raise' : 'Lower'),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
SizedBox(
  height: 256,
  child: WindowBlinds(
    lowered: _lowered,
    onLoweredChanged: (v) => setState(() => _lowered = v),
    tilt: 0.6,
    slats: ${k.numCode('slats')},
    stagger: ${k.numCode('stagger', 2)},
    tiltDuration: ${k.msCode('duration')},
    child: const ColoredBox(color: Colors.lightBlue),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('tilt');
      await s.wait(1500);
      await s.drag(const Offset(180, 260), const Offset(0, -180), ms: 900);
      await s.wait(700);
      await s.tap('raise');
      await s.wait(900);
      await s.tap('tilt');
      await s.wait(1200);
    },
  ),
];
