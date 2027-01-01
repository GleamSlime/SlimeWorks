import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.collections;

final List<MotionEntry> collectionsEntries = [
  MotionEntry(
    id: 'ribbon-bookmark',
    name: 'Ribbon bookmark',
    component: 'RibbonBookmark',
    file: 'ribbon_bookmark',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Tap the corner and a silk ribbon falls over the page, swings and comes to rest. Tap again and it slips back up.',
    approach: 'A chain of nine joints. The ribbon is nudged as it falls and each joint is pulled by its neighbours, so the swing runs down the ribbon and dies away. A separate spring lets the length fall.',
    apis: ['Ticker', 'CustomPainter', 'Path', 'LinearGradient'],
    performance: 'Fixed-step physics on nine numbers. The ticker stops once the ribbon hangs still.',
    accessibility: 'A labelled toggle with a target of at least 48 px. With reduced motion the ribbon is simply there.',
    keywords: ['save', 'place', 'page', 'silk', 'marker'],
    hint: 'Tap the top right corner',
    knobs: const [
      ColorKnob('color', 'Silk', Color(0xFFC2362F)),
      RangeKnob('length', 'Length', 96, min: 50, max: 180, unit: ' px'),
      RangeKnob('softness', 'Swing', 1, min: 0.2, max: 2, decimals: 1),
    ],
    state: 'bool _marked = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, marked, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 262,
          height: 320,
          child: RibbonBookmark(
            marked: marked,
            onChanged: set,
            color: k.color('color'),
            length: k.number('length'),
            softness: k.number('softness'),
            child: ColoredBox(
              color: const Color(0xFFFBF6EA),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 44, 62, 10),
                child: Text(
                  Prose.pages[1],
                  textScaler: TextScaler.noScaling,
                  style: Prose.style(
                    context,
                    15,
                  ).copyWith(color: const Color(0xFF33261C)),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
RibbonBookmark(
  marked: _marked,
  onChanged: (v) => setState(() => _marked = v),
  color: ${k.colorCode('color')},
  length: ${k.numCode('length')},
  softness: ${k.numCode('softness', 1)},
  child: const SizedBox(width: 260, height: 320),
)''',
    script: (s) async {
      const corner = Alignment(0.71, -0.92);
      await s.wait(400);
      await s.tap(RibbonBookmark, at: corner);
      await s.wait(1800);
      await s.tap(RibbonBookmark, at: corner);
      await s.wait(900);
      await s.tap(RibbonBookmark, at: corner);
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'cover-fan',
    name: 'Cover fan',
    component: 'CoverFan',
    file: 'cover_fan',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary:
        'A slightly untidy pile of covers that opens like a hand of cards.',
    approach: 'Every cover blends between two poses with one spring: askew about its own middle, or turned about a shared point below the pile. Moving the pivot along with the angle is what makes it a fan.',
    apis: ['SpringBuilder', 'Transform.rotate', 'Stack'],
    performance: 'Transforms over cached covers.',
    accessibility: 'The closed pile is one button. Once open, each cover becomes a button of its own.',
    keywords: ['stack', 'reading list', 'cards', 'collage', 'playlist'],
    hint: 'Tap the pile',
    knobs: const [
      RangeKnob('spread', 'Spread', 13, min: 5, max: 20, unit: '°'),
      RangeKnob(
        'mess',
        'Untidiness',
        3.5,
        min: 0,
        max: 9,
        unit: '°',
        decimals: 1,
      ),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CoverFan(
              open: open,
              onTap: () => set(!open),
              onCoverTap: (_) => set(false),
              semanticLabel: 'Summer reading',
              spread: k.number('spread'),
              mess: k.number('mess'),
              coverSize: const Size(100, 146),
              covers: [
                for (final i in const [4, 2, 5, 1, 0])
                  Semantics(
                    label: BookCover.titles[i],
                    child: ExcludeSemantics(child: BookCover(i)),
                  ),
              ],
            ),
            const SizedBox(height: 10),
            const Text(
              'Summer reading',
              style: TextStyle(
                fontFamily: Fonts.serif,
                fontSize: 21,
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
CoverFan(
  open: _open,
  onTap: () => setState(() => _open = !_open),
  spread: ${k.numCode('spread')},
  mess: ${k.numCode('mess', 1)},
  covers: const [
    ColoredBox(color: Color(0xFFE9B44C)),
    ColoredBox(color: Color(0xFF2F7F86)),
    ColoredBox(color: Color(0xFFB23A2E)),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(CoverFan);
      await s.wait(1400);
      await s.tap(CoverFan);
      await s.wait(900);
      await s.tap(CoverFan);
      await s.wait(160);
      await s.tap(CoverFan);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'folder-drop',
    name: 'Folder drop',
    component: 'FolderDrop',
    file: 'folder_drop',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Add something and the folder leans open, catches it and nods shut. Take it out and the same thing happens backwards.',
    approach: 'One timeline drives the front, the fall and the landing in overlapping stretches. The front turns in perspective about its lower edge. A removed item is kept until it has left.',
    apis: ['AnimationController', 'Matrix4', 'SpringCurve', 'CustomPainter'],
    performance: 'Only the two newest items below the moving one are drawn.',
    accessibility: 'Announced as a folder with its number of items.',
    keywords: ['add to list', 'save', 'collection', 'file', 'archive'],
    hint: 'Add and remove books',
    knobs: const [
      RangeKnob.ms('duration', 'Drop', 1050, min: 500, max: 2200),
      ColorKnob('color', 'Folder', Color(0xFFE0A54A)),
    ],
    state: 'final List<Color> _items = [];',
    demo: (context, k) => Hold<int>(
      1,
      (context, n, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FolderDrop(
              semanticLabel: 'To read',
              color: k.color('color'),
              duration: k.ms('duration'),
              dropFrom: 130,
              items: [for (var i = 0; i < n; i++) BookCover(i + 1)],
              label: const Text(
                'To read',
                style: TextStyle(
                  fontFamily: Fonts.serif,
                  fontSize: 21,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF3A2508),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: n > 0 ? () => set(n - 1) : null,
                  child: const Text('Take out'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: n < 7 ? () => set(n + 1) : null,
                  child: const Text('Add a book'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    FolderDrop(
      items: [for (final c in _items) ColoredBox(color: c)],
      label: const Text('To read'),
      color: ${k.colorCode('color')},
      duration: ${k.msCode('duration')},
    ),
    TextButton(
      onPressed: () => setState(() => _items.add(Colors.teal)),
      child: const Text('Add'),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Add a book');
      await s.wait(1300);
      await s.tap('Add a book');
      await s.wait(1300);
      await s.tap('Take out');
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'book-shelf',
    name: 'Book shelf',
    component: 'BookShelf',
    file: 'book_shelf',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Books stand spine out. Touch one and it turns to face you while its neighbours shuffle along.',
    approach: 'A quarter turn seen from the front is a spine that narrows by the cosine while the cover widens by the sine. Because those are real widths, the row lays itself out and the neighbours move without being told.',
    apis: ['SpringBuilder', 'OverflowBox', 'Matrix4', 'RotatedBox'],
    performance: 'One short row is laid out per frame. For hundreds of books, split them over several shelves.',
    accessibility: 'Every book is a button with its title and whether it is the one facing out.',
    keywords: ['library', 'spine', 'row', 'browse', 'collection'],
    hint: 'Pick a book',
    knobs: const [
      RangeKnob('lift', 'Lift', 10, min: 0, max: 30, unit: ' px'),
      RangeKnob('ratio', 'Cover width', 0.68, min: 0.55, max: 0.8, decimals: 2),
    ],
    state: 'int? _book;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, book, set) => BookShelf(
        selected: book,
        onSelected: set,
        lift: k.number('lift'),
        coverRatio: k.number('ratio'),
        titleStyle: const TextStyle(fontFamily: Fonts.serif),
        books: [
          for (final (i, h) in const [
            (0, 186.0),
            (4, 168.0),
            (1, 196.0),
            (3, 176.0),
            (5, 190.0),
          ])
            ShelfBook(
              title: BookCover.titles[i],
              color: BookCover.inks(i)[0],
              textColor: BookCover.inks(i)[1],
              height: h,
              cover: BookCover(i, radius: 2),
            ),
        ],
      ),
    ),
    code: (k) =>
        '''
BookShelf(
  selected: _book,
  onSelected: (i) => setState(() => _book = i),
  lift: ${k.numCode('lift')},
  coverRatio: ${k.numCode('ratio', 2)},
  books: const [
    ShelfBook(
      title: 'The Salt Road',
      color: Color(0xFF21405B),
      cover: ColoredBox(color: Color(0xFF21405B)),
    ),
    ShelfBook(
      title: 'Nine Lanterns',
      color: Color(0xFFB23A2E),
      cover: ColoredBox(color: Color(0xFFB23A2E)),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('The Salt Road');
      await s.wait(1100);
      await s.tap('The Quiet Orchard');
      await s.wait(1100);
      await s.tap('Nine Lanterns');
      await s.wait(1100);
      await s.tap(BookShelf, at: const Alignment(0.1, 0));
      await s.wait(900);
    },
  ),
];
