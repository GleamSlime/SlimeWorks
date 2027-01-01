import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.learning;

final List<MotionEntry> learningEntries = [
  MotionEntry(
    id: 'quiz-choices',
    name: 'Quiz choices',
    component: 'QuizChoices',
    file: 'quiz_choice',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A right answer hops and fills with colour. A wrong one shakes its head first, then the right one lights up.',
    approach: 'Every answer runs the same tween with a different reading of it. After a mistake the correct answer starts later, so the two reactions are understood one after the other. Colour spreads from the point where the mark is drawn.',
    apis: ['TweenAnimationBuilder', 'CustomPainter', 'PathMetric', 'Interval'],
    performance: 'Each option repaints only during its reaction.',
    accessibility: 'Results are announced as Correct answer or Wrong, and shown with a tick or a cross as well as colour.',
    keywords: ['answer', 'test', 'multiple choice', 'trivia', 'exam'],
    hint: 'Pick an answer',
    knobs: const [
      RangeKnob('shake', 'Shake', 9, min: 0, max: 18, unit: ' px'),
      RangeKnob.ms('duration', 'Reaction', 620, min: 300, max: 1600),
      RangeKnob('radius', 'Corners', 16, min: 4, max: 26, unit: ' px'),
    ],
    state: 'int? _answer;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, chosen, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 304,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Which planet has the shortest day?',
                style: TextStyle(
                  fontSize: 22,
                  height: 1.2,
                  letterSpacing: -0.4,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 16),
              QuizChoices(
                options: const ['Mercury', 'Earth', 'Jupiter', 'Neptune'],
                correct: 2,
                chosen: chosen,
                onChosen: set,
                shake: k.number('shake'),
                duration: k.ms('duration'),
                radius: k.number('radius'),
              ),
              const SizedBox(height: 12),
              TextButton(
                onPressed: chosen == null ? null : () => set(null),
                child: const Text('Try again'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
QuizChoices(
  options: const ['Mercury', 'Earth', 'Jupiter'],
  correct: 2,
  chosen: _answer,
  onChosen: (i) => setState(() => _answer = i),
  shake: ${k.numCode('shake')},
  duration: ${k.msCode('duration')},
  radius: ${k.numCode('radius')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Mercury');
      await s.wait(1700);
      await s.tap('Try again');
      await s.wait(600);
      await s.tap('Jupiter');
      await s.wait(1300);
      await s.tap('Try again');
      await s.wait(500);
    },
  ),
  MotionEntry(
    id: 'word-bank',
    name: 'Word bank',
    component: 'WordBank',
    file: 'word_bank',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'Tap a word and it flies up into the sentence. Tap it again and it returns to the gap it left.',
    approach: 'Tiles are measured, then both areas are laid out by the same wrapping rule. Every tile keeps one identity and one spring, so removing a word from the middle makes the rest close up while it flies home. Rapid taps simply give the springs new targets.',
    apis: ['SpringOffsetBuilder', 'TextPainter', 'Stack', 'LayoutBuilder'],
    performance: 'Moves by transform. Words are measured only on layout.',
    accessibility: 'Tiles say whether they are in the sentence or the bank. No dragging needed.',
    keywords: ['language', 'sentence', 'tiles', 'translate', 'drag'],
    hint: 'Build the sentence',
    knobs: const [
      RangeKnob('height', 'Tile height', 46, min: 44, max: 58, unit: ' px'),
      RangeKnob('gap', 'Gap', 8, min: 4, max: 16, unit: ' px'),
      RangeKnob('radius', 'Corners', 13, min: 2, max: 23, unit: ' px'),
    ],
    state: 'List<int> _sentence = [];',
    demo: (context, k) => Hold<List<int>>(
      const [],
      (context, sentence, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'La lune éclaire le port',
                style: TextStyle(
                  fontSize: 23,
                  height: 1.2,
                  letterSpacing: -0.4,
                  fontWeight: FontWeight.w700,
                ),
              ),
              const SizedBox(height: 14),
              WordBank(
                words: const [
                  'harbour',
                  'the',
                  'sun',
                  'lights',
                  'moon',
                  'The',
                  'slept',
                ],
                sentence: sentence,
                onChanged: set,
                tileHeight: k.number('height'),
                gap: k.number('gap'),
                radius: k.number('radius'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
WordBank(
  words: const ['harbour', 'the', 'lights', 'moon', 'The'],
  sentence: _sentence,
  onChanged: (s) => setState(() => _sentence = s),
  tileHeight: ${k.numCode('height')},
  gap: ${k.numCode('gap')},
  radius: ${k.numCode('radius')},
)''',
    script: (s) async {
      await s.wait(400);
      for (final w in ['The', 'sun', 'lights']) {
        await s.tap(w);
        await s.wait(320);
      }
      await s.wait(400);
      await s.tap('sun');
      await s.wait(160);
      await s.tap('lights');
      await s.wait(600);
      for (final w in ['moon', 'lights', 'the', 'harbour']) {
        await s.tap(w);
        await s.wait(300);
      }
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'stroke-guide',
    name: 'Stroke guide',
    component: 'StrokeGuide',
    file: 'stroke_guide',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A pen shows how each stroke is written. Then you trace it, and ink flows only while you follow.',
    approach: 'Strokes are ordinary paths in a unit square. The finger is matched to the nearest point slightly ahead of the ink, so you can wander a little but cannot jump to the end or write backwards. Lifting keeps your progress and shows where to continue.',
    apis: [
      'PathMetric',
      'GestureDetector',
      'CustomPainter',
      'AnimationController',
    ],
    performance: 'Matching checks about 25 points per move. One painter in a RepaintBoundary.',
    accessibility: 'Announces the stroke number. A double tap completes a stroke for people who cannot trace.',
    keywords: [
      'handwriting',
      'alphabet',
      'kids',
      'letter',
      'calligraphy',
      'draw',
    ],
    hint: 'Trace the letter',
    knobs: const [
      RangeKnob('width', 'Ink', 0.13, min: 0.07, max: 0.18, decimals: 2),
      RangeKnob(
        'tolerance',
        'Tolerance',
        0.15,
        min: 0.08,
        max: 0.3,
        decimals: 2,
      ),
      RangeKnob.ms('demo', 'Demonstration', 1100, min: 500, max: 3000),
    ],
    state: 'bool _written = false;',
    demo: (context, k) => Hold(
      (0, false),
      (context, v, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(28),
              ),
              child: StrokeGuide(
                key: ValueKey(v.$1),
                size: 250,
                strokes: _letterR,
                strokeWidth: k.number('width'),
                tolerance: k.number('tolerance'),
                demoDuration: k.ms('demo'),
                onCompleted: () => set((v.$1, true)),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton.tonal(
              onPressed: () => set((v.$1 + 1, false)),
              child: Text(v.$2 ? 'Write it again' : 'Start over'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
StrokeGuide(
  strokeWidth: ${k.numCode('width', 2)},
  tolerance: ${k.numCode('tolerance', 2)},
  demoDuration: ${k.msCode('demo')},
  color: _written ? Colors.green : null,
  onCompleted: () => setState(() => _written = true),
  strokes: [
    Path()
      ..moveTo(0.3, 0.2)
      ..lineTo(0.3, 0.8),
    Path()
      ..moveTo(0.3, 0.2)
      ..quadraticBezierTo(0.8, 0.3, 0.3, 0.5)
      ..lineTo(0.7, 0.8),
  ],
)''',
    script: (s) async {
      await s.wait(1300);
      await s.path(
        const Offset(127, 91),
        const [Offset(0, 195)],
        ms: 900,
        settle: 60,
      );
      await s.wait(1250);
      await s.path(
        const Offset(127, 91),
        const [
          Offset(62, 3),
          Offset(97, 48),
          Offset(62, 93),
          Offset(22, 97),
          Offset(104, 195),
        ],
        ms: 330,
        settle: 60,
      );
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'lesson-path',
    name: 'Lesson path',
    component: 'LessonPath',
    file: 'lesson_path',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Colour runs along a winding trail to the next lesson, which pops open the moment it arrives.',
    approach: 'Position along the trail is a single number, and both the path and the nodes are functions of it. The next lesson does not unlock on a timer of its own: it waits for the paint. Going several steps at once works the same way.',
    apis: ['AnimationController', 'CustomPainter', 'SpringCurve', 'Interval'],
    performance:
        'Nodes rebuild while the trail is moving and are still otherwise.',
    accessibility:
        'Each lesson is Finished, Next or Locked, with an icon for each state.',
    keywords: ['course', 'progress', 'levels', 'map', 'unlock', 'journey'],
    hint: 'Finish a lesson',
    fullBleed: true,
    knobs: const [
      RangeKnob('sway', 'Sway', 84, min: 0, max: 120, unit: ' px'),
      RangeKnob('size', 'Lesson size', 62, min: 46, max: 70, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 1000, min: 400, max: 2600),
    ],
    state: 'int _lesson = 1;',
    demo: (context, k) => Hold(
      1,
      (context, at, set) => Center(
        child: SingleChildScrollView(
          child: Column(
            children: [
              LessonPath(
                icons: const [
                  Icons.waving_hand_rounded,
                  Icons.restaurant_rounded,
                  Icons.train_rounded,
                  Icons.star_rounded,
                ],
                labels: const ['Hello', 'Food', 'Travel', 'Review'],
                current: at,
                sway: k.number('sway'),
                nodeSize: k.number('size'),
                duration: k.ms('duration'),
                spacing: 82,
              ),
              const SizedBox(height: 6),
              FilledButton(
                key: const ValueKey('lesson'),
                onPressed: () => set(at == 3 ? 0 : at + 1),
                child: Text(at == 3 ? 'Start over' : 'Finish lesson'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
LessonPath(
  icons: const [Icons.waving_hand, Icons.restaurant, Icons.train],
  labels: const ['Hello', 'Food', 'Travel'],
  current: _lesson,
  onTap: (i) => setState(() => _lesson = i),
  sway: ${k.numCode('sway')},
  nodeSize: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('lesson');
      await s.wait(1400);
      await s.tap('lesson');
      await s.wait(1500);
      await s.tap('lesson');
      await s.wait(1300);
    },
  ),
];

/// The letter R in two strokes: down, then round and out.
final _letterR = [
  Path()
    ..moveTo(0.29, 0.13)
    ..lineTo(0.29, 0.87),
  Path()
    ..moveTo(0.29, 0.13)
    ..lineTo(0.48, 0.13)
    ..cubicTo(0.75, 0.13, 0.75, 0.51, 0.48, 0.51)
    ..lineTo(0.37, 0.51)
    ..lineTo(0.71, 0.87),
];
