import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.wellness;

final List<MotionEntry> wellnessEntries = [
  MotionEntry(
    id: 'breathing-bloom',
    name: 'Breathing bloom',
    component: 'BreathingBloom',
    file: 'breathing_bloom',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Petals slide out from behind one another as you breathe in, wait with you, and fold away as you breathe out.',
    approach: 'One controller runs the length of a whole breath and the phase is read from its position, so sound, haptics and shape can never disagree. A sine ease follows how lungs actually fill. Stopping halfway closes the flower from where it is.',
    apis: ['AnimationController.repeat', 'CustomPainter', 'AnimatedSwitcher'],
    performance: 'About ten circles per frame in their own layer.',
    accessibility: 'Each phase is announced. Under reduced motion the flower stays still and the text asks you to breathe slowly.',
    keywords: ['meditation', 'calm', 'mindfulness', 'relax', 'sleep'],
    hint: 'Breathe along',
    loops: true,
    knobs: const [
      RangeKnob.ms('inhale', 'In', 2200, min: 1000, max: 6000),
      RangeKnob.ms('exhale', 'Out', 2600, min: 1000, max: 8000),
      RangeKnob('petals', 'Petals', 8, min: 4, max: 12),
    ],
    state: 'bool _running = true;',
    demo: (context, k) => Hold(
      true,
      (context, on, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BreathingBloom(
              running: on,
              size: 280,
              inhale: k.ms('inhale'),
              hold: const Duration(milliseconds: 700),
              exhale: k.ms('exhale'),
              rest: const Duration(milliseconds: 500),
              petals: k.number('petals').round(),
            ),
            const SizedBox(height: 16),
            FilledButton.tonal(
              onPressed: () => set(!on),
              child: Text(on ? 'Pause' : 'Begin'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _running = !_running),
  child: BreathingBloom(
    running: _running,
    inhale: ${k.msCode('inhale')},
    exhale: ${k.msCode('exhale')},
    petals: ${k.numCode('petals')},
    onPhase: (phase) => debugPrint(phase.name),
  ),
)''',
    script: (s) async {
      await s.wait(6000);
    },
  ),
  MotionEntry(
    id: 'water-fill',
    name: 'Water fill',
    component: 'WaterFill',
    file: 'water_fill',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Water pours in, splashes where it lands and sloshes against the sides until it settles.',
    approach: 'The surface is a row of forty columns solving the wave equation with walls that reflect. The stream pushes on the columns it hits. The average height is removed every step, so waves move water but never create any, and the level stays exact.',
    apis: [
      'Ticker',
      'CustomPainter',
      'Path.quadraticBezierTo',
      'LinearGradient',
    ],
    performance: 'Fixed 120 Hz steps over forty numbers. The ticker sleeps once the water is calm.',
    accessibility: 'Reports the level as a percentage. Reduced motion moves straight to the new level.',
    keywords: ['hydration', 'drink', 'glass', 'liquid', 'progress', 'physics'],
    hint: 'Add a glass',
    knobs: const [
      RangeKnob('splash', 'Splash', 1, min: 0, max: 2.5, decimals: 1),
      RangeKnob('damping', 'Damping', 1.5, min: 0.6, max: 5, decimals: 1),
      ColorKnob('color', 'Water', Color(0xFF35A7E0)),
    ],
    state: 'double _level = 0.25;',
    demo: (context, k) => Hold(
      1,
      (context, glasses, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            WaterFill(
              level: glasses / 5,
              splash: k.number('splash'),
              damping: k.number('damping'),
              color: k.color('color'),
            ),
            const SizedBox(height: 14),
            Text(
              '${glasses * 250} ml',
              style: const TextStyle(
                fontSize: 26,
                height: 1.1,
                letterSpacing: -0.6,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            Row(
              children: [
                IconButton.filledTonal(
                  tooltip: 'Remove a glass',
                  onPressed: glasses == 0 ? null : () => set(glasses - 1),
                  icon: const Icon(Icons.remove_rounded),
                ),
                const SizedBox(width: 12),
                IconButton.filled(
                  tooltip: 'Add a glass',
                  onPressed: glasses == 5 ? null : () => set(glasses + 1),
                  icon: const Icon(Icons.add_rounded),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _level = 0.75),
  child: WaterFill(
    level: _level,
    splash: ${k.numCode('splash', 1)},
    damping: ${k.numCode('damping', 1)},
    color: ${k.colorCode('color')},
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap(Icons.add_rounded);
      await s.wait(1500);
      await s.tap(Icons.add_rounded);
      await s.wait(500);
      await s.tap(Icons.add_rounded);
      await s.wait(2600);
      await s.tap(Icons.remove_rounded);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'pulse-trace',
    name: 'Pulse trace',
    component: 'PulseTrace',
    file: 'pulse_trace',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A pen sweeps across drawing one beat after another, wiping the old line just ahead of itself.',
    approach: 'The line is a ring buffer. Each tick fills the columns the pen has passed with the value at that exact moment, so changing the rate never bends what is already drawn. Older parts fade. It is an illustration of a rate you supply, and does not diagnose anything.',
    apis: ['Ticker', 'CustomPainter', 'Path'],
    performance: 'Fourteen short paths per frame, whatever the rate. Sleeps after one silent sweep.',
    accessibility: 'Reads the rate as text. Reduced motion shows a still line.',
    keywords: ['heart rate', 'bpm', 'fitness', 'health', 'monitor', 'workout'],
    hint: 'Change the effort',
    loops: true,
    knobs: const [
      RangeKnob(
        'stroke',
        'Line',
        3,
        min: 1.5,
        max: 6,
        decimals: 1,
        unit: ' px',
      ),
      RangeKnob.ms('window', 'Sweep', 2600, min: 1200, max: 6000),
      ColorKnob('color', 'Line colour', Color(0xFFE5484D)),
    ],
    state: 'double _rate = 72;',
    demo: (context, k) => Hold(
      72.0,
      (context, rate, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${rate.round()} bpm',
              style: const TextStyle(
                fontSize: 34,
                height: 1.2,
                letterSpacing: -1,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            PulseTrace(
              rate: rate,
              height: 120,
              strokeWidth: k.number('stroke'),
              window: k.ms('window'),
              color: k.color('color'),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              children: [
                for (final (name, r) in const [
                  ('Rest', 72.0),
                  ('Walk', 104.0),
                  ('Run', 156.0),
                ])
                  ChoiceChip(
                    label: Text(name),
                    showCheckmark: false,
                    selected: r == rate,
                    onSelected: (_) => set(r),
                  ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _rate = 140),
  child: PulseTrace(
    rate: _rate,
    strokeWidth: ${k.numCode('stroke', 1)},
    window: ${k.msCode('window')},
    color: ${k.colorCode('color')},
  ),
)''',
    script: (s) async {
      await s.wait(2200);
      await s.tap('Run');
      await s.wait(2800);
      await s.tap('Rest');
      await s.wait(1000);
    },
  ),
];
