import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.productivity;

final List<MotionEntry> productivityEntries = [
  MotionEntry(
    id: 'folding-calendar',
    name: 'Folding calendar',
    component: 'FoldingCalendar',
    file: 'folding_calendar',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pull up and the month folds down to the week you are in. Pull down and it opens again, right under your finger.',
    approach: 'One unbounded controller holds how open it is. A drag writes to it directly; letting go hands its speed to a spring. The chosen week only slides, while the others fade in order of distance, so your day never disappears.',
    apis: [
      'AnimationController.unbounded',
      'SpringSimulation',
      'GestureDetector',
      'ClipRect',
    ],
    performance: 'At most six rows. The height animates, so keep heavy content below it in its own RepaintBoundary.',
    accessibility: 'The handle is a button, so no drag is needed. Hidden weeks are hidden from screen readers too.',
    keywords: [
      'month',
      'week',
      'date picker',
      'schedule',
      'collapse',
      'agenda',
    ],
    hint: 'Pull the calendar up or down',
    knobs: const [
      RangeKnob('row', 'Row height', 44, min: 40, max: 45, unit: ' px'),
      RangeKnob('bounce', 'Bounce', 0.1, min: 0, max: 0.4, decimals: 2),
    ],
    state: 'DateTime _day = DateTime(2025, 5, 14);\n  bool _expanded = true;',
    demo: (context, k) => Hold(
      (DateTime(2025, 5, 14), true),
      (context, v, set) => Sheet(
        padding: const EdgeInsets.fromLTRB(14, 13, 14, 0),
        child: FoldingCalendar(
          month: DateTime(2025, 5),
          selected: v.$1,
          onSelected: (d) => set((d, v.$2)),
          expanded: v.$2,
          onExpandedChanged: (e) => set((v.$1, e)),
          marked: const {2, 9, 14, 15, 21, 28, 30},
          rowHeight: k.number('row'),
          spring: SpringDescription.withDurationAndBounce(
            duration: const Duration(milliseconds: 420),
            bounce: k.number('bounce'),
          ),
          title: const Padding(
            padding: EdgeInsets.fromLTRB(10, 0, 10, 12),
            child: Text(
              'May 2025',
              style: TextStyle(
                fontSize: 20,
                height: 1.2,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
FoldingCalendar(
  month: _day,
  selected: _day,
  onSelected: (d) => setState(() => _day = d),
  expanded: _expanded,
  onExpandedChanged: (e) => setState(() => _expanded = e),
  marked: const {2, 14, 21},
  rowHeight: ${k.numCode('row')},
  spring: SpringDescription.withDurationAndBounce(bounce: ${k.numCode('bounce', 2)}),
)''',
    script: (s) async {
      await s.wait(500);
      await s.drag(FoldingCalendar, const Offset(0, -170), ms: 700);
      await s.wait(900);
      await s.tap('16');
      await s.wait(700);
      await s.drag(FoldingCalendar, const Offset(0, 180), ms: 600);
      await s.wait(800);
      await s.tap('28');
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'spring-reorder',
    name: 'Spring reorder',
    component: 'SpringReorder',
    file: 'spring_reorder',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Hold a row to lift it. It leans as you move, the rest step aside, and it settles where you let go.',
    approach: 'The held row sits exactly under the finger while every other row has a spring to its slot. Slots are recomputed as you cross a neighbour. On release the held row joins the same system, so the drop is just one more spring.',
    apis: [
      'GestureDetector.onLongPress',
      'SpringSimulation',
      'CustomSemanticsAction',
    ],
    performance: 'For lists of up to a few dozen rows. It lays out all of them; use ReorderableListView for long lists.',
    accessibility: 'Move up and Move down are offered as actions on each row.',
    keywords: ['drag', 'sort', 'list', 'tasks', 'priority', 'todo'],
    hint: 'Hold a row and move it',
    knobs: const [
      RangeKnob('lift', 'Lift', 1.04, min: 1, max: 1.12, decimals: 2),
      RangeKnob('tilt', 'Lean', 0.025, min: 0, max: 0.08, decimals: 3),
      RangeKnob('gap', 'Gap', 8, min: 2, max: 16, unit: ' px'),
    ],
    state: 'List<int> _order = [0, 1, 2, 3];',
    demo: (context, k) => Hold<List<int>>(
      const [0, 1, 2, 3],
      (context, order, set) => SpringReorder(
        order: order,
        onReorder: set,
        labels: const {
          0: 'Send the invoice',
          1: 'Book the train',
          2: 'Call the printer',
          3: 'Water the plants',
        },
        lift: k.number('lift'),
        tilt: k.number('tilt'),
        gap: k.number('gap'),
        itemBuilder: (context, id) {
          final (title, color) = const [
            ('Send the invoice', Color(0xFFE0533A)),
            ('Book the train', Color(0xFF2F6FDE)),
            ('Call the printer', Color(0xFFE3A019)),
            ('Water the plants', Color(0xFF2E9461)),
          ][id];
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Row(
              children: [
                Container(
                  width: 12,
                  height: 12,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16.5,
                      height: 1.2,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                Icon(
                  Icons.drag_handle_rounded,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ],
            ),
          );
        },
      ),
    ),
    code: (k) =>
        '''
SpringReorder(
  order: _order,
  onReorder: (order) => setState(() => _order = order),
  labels: const {0: 'Invoice', 1: 'Train', 2: 'Printer', 3: 'Plants'},
  lift: ${k.numCode('lift', 2)},
  tilt: ${k.numCode('tilt', 3)},
  gap: ${k.numCode('gap')},
  itemBuilder: (context, id) => Center(child: Text('Task \$id')),
)''',
    script: (s) async {
      await s.wait(400);
      await s.path(
        'Water the plants',
        const [Offset.zero, Offset(0, -4), Offset(0, -140), Offset(0, -204)],
        ms: 560,
        settle: 200,
      );
      await s.wait(700);
      await s.path(
        'Send the invoice',
        const [Offset.zero, Offset(0, 5), Offset(0, 136)],
        ms: 560,
        settle: 200,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'focus-dial',
    name: 'Focus dial',
    component: 'FocusDial',
    file: 'focus_dial',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Wind it up like a kitchen timer. It clicks into the nearest minute, runs down, and shivers when time is up.',
    approach: 'The controller holds minutes left and animates to zero in real time, so the drawing and the clock are one thing. Dragging adds up small turns instead of reading an absolute angle, which is why passing twelve o\'clock never jumps.',
    apis: ['AnimationController.animateTo', 'GestureDetector', 'CustomPainter'],
    performance: 'Repaints each frame while running. For long sessions wrap it in a RepaintBoundary.',
    accessibility:
        'A slider in whole minutes, with the time also shown as digits.',
    keywords: ['pomodoro', 'timer', 'countdown', 'clock', 'knob'],
    hint: 'Wind the dial, then start it',
    knobs: const [
      RangeKnob('size', 'Size', 260, min: 180, max: 280, unit: ' px'),
      ColorKnob('color', 'Time left', Color(0xFFD8452E)),
    ],
    state: 'int _minutes = 25;\n  bool _running = false;',
    demo: (context, k) => Hold(
      (10, false),
      (context, v, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            FocusDial(
              minutes: v.$1,
              running: v.$2,
              onChanged: (m) => set((m, v.$2)),
              onFinished: () => set((0, false)),
              size: k.number('size'),
              color: k.color('color'),
              // A minute lasts a tenth of a second here.
              minute: const Duration(milliseconds: 100),
            ),
            const SizedBox(height: 20),
            FilledButton(
              key: const ValueKey('focus'),
              onPressed: () => set((v.$1 == 0 ? 25 : v.$1, v.$1 != 0 && !v.$2)),
              child: Text(v.$2 ? 'Pause' : (v.$1 == 0 ? 'Set 25' : 'Start')),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
FocusDial(
  minutes: _minutes,
  onChanged: (m) => setState(() => _minutes = m),
  running: _running,
  onFinished: () => setState(() => _running = false),
  size: ${k.numCode('size')},
  color: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.path(
        const Offset(258, 118),
        const [Offset(12, 60), Offset(-26, 114), Offset(-82, 136)],
        ms: 420,
        settle: 150,
      );
      await s.wait(600);
      await s.tap('focus');
      await s.wait(4300);
    },
  ),
  MotionEntry(
    id: 'streak-flame',
    name: 'Streak flame',
    component: 'StreakFlame',
    file: 'streak_flame',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Three tongues of flame flicker out of step, leap when the streak grows and go out in a curl of smoke.',
    approach: 'Each tongue is a closed curve whose tip sways on two sine waves of its own. Heat, leap and smoke are three decaying values that any change can push, so relighting it while it dies simply turns the fire round.',
    apis: ['Ticker', 'Path.cubicTo', 'CustomPainter', 'AnimatedSwitcher'],
    performance: 'Three vector paths, no blur or shader. It sleeps when the fire is out.',
    accessibility: 'Reads days and whether the streak is alive. Reduced motion shows a still flame.',
    keywords: ['fire', 'habit', 'daily', 'duolingo', 'motivation'],
    hint: 'Add a day, or break the streak',
    loops: true,
    knobs: const [
      RangeKnob('size', 'Size', 200, min: 90, max: 230, unit: ' px'),
      RangeKnob('lively', 'Liveliness', 1, min: 0.2, max: 2, decimals: 1),
    ],
    state: 'int _days = 6;',
    demo: (context, k) => Hold(
      6,
      (context, days, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            StreakFlame(
              lit: days > 0,
              count: days,
              size: k.number('size'),
              liveliness: k.number('lively'),
            ),
            const SizedBox(height: 24),
            Row(
              children: [
                FilledButton(
                  key: const ValueKey('day'),
                  onPressed: () => set(days + 1),
                  child: const Text('Add a day'),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () => set(0),
                  child: const Text('Miss a day'),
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
  onTap: () => setState(() => _days++),
  child: StreakFlame(
    lit: _days > 0,
    count: _days,
    size: ${k.numCode('size')},
    liveliness: ${k.numCode('lively', 1)},
  ),
)''',
    script: (s) async {
      await s.wait(1000);
      await s.tap('day');
      await s.wait(1500);
      await s.tap('Miss a day');
      await s.wait(1700);
      await s.tap('day');
      await s.wait(1400);
    },
  ),
];
