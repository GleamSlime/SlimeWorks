import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.security;

final List<MotionEntry> securityEntries = [
  MotionEntry(
    id: 'fingerprint-scan',
    name: 'Fingerprint scan',
    component: 'FingerprintScan',
    file: 'fingerprint_scan',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Ridges fill outwards while the sensor reads. They draw together into a tick, or shake and stay put.',
    approach: 'It never decides anything. You set the phase from a real check, and scanning loops until you do. Each ridge is a path trimmed from its middle, which lets the same shapes fill, hold a moving highlight and withdraw to make room for the result.',
    apis: [
      'PathMetric.extractPath',
      'CustomPainter',
      'Interval',
      'Canvas.clipRect',
    ],
    performance: 'Five short paths. It ticks only while reading or resolving.',
    accessibility: 'A live region announces each phase, including rejection. Results differ in shape as well as colour.',
    keywords: ['biometric', 'touch id', 'unlock', 'authentication', 'sensor'],
    hint: 'Start reading, then answer',
    knobs: const [
      RangeKnob('stroke', 'Ridges', 6, min: 3, max: 9, unit: ' px'),
      RangeKnob.ms('period', 'Pass', 1700, min: 800, max: 3500),
      RangeKnob.ms('resolve', 'Ending', 850, min: 400, max: 2000),
    ],
    state: 'ScanPhase _phase = ScanPhase.idle;',
    demo: (context, k) => Hold(
      ScanPhase.idle,
      (context, phase, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FingerprintScan(
              phase: phase,
              strokeWidth: k.number('stroke'),
              period: k.ms('period'),
              resolveDuration: k.ms('resolve'),
            ),
            const SizedBox(height: 22),
            Text(
              switch (phase) {
                ScanPhase.idle => 'Touch the sensor',
                ScanPhase.scanning => 'Reading',
                ScanPhase.accepted => 'Accepted',
                ScanPhase.rejected => 'Not recognised',
              },
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 6,
              children: [
                FilledButton(
                  onPressed: () => set(ScanPhase.scanning),
                  child: const Text('Scan'),
                ),
                TextButton(
                  onPressed: () => set(ScanPhase.accepted),
                  child: const Text('Accept'),
                ),
                TextButton(
                  onPressed: () => set(ScanPhase.rejected),
                  child: const Text('Reject'),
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
  onTap: () async {
    setState(() => _phase = ScanPhase.scanning);
    final ok = await Future.value(true); // your real check
    setState(() => _phase = ok ? ScanPhase.accepted : ScanPhase.rejected);
  },
  child: FingerprintScan(
    phase: _phase,
    strokeWidth: ${k.numCode('stroke')},
    period: ${k.msCode('period')},
    resolveDuration: ${k.msCode('resolve')},
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Scan');
      await s.wait(2000);
      await s.tap('Reject');
      await s.wait(1200);
      await s.tap('Scan');
      await s.wait(1300);
      await s.tap('Accept');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'face-scan-ring',
    name: 'Face scan ring',
    component: 'FaceScanRing',
    file: 'face_scan_ring',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Marks around a face light up in each direction you look. When the scan is confirmed they join into one ring.',
    approach: 'You pass which directions are captured. Each mark reads the direction it points in and springs to its new length. Closing is a separate step you trigger, so a full ring of marks is never mistaken for a confirmed scan.',
    apis: ['ValuesBuilder', 'SpringCurve', 'CustomPainter', 'ClipOval'],
    performance: 'The camera preview is not rebuilt; only the ring repaints.',
    accessibility:
        'Reports captured directions out of the total, then Complete.',
    keywords: ['face id', 'biometric', 'camera', 'enroll', 'kyc', 'selfie'],
    hint: 'Look around',
    knobs: const [
      RangeKnob('ticks', 'Marks', 72, min: 32, max: 110),
      RangeKnob.ms('duration', 'Closing', 900, min: 400, max: 2200),
      ColorKnob('color', 'Captured', Color(0xFF16875A)),
    ],
    state: 'bool _complete = false;',
    demo: (context, k) => Hold(0, (context, step, set) {
      // The order a head tends to go round in.
      const order = [1, 2, 0, 3, 4, 7, 5, 6];
      return FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FaceScanRing(
              captured: [for (var i = 0; i < 8; i++) order.indexOf(i) < step],
              complete: step > 8,
              ticks: k.number('ticks').round(),
              duration: k.ms('duration'),
              color: k.color('color'),
              child: SpringOffsetBuilder(
                value: step == 0 || step > 7
                    ? Offset.zero
                    : Offset.fromDirection(order[step - 1] * 0.785 - 1.57, 13),
                child: const Portrait(2),
                builder: (context, o, child) => Transform.translate(
                  offset: o,
                  child: Transform.scale(scale: 1.16, child: child),
                ),
              ),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey('look'),
              onPressed: () => set(step > 8 ? 0 : (step == 8 ? 9 : step + 1)),
              child: Text(
                step > 8 ? 'Scan again' : (step == 8 ? 'Confirm' : 'Look on'),
              ),
            ),
          ],
        ),
      );
    }),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _complete = true),
  child: FaceScanRing(
    captured: const [true, true, true, false, false, false, false, false],
    complete: _complete, // from your recognition code
    ticks: ${k.numCode('ticks')},
    duration: ${k.msCode('duration')},
    color: ${k.colorCode('color')},
    child: const ColoredBox(color: Colors.black26), // camera preview
  ),
)''',
    script: (s) async {
      await s.wait(300);
      for (var i = 0; i < 8; i++) {
        await s.tap('look');
        await s.wait(230);
      }
      await s.wait(300);
      await s.tap('look');
      await s.wait(1900);
      await s.tap('look');
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'padlock-morph',
    name: 'Padlock',
    component: 'PadlockMorph',
    file: 'padlock_morph',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The key turns, the shackle jumps free and swings aside. Locking snaps it back with a knock.',
    approach: 'Opening and closing share a timeline but not a feeling: opening is a loose spring, closing accelerates and hits. A refused attempt rattles the whole lock and never opens it, even for a frame.',
    apis: ['AnimationController', 'SpringCurve', 'CustomPainter', 'Path.arcTo'],
    performance: 'One vector drawing, still when idle.',
    accessibility: 'Announces Locked or Unlocked. The open shackle shows the state without relying on colour.',
    keywords: ['lock', 'unlock', 'secure', 'vault', 'privacy', 'key'],
    hint: 'Try it with and without the key',
    knobs: const [
      RangeKnob('size', 'Size', 170, min: 60, max: 220, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 620, min: 300, max: 1600),
      ColorKnob('open', 'Unlocked', Color(0xFF16875A)),
    ],
    state: 'bool _locked = true;',
    demo: (context, k) => Hold(
      (true, 0),
      (context, v, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 226,
            child: Center(
              child: PadlockMorph(
                locked: v.$1,
                refusals: v.$2,
                size: k.number('size'),
                duration: k.ms('duration'),
                unlockedColor: k.color('open'),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 6,
            alignment: WrapAlignment.center,
            children: [
              FilledButton(
                key: const ValueKey('key'),
                onPressed: () => set((!v.$1, v.$2)),
                child: Text(v.$1 ? 'Right key' : 'Lock'),
              ),
              TextButton(
                onPressed: v.$1 ? () => set((v.$1, v.$2 + 1)) : null,
                child: const Text('Wrong key'),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
PadlockMorph(
  locked: _locked,
  onTap: () => setState(() => _locked = !_locked),
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  unlockedColor: ${k.colorCode('open')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Wrong key');
      await s.wait(900);
      await s.tap('key');
      await s.wait(1300);
      await s.tap('key');
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'spoiler-veil',
    name: 'Spoiler veil',
    component: 'SpoilerVeil',
    file: 'spoiler_veil',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Private text hides under drifting dust. Touch it and the dust is blown away from your finger.',
    approach: 'Specks have no stored state: position and brightness are computed from the clock and a number. A front spreads from the touch, pushing specks ahead of it, and the content is clipped just behind it. Before that, the content is not painted at all, so no letter shapes leak through.',
    apis: ['Canvas.drawRawPoints', 'CustomClipper', 'Ticker', 'Float32List'],
    performance: 'Three draw calls per veil. The ticker stops when revealed. Limit how many are visible at once.',
    accessibility: 'Hidden content is hidden from screen readers too, with a label that says how to show it.',
    keywords: ['blur', 'redact', 'privacy', 'hide', 'sensitive', 'telegram'],
    hint: 'Tap the hidden part',
    loops: true,
    knobs: const [
      RangeKnob('density', 'Density', 0.09, min: 0.03, max: 0.18, decimals: 2),
      RangeKnob('dot', 'Speck', 1.7, min: 1, max: 3, decimals: 1, unit: ' px'),
      RangeKnob.ms('duration', 'Clearing', 900, min: 300, max: 2200),
    ],
    state: 'bool _shown = false;',
    demo: (context, k) => Hold(
      false,
      (context, shown, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Door code',
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 10),
            SpoilerVeil(
              revealed: shown,
              onChanged: set,
              density: k.number('density'),
              dotSize: k.number('dot'),
              duration: k.ms('duration'),
              child: const Padding(
                padding: EdgeInsets.symmetric(vertical: 8, horizontal: 4),
                child: Text(
                  '4718, then turn the handle up. The light in the hall is on the left.',
                  style: TextStyle(fontSize: 20, height: 1.4),
                ),
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
SpoilerVeil(
  revealed: _shown,
  onChanged: (v) => setState(() => _shown = v),
  density: ${k.numCode('density', 2)},
  dotSize: ${k.numCode('dot', 1)},
  duration: ${k.msCode('duration')},
  child: const Text('4718, then turn the handle up.'),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.tap(const Offset(110, 215));
      await s.wait(1900);
      await s.tap(const Offset(260, 215));
      await s.wait(1600);
    },
  ),
];
