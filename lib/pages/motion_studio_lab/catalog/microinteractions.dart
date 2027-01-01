import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.microinteractions;

final List<MotionEntry> microinteractionEntries = [
  MotionEntry(
    id: 'press-feedback',
    name: 'Spring press',
    component: 'SpringPressable',
    file: 'spring_pressable',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'Wrap anything to give it a physical press. It sinks, tips toward your finger and springs back.',
    approach: 'The touch point is normalised to the widget and becomes a target tilt. Press and release use different springs, quick going in and bouncy coming out, and velocity carries over between them.',
    apis: ['SpringSimulation', 'Matrix4', 'GestureDetector'],
    performance:
        'The child is passed through and only transformed. No work at rest.',
    accessibility: 'Adds a button role and an enabled state. The tap works the same with motion reduced.',
    keywords: ['button', 'tap', 'bounce', 'scale', 'feedback'],
    hint: 'Press different corners',
    knobs: const [
      RangeKnob('scale', 'Pressed scale', 0.95, min: 0.8, max: 1, decimals: 2),
      RangeKnob('tilt', 'Tilt', 0.18, min: 0, max: 0.5, decimals: 2),
    ],
    demo: (context, k) => SpringPressable(
      onPressed: () {},
      semanticLabel: 'Play mix',
      pressedScale: k.number('scale'),
      tilt: k.number('tilt'),
      child: Container(
        constraints: const BoxConstraints(minHeight: 186),
        alignment: Alignment.bottomLeft,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary,
          borderRadius: BorderRadius.circular(30),
        ),
        padding: const EdgeInsets.all(22),
        child: const Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Rainy day mix',
                    style: TextStyle(
                      fontSize: 27,
                      height: 1.1,
                      letterSpacing: -0.7,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                    ),
                  ),
                  SizedBox(height: 4),
                  Text(
                    '24 songs, 1 h 32 min',
                    style: TextStyle(color: Colors.white),
                  ),
                ],
              ),
            ),
            Icon(Icons.play_circle_fill_rounded, size: 50, color: Colors.white),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
SpringPressable(
  onPressed: () {},
  pressedScale: ${k.numCode('scale', 2)},
  tilt: ${k.numCode('tilt', 2)},
  child: const Card(
    child: Padding(padding: EdgeInsets.all(24), child: Text('Rainy day mix')),
  ),
)''',
    script: (s) async {
      await s.wait(200);
      await s.hold(const Offset(80, 140), 420);
      await s.wait(550);
      await s.hold(const Offset(290, 260), 420);
      await s.wait(550);
      await s.hold(const Offset(180, 200), 260);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'icon-morph',
    name: 'Line icon morph',
    component: 'LineMorphIcon',
    file: 'line_morph_icon',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Eight glyphs made of the same three strokes, so any icon can turn into any other.',
    approach: 'A glyph is twelve numbers, the endpoints of three lines. A custom Tween interpolates them along with a rotation, and TweenAnimationBuilder picks up from the current shape when the glyph changes mid-morph.',
    apis: ['TweenAnimationBuilder', 'Tween.lerp', 'CustomPainter'],
    performance: 'Three line segments per frame.',
    accessibility: 'Takes a semantic label. Put it inside an IconButton for the tap target and tooltip.',
    curve: SpringCurve(damping: 0.72),
    curveName: 'SpringCurve(damping: 0.72)',
    keywords: ['menu', 'close', 'hamburger', 'arrow', 'check'],
    hint: 'Tap the icon to go through all eight',
    knobs: const [
      RangeKnob('size', 'Size', 120, min: 24, max: 180, unit: ' px'),
      RangeKnob('stroke', 'Stroke', 11, min: 2, max: 20, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 460, min: 150, max: 1600),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold(
      0,
      (context, i, set) => Semantics(
        button: true,
        label: 'Next icon',
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () => set(i + 1),
          child: SizedBox(
            width: 220,
            height: 270,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  height: 180,
                  child: Center(
                    child: LineMorphIcon(
                      glyph: LineGlyph.values[i % LineGlyph.values.length],
                      size: k.number('size'),
                      strokeWidth: k.number('stroke'),
                      duration: k.ms('duration'),
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Text(
                  LineGlyph.values[i % LineGlyph.values.length].name,
                  style: const TextStyle(
                    fontSize: 18,
                    fontWeight: FontWeight.w600,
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
IconButton(
  tooltip: _open ? 'Close menu' : 'Open menu',
  onPressed: () => setState(() => _open = !_open),
  icon: LineMorphIcon(
    glyph: _open ? LineGlyph.close : LineGlyph.menu,
    size: ${k.numCode('size')},
    strokeWidth: ${k.numCode('stroke')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(400);
      for (var i = 0; i < 7; i++) {
        await s.tap(LineMorphIcon);
        await s.wait(560);
      }
      await s.wait(400);
    },
  ),
  MotionEntry(
    id: 'like-button',
    name: 'Like button',
    component: 'LikeButton',
    file: 'like_button',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A disc swells and hollows into a ring, the heart springs out of it, and paired dots scatter.',
    approach: 'One painter, one controller, four overlapping intervals. Unliking is immediate, because taking something back should not be celebrated.',
    apis: ['CustomPainter', 'AnimationController', 'Interval', 'SpringCurve'],
    performance:
        'One heart path and sixteen circles at most, behind a RepaintBoundary.',
    accessibility: 'A toggle button with a 48 px minimum target. Reduced motion fills the heart without the burst.',
    curve: SpringCurve(damping: 0.42),
    curveName: 'SpringCurve(damping: 0.42)',
    keywords: ['heart', 'favourite', 'burst', 'social'],
    hint: 'Tap the heart',
    knobs: const [
      RangeKnob('size', 'Size', 110, min: 32, max: 160, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 950, min: 400, max: 2400),
      ColorKnob('color', 'Colour', Color(0xFFF0385C)),
    ],
    state: 'bool _liked = false;',
    demo: (context, k) => Hold(
      false,
      (context, liked, set) => LikeButton(
        liked: liked,
        onChanged: set,
        size: k.number('size'),
        duration: k.ms('duration'),
        color: k.color('color'),
      ),
    ),
    code: (k) =>
        '''
