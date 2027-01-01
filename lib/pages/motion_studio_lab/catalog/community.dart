import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.community;

Widget _note(int seed, String name, String text, {double avatar = 30}) =>
    Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox.square(
            dimension: avatar,
            child: ClipOval(child: Portrait(seed)),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  name,
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(text, style: const TextStyle(fontSize: 14, height: 1.3)),
              ],
            ),
          ),
        ],
      ),
    );

final List<MotionEntry> communityEntries = [
  MotionEntry(
    id: 'reply-thread',
    name: 'Reply thread',
    component: 'ReplyThread',
    file: 'reply_thread',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Open the replies and a line grows down from the comment, handing over each reply as it gets there.',
    approach: 'One value runs from closed to open and every reply reads its own overlapping stretch of it. Each row draws its piece of the line as a single path, so a translucent line has no dark joints.',
    apis: ['TweenAnimationBuilder', 'Align.heightFactor', 'CustomPainter'],
    performance: 'Replies are not built at all while closed. For very long threads, load more in pages.',
    accessibility: 'The button says how many replies there are. Closed replies are out of the semantics tree.',
    keywords: ['comments', 'discussion', 'nested', 'tree', 'conversation'],
    hint: 'Open the replies',
    knobs: const [
      RangeKnob.ms('per', 'Per reply', 170, min: 60, max: 400),
      RangeKnob('indent', 'Indent', 34, min: 30, max: 52, unit: ' px'),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 312,
          height: 340,
          child: SingleChildScrollView(
            child: ReplyThread(
              open: open,
              onOpenChanged: set,
              perReply: k.ms('per'),
              indent: k.number('indent'),
              root: _note(
                1,
                'Mara',
                'Did anyone else read the last chapter twice?',
                avatar: 36,
              ),
              replies: [
                _note(0, 'Tobi', 'Three times. The bell changes everything.'),
                _note(4, 'Lena', 'I went back for the ninth stone.'),
                _note(3, 'Aron', 'No spoilers please, I’m on page 40!'),
              ],
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
ReplyThread(
  open: _open,
  onOpenChanged: (v) => setState(() => _open = v),
  perReply: ${k.msCode('per')},
  indent: ${k.numCode('indent')},
  root: const Text('Did anyone else read it twice?'),
  replies: const [
    Padding(padding: EdgeInsets.all(16), child: Text('Three times.')),
    Padding(padding: EdgeInsets.all(16), child: Text('No spoilers!')),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('3 replies');
      await s.wait(1700);
      await s.tap('Hide replies');
      await s.wait(900);
      await s.tap('3 replies');
      await s.wait(1400);
    },
  ),
  MotionEntry(
    id: 'member-circle',
    name: 'Member circle',
    component: 'MemberCircle',
    file: 'member_circle',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'People around a table. When someone joins, everybody shuffles along to make a place.',
    approach: 'A seat is an angle, and each person has a spring that follows theirs. Changing the number of seats moves every angle a little, which is all the shuffling is. People who leave stay until they have faded.',
    apis: ['SpringBuilder', 'Transform.translate', 'Stack'],
    performance:
        'Transforms over cached avatars. Best with up to a dozen people.',
    accessibility: 'Announces the number of members and each name.',
    keywords: ['club', 'group', 'join', 'avatars', 'team', 'participants'],
    hint: 'Join and leave',
    knobs: const [
      RangeKnob('avatar', 'Avatars', 52, min: 36, max: 62, unit: ' px'),
      RangeKnob('size', 'Circle', 250, min: 200, max: 270, unit: ' px'),
    ],
    state: 'int _people = 4;',
    demo: (context, k) => Hold<int>(
      4,
      (context, n, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MemberCircle(
              size: k.number('size'),
              avatarSize: k.number('avatar'),
              center: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '$n',
                    style: const TextStyle(
                      fontFamily: Fonts.serif,
                      fontSize: 38,
                      height: 1.1,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const Text('reading', style: TextStyle(fontSize: 14)),
                ],
              ),
              members: [
                for (var i = 0; i < n; i++)
                  CircleMember(
                    id: i,
                    name: 'Reader ${i + 1}',
                    avatar: Portrait(i),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextButton(
                  onPressed: n > 1 ? () => set(n - 1) : null,
                  child: const Text('Leave'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: n < 9 ? () => set(n + 1) : null,
                  child: const Text('Join'),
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
  onTap: () => setState(() => _people++),
  child: MemberCircle(
    size: ${k.numCode('size')},
    avatarSize: ${k.numCode('avatar')},
    center: Text('\$_people'),
    members: [
      for (var i = 0; i < _people; i++)
        CircleMember(
          id: i,
          name: 'Reader \$i',
          avatar: ColoredBox(color: Colors.primaries[i % 18]),
        ),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Join');
      await s.wait(900);
      await s.tap('Join');
      await s.wait(260);
      await s.tap('Join');
      await s.wait(1000);
      await s.tap('Leave');
      await s.wait(900);
      await s.tap('Leave');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'star-rating',
    name: 'Star rating',
    component: 'StarRating',
    file: 'star_rating',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Wipe across the stars and the colour follows your finger, each star giving a hop as it is reached.',
    approach: 'Fill and hop are separate. The fill is a clip over the star, taking a little longer for stars further along. The hop is a loose spring that only cares whether the star is on.',
    apis: ['TweenAnimationBuilder', 'SpringBuilder', 'CustomPainter'],
    performance: 'A handful of tiny painters.',
    accessibility: 'One slider that reads “3.5 of 5” and moves by half a star. Leave out onChanged and it becomes plain information.',
    keywords: ['review', 'feedback', 'score', 'half star', 'rate'],
    hint: 'Wipe across the stars',
    knobs: const [
      RangeKnob('size', 'Star', 46, min: 30, max: 54, unit: ' px'),
      ColorKnob('color', 'Colour', Color(0xFFE8A317)),
    ],
    state: 'double _stars = 0;',
    demo: (context, k) => Hold<double>(
      0,
      (context, stars, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Sheet(
          padding: const EdgeInsets.fromLTRB(16, 22, 16, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                stars == 0 ? 'How was it?' : stars.toStringAsFixed(1),
                style: const TextStyle(
                  fontFamily: Fonts.serif,
                  fontSize: 25,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 12),
              StarRating(
                value: stars,
                onChanged: set,
                size: k.number('size'),
                color: k.color('color'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
StarRating(
  value: _stars,
  onChanged: (v) => setState(() => _stars = v),
  size: ${k.numCode('size')},
  color: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(StarRating, at: const Alignment(0.45, 0));
      await s.wait(900);
      await s.path(
        StarRating,
        const [Offset(-150, 0), Offset(84, 0)],
        at: const Alignment(0.4, 0),
        ms: 800,
        settle: 100,
      );
      await s.wait(700);
      await s.tap(StarRating, at: const Alignment(0.95, 0));
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'poll-bars',
    name: 'Poll results',
    component: 'PollBars',
    file: 'poll_bars',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'Vote and the answers become the result. Bars run out behind the text and the shares count up with them.',
    approach: 'Bars and numbers read the same animated values, so they can never disagree. When more votes arrive, every bar moves on from where it is.',
    apis: ['ValuesBuilder', 'CustomPainter', 'SpringBuilder'],
    performance: 'One animation for the whole poll.',
    accessibility: 'Each answer is a button with its share, and your own is marked as selected and ticked.',
    keywords: ['vote', 'survey', 'percent', 'question', 'club'],
    hint: 'Cast your vote',
    knobs: const [
      RangeKnob.ms('duration', 'Growth', 760, min: 250, max: 1800),
      RangeKnob('radius', 'Corners', 14, min: 0, max: 26, unit: ' px'),
    ],
    state: 'int? _vote;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, vote, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 304,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'What do we read next?',
                style: TextStyle(
                  fontFamily: Fonts.serif,
                  fontSize: 22,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 14),
              PollBars(
                options: const ['Low Tide', 'Paper Boats', 'Winter Keys'],
                votes: [
                  for (final (i, v) in const [14, 9, 5].indexed)
                    v + (i == vote ? 6 : 0),
                ],
                chosen: vote,
                onVote: set,
                radius: k.number('radius'),
                duration: k.ms('duration'),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
PollBars(
  options: const ['Low Tide', 'Paper Boats'],
  votes: [14 + (_vote == 0 ? 1 : 0), 9 + (_vote == 1 ? 1 : 0)],
  chosen: _vote,
  onVote: (i) => setState(() => _vote = i),
  radius: ${k.numCode('radius')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Paper Boats');
      await s.wait(1500);
      await s.tap('Winter Keys');
      await s.wait(1200);
      await s.tap('Low Tide');
      await s.wait(1200);
    },
  ),
];
