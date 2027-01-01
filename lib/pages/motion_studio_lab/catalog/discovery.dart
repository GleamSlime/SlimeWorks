import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.discovery;

const _topics = [
  Topic('Mystery', Color(0xFF3B3F7F), weight: 1.12),
  Topic('Poetry', Color(0xFFC2456B)),
  Topic('History', Color(0xFF8A5A00)),
  Topic('Sea tales', Color(0xFF1F6F78), weight: 1.1),
  Topic('Essays', Color(0xFF5A3E9B), weight: 0.9),
  Topic('Myth', Color(0xFFB23A2E), weight: 0.86),
  Topic('Nature', Color(0xFF3E7A3A)),
  Topic('Short stories', Color(0xFF2A62A8), weight: 1.1),
  Topic('Travel', Color(0xFFD9623B), weight: 0.9),
  Topic('Memoir', Color(0xFF7A2E5C), weight: 0.95),
];

const _shelves = {
  'All': [0, 1, 2, 3, 4, 5],
  'Sea': [2, 0, 4],
  'Night': [5, 1],
};

final List<MotionEntry> discoveryEntries = [
  MotionEntry(
    id: 'topic-bubbles',
    name: 'Topic bubbles',
    component: 'TopicBubbles',
    file: 'topic_bubbles',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pick what you like to read. A chosen bubble swells and shoulders the others aside.',
    approach: 'A small physics simulation. Every bubble is drawn to the middle, overlaps are pushed apart evenly, and sizes run on springs. The resting layout is solved before the first frame, so nothing jumps on arrival.',
    apis: ['Ticker', 'Stack', 'LayoutBuilder', 'CustomPainter'],
    performance: 'Every pair is compared, which suits up to about thirty topics. The ticker stops when the huddle settles.',
    accessibility: 'Each bubble is a button that reports whether it is chosen. With reduced motion the new layout appears at once.',
    keywords: ['genre', 'interests', 'onboarding', 'tags', 'physics', 'chips'],
    hint: 'Choose some topics',
    knobs: const [
      RangeKnob('growth', 'Swelling', 1.28, min: 1.05, max: 1.4, decimals: 2),
      RangeKnob('gap', 'Gap', 5, min: 0, max: 10, unit: ' px'),
    ],
    state: 'Set<int> _liked = {};',
    demo: (context, k) => Hold<Set<int>>(
      const {},
      (context, liked, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 318,
          child: TopicBubbles(
            topics: _topics,
            selected: liked,
            height: 330,
            radius: 43,
            growth: k.number('growth'),
            gap: k.number('gap'),
            onToggle: (i) => set(
              liked.contains(i) ? ({...liked}..remove(i)) : {...liked, i},
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
TopicBubbles(
  topics: const [
    Topic('Mystery', Color(0xFF3B3F7F), weight: 1.1),
    Topic('Poetry', Color(0xFFC2456B)),
    Topic('History', Color(0xFF8A5A00)),
    Topic('Nature', Color(0xFF3E7A3A)),
  ],
  selected: _liked,
  onToggle: (i) => setState(
    () => _liked.contains(i) ? _liked.remove(i) : _liked.add(i),
  ),
  growth: ${k.numCode('growth', 2)},
  gap: ${k.numCode('gap')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Mystery');
      await s.wait(700);
      await s.tap('Sea tales');
      await s.wait(700);
      await s.tap('Nature');
      await s.wait(300);
      await s.tap('Poetry');
      await s.wait(900);
      await s.tap('Mystery');
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'filter-grid',
    name: 'Filter grid',
    component: 'FilterGrid',
    file: 'filter_grid',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Change the filter and covers that no longer fit shrink away while the rest slide together.',
    approach: 'Every item keeps its identity and a spring for its place. Hidden items shrink where they stood; one that comes back later appears in its new place instead of flying in from the old one.',
    apis: ['SpringOffsetBuilder', 'SpringBuilder', 'Stack', 'LayoutBuilder'],
    performance: 'Items move by transform and are removed once hidden. Meant for a screenful, not an endless list.',
    accessibility: 'Hidden items leave the semantics tree at once. Tiles keep their own labels.',
    keywords: ['sort', 'category', 'rearrange', 'layout', 'search results'],
    hint: 'Try the filters',
    knobs: const [
      RangeKnob('gap', 'Gap', 12, min: 4, max: 16, unit: ' px'),
      RangeKnob('columns', 'Columns', 3, min: 3, max: 5),
    ],
    state: 'bool _short = false;',
    demo: (context, k) => Hold<String>(
      'All',
      (context, shelf, set) => Align(
        alignment: Alignment.topCenter,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.topCenter,
          child: SizedBox(
            width: 306,
            height: 362,
            child: Column(
              children: [
                Row(
                  children: [
                    for (final name in _shelves.keys)
                      TextButton(
                        onPressed: () => set(name),
                        child: Text(
                          name,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: name == shelf
                                ? FontWeight.w800
                                : FontWeight.w500,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 8),
                FilterGrid(
                  itemCount: 6,
                  shown: _shelves[shelf]!,
                  columns: k.number('columns').round(),
                  gap: k.number('gap'),
                  itemBuilder: (context, i) => Semantics(
                    label: BookCover.titles[i],
                    child: ExcludeSemantics(child: BookCover(i)),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _short = !_short),
  child: FilterGrid(
    itemCount: 6,
    shown: _short ? const [4, 0, 2] : const [0, 1, 2, 3, 4, 5],
    columns: ${k.numCode('columns')},
    gap: ${k.numCode('gap')},
    itemBuilder: (context, i) =>
        ColoredBox(color: Colors.primaries[i * 2]),
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Sea');
      await s.wait(1000);
      await s.tap('Night');
      await s.wait(1000);
      await s.tap('All');
      await s.wait(900);
      await s.tap('Sea');
      await s.wait(160);
      await s.tap('All');
      await s.wait(900);
    },
  ),
];