LikeButton(
  liked: _liked,
  onChanged: (liked) => setState(() => _liked = liked),
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  color: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(LikeButton);
      await s.wait(1400);
      await s.tap(LikeButton);
      await s.wait(300);
      await s.tap(LikeButton);
      await s.wait(1200);
    },
  ),
  MotionEntry(
    id: 'bookmark-button',
    name: 'Bookmark button',
    component: 'BookmarkButton',
    file: 'bookmark_button',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A ribbon drops through the outline, overshoots, and its tail snaps into a swallowtail.',
    approach: 'The ribbon path is rebuilt from a length and a notch depth. Length eases down first, then the notch follows on a very loose spring, which gives the cloth a bit of whip.',
    apis: ['CustomPainter', 'Path', 'AnimationController', 'SpringCurve'],
    performance: 'One path per frame at icon size.',
    accessibility: 'A toggle button with a 48 px minimum target. Reduced motion fills the icon directly.',
    keywords: ['save', 'ribbon', 'favourite'],
    hint: 'Tap the bookmark',
    knobs: const [
      RangeKnob('size', 'Size', 120, min: 32, max: 170, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 720, min: 300, max: 2000),
      ColorKnob('color', 'Colour', Color(0xFFC32A5E)),
    ],
    state: 'bool _saved = false;',
    demo: (context, k) => Hold(
      false,
      (context, saved, set) => BookmarkButton(
        saved: saved,
        onChanged: set,
        size: k.number('size'),
        duration: k.ms('duration'),
        color: k.color('color'),
      ),
    ),
    code: (k) =>
        '''
BookmarkButton(
  saved: _saved,
  onChanged: (saved) => setState(() => _saved = saved),
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  color: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(BookmarkButton);
      await s.wait(1200);
      await s.tap(BookmarkButton);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'copy-feedback',
    name: 'Copy button',
    component: 'CopyButton',
    file: 'copy_button',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The two sheets slide together and fold away into a tick, then everything resets itself.',
    approach: 'The icon is a painter with three intervals: merge, shrink, tick. The button writes to the clipboard, holds its confirmed state for a moment and cancels its timer if it is disposed or pressed again.',
    apis: [
      'Clipboard',
      'TweenAnimationBuilder',
      'AnimatedSize',
      'CustomPainter',
    ],
    performance: 'Implicit animations; nothing runs between presses.',
    accessibility: 'Announces Copied through a live region. The label changes as well as the icon.',
    keywords: ['clipboard', 'copied', 'share'],
    hint: 'Copy the code',
    knobs: const [
      RangeKnob.ms('duration', 'Morph', 480, min: 200, max: 1500),
      RangeKnob.ms('reset', 'Reset after', 1800, min: 600, max: 4000),
    ],
    demo: (context, k) => Sheet(
      padding: const EdgeInsets.fromLTRB(20, 10, 10, 10),
      child: Row(
        children: [
          const Expanded(
            child: Text(
              'HERON-42',
              maxLines: 1,
              style: TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
          ),
          CopyButton(
            text: 'HERON-42',
            duration: k.ms('duration'),
            resetAfter: k.ms('reset'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
CopyButton(
  text: 'HERON-42',
  duration: ${k.msCode('duration')},
  resetAfter: ${k.msCode('reset')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(CopyButton);
      await s.wait(3000);
    },
  ),
  MotionEntry(
    id: 'count-badge',
    name: 'Count badge',
    component: 'CountBadge',
    file: 'count_badge',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'The number rolls up or down with a small kick on each change, and the badge shrinks away at zero.',
    approach: 'The roll direction comes from comparing the old and new counts. A change counter keys a squash tween, so every update replays the kick even when they come quickly.',
    apis: ['AnimatedSwitcher', 'TweenAnimationBuilder', 'AnimatedSize'],
    performance: 'Small implicit animations. Safe on every tab of a bar.',
    accessibility: 'Announces the exact count even when the badge shows 99+.',
    curve: SpringCurve(damping: 0.36),
    curveName: 'SpringCurve(damping: 0.36)',
    keywords: ['notification', 'cart', 'unread', 'number'],
    hint: 'Add and remove items',
    knobs: const [
      RangeKnob('height', 'Height', 34, min: 18, max: 44, unit: ' px'),
      ColorKnob('color', 'Colour', Color(0xFFC32A5E)),
    ],
    state: 'int _items = 3;',
    demo: (context, k) => Hold(
      3,
      (context, count, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 190,
            child: Center(
              child: CountBadge(
                count: count,
                height: k.number('height'),
                color: k.color('color'),
                child: Container(
                  width: 108,
                  height: 108,
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    borderRadius: BorderRadius.circular(32),
                  ),
                  child: const Icon(Icons.shopping_bag_rounded, size: 52),
                ),
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton.filledTonal(
                tooltip: 'Remove one',
                onPressed: () => set(count > 0 ? count - 1 : 0),
                icon: const Icon(Icons.remove_rounded),
              ),
              const SizedBox(width: 10),
              IconButton.filled(
                tooltip: 'Add one',
                onPressed: () => set(count + 1),
                icon: const Icon(Icons.add_rounded),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
CountBadge(
  count: _items,
  height: ${k.numCode('height')},
  color: ${k.colorCode('color')},
  child: const Icon(Icons.shopping_bag_rounded, size: 40),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(Icons.add_rounded);
      await s.wait(500);
      await s.tap(Icons.add_rounded);
      await s.wait(700);
      for (var i = 0; i < 5; i++) {
        await s.tap(Icons.remove_rounded);
        await s.wait(120);
      }
      await s.wait(500);
      await s.tap(Icons.add_rounded);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'expanding-search',
    name: 'Expanding search',
    component: 'ExpandingSearch',
    file: 'expanding_search',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A search button opens into a field. The lens unwinds and its handle becomes the close button.',
    approach: 'AnimatedContainer handles the width on a spring curve. The icon is painted: the rim reels in from the handle joint, then the handle straightens and a second stroke completes the cross.',
    apis: [
      'AnimatedContainer',
      'TweenAnimationBuilder',
      'CustomPainter',
      'FocusNode',
    ],
    performance:
        'The width animation relayouts one text field for half a second.',
    accessibility: 'The button label switches between search and close. Focus moves into the field on opening, and the closed field cannot be reached.',
    curve: SpringCurve(damping: 0.8),
    curveName: 'SpringCurve(damping: 0.8)',
    keywords: ['find', 'field', 'expand', 'magnifier'],
    hint: 'Tap the lens',
    fullBleed: true,
    knobs: const [
      RangeKnob('width', 'Open width', 328, min: 200, max: 328, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 520, min: 200, max: 1600),
    ],
    demo: (context, k) => ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          SizedBox(
            height: 84,
            child: Stack(
              alignment: Alignment.center,
              children: [
                const Align(
                  alignment: Alignment.centerLeft,
                  child: Padding(
                    padding: EdgeInsets.only(left: 20),
                    child: Text(
                      'Recipes',
                      style: TextStyle(
                        fontSize: 26,
                        letterSpacing: -0.7,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
                Positioned(
                  right: 16,
                  left: 16,
                  child: ExpandingSearch(
                    key: const ValueKey('search'),
                    hintText: 'Search recipes',
                    width: k.number('width'),
                    duration: k.ms('duration'),
                  ),
                ),
              ],
            ),
          ),
          Expanded(
            child: GridView.count(
              crossAxisCount: 2,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              mainAxisSpacing: 12,
              crossAxisSpacing: 12,
              children: [
                for (var i = 0; i < 4; i++)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Scenery(i + 3),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
ExpandingSearch(
  hintText: 'Search recipes',
  width: ${k.numCode('width')},
  duration: ${k.msCode('duration')},
  onChanged: (query) {},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(const Offset(318, 42));
      await s.wait(700);
      await s.type(TextField, 'lemon', perKey: 110);
      await s.wait(350);
      await s.tap(const Offset(318, 42));
      await s.wait(250);
      await s.tap(const Offset(318, 42));
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'loading-to-success',
    name: 'Status button',
    component: 'StatusButton',
    file: 'status_button',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The button closes into a spinner, then reopens with the result. Failure shakes it and offers another try.',
    approach: 'The phase decides width, colour, label and mark, and AnimatedContainer moves between them. Collapsing eases, reopening springs. Controllers are used only for the spinner and the shake.',
    apis: [
      'AnimatedContainer',
      'AnimatedSwitcher',
      'AnimationController',
      'CustomPainter',
    ],
    performance: 'The spinner ticker runs only while loading. Labels are laid out at full width and clipped, so they never wrap.',
    accessibility: 'A live region announces loading and the outcome. It is disabled while busy and enabled again on failure.',
    curve: SpringCurve(damping: 0.68),
    curveName: 'SpringCurve(damping: 0.68)',
    keywords: ['submit', 'progress', 'loading', 'async'],
    hint: 'Submit. The first try fails',
    knobs: const [
      RangeKnob('width', 'Width', 250, min: 160, max: 300, unit: ' px'),
      RangeKnob('height', 'Height', 60, min: 48, max: 76, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 460, min: 200, max: 1400),
    ],
    state: 'ButtonPhase _phase = ButtonPhase.idle;',
    demo: (context, k) => Hold<(ButtonPhase, int)>(
      (ButtonPhase.idle, 0),
      (context, state, set) => StatusButton(
        phase: state.$1,
        label: 'Publish',
        successLabel: 'Published',
        width: k.number('width'),
        height: k.number('height'),
        duration: k.ms('duration'),
        onPressed: () {
          final attempt = state.$2 + 1;
          set((ButtonPhase.loading, attempt));
          Future<void>.delayed(
            const Duration(milliseconds: 1500),
            () => set((
              attempt.isOdd ? ButtonPhase.failure : ButtonPhase.success,
              attempt,
            )),
          );
        },
      ),
    ),
    code: (k) =>
        '''
StatusButton(
  phase: _phase,
  label: 'Publish',
  successLabel: 'Published',
  width: ${k.numCode('width')},
  height: ${k.numCode('height')},
  duration: ${k.msCode('duration')},
  onPressed: () async {
    setState(() => _phase = ButtonPhase.loading);
    await Future<void>.delayed(const Duration(seconds: 2)); // your request
    if (mounted) setState(() => _phase = ButtonPhase.success);
  },
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(StatusButton);
      await s.wait(2900);
      await s.tap(StatusButton);
      await s.wait(2700);
    },
  ),
  MotionEntry(
    id: 'swipe-action',
    name: 'Swipe action tile',
    component: 'SwipeActionTile',
    file: 'swipe_action_tile',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The action stays grey until the swipe will count, then colour floods out from the icon as it jumps.',
    approach: 'Drag distance is an unbounded controller. Crossing the threshold flips a flag that springs the flood radius and icon scale, so the feedback is tied to the decision and not to the distance.',
    apis: [
      'GestureDetector',
      'SpringSimulation',
      'CustomPainter',
      'SizeTransition',
    ],
    performance: 'The row is a cached child that only translates. Tracks are built during a swipe and not before.',
    accessibility: 'Both actions are custom semantic actions, so they are reachable without swiping.',
    keywords: ['dismiss', 'archive', 'delete', 'list', 'mail'],
    hint: 'Swipe a row either way',
    fullBleed: true,
    knobs: const [
      RangeKnob('threshold', 'Threshold', 84, min: 50, max: 160, unit: ' px'),
      RangeKnob('radius', 'Corner radius', 16, min: 0, max: 28, unit: ' px'),
    ],
    demo: (context, k) => Hold<List<int>>(
      const [0, 1, 2, 3],
      (context, rows, set) => ListView(
        padding: const EdgeInsets.all(16),
        children: [
          for (final row in rows)
            Padding(
              key: ValueKey(row),
              padding: const EdgeInsets.only(bottom: 10),
              child: SwipeActionTile(
                threshold: k.number('threshold'),
                radius: k.number('radius'),
                startAction: SwipeAction(
                  icon: Icons.push_pin_rounded,
                  label: 'Pin',
                  color: const Color(0xFF2C5FD6),
                  onTriggered: () {},
                ),
                endAction: SwipeAction(
                  icon: Icons.archive_rounded,
                  label: 'Archive',
                  color: const Color(0xFF0C7A69),
                  removesTile: true,
                  onTriggered: () => set([...rows]..remove(row)),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Row(
                    children: [
                      ClipOval(
                        child: SizedBox.square(
                          dimension: 48,
                          child: Portrait(row),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              const ['Dario', 'Lena', 'Kofi', 'Maren'][row],
                              style: const TextStyle(
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            Text(
                              const [
                                'The oven is fixed, come over',
                                'Found the missing valve',
                                'Last bus leaves at 1:10',
                                'Water is four degrees. Perfect',
                              ][row],
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    ),
    code: (k) =>
        '''
SwipeActionTile(
  threshold: ${k.numCode('threshold')},
  radius: ${k.numCode('radius')},
  endAction: SwipeAction(
    icon: Icons.archive_rounded,
    label: 'Archive',
    color: Colors.teal,
    removesTile: true,
    onTriggered: () {}, // remove the row from your list
  ),
  child: const ListTile(title: Text('Found the missing valve')),
)''',
    script: (s) async {
      await s.wait(300);
      await s.drag('Lena', const Offset(125, 0), ms: 700, settle: 160);
      await s.wait(700);
      await s.drag(
        const Offset(290, 220),
        const Offset(-150, 0),
        ms: 800,
        settle: 160,
      );
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'hold-to-confirm',
    name: 'Hold to confirm',
    component: 'HoldToConfirm',
    file: 'hold_to_confirm',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Hold to fill the button; let go early and it drains. The label changes colour at the moving edge.',
    approach: 'Pointer down runs the controller forward and pointer up reverses it, faster. The face is drawn twice and the coloured copy is clipped to the fill, so the text inverts precisely where the liquid meets it.',
    apis: ['Listener', 'AnimationController', 'CustomClipper', 'ClipPath'],
    performance: 'One clip path per frame while held.',
    accessibility: 'Assistive technology confirms with a long-press action instead of a timed hold. The hold time stays in place under reduced motion, because it is a safeguard.',
    keywords: ['delete', 'destructive', 'long press', 'safety'],
    hint: 'Let go early first, then hold',
    knobs: const [
      RangeKnob.ms('hold', 'Hold time', 1400, min: 500, max: 3000),
      ColorKnob('color', 'Colour', Color(0xFFD9481F)),
    ],
    demo: (context, k) => HoldToConfirm(
      label: 'Hold to delete',
      confirmedLabel: 'Deleted',
      width: 270,
      height: 64,
      holdDuration: k.ms('hold'),
      color: k.color('color'),
      onConfirmed: () {},
    ),
    code: (k) =>
        '''
HoldToConfirm(
  label: 'Hold to delete',
  confirmedLabel: 'Deleted',
  holdDuration: ${k.msCode('hold')},
  color: ${k.colorCode('color')},
  onConfirmed: () {},
)''',
    script: (s) async {
      await s.wait(200);
      await s.hold(HoldToConfirm, 750);
      await s.wait(550);
      await s.hold(HoldToConfirm, 1650);
      await s.wait(1700);
    },
  ),
];
