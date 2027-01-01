import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.gaming;

final List<MotionEntry> gamingEntries = [
  MotionEntry(
    id: 'prize-wheel',
    name: 'Prize wheel',
    component: 'PrizeWheel',
    file: 'prize_wheel',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The wheel loses speed like something heavy while the pointer clacks over every peg. The winner stays lit.',
    approach: 'You pass the result and the target angle is worked out from it, a little off centre so it does not look placed. The pointer reads the same angle: each peg bends it and lets it snap back. The wheel is painted once and only rotated.',
    apis: [
      'AnimationController',
      'Transform.rotate',
      'RepaintBoundary',
      'GlobalKey',
    ],
    performance: 'The wheel is a cached layer. A spin costs one rotation and one small pointer per frame.',
    accessibility: 'Announces Spinning and then the result. Reduced motion goes straight to it.',
    keywords: ['spin', 'fortune', 'lucky', 'reward', 'raffle', 'roulette'],
    hint: 'Spin the wheel',
    knobs: const [
      RangeKnob.ms('duration', 'Spin', 4200, min: 1500, max: 8000),
      RangeKnob('turns', 'Turns', 5, min: 2, max: 10),
    ],
    state: 'final _wheel = GlobalKey<PrizeWheelState>();',
    demo: (context, k) => Keep(
      create: (_) => (GlobalKey<PrizeWheelState>(), [1, 4, 0, 5, 3]),
      dispose: (_) {},
      builder: (context, v) => Hold(
        'Good luck',
        (context, text, set) => FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                text,
                style: const TextStyle(
                  fontSize: 22,
                  height: 1.2,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 10),
              PrizeWheel(
                key: v.$1,
                size: 262,
                duration: k.ms('duration'),
                turns: k.number('turns').round(),
                onStopped: (i) => set(_prizes[i].label),
                slices: _prizes,
              ),
              const SizedBox(height: 14),
              FilledButton(
                key: const ValueKey('spin'),
                onPressed: () {
                  final wheel = v.$1.currentState!;
                  if (wheel.isSpinning) return;
                  set('Good luck');
                  wheel.spinTo(v.$2.first);
                  v.$2.add(v.$2.removeAt(0));
                },
                child: const Text('Spin'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  // Your code or server picks the result.
  onTap: () => _wheel.currentState!.spinTo(2),
  child: PrizeWheel(
    key: _wheel,
    duration: ${k.msCode('duration')},
    turns: ${k.numCode('turns')},
    onStopped: (i) => debugPrint('Field \$i'),
    slices: const [
      PrizeSlice('10 gems', Color(0xFF7A4DFF)),
      PrizeSlice('Try again', Color(0xFF2B9ED6)),
      PrizeSlice('Hat', Color(0xFFE94F6B)),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('spin');
      await s.wait(5600);
    },
  ),
  MotionEntry(
    id: 'treasure-chest',
    name: 'Treasure chest',
    component: 'TreasureChest',
    file: 'treasure_chest',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'It rattles, strains, and the lid flies back. Light fans out, coins scatter and the prize floats up.',
    approach: 'One timeline in four overlapping parts. The rattle grows until the lid gives, because anticipation is what makes a reward feel earned. The reward is painted between the back and the front of the chest, so it really comes from inside.',
    apis: ['Interval', 'SpringCurve', 'CustomPainter', 'RadialGradient'],
    performance: 'Drawn from vectors with no images. Idle, open or shut, it costs nothing.',
    accessibility: 'A button that reports Open or Closed. The reward becomes readable once it is out.',
    keywords: ['reward', 'loot', 'gift', 'box', 'coins', 'bonus'],
    hint: 'Tap the chest',
    knobs: const [
      RangeKnob.ms('duration', 'Opening', 1500, min: 700, max: 3500),
      ColorKnob('wood', 'Wood', Color(0xFF9A5A2E)),
      ColorKnob('light', 'Light', Color(0xFFFFE9A3)),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 40),
          child: TreasureChest(
            open: open,
            onTap: () => set(!open),
            duration: k.ms('duration'),
            woodColor: k.color('wood'),
            lightColor: k.color('light'),
            reward: const SizedBox.square(
              dimension: 88,
              child: CustomPaint(painter: _GemPainter()),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
TreasureChest(
  open: _open,
  onTap: () => setState(() => _open = !_open),
  duration: ${k.msCode('duration')},
  woodColor: ${k.colorCode('wood')},
  lightColor: ${k.colorCode('light')},
  reward: const Icon(Icons.diamond, size: 80, color: Colors.cyanAccent),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(const Offset(180, 285));
      await s.wait(2600);
      await s.tap(const Offset(180, 285));
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'level-bar',
    name: 'Level bar',
    component: 'LevelBar',
    file: 'level_bar',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Earn enough and the bar fills, bursts, and carries what is left into the next level without stopping.',
    approach: 'The controller runs along total points, not a percentage. Level and fill are read from it, so three levels at once is one smooth movement with three bursts. New points arriving halfway just extend the journey.',
    apis: ['AnimationController.unbounded', 'CustomPainter', 'LinearGradient'],
    performance: 'Two small painters that rest when the bar does.',
    accessibility:
        'Announces level and points once, not every step in between.',
    keywords: ['xp', 'experience', 'progress', 'level up', 'rank'],
    hint: 'Earn points',
    knobs: const [
      RangeKnob('height', 'Bar', 26, min: 12, max: 40, unit: ' px'),
      RangeKnob('badge', 'Badge', 60, min: 44, max: 76, unit: ' px'),
      RangeKnob.ms('duration', 'Per level', 900, min: 400, max: 2400),
    ],
    state: 'int _points = 340;',
    demo: (context, k) => Hold(
      335,
      (context, points, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          LevelBar(
            points: points,
            height: k.number('height'),
            badgeSize: k.number('badge'),
            durationPerLevel: k.ms('duration'),
          ),
          const SizedBox(height: 14),
          Text(
            '${points % 100} of 100',
            style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
          ),
          const SizedBox(height: 26),
          Wrap(
            spacing: 8,
            children: [
              FilledButton(
                key: const ValueKey('earn'),
                onPressed: () => set(points + 40),
                child: const Text('+40'),
              ),
              FilledButton(
                key: const ValueKey('quest'),
                onPressed: () => set(points + 230),
                child: const Text('+230'),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _points += 80),
  child: LevelBar(
    points: _points,
    pointsPerLevel: 100,
    height: ${k.numCode('height')},
    badgeSize: ${k.numCode('badge')},
    durationPerLevel: ${k.msCode('duration')},
    onLevelUp: (level) => debugPrint('Level \$level'),
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('earn');
      await s.wait(1100);
      await s.tap('earn');
      await s.wait(1600);
      await s.tap('quest');
      await s.wait(2700);
    },
  ),
  MotionEntry(
    id: 'leaderboard',
    name: 'Leaderboard',
    component: 'Leaderboard',
    file: 'leaderboard',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A climbing player lifts off the board and passes over the others, who drop down one after another.',
    approach: 'Rank comes from the scores, so you only ever change data. Climbers are painted above and raised; everyone else waits for them to pass. Updates in the middle of a move start from where each row really is.',
    apis: ['AnimationController', 'Stack', 'Transform', 'BoxShadow'],
    performance:
        'One controller per row, only while moving. Meant for a top ten.',
    accessibility: 'Rows read as rank, name and points.',
    keywords: ['ranking', 'scores', 'overtake', 'table', 'competition'],
    hint: 'Score some points',
    knobs: const [
      RangeKnob.ms('duration', 'Overtaking', 900, min: 400, max: 2400),
      RangeKnob('row', 'Row height', 62, min: 48, max: 68, unit: ' px'),
      RangeKnob('radius', 'Corners', 18, min: 4, max: 30, unit: ' px'),
    ],
    state: 'int _score = 420;',
    demo: (context, k) => Hold(
      0,
      (context, round, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Leaderboard(
                duration: k.ms('duration'),
                rowHeight: k.number('row'),
                radius: k.number('radius'),
                entries: [
                  for (final (i, (name, scores)) in const [
                    ('Amina', [940, 940, 1010]),
                    ('Tomas', [870, 905, 905]),
                    ('Ingrid', [810, 810, 990]),
                    ('You', [640, 960, 1120]),
                  ].indexed)
                    LeaderboardEntry(
                      id: name,
                      name: name,
                      score: scores[round % 3],
                      avatar: Portrait(i),
                      highlighted: name == 'You',
                    ),
                ],
              ),
              const SizedBox(height: 18),
              FilledButton.tonal(
                key: const ValueKey('round'),
                onPressed: () => set(round + 1),
                child: const Text('Next round'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _score += 300),
  child: Leaderboard(
    duration: ${k.msCode('duration')},
    rowHeight: ${k.numCode('row')},
    radius: ${k.numCode('radius')},
    entries: [
      const LeaderboardEntry(id: 'a', name: 'Amina', score: 940),
      const LeaderboardEntry(id: 'b', name: 'Tomas', score: 870),
      LeaderboardEntry(id: 'me', name: 'You', score: _score, highlighted: true),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('round');
      await s.wait(1700);
      await s.tap('round');
      await s.wait(1700);
      await s.tap('round');
      await s.wait(1500);
    },
  ),
];

const _prizes = [
  PrizeSlice('50 gems', Color(0xFF7A4DFF)),
  PrizeSlice('Red hat', Color(0xFFE94F6B)),
  PrizeSlice('5 gems', Color(0xFF2690C8)),
  PrizeSlice('Map', Color(0xFFF2A93B), Color(0xFF3A2100)),
  PrizeSlice('20 gems', Color(0xFF7A4DFF)),
  PrizeSlice('Pet fox', Color(0xFFE94F6B)),
  PrizeSlice('Boost', Color(0xFF2690C8)),
  PrizeSlice('Key', Color(0xFFF2A93B), Color(0xFF3A2100)),
];

class _GemPainter extends CustomPainter {
  const _GemPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    void face(List<Offset> points, int color) => canvas.drawPath(
      Path()..addPolygon([
        for (final p in points) Offset(p.dx * w, p.dy * h),
      ], true),
      Paint()..color = Color(color),
    );
    const top = [Offset(0.22, 0.14), Offset(0.78, 0.14)];
    const belt = [
      Offset(0.02, 0.4),
      Offset(0.33, 0.4),
      Offset(0.67, 0.4),
      Offset(0.98, 0.4),
    ];
    const tip = Offset(0.5, 0.95);
    face([top[0], belt[0], belt[1]], 0xFF7CF0E2);
    face([top[0], top[1], belt[2], belt[1]], 0xFFC9FFF6);
    face([top[1], belt[2], belt[3]], 0xFF4FD8CE);
    face([belt[0], belt[1], tip], 0xFF38C4C0);
    face([belt[1], belt[2], tip], 0xFF6BE8DC);
    face([belt[2], belt[3], tip], 0xFF1F9DA3);
  }

  @override
  bool shouldRepaint(_GemPainter old) => false;
}
