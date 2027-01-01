import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.assistant;

final List<MotionEntry> assistantEntries = [
  MotionEntry(
    id: 'voice-orb',
    name: 'Voice orb',
    component: 'VoiceOrb',
    file: 'voice_orb',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'One soft body, four moods. It draws in while listening, turns over while thinking and pushes out while speaking.',
    approach: 'Each state has a weight and all four ease towards the current one, so there is no moment of switching. Direction carries the meaning: rings travel inwards when you speak and outwards when it does. The outline is a smooth curve through ten moving points.',
    apis: ['Ticker', 'Path.cubicTo', 'RadialGradient', 'Canvas.clipPath'],
    performance:
        'Four gradients and one path per frame. No blur and no shader files.',
    accessibility: 'Announces each state in words. Reduced motion shows a still orb, so pair it with a visible label.',
    keywords: ['ai', 'voice', 'siri', 'assistant', 'chatbot', 'audio', 'blob'],
    hint: 'Move through the conversation',
    loops: true,
    knobs: const [
      RangeKnob('size', 'Size', 240, min: 120, max: 280, unit: ' px'),
      RangeKnob('sensitivity', 'Sensitivity', 1, min: 0.2, max: 2, decimals: 1),
      ColorKnob('core', 'Core', Color(0xFF7C5CFF)),
    ],
    state: 'OrbState _orb = OrbState.idle;',
    demo: (context, k) => Hold(
      OrbState.idle,
      (context, state, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            VoiceOrb(
              state: state,
              size: k.number('size'),
              sensitivity: k.number('sensitivity'),
              colors: [
                const Color(0xFFFF7A59),
                const Color(0xFFFFC46B),
                k.color('core'),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                for (final s in OrbState.values)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 3),
                    child: ChoiceChip(
                      label: Text(
                        const ['Idle', 'Listen', 'Think', 'Speak'][s.index],
                      ),
                      showCheckmark: false,
                      selected: s == state,
                      onSelected: (_) => set(s),
                    ),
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
  onTap: () => setState(() => _orb = OrbState.listening),
  child: VoiceOrb(
    state: _orb,
    level: () => 0.6, // from your microphone or player
    size: ${k.numCode('size')},
    sensitivity: ${k.numCode('sensitivity', 1)},
    colors: const [
      Color(0xFFFF7A59),
      Color(0xFFFFC46B),
      ${k.colorCode('core').replaceFirst('const ', '')},
    ],
  ),
)''',
    script: (s) async {
      await s.wait(900);
      await s.tap('Listen');
      await s.wait(2000);
      await s.tap('Think');
      await s.wait(1900);
      await s.tap('Speak');
      await s.wait(2100);
    },
  ),
  MotionEntry(
    id: 'streaming-text',
    name: 'Streaming text',
    component: 'StreamingText',
    file: 'streaming_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Chunks land in bursts, yet words come into view one by one at an even pace.',
    approach: 'Arriving words join a queue. A ticker lets them in at a steady rate that rises when the queue is long, so display never falls far behind. Words that have settled are merged into one span, which keeps long answers cheap.',
    apis: ['Ticker', 'Text.rich', 'WidgetSpan', 'RegExp'],
    performance: 'Rebuilds one Text per frame while words arrive. Split very long answers into paragraphs.',
    accessibility: 'The full text is exposed at once and announced when complete, not word by word.',
    keywords: ['ai', 'chatgpt', 'llm', 'token', 'typing', 'chat', 'markdown'],
    hint: 'Ask again',
    knobs: const [
      RangeKnob('pace', 'Words per second', 16, min: 4, max: 40),
      RangeKnob.ms('fade', 'Fade', 420, min: 80, max: 1200),
      RangeKnob('size', 'Text', 19, min: 14, max: 21, unit: ' px'),
    ],
    state: 'String _answer = \'The tide turns\';',
    demo: (context, k) => _Stream(
      builder: (context, text, running, restart) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(
              minHeight: 196,
              minWidth: double.infinity,
            ),
            child: StreamingText(
              text: text,
              streaming: running,
              wordsPerSecond: k.number('pace'),
              fade: k.ms('fade'),
              style: TextStyle(fontSize: k.number('size'), height: 1.45),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton.tonal(
            key: const ValueKey('ask'),
            onPressed: restart,
            child: const Text('Ask again'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _answer += ' twice a day'),
  child: StreamingText(
    text: _answer,
    streaming: true, // false once the response has ended
    wordsPerSecond: ${k.numCode('pace')},
    fade: ${k.msCode('fade')},
    style: const TextStyle(fontSize: ${k.numCode('size')}),
  ),
)''',
    script: (s) async {
      await s.wait(4300);
      await s.tap('ask');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'agent-steps',
    name: 'Agent steps',
    component: 'AgentSteps',
    file: 'agent_steps',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A plan works itself off. Each spinner closes into a tick, a line runs down, and the next step opens up.',
    approach: 'The spinning arc grows into a full ring as a step ends, so the mark you were watching becomes the result. The line starts only then, handing over to the next step. All spinners share one controller, which stops when nothing is running.',
    apis: [
      'TweenAnimationBuilder',
      'CustomPainter',
      'PathMetric',
      'AnimatedOpacity',
    ],
    performance: 'One ticker for the whole list, whatever its length.',
    accessibility: 'Each step reads its status, and running or failed steps are announced.',
    keywords: [
      'ai',
      'agent',
      'tasks',
      'progress',
      'reasoning',
      'tool call',
      'stepper',
    ],
    hint: 'Let it work',
    knobs: const [
      RangeKnob.ms('duration', 'Change', 420, min: 150, max: 1200),
      RangeKnob('mark', 'Mark', 26, min: 20, max: 36, unit: ' px'),
      RangeKnob('spacing', 'Spacing', 20, min: 8, max: 30, unit: ' px'),
    ],
    state: 'int _at = 0;',
    demo: (context, k) => Hold(
      0,
      (context, at, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 300,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              AgentSteps(
                duration: k.ms('duration'),
                markSize: k.number('mark'),
                spacing: k.number('spacing'),
                steps: [
                  for (final (i, (title, detail)) in const [
                    ('Find ferries to Naxos', 'Comparing 14 departures'),
                    ('Check your calendar', 'Reading Friday and Saturday'),
                    ('Hold two seats', 'Waiting for the operator'),
                    ('Write a summary', 'Almost there'),
                  ].indexed)
                    AgentStep(
                      title,
                      i < at
                          ? StepStatus.done
                          : i == at
                          ? StepStatus.running
                          : StepStatus.waiting,
                      detail: detail,
                    ),
                ],
              ),
              const SizedBox(height: 22),
              FilledButton.tonal(
                key: const ValueKey('step'),
                onPressed: () => set(at == 4 ? 0 : at + 1),
                child: Text(at == 4 ? 'Start over' : 'Finish step'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _at++),
  child: AgentSteps(
    duration: ${k.msCode('duration')},
    markSize: ${k.numCode('mark')},
    spacing: ${k.numCode('spacing')},
    steps: [
      AgentStep('Find ferries', _at > 0 ? StepStatus.done : StepStatus.running),
      const AgentStep('Hold seats', StepStatus.waiting),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(900);
      for (var i = 0; i < 4; i++) {
        await s.tap('step');
        await s.wait(1100);
      }
      await s.wait(500);
    },
    loops: true,
  ),
];

/// Delivers an answer in uneven chunks, as a network would.
class _Stream extends StatefulWidget {
  const _Stream({required this.builder});
  final Widget Function(
    BuildContext context,
    String text,
    bool running,
    VoidCallback restart,
  )
  builder;

  @override
  State<_Stream> createState() => _StreamState();
}

class _StreamState extends State<_Stream> {
  static const _answer =
      'The tide turns because the moon pulls on the near side of the ocean more '
      'than on the far side. As the earth spins, each shore passes through both '
      'bulges, so most places see high water twice a day.';
  final math.Random _random = math.Random(2);
  Timer? _timer;
  int _end = 0;

  @override
  void initState() {
    super.initState();
    _next();
  }

  void _next() {
    _timer = Timer(Duration(milliseconds: 60 + _random.nextInt(340)), () {
      setState(
        () => _end = math.min(_answer.length, _end + 8 + _random.nextInt(48)),
      );
      if (_end < _answer.length) _next();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    _answer.substring(0, _end),
    _end < _answer.length,
    () {
      _timer?.cancel();
      setState(() => _end = 0);
      _next();
    },
  );
}
