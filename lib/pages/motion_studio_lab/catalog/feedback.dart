import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.feedback;

Widget _notice(int seed, String who, String what, String when) => Padding(
  padding: const EdgeInsets.symmetric(horizontal: 14),
  child: Row(
    children: [
      SizedBox.square(dimension: 38, child: ClipOval(child: Portrait(seed))),
      const SizedBox(width: 12),
      Expanded(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              who,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
            ),
            Text(
              what,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14),
            ),
          ],
        ),
      ),
      const SizedBox(width: 8),
      Text(when, style: const TextStyle(fontSize: 12)),
    ],
  ),
);

final List<MotionEntry> feedbackEntries = [
  MotionEntry(
    id: 'notice-stack',
    name: 'Notice stack',
    component: 'NoticeStack',
    file: 'notice_stack',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Updates that belong together sit in a short stack. Tap and they spread out into a list.',
    approach: 'Each notice blends between a place in the stack and a place in the list. Springs get a little slower towards the back, which makes the stack open from the front without any delays.',
    apis: ['SpringBuilder', 'Positioned', 'Material', 'Transform.scale'],
    performance: 'Suits the dozen updates of one group. Use a lazy list for a whole inbox.',
    accessibility: 'The closed stack is one button that says how many notices it holds. Rows grow with the text size.',
    keywords: [
      'notifications',
      'group',
      'inbox',
      'cards',
      'collapse',
      'updates',
    ],
    hint: 'Tap the stack',
    knobs: const [
      RangeKnob('peek', 'Peek', 9, min: 4, max: 18, unit: ' px'),
      RangeKnob('gap', 'Gap', 8, min: 2, max: 16, unit: ' px'),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          child: NoticeStack(
            open: open,
            onOpenChanged: set,
            itemHeight: 68,
            peek: k.number('peek'),
            gap: k.number('gap'),
            notices: [
              _notice(1, 'Mara', 'replied to your note', '2 min'),
              _notice(0, 'Tobi', 'started The Salt Road', '1 h'),
              _notice(3, 'Aron', 'added Low Tide to a list', '3 h'),
              _notice(4, 'Lena', 'finished chapter nine', '5 h'),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
NoticeStack(
  open: _open,
  onOpenChanged: (v) => setState(() => _open = v),
  peek: ${k.numCode('peek')},
  gap: ${k.numCode('gap')},
  notices: const [
    ListTile(title: Text('Mara replied')),
    ListTile(title: Text('Tobi started a book')),
    ListTile(title: Text('Aron made a list')),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(NoticeStack);
      await s.wait(1300);
      await s.tap(NoticeStack);
      await s.wait(900);
      await s.tap(NoticeStack);
      await s.wait(180);
      await s.tap(NoticeStack);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'connection-strip',
    name: 'Connection strip',
    component: 'ConnectionStrip',
    file: 'connection_strip',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'When the connection drops, a strip slides in and a cable comes apart. Back online it plugs in, sparks and leaves.',
    approach: 'Showing, joining and lingering are three controllers, so a connection that flickers reverses each from where it is. The strip only leaves if there is still a connection at the end of its stay.',
    apis: ['AnimationController', 'AnimationStatusListener', 'CustomPainter'],
    performance: 'Takes no space and runs nothing while online.',
    accessibility: 'The label is a live region. Reduced motion removes the movement but not the time to read.',
    keywords: [
      'offline',
      'network',
      'internet',
      'reconnect',
      'banner',
      'status',
    ],
    hint: 'Pull the plug',
    knobs: const [
      RangeKnob.ms('linger', 'Stays for', 1500, min: 600, max: 3500),
      RangeKnob('height', 'Height', 48, min: 40, max: 64, unit: ' px'),
    ],
    state: 'bool _online = true;',
    demo: (context, k) => Hold<bool>(
      true,
      (context, online, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          height: 300,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(24),
            child: ColoredBox(
              color: Theme.of(context).colorScheme.surface,
              child: Column(
                children: [
                  ConnectionStrip(
                    online: online,
                    linger: k.ms('linger'),
                    height: k.number('height'),
                  ),
                  Expanded(
                    child: ClipRect(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(22, 22, 22, 0),
                        child: SingleChildScrollView(
                          physics: const NeverScrollableScrollPhysics(),
                          child: Text(
                            Prose.pages[1],
                            style: Prose.style(context, 17),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(10),
                    child: TextButton(
                      onPressed: () => set(!online),
                      child: Text(online ? 'Pull the plug' : 'Reconnect'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  mainAxisSize: MainAxisSize.min,
  children: [
    ConnectionStrip(
      online: _online,
      linger: ${k.msCode('linger')},
      height: ${k.numCode('height')},
    ),
    TextButton(
      onPressed: () => setState(() => _online = !_online),
      child: const Text('Toggle'),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Pull the plug');
      await s.wait(1500);
      await s.tap('Reconnect');
      await s.wait(2900);
    },
  ),
  MotionEntry(
    id: 'plane-send',
    name: 'Paper plane',
    component: 'PlaneSend',
    file: 'plane_send',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Your note folds its corners, halves itself into a plane, backs up a touch and flies off.',
    approach: 'Each half of the sheet is one four-cornered shape. Folding only moves its corners, so the rectangle becomes a wing without swapping pictures. Turning and flying overlap the last fold.',
    apis: ['AnimationController', 'CustomPainter', 'Path', 'Interval'],
    performance: 'Under a dozen polygons per frame.',
    accessibility: 'Put the outcome in the widget that takes the place of the note, as here. With reduced motion it appears at once.',
    keywords: ['message', 'report', 'feedback', 'send', 'submit', 'fly'],
    hint: 'Send the note',
    knobs: const [
      RangeKnob.ms('duration', 'Fold and fly', 1700, min: 800, max: 3200),
    ],
    state: 'bool _sent = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, sent, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          height: 320,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              PlaneSend(
                sent: sent,
                duration: k.ms('duration'),
                after: Semantics(
                  liveRegion: true,
                  child: const Text(
                    'On its way',
                    style: TextStyle(
                      fontFamily: Fonts.serif,
                      fontSize: 24,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                child: const Padding(
                  padding: EdgeInsets.all(22),
                  child: Text(
                    'Page 40 is missing its last line. Lovely book otherwise!',
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontFamily: Fonts.serif,
                      fontSize: 18,
                      height: 1.4,
                      color: Color(0xFF33261C),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: () => set(!sent),
                child: Text(sent ? 'Write another' : 'Send'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _sent = !_sent),
  child: PlaneSend(
    sent: _sent,
    duration: ${k.msCode('duration')},
    after: const Text('On its way'),
    child: const Center(child: Text('Page 40 is missing a line.')),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Send');
      await s.wait(2500);
      await s.tap('Write another');
      await s.wait(900);
    },
  ),
];
