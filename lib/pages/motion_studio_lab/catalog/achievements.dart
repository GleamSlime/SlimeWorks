import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.achievements;

const _titles = [
  'The Quiet Orchard',
  'Low Tide',
  'Nine Lanterns',
  'Winter Keys',
  'The Salt Road',
  'Paper Boats',
  'Small Weather',
  'The Map Room',
];

final List<MotionEntry> achievementsEntries = [
  MotionEntry(
    id: 'stamp-card',
    name: 'Stamp card',
    component: 'StampCard',
    file: 'stamp_card',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'One stamp for every day you read. It comes down with a thud, the card gives, and the ink dries.',
    approach: 'Three overlapping stretches of one timeline: down, hold, away. The print appears at contact, never before. Angle and gaps in the ink come from the number of the place, so every stamp differs and stays the same.',
    apis: ['AnimationController', 'CustomPainter', 'Matrix4', 'Interval'],
    performance:
        'Stops after each stamp. Shadows are only on the card and the stamp.',
    accessibility:
        'Reads “4 of 10”. With reduced motion the print simply appears.',
    keywords: ['streak', 'daily', 'loyalty', 'habit', 'check in', 'goal'],
    hint: 'Stamp a day',
    knobs: const [
      RangeKnob.ms('duration', 'Stamping', 760, min: 400, max: 1600),
      ColorKnob('color', 'Ink', Color(0xFFB03A2E)),
    ],
    state: 'int _days = 3;',
    demo: (context, k) => Hold<int>(
      3,
      (context, days, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StampCard(
              slots: 10,
              stamped: days,
              inkColor: k.color('color'),
              duration: k.ms('duration'),
            ),
            const SizedBox(height: 26),
            FilledButton(
              onPressed: () => set(days < 10 ? days + 1 : 0),
              child: Text(days < 10 ? 'I read today' : 'New card'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _days++),
  child: StampCard(
    slots: 10,
    stamped: _days,
    inkColor: ${k.colorCode('color')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(400);
      for (final pause in [1100, 1100, 1300]) {
        await s.tap('I read today');
        await s.wait(pause);
      }
    },
  ),
  MotionEntry(
    id: 'book-tower',
    name: 'Book tower',
    component: 'BookTower',
    file: 'book_tower',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Everything you finished, in one pile. A new book drops on top and the tower wobbles under it.',
    approach: 'The fall speeds up as a real one does. On landing, one decaying oscillation squeezes the pile and bends it, more towards the top. When the tower outgrows its space it is shown from further away.',
    apis: ['AnimationController', 'SpringBuilder', 'Stack', 'Transform'],
    performance: 'Transforms only, and nothing runs between books.',
    accessibility: 'Announced as one item with the number of books.',
    keywords: ['finished', 'yearly goal', 'pile', 'stack', 'milestone', 'read'],
    hint: 'Finish a book',
    knobs: const [
      RangeKnob.ms('duration', 'Drop and wobble', 1150, min: 600, max: 2200),
      RangeKnob('wobble', 'Wobble', 1, min: 0, max: 2.5, decimals: 1),
    ],
    state: 'int _finished = 2;',
    demo: (context, k) => Hold<int>(
      3,
      (context, n, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BookTower(
              height: 270,
              duration: k.ms('duration'),
              wobble: k.number('wobble'),
              titleStyle: const TextStyle(fontFamily: Fonts.serif),
              books: [
                for (var i = 0; i < n; i++)
                  TowerBook(
                    _titles[i % _titles.length],
                    BookCover.inks(BookCover.titles.indexOf(_titles[i % 8]))[0],
                    textColor: BookCover.inks(
                      BookCover.titles.indexOf(_titles[i % 8]),
                    )[1],
                    thickness: const [38.0, 30.0, 42.0, 34.0][i % 4],
                    length: const [206.0, 178.0, 196.0, 168.0, 188.0][i % 5],
                  ),
              ],
            ),
            Container(
              width: 270,
              height: 4,
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const SizedBox(height: 14),
            FilledButton(
              onPressed: () => set(n < 12 ? n + 1 : 2),
              child: Text(n < 12 ? 'Finish a book' : 'Start again'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _finished++),
  child: BookTower(
    duration: ${k.msCode('duration')},
    wobble: ${k.numCode('wobble', 1)},
    books: [
      for (var i = 0; i < _finished; i++)
        TowerBook('Volume \${i + 1}', Colors.primaries[i % 18]),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(400);
      for (var i = 0; i < 5; i++) {
        await s.tap('Finish a book');
        await s.wait(i == 2 ? 500 : 1000);
      }
      await s.wait(400);
    },
  ),
];
