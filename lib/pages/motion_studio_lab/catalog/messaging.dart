import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.messaging;

final List<MotionEntry> messagingEntries = [
  MotionEntry(
    id: 'typing-bubble',
    name: 'Typing bubble',
    component: 'TypingBubble',
    file: 'typing_bubble',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Three dots breathe while someone types, then the same bubble grows into what they wrote.',
    approach: 'Dots and message share one bubble, so nothing is removed and re-added to the list. Each dot rests for half the cycle, which gives the wave a rhythm instead of a constant wobble. When the text arrives, the size eases from the tail corner and the content cross-fades inside it.',
    apis: ['AnimatedSize', 'AnimatedSwitcher', 'CustomPainter', 'SpringCurve'],
    performance: 'The dots repaint on their own. The loop stops as soon as there is a message.',
    accessibility: 'Announces Typing while waiting. Reduced motion shows still dots and swaps at once.',
    keywords: ['chat', 'typing', 'indicator', 'message', 'bubble'],
    hint: 'Let the message arrive',
    loops: true,
    knobs: const [
      RangeKnob.ms('period', 'Wave', 1200, min: 600, max: 2600),
      RangeKnob('dot', 'Dot size', 8, min: 5, max: 14, unit: ' px'),
      RangeKnob.ms('duration', 'Growth', 420, min: 150, max: 1200),
    ],
    state: 'String? _text;',
    demo: (context, k) => Hold(
      false,
      (context, arrived, set) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              const ClipOval(
                child: SizedBox.square(dimension: 40, child: Portrait(3)),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: TypingBubble(
                  period: k.ms('period'),
                  dotSize: k.number('dot'),
                  duration: k.ms('duration'),
                  message: arrived
                      ? const Text(
                          'Ferry leaves at ten. I saved you the seat by the window.',
                          style: TextStyle(fontSize: 16, height: 1.35),
                        )
                      : null,
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
          Align(
            child: FilledButton(
              key: const ValueKey('arrive'),
              onPressed: () => set(!arrived),
              child: Text(arrived ? 'Type again' : 'Receive message'),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _text = 'Ferry leaves at ten.'),
  child: TypingBubble(
    message: _text == null ? null : Text(_text!),
    period: ${k.msCode('period')},
    dotSize: ${k.numCode('dot')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(2300);
      await s.tap('arrive');
      await s.wait(1600);
      await s.tap('arrive');
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'voice-recorder',
    name: 'Voice recorder',
    component: 'VoiceRecorder',
    file: 'voice_recorder',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Hold to record with a live waveform. Slide left to throw it away, or up to lock and talk hands-free.',
    approach: 'A long-press recogniser with a short delay owns the gesture, so it wins inside scrolling chats. One ticker samples the level you provide, smooths it, and slides the waveform continuously between samples. The button follows whichever axis the finger commits to and swells with the voice.',
    apis: [
      'RawGestureDetector',
      'LongPressGestureRecognizer',
      'Ticker',
      'SpringOffsetBuilder',
    ],
    performance: 'Only the waveform, clock and button listen to the ticker. It runs while recording and at no other time.',
    accessibility: 'With a screen reader a tap records hands-free and a second tap sends, so no holding or sliding is needed.',
    keywords: ['audio', 'microphone', 'voice note', 'chat', 'waveform'],
    hint: 'Hold the microphone, slide left or up',
    knobs: const [
      RangeKnob(
        'cancel',
        'Cancel distance',
        110,
        min: 60,
        max: 180,
        unit: ' px',
      ),
      RangeKnob('lock', 'Lock distance', 76, min: 40, max: 120, unit: ' px'),
      RangeKnob('height', 'Height', 56, min: 48, max: 68, unit: ' px'),
    ],
    state: 'Duration? _sent;',
    demo: (context, k) => Hold('Hold to talk', (context, note, set) {
      var i = 0;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            note,
            style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 110),
          VoiceRecorder(
            height: k.number('height'),
            cancelDistance: k.number('cancel'),
            lockDistance: k.number('lock'),
            onSend: (d) =>
                set('Sent ${(d.inMilliseconds / 1000).toStringAsFixed(1)} s'),
            onCancel: () => set('Thrown away'),
            level: () {
              i++;
              return (0.5 +
                      0.34 * math.sin(i * 0.23) +
                      0.3 * math.sin(i * 0.071 + 1))
                  .abs();
            },
            child: Padding(
              padding: const EdgeInsets.only(left: 20),
              child: Text(
                'Message',
                style: TextStyle(
                  fontSize: 16,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          ),
        ],
      );
    }),
    code: (k) =>
        '''
VoiceRecorder(
  height: ${k.numCode('height')},
  cancelDistance: ${k.numCode('cancel')},
  lockDistance: ${k.numCode('lock')},
  level: () => 0.6, // from your recorder, 0 to 1
  onStart: () => debugPrint('Start recording'),
  onSend: (length) => setState(() => _sent = length),
  onCancel: () => setState(() => _sent = null),
  child: Padding(
    padding: const EdgeInsets.only(left: 20),
    child: Text(_sent == null ? 'Message' : 'Sent \${_sent!.inSeconds} s'),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.hold(Icons.mic_rounded, 1900);
      await s.wait(700);
      await s.path(Icons.mic_rounded, const [
        Offset.zero,
        Offset(0, -90),
      ], ms: 700);
      await s.wait(1100);
      await s.tap(Icons.arrow_upward_rounded);
      await s.wait(700);
      await s.path(Icons.mic_rounded, const [
        Offset.zero,
        Offset(-124, 0),
      ], ms: 800);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'reaction-picker',
    name: 'Reaction picker',
    component: 'ReactionPicker',
    file: 'reaction_picker',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Hold a message and a bar of faces springs open. Slide across to choose, let go, and it lands on the bubble.',
    approach: 'The bar lives in an OverlayPortal tied to the message, so no list or clip can cut it off. The hold that opened it keeps tracking the finger, and the face beneath rises clear of it. Lifting without choosing leaves the bar open for a tap.',
    apis: [
      'OverlayPortal',
      'CompositedTransformFollower',
      'GestureDetector.onLongPressMoveUpdate',
      'SpringBuilder',
    ],
    performance: 'The overlay exists only while the bar is visible. Faces are transformed, not laid out again.',
    accessibility: 'Each reaction is a custom action on the message itself, so the overlay is never required.',
    keywords: ['emoji', 'like', 'react', 'chat', 'social', 'long press'],
    hint: 'Hold the message and slide',
    knobs: const [
      RangeKnob('size', 'Face size', 44, min: 44, max: 50, unit: ' px'),
      RangeKnob('zoom', 'Magnify', 0.5, min: 0, max: 1, decimals: 2),
      RangeKnob.ms('duration', 'Opening', 520, min: 200, max: 1400),
    ],
    state: 'int? _reaction;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, picked, set) => Align(
        alignment: const Alignment(-1, 0.3),
        child: ReactionPicker(
          selected: picked,
          onSelected: set,
          itemSize: k.number('size'),
          magnification: k.number('zoom'),
          duration: k.ms('duration'),
          labels: const ['Love', 'Laugh', 'Wow', 'Sad', 'Cross'],
          reactions: const [
            Face(FaceKind.love),
            Face(FaceKind.laugh),
            Face(FaceKind.wow),
            Face(FaceKind.sad),
            Face(FaceKind.cross),
          ],
          child: const TypingBubble(
            message: Text(
              'We got the keys! Come and see it tonight.',
              style: TextStyle(fontSize: 17, height: 1.35),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
ReactionPicker(
  selected: _reaction,
  onSelected: (i) => setState(() => _reaction = i),
  itemSize: ${k.numCode('size')},
  magnification: ${k.numCode('zoom', 2)},
  duration: ${k.msCode('duration')},
  labels: const ['Love', 'Like', 'Laugh'],
  reactions: const [
    Icon(Icons.favorite, color: Colors.red),
    Icon(Icons.thumb_up, color: Colors.blue),
    Icon(Icons.sentiment_very_satisfied, color: Colors.amber),
  ],
  child: const Card(child: Text('We got the keys!')),
)''',
    script: (s) async {
      await s.wait(500);
      await s.path(
        'We got the keys! Come and see it tonight.',
        const [
          Offset.zero,
          Offset(-90, -46),
          Offset(-4, -50),
          Offset(-48, -50),
        ],
        ms: 620,
        settle: 260,
      );
      await s.wait(1400);
      await s.path(
        'We got the keys! Come and see it tonight.',
        const [Offset.zero, Offset(-92, -48)],
        ms: 640,
        settle: 240,
      );
      await s.wait(1400);
    },
  ),
  MotionEntry(
    id: 'delivery-ticks',
    name: 'Delivery ticks',
    component: 'DeliveryTicks',
    file: 'delivery_ticks',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A clock closes into a tick, a second tick is drawn beside it, and colour passes from one to the other when the message is read.',
    approach: 'Status is a single number from 0 to 3, and every stroke is a slice of it. If a message jumps from sending to read, the number runs through all the steps, so nothing is skipped. Failure is a separate value that can interrupt at any point.',
    apis: ['PathMetric.extractPath', 'TweenAnimationBuilder', 'CustomPainter'],
    performance:
        'Small enough for every row of a chat. It ticks only while sending.',
    accessibility: 'Announces the status by name. Failure has its own symbol.',
    keywords: ['read receipt', 'sent', 'delivered', 'seen', 'chat', 'status'],
    hint: 'Step through the states',
    knobs: const [
      RangeKnob('size', 'Size', 84, min: 16, max: 120, unit: ' px'),
      RangeKnob.ms('duration', 'Step', 380, min: 150, max: 1200),
      ColorKnob('read', 'Read colour', Color(0xFF3D55E8)),
    ],
    state: 'DeliveryStatus _status = DeliveryStatus.sending;',
    demo: (context, k) => Hold(
      DeliveryStatus.sent,
      (context, status, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 124,
            child: Center(
              child: DeliveryTicks(
                status: status,
                size: k.number('size'),
                duration: k.ms('duration'),
                readColor: k.color('read'),
              ),
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 4,
            children: [
              for (final s in DeliveryStatus.values)
                ChoiceChip(
                  label: Text(s.name),
                  showCheckmark: false,
                  selected: s == status,
                  onSelected: (_) => set(s),
                ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _status = DeliveryStatus.read),
  child: DeliveryTicks(
    status: _status,
    size: ${k.numCode('size')},
    duration: ${k.msCode('duration')},
    readColor: ${k.colorCode('read')},
  ),
)''',
    script: (s) async {
      await s.wait(200);
      await s.tap('sending');
      await s.wait(1300);
      await s.tap('sent');
      await s.wait(700);
      await s.tap('delivered');
      await s.wait(700);
      await s.tap('read');
      await s.wait(900);
      await s.tap('failed');
      await s.wait(900);
      await s.tap('sent');
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'story-player',
    name: 'Story player',
    component: 'StoryPlayer',
    file: 'story_player',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Stories advance on their own. Tap either side to move, or hold to pause and clear the interface.',
    approach: 'One controller is the clock for the current story and its completion moves to the next. Holding stops the controller where it is, so no timer can drift out of step with the bar. The incoming story settles from slightly larger while it fades in.',
    apis: [
      'AnimationController',
      'AnimatedSwitcher',
      'GestureDetector',
      'CustomPainter',
    ],
    performance: 'The bars repaint in their own layer. Stories are built only when shown.',
    accessibility: 'Behaves as an adjustable control: swipe up or down to change story. Under reduced motion nothing advances until asked.',
    keywords: ['stories', 'status', 'social', 'progress', 'reel'],
    hint: 'Tap a side, or hold',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('time', 'Story length', 2000, min: 1000, max: 8000),
      RangeKnob('bar', 'Bar', 3.5, min: 2, max: 8, unit: ' px', decimals: 1),
    ],
    state: 'int _story = 0;',
    demo: (context, k) => StoryPlayer(
      count: 4,
      storyDuration: k.ms('time'),
      barHeight: k.number('bar'),
      header: const Row(
        children: [
          ClipOval(child: SizedBox.square(dimension: 36, child: Portrait(1))),
          SizedBox(width: 10),
          Text(
            'Lena',
            style: TextStyle(
              color: Colors.white,
              fontSize: 16,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
      builder: (context, i) => Scenery(
        const [2, 0, 3, 1][i],
        child: Align(
          alignment: const Alignment(-0.85, 0.85),
          child: Text(
            const ['Day one', 'The dunes', 'Blossom', 'Home again'][i],
            style: const TextStyle(
              color: Colors.white,
              fontSize: 34,
              height: 1,
              letterSpacing: -1.2,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
StoryPlayer(
  count: 3,
  storyDuration: ${k.msCode('time')},
  barHeight: ${k.numCode('bar', 1)},
  onChanged: (i) => setState(() => _story = i),
  onFinished: () => debugPrint('Close after story \$_story'),
  builder: (context, i) => ColoredBox(color: Colors.primaries[i]),
)''',
    script: (s) async {
      await s.wait(2300);
      await s.hold(const Offset(180, 230), 1200);
      await s.wait(900);
      await s.tap(const Offset(300, 260));
      await s.wait(800);
      await s.tap(const Offset(60, 260));
      await s.wait(900);
    },
  ),
];
