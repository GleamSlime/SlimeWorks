import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.media;

final List<MotionEntry> mediaEntries = [
  MotionEntry(
    id: 'spectrum-bars',
    name: 'Spectrum bars',
    component: 'SpectrumBars',
    file: 'spectrum_bars',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Bars leap with the sound and fall away slowly, leaving caps that hang for a moment before gravity takes them.',
    approach: 'Bars follow your levels with a fast attack and a slow release, the way a real meter behaves. Caps start from rest at each peak and accelerate downward. A ticker runs only while something is still moving, so silence costs nothing.',
    apis: ['Ticker', 'CustomPainter', 'LinearGradient.createShader'],
    performance: 'All bars are one path and all caps another: two draw calls whatever the count.',
    accessibility: 'Decorative, so hidden from screen readers. Reduced motion shows levels without the falling caps.',
    keywords: ['equalizer', 'audio', 'visualizer', 'music', 'fft'],
    hint: 'Play and stop',
    knobs: const [
      RangeKnob('release', 'Release', 0.22, min: 0.05, max: 0.8, decimals: 2),
      RangeKnob('gravity', 'Cap gravity', 1.6, min: 0.3, max: 5, decimals: 1),
      RangeKnob('gap', 'Gap', 5, min: 1, max: 10, unit: ' px'),
    ],
    state: 'List<double> _levels = List.filled(20, 0.4);',
    demo: (context, k) => Hold(
      false,
      (context, on, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Clocked(
            running: on,
            builder: (context, t) => SpectrumBars(
              height: 190,
              gap: k.number('gap'),
              release: k.number('release'),
              capGravity: k.number('gravity'),
              levels: [for (var i = 0; i < 20; i++) on ? _level(i, t) : 0],
            ),
          ),
          const SizedBox(height: 32),
          IconButton.filled(
            tooltip: on ? 'Stop' : 'Play',
            iconSize: 32,
            onPressed: () => set(!on),
            icon: Icon(on ? Icons.stop_rounded : Icons.play_arrow_rounded),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _levels = List.filled(20, 0.9)),
  child: SpectrumBars(
    levels: _levels, // from your audio engine
    height: 190,
    gap: ${k.numCode('gap')},
    release: ${k.numCode('release', 2)},
    capGravity: ${k.numCode('gravity', 1)},
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap(Icons.play_arrow_rounded);
      await s.wait(3600);
      await s.tap(Icons.stop_rounded);
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'waveform-scrubber',
    name: 'Waveform scrubber',
    component: 'WaveformScrubber',
    file: 'waveform_scrubber',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Drag through a recording and the bars swell around your finger, so you can aim at a single beat.',
    approach: 'Samples are reduced to one bar per few pixels by taking the loudest in each span. A spring raises a bell-shaped swell around the touch and lowers it on release. The played part is the same path clipped at the exact position, so progress moves smoothly through a bar.',
    apis: ['CustomPainter', 'SpringBuilder', 'Canvas.clipRect'],
    performance: 'One path, painted twice. Repaints only when position or touch changes.',
    accessibility:
        'A slider with five percent steps for screen readers and switches.',
    keywords: ['audio', 'podcast', 'voice note', 'seek', 'player', 'slider'],
    hint: 'Drag across the waveform',
    knobs: const [
      RangeKnob('swell', 'Swell', 0.7, min: 0, max: 1.4, decimals: 2),
      RangeKnob('reach', 'Reach', 34, min: 10, max: 90, unit: ' px'),
      RangeKnob('bar', 'Bar', 4, min: 2, max: 8, unit: ' px'),
    ],
    state: 'double _position = 0.2;',
    demo: (context, k) => Hold(
      0.22,
      (context, at, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Harbour at night',
              style: TextStyle(fontSize: 20, fontWeight: FontWeight.w700),
            ),
            const Text('Field recording'),
            const SizedBox(height: 18),
            WaveformScrubber(
              samples: _recording,
              position: at,
              onSeek: set,
              height: 110,
              swell: k.number('swell'),
              reach: k.number('reach'),
              barWidth: k.number('bar'),
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [Text(_time(at * 214)), const Text('3:34')],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
WaveformScrubber(
  samples: const [0.2, 0.5, 0.9, 0.4, 0.7, 0.3, 0.8, 0.6],
  position: _position,
  onSeek: (p) => setState(() => _position = p),
  height: 110,
  swell: ${k.numCode('swell', 2)},
  reach: ${k.numCode('reach')},
  barWidth: ${k.numCode('bar')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.path(
        WaveformScrubber,
        const [Offset(190, 0), Offset(60, 0), Offset(130, 0)],
        ms: 1000,
        at: const Alignment(-0.6, 0),
        settle: 300,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'vinyl-player',
    name: 'Vinyl player',
    component: 'VinylPlayer',
    file: 'vinyl_player',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The record slides out of its sleeve, spins up to speed, and the arm swings over to lower the needle.',
    approach: 'A controller stages the sleeve and arm; a separate motor turns the disc with its own inertia, so stopping lets it run down instead of freezing. Only the label rotates. The reflections on the vinyl stay where the light is, which is what makes it look like a disc and not a spinning picture.',
    apis: ['Ticker', 'SweepGradient', 'AnimationController', 'CustomPainter'],
    performance: 'The disc is painted once. Each frame rotates one small label inside a RepaintBoundary.',
    accessibility: 'One button that reports Playing or Paused. Reduced motion slides instantly and does not spin.',
    keywords: ['music', 'album', 'record', 'turntable', 'cover', 'now playing'],
    hint: 'Tap the sleeve',
    knobs: const [
      RangeKnob(
        'speed',
        'Turns per minute',
        33.3,
        min: 10,
        max: 78,
        decimals: 1,
      ),
      RangeKnob('slide', 'Slide', 0.52, min: 0.3, max: 0.7, decimals: 2),
      SwitchKnob('arm', 'Tone arm', initial: true),
    ],
    state: 'bool _playing = false;',
    demo: (context, k) => Hold(
      false,
      (context, on, set) => VinylPlayer(
        playing: on,
        onTap: () => set(!on),
        speed: k.number('speed'),
        slide: k.number('slide'),
        showArm: k.flag('arm'),
        size: 196,
        cover: const Scenery(2),
      ),
    ),
    code: (k) =>
        '''
VinylPlayer(
  playing: _playing,
  onTap: () => setState(() => _playing = !_playing),
  speed: ${k.numCode('speed', 1)},
  slide: ${k.numCode('slide', 2)},
  showArm: ${k.flag('arm')},
  size: 196,
  cover: const ColoredBox(color: Colors.deepOrange),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(const Offset(150, 210));
      await s.wait(3600);
      await s.tap(const Offset(100, 210));
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'lyric-line',
    name: 'Lyric line',
    component: 'LyricLine',
    file: 'lyric_line',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Words fill from left to right exactly as long as they are sung, rising slightly on their turn.',
    approach: 'You pass the player position. A linear tween as long as your update interval glides to it, which removes the steps without falling behind. Each word works out its own fill and lift from its start and end times.',
    apis: ['TweenAnimationBuilder', 'ClipRect', 'Wrap'],
    performance: 'Text is laid out once per word; the fill only moves a clip.',
    accessibility: 'Read as one line. Works for captions as well as lyrics. Reduced motion fills word by word without gliding.',
    keywords: ['karaoke', 'caption', 'subtitle', 'song', 'text'],
    hint: 'Play the line',
    knobs: const [
      RangeKnob('lift', 'Lift', 5, min: 0, max: 14, unit: ' px'),
      RangeKnob('size', 'Text', 38, min: 20, max: 46, unit: ' px'),
      ColorKnob('color', 'Sung', Color(0xFFFFB35C)),
    ],
    state: 'Duration _position = Duration.zero;',
    demo: (context, k) => Hold(
      false,
      (context, on, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Clocked(
            running: on,
            builder: (context, t) {
              if (on && t > 5.6) {
                WidgetsBinding.instance.addPostFrameCallback((_) => set(false));
              }
              return LyricLine(
                words: _lyric,
                // Rounded to a quarter second, as a player would report it.
                position: Duration(milliseconds: on ? (t * 4).ceil() * 250 : 0),
                style: TextStyle(fontSize: k.number('size')),
                activeColor: k.color('color'),
                lift: k.number('lift'),
              );
            },
          ),
          const SizedBox(height: 28),
          FilledButton(
            key: const ValueKey('sing'),
            onPressed: () => set(!on),
            child: Text(on ? 'Stop' : 'Play'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _position += const Duration(milliseconds: 250)),
  child: LyricLine(
    position: _position,
    lift: ${k.numCode('lift')},
    style: const TextStyle(fontSize: ${k.numCode('size')}),
    activeColor: ${k.colorCode('color')},
    words: const [
      LyricWord('Leave', Duration.zero, Duration(milliseconds: 500)),
      LyricWord('the', Duration(milliseconds: 500), Duration(milliseconds: 700)),
      LyricWord('lights', Duration(milliseconds: 700), Duration(milliseconds: 1600)),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('sing');
      await s.wait(6600);
    },
  ),
];

double _level(int i, double t) {
  // A beat in the low bars, chatter in the high ones.
  final beat = math.pow(1 - (t * 2.1) % 1, 3).toDouble();
  final low = math.exp(-i / 5) * beat;
  final wobble =
      0.5 +
      0.5 * math.sin(t * (5 + i * 0.7) + i * 1.9) * math.sin(t * 3.1 + i * 0.8);
  return (0.14 +
          0.72 * low +
          0.6 * wobble * (0.35 + 0.65 * math.exp(-math.pow((i - 9) / 7, 2))))
      .clamp(0.0, 1.0);
}

final _recording = [
  for (var i = 0; i < 180; i++)
    (0.12 +
            0.8 *
                math.pow(math.sin(i * 0.055).abs(), 1.4) *
                (0.45 + 0.55 * math.sin(i * 1.7).abs()))
        .toDouble(),
];

String _time(double seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).floor().toString().padLeft(2, '0')}';

const _lyric = [
  LyricWord('Leave', Duration(milliseconds: 200), Duration(milliseconds: 700)),
  LyricWord('the', Duration(milliseconds: 700), Duration(milliseconds: 950)),
  LyricWord(
    'lights',
    Duration(milliseconds: 950),
    Duration(milliseconds: 1700),
  ),
  LyricWord('on', Duration(milliseconds: 1700), Duration(milliseconds: 2300)),
  LyricWord('the', Duration(milliseconds: 2500), Duration(milliseconds: 2750)),
  LyricWord(
    'water',
    Duration(milliseconds: 2750),
    Duration(milliseconds: 3600),
  ),
  LyricWord(
    "we're",
    Duration(milliseconds: 3700),
    Duration(milliseconds: 4000),
  ),
  LyricWord(
    'sailing',
    Duration(milliseconds: 4000),
    Duration(milliseconds: 4800),
  ),
  LyricWord('home', Duration(milliseconds: 4800), Duration(milliseconds: 5500)),
];
