part of 'profile.dart';

final List<MotionEntry> _profileEntriesP1 = [
  MotionEntry(
    id: 'profile-avatar-entrance',
    name: 'Avatar reveal',
    component: 'AvatarReveal',
    file: 'avatar_reveal',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.explicit,
    summary: 'The picture springs up, a gradient ring sweeps round it, and a badge lands last.',
    approach: 'Three overlapping intervals on one controller. The ring rotates as it is drawn, so its start point travels as well as its end.',
    apis: [
      'AnimationController',
      'Interval',
      'SweepGradient',
      'ScaleTransition',
    ],
    performance: 'Transitions drive the picture and badge without rebuilds. The ring is one arc.',
    accessibility: 'Reduced motion shows the finished avatar. Give the picture its own semantic label.',
    replayOnTune: true,
    curve: SpringCurve(),
    curveName: 'SpringCurve()',
    keywords: ['story ring', 'photo'],
    knobs: const [
      RangeKnob('size', 'Size', 164, min: 72, max: 220, unit: ' px'),
      RangeKnob('ring', 'Ring', 5, min: 2, max: 12, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 1300, min: 500, max: 3000),
    ],
    demo: (context, k) => AvatarReveal(
      size: k.number('size'),
      ringWidth: k.number('ring'),
      duration: k.ms('duration'),
      badge: Container(
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: const Color(0xFF2C5FD6),
          shape: BoxShape.circle,
          border: Border.all(color: _c.stage, width: 4),
        ),
        child: const Icon(Icons.check_rounded, size: 18, color: Colors.white),
      ),
      child: const Portrait(0),
    ),
    code: (k) =>
        '''
AvatarReveal(
  size: ${k.numCode('size')},
  ringWidth: ${k.numCode('ring')},
  duration: ${k.msCode('duration')},
  badge: const Icon(Icons.verified_rounded),
  child: Image.network('https://example.com/avatar.jpg', fit: BoxFit.cover),
)''',
    script: (s) => s.wait(2200),
  ),
  MotionEntry(
    id: 'profile-avatar-expansion',
    name: 'Expandable avatar',
    component: 'ExpandableAvatar',
    file: 'expandable_avatar',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Tap an avatar to grow it into a portrait. Drag the portrait anywhere to throw it back where it came from.',
    approach: 'A PopupRoute carries the avatar on the overlay. Its rectangle and corner radius run from circle to rounded square on a spring, and the drag offset is added on top, so closing mid-drag returns in a straight line.',
    apis: ['PopupRoute', 'Rect.lerp', 'ClipRRect', 'GestureDetector'],
    performance: 'One clipped child moves on the overlay. The original keeps its layout slot, so the page never reflows.',
    accessibility: 'Announced as a button with an image role. The barrier has a close label, and system back works.',
    curve: SpringCurve(damping: 0.78),
    curveName: 'SpringCurve(damping: 0.78)',
    keywords: ['photo viewer', 'zoom', 'collapse', 'hero'],
    hint: 'Tap the photo, then drag it away',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 460, min: 200, max: 1400),
      RangeKnob('radius', 'Expanded radius', 28, min: 0, max: 80, unit: ' px'),
    ],
    demo: (context, k) => Center(
      child: Sheet(
        padding: const EdgeInsets.all(22),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ExpandableAvatar(
              key: const ValueKey('avatar'),
              duration: k.ms('duration'),
              expandedRadius: k.number('radius'),
              caption: const Text(
                'Ines Okafor, studio day',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600,
                ),
              ),
              child: const Portrait(3),
            ),
            const SizedBox(width: 16),
            const Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Ines Okafor',
                    style: TextStyle(
                      fontSize: 20,
                      letterSpacing: -0.4,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text('Ceramics, Porto'),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
ExpandableAvatar(
  size: 84,
  duration: ${k.msCode('duration')},
  expandedRadius: ${k.numCode('radius')},
  caption: const Text('Ines Okafor'),
  child: Image.network('https://example.com/avatar.jpg', fit: BoxFit.cover),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('avatar');
      await s.wait(1000);
      await s.path(const Offset(180, 190), [
        const Offset(40, 50),
        const Offset(-30, 150),
      ], ms: 420);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'profile-header-collapse',
    name: 'Collapsing profile header',
    component: 'CollapsingProfileHeader',
    file: 'collapsing_profile_header',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Cover, avatar and name fold into a compact app bar as the page scrolls, tracking the finger exactly.',
    approach: 'A pinned SliverPersistentHeader maps its shrink offset to a 0 to 1 value, and every position, size and opacity is a lerp of it. There is no controller, so nothing can drift out of sync with the scroll.',
    apis: ['SliverPersistentHeaderDelegate', 'CustomScrollView', 'lerpDouble'],
    performance: 'Only the header rebuilds during scroll. The cover is clipped, not resized, so images are not resampled.',
    accessibility: 'The motion is the scroll itself and is safe under reduced motion. The parallax on the cover is removed.',
    keywords: ['sliver', 'app bar', 'cover', 'scroll'],
    hint: 'Scroll the page',
    fullBleed: true,
    knobs: const [
      RangeKnob(
        'height',
        'Expanded height',
        256,
        min: 200,
        max: 320,
        unit: ' px',
      ),
      RangeKnob('avatar', 'Avatar', 96, min: 64, max: 124, unit: ' px'),
    ],
    demo: (context, k) => ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: CustomScrollView(
        slivers: [
          CollapsingProfileHeader(
            name: 'Tomas Lindqvist',
            subtitle: 'Field recordist, Gothenburg',
            expandedHeight: k.number('height'),
            avatarSize: k.number('avatar'),
            cover: const Scenery(1),
            avatar: const Portrait(4),
            trailing: IconButton(
              tooltip: 'More',
              onPressed: () {},
              icon: const Icon(Icons.more_horiz_rounded),
            ),
          ),
          SliverList.builder(
            itemCount: 10,
            itemBuilder: (context, i) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox.square(dimension: 54, child: Scenery(i)),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          const [
                            'Harbour, 5 a.m.',
                            'Ice on the canal',
                            'Tram depot',
                            'Rain on tin',
                            'Two ferries',
                          ][i % 5],
                          style: const TextStyle(fontWeight: FontWeight.w600),
                        ),
                        Text('${3 + i % 4} min ${10 + i * 4} s'),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
CustomScrollView(
  slivers: [
    CollapsingProfileHeader(
      name: 'Tomas Lindqvist',
      subtitle: 'Field recordist',
      expandedHeight: ${k.numCode('height')},
      avatarSize: ${k.numCode('avatar')},
      cover: Image.asset('assets/cover.jpg', fit: BoxFit.cover),
      avatar: Image.asset('assets/avatar.jpg', fit: BoxFit.cover),
    ),
    SliverList.builder(itemBuilder: (context, i) => ListTile(title: Text('\$i'))),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.drag(const Offset(180, 340), const Offset(0, -260), ms: 1300);
      await s.wait(500);
      await s.drag(const Offset(180, 120), const Offset(0, 260), ms: 1200);
      await s.wait(500);
    },
  ),
  MotionEntry(
    id: 'follow-button',
    name: 'Follow button',
    component: 'FollowButton',
    file: 'follow_button',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'Fill, border, width, icon and label all change in one move, and the button gives a little under the finger.',
    approach: 'AnimatedContainer handles the surface and AnimatedSize the width. Outgoing text is positioned absolutely during the swap, so it cannot hold the old width open. The press uses a spring that keeps its velocity if you tap repeatedly.',
    apis: [
      'AnimatedContainer',
      'AnimatedSize',
      'AnimatedSwitcher',
      'SpringSimulation',
    ],
    performance: 'Implicit animations only; idle buttons cost nothing. Safe to use in every row of a list.',
    accessibility: 'Exposed as a toggle with its current label. The 48 px default height meets touch target guidance.',
    curve: MotionCurves.enter,
    curveName: 'MotionCurves.enter',
    keywords: ['subscribe', 'unfollow', 'toggle'],
    hint: 'Tap to follow',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 380, max: 1200),
      ColorKnob('color', 'Colour', Color(0xFFD9481F)),
    ],
    state: 'bool _following = false;',
    demo: (context, k) => Hold(
      false,
      (context, following, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const ClipOval(
              child: SizedBox.square(dimension: 92, child: Portrait(2)),
            ),
            const SizedBox(height: 14),
            const Text(
              'Wren Adeyemi',
              style: TextStyle(
                fontSize: 21,
                letterSpacing: -0.4,
                fontWeight: FontWeight.w700,
              ),
            ),
            const Text('Letterpress and loud colours'),
            const SizedBox(height: 18),
            FollowButton(
              following: following,
              onChanged: set,
              duration: k.ms('duration'),
              color: k.color('color'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
FollowButton(
  following: _following,
  onChanged: (value) => setState(() => _following = value),
  duration: ${k.msCode('duration')},
  color: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(FollowButton);
      await s.wait(1100);
      await s.tap(FollowButton);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'statistics-counter',
    name: 'Rolling counter',
    component: 'RollingCounter',
    file: 'rolling_counter',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Digits roll to their new value one column after another, with soft edges as they pass.',
    approach: 'Each digit is its own TweenAnimationBuilder over a position on a virtual wheel. Columns are keyed by place value, so the units column stays the units column when the number grows a digit.',
    apis: ['TweenAnimationBuilder', 'ShaderMask', 'FontFeature.tabularFigures'],
    performance: 'Each column draws at most two glyphs. The ShaderMask creates one small layer per digit.',
    accessibility: 'The whole number is announced once; individual digits are hidden from semantics.',
    curve: MotionCurves.enter,
    curveName: 'MotionCurves.enter',
    replayOnTune: true,
    keywords: ['odometer', 'number', 'stats', 'ticker'],
    hint: 'Change the number',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 900, min: 200, max: 2500),
      RangeKnob('delay', 'Digit delay', 0.14, min: 0, max: 0.5, decimals: 2),
    ],
    state: 'int _followers = 12840;',
    demo: (context, k) => Hold(
      12840,
      (context, value, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Followers', style: TextStyle(fontSize: 16)),
            RollingCounter(
              value: value,
              duration: k.ms('duration'),
              digitDelay: k.number('delay'),
              style: const TextStyle(
                fontSize: 62,
                letterSpacing: -2,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              alignment: WrapAlignment.center,
              children: [
                FilledButton.tonal(
                  onPressed: () => set(value > 1500 ? value - 1287 : value),
                  child: const Text('Lose some'),
                ),
                FilledButton(
                  onPressed: () => set(value + 3659),
                  child: const Text('Gain some'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
RollingCounter(
  value: _followers,
  duration: ${k.msCode('duration')},
  digitDelay: ${k.numCode('delay', 2)},
  style: Theme.of(context).textTheme.displayMedium,
)''',
    script: (s) async {
      await s.wait(1700);
      await s.tap('Gain some');
      await s.wait(1700);
      await s.tap('Lose some');
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'achievement-unlock',
    name: 'Achievement unlock',
    component: 'AchievementBadge',
    file: 'achievement_badge',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A locked medal rattles, spins one and a half turns to its earned face, throws off rays and catches the light.',
    approach: 'Rattle, spin, lift, rays and shine are intervals of one controller. The visible face is chosen from the sign of the cosine of the angle, which also decides when to mirror the reverse side.',
    apis: [
      'Matrix4.rotateY',
      'AnimationController',
      'CustomPainter',
      'ShaderMask',
    ],
    performance: 'Two painters under one AnimatedBuilder for under two seconds. The shine mask exists only while it crosses.',
    accessibility: 'Announces the achievement name and whether it is locked. Reduced motion swaps the face directly.',
    keywords: ['badge', 'medal', 'reward', 'gamification', '3d'],
    hint: 'Unlock it',
    knobs: const [
      RangeKnob('size', 'Size', 150, min: 90, max: 180, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 1700, min: 800, max: 3600),
    ],
    state: 'bool _unlocked = false;',
    demo: (context, k) => Hold(
      false,
      (context, unlocked, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 256,
            child: OverflowBox(
              maxHeight: 320,
              child: AchievementBadge(
                unlocked: unlocked,
                icon: Icons.local_fire_department_rounded,
                size: k.number('size'),
                duration: k.ms('duration'),
                semanticLabel: '30 day streak',
              ),
            ),
          ),
          const Text(
            '30 day streak',
            style: TextStyle(
              fontSize: 21,
              letterSpacing: -0.4,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: () => set(!unlocked),
            child: Text(unlocked ? 'Lock again' : 'Unlock'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
AchievementBadge(
  unlocked: _unlocked,
  icon: Icons.local_fire_department_rounded,
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  semanticLabel: '30 day streak',
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Unlock');
      await s.wait(2600);
    },
  ),
  MotionEntry(
    id: 'progress-ring',
    name: 'Progress ring',
    component: 'ProgressRing',
    file: 'progress_ring',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'A gradient ring sweeps to its value with a lit leading cap, and the centre counts along with it.',
    approach: 'TweenAnimationBuilder moves from the current value to the next. The gradient is remapped to the visible arc on each frame, so the tip always has the brightest colour.',
    apis: ['TweenAnimationBuilder', 'CustomPainter', 'SweepGradient'],
    performance: 'A single CustomPaint. The blurred cap shadow is small and only drawn above zero.',
    accessibility: 'Reports a label and percentage. The animated centre is hidden from semantics so it is not read while counting.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    replayOnTune: true,
    keywords: ['circular', 'goal', 'activity', 'percent'],
    hint: 'Set a new value',
    knobs: const [
      RangeKnob('stroke', 'Stroke', 20, min: 6, max: 34, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 1100, min: 300, max: 3000),
    ],
    state: 'double _progress = 0.72;',
    demo: (context, k) => Hold(
      0.72,
      (context, value, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ProgressRing(
            value: value,
            size: 216,
            strokeWidth: k.number('stroke'),
            duration: k.ms('duration'),
            colors: const [Color(0xFFFFB07A), Color(0xFFD9481F)],
            builder: (context, v) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '${(v * 100).round()}%',
                  style: const TextStyle(
                    fontSize: 44,
                    height: 1.1,
                    letterSpacing: -1.5,
                    fontWeight: FontWeight.w800,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
                const Text('profile complete'),
              ],
            ),
          ),
          const SizedBox(height: 22),
          Wrap(
            spacing: 8,
            children: [
              for (final v in const [0.25, 0.72, 1.0])
                FilledButton.tonal(
                  onPressed: () => set(v),
                  child: Text('${(v * 100).round()}'),
                ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
ProgressRing(
  value: _progress,
  strokeWidth: ${k.numCode('stroke')},
  duration: ${k.msCode('duration')},
  colors: const [Color(0xFFFFB07A), Color(0xFFD9481F)],
  builder: (context, value) => Text('\${(value * 100).round()}%'),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.tap('100');
      await s.wait(1400);
      await s.tap('25');
      await s.wait(1400);
    },
  ),
  MotionEntry(
    id: 'profile-edit-morph',
    name: 'Inline edit morph',
    component: 'InlineEditMorph',
    file: 'inline_edit_morph',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Profile details turn into a form where they stand. Fields grow around the text, which does not move a pixel out of line.',
    approach: 'Each row always contains the same TextField, read-only until editing starts. Only the surrounding container animates, with every row delayed a little more than the last.',
    apis: [
      'AnimatedContainer',
      'AnimatedDefaultTextStyle',
      'TextField.readOnly',
    ],
    performance: 'Rows relayout as their padding changes. Fine for a dozen fields; split longer forms.',
    accessibility: 'Fields keep their labels in both modes and only accept focus while editing.',
    keywords: ['form', 'edit profile', 'inline'],
    hint: 'Press Edit',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 420, max: 1400),
      RangeKnob('stagger', 'Stagger', 0.18, min: 0, max: 0.6, decimals: 2),
    ],
    state: '''
bool _editing = false;
final _name = TextEditingController(text: 'Ines Okafor');
final _city = TextEditingController(text: 'Porto');''',
    demo: (context, k) => Keep(
      create: (_) => [
        for (final v in const ['Ines Okafor', 'ines@okafor.studio', 'Porto'])
          TextEditingController(text: v),
      ],
      dispose: (list) {
        for (final c in list) {
          c.dispose();
        }
      },
      builder: (context, c) => Hold(
        false,
        (context, editing, set) => ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            children: [
              DemoBar(
                'Your details',
                trailing: TextButton(
                  key: const ValueKey('edit'),
                  onPressed: () => set(!editing),
                  child: Text(editing ? 'Save' : 'Edit'),
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 18),
                child: InlineEditMorph(
                  editing: editing,
                  duration: k.ms('duration'),
                  stagger: k.number('stagger'),
                  details: [
                    EditableDetail(
                      label: 'Name',
                      controller: c[0],
                      icon: Icons.person_outline_rounded,
                    ),
                    EditableDetail(
                      label: 'Email',
                      controller: c[1],
                      icon: Icons.alternate_email_rounded,
                    ),
                    EditableDetail(
                      label: 'City',
                      controller: c[2],
                      icon: Icons.place_outlined,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
InlineEditMorph(
  editing: _editing,
  duration: ${k.msCode('duration')},
  stagger: ${k.numCode('stagger', 2)},
  details: [
    EditableDetail(label: 'Name', controller: _name),
    EditableDetail(label: 'City', controller: _city),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('edit');
      await s.wait(1300);
      await s.tap('edit');
      await s.wait(1000);
    },
  ),
];
