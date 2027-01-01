part of 'settings.dart';

final List<MotionEntry> _settingsEntriesP1 = [
  MotionEntry(
    id: 'animated-toggle',
    name: 'Stretch toggle',
    component: 'StretchToggle',
    file: 'stretch_toggle',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'The thumb widens under your finger, crosses the track and squashes slightly against the far side.',
    approach: 'Position and press are independent springs. Overshoot past the end of the track is converted to squash, so the thumb bounces without ever leaving its track.',
    apis: ['SpringSimulation', 'AnimatedContainer', 'AnimatedSwitcher'],
    performance: 'Two springs per toggle, both asleep at rest.',
    accessibility: 'Exposed as a switch with on and off states. The touch target is 48 px tall even when the track is smaller, and icons back up the colour.',
    keywords: ['switch', 'toggle', 'on off'],
    hint: 'Tap or drag the switches',
    knobs: const [
      RangeKnob('width', 'Width', 68, min: 52, max: 104, unit: ' px'),
      ColorKnob('color', 'On colour', Color(0xFF2C5FD6)),
      SwitchKnob('icons', 'Icons', initial: true),
    ],
    state: 'bool _enabled = true;',
    demo: (context, k) => Sheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (label, on) in const [
            ('Notifications', true),
            ('Quiet hours', false),
            ('Weekly summary', true),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 7),
              child: Hold(
                on,
                (context, value, set) => Row(
                  children: [
                    Expanded(
                      child: Text(
                        label,
                        style: const TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    StretchToggle(
                      key: ValueKey(label),
                      value: value,
                      onChanged: set,
                      semanticLabel: label,
                      width: k.number('width'),
                      activeColor: k.color('color'),
                      activeIcon: k.flag('icons') ? Icons.check_rounded : null,
                      inactiveIcon: k.flag('icons')
                          ? Icons.close_rounded
                          : null,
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
StretchToggle(
  value: _enabled,
  onChanged: (value) => setState(() => _enabled = value),
  width: ${k.numCode('width')},
  activeColor: ${k.colorCode('color')},${k.flag('icons') ? '' : '\n  activeIcon: null,\n  inactiveIcon: null,'}
  semanticLabel: 'Notifications',
)''',
    script: (s) async {
      await s.wait(300);
      await s.hold(const Offset(280, 200), 260);
      await s.wait(700);
      await s.hold(const Offset(280, 138), 220);
      await s.wait(600);
      await s.drag(const Offset(262, 262), const Offset(-24, 0), ms: 300);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'day-night-toggle',
    name: 'Day and night toggle',
    component: 'DayNightToggle',
    file: 'day_night_toggle',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The sun dips toward the horizon and comes up as the moon. Clouds sink and stars pop in one by one.',
    approach: 'A single painter draws sky, disc, craters, clouds and stars from one controller value. The disc follows a shallow arc and the craters roll in with it, which is why it reads as one body turning.',
    apis: [
      'CustomPainter',
      'AnimationController',
      'LinearGradient',
      'Canvas.clipRRect',
    ],
    performance: 'About thirty simple shapes behind a RepaintBoundary, painted only during the transition.',
    accessibility: 'A switch labelled Dark mode. Reduced motion changes the scene instantly.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['theme', 'dark mode', 'sun', 'moon', 'switch'],
    hint: 'Tap the sky',
    knobs: const [
      RangeKnob('width', 'Width', 220, min: 90, max: 290, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 780, min: 300, max: 2400),
    ],
    state: 'bool _dark = false;',
    demo: (context, k) => Hold(
      false,
      (context, night, set) => DayNightToggle(
        isNight: night,
        onChanged: set,
        width: k.number('width'),
        duration: k.ms('duration'),
      ),
    ),
    code: (k) =>
        '''
DayNightToggle(
  isNight: _dark,
  onChanged: (dark) => setState(() => _dark = dark),
  width: ${k.numCode('width')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(DayNightToggle);
      await s.wait(1500);
      await s.tap(DayNightToggle);
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'ink-checkbox',
    name: 'Ink checkbox',
    component: 'InkCheckbox',
    file: 'ink_checkbox',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'Ink spreads from the centre, the tick is drawn in one stroke, and the label can be struck through.',
    approach: 'TweenAnimationBuilder supplies one value and the painter reads it through three intervals: ink, tick and strike. A small sine dip gives the box a sense of being pressed.',
    apis: ['TweenAnimationBuilder', 'CustomPainter', 'PathMetric.extractPath'],
    performance: 'One small canvas per box. Long lists are fine.',
    accessibility: 'Reports as a checkbox with its label, and the row is at least 48 px tall.',
    keywords: ['todo', 'task', 'tick', 'strikethrough'],
    hint: 'Tick things off',
    knobs: const [
      RangeKnob('size', 'Size', 28, min: 20, max: 44, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 520, min: 200, max: 1600),
      SwitchKnob('strike', 'Strike label', initial: true),
    ],
    state: 'bool _done = false;',
    demo: (context, k) => Sheet(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final (label, done) in const [
            ('Water the tomatoes', true),
            ('Call the ferry office', false),
            ('Fix the back gate', false),
            ('Return the ladder', false),
          ])
            Hold(
              done,
              (context, value, set) => InkCheckbox(
                value: value,
                onChanged: set,
                label: label,
                size: k.number('size'),
                duration: k.ms('duration'),
                strikeLabel: k.flag('strike'),
              ),
            ),
        ],
      ),
    ),
    code: (k) =>
        '''
InkCheckbox(
  value: _done,
  onChanged: (value) => setState(() => _done = value),
  label: 'Water the tomatoes',
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  strikeLabel: ${k.flag('strike')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Call the ferry office');
      await s.wait(500);
      await s.tap('Fix the back gate');
      await s.wait(700);
      await s.tap('Water the tomatoes');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'travelling-radio',
    name: 'Travelling radio group',
    component: 'TravelRadioGroup',
    file: 'travel_radio_group',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'One dot for the whole group. It pours from the old choice to the new one like a droplet.',
    approach: 'The dot has a leading and a trailing edge on different springs. Its width shrinks as its length grows, so it appears to keep the same volume.',
    apis: ['SpringSimulation', 'Stack', 'Positioned', 'Semantics'],
    performance: 'Two springs for the group, however many options it has.',
    accessibility: 'Options are marked as mutually exclusive and checked, with their hint read out. Row height grows with text scale.',
    keywords: ['radio button', 'choice', 'droplet', 'selection'],
    hint: 'Pick another option',
    knobs: const [
      RangeKnob('row', 'Row height', 62, min: 50, max: 80, unit: ' px'),
      RangeKnob('size', 'Radio size', 28, min: 20, max: 40, unit: ' px'),
      ColorKnob('color', 'Colour', Color(0xFF2C5FD6)),
    ],
    state: "String _plan = 'month';",
    demo: (context, k) => Hold(
      0,
      (context, value, set) => Sheet(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
        child: TravelRadioGroup<int>(
          value: value,
          onChanged: set,
          rowHeight: k.number('row'),
          radioSize: k.number('size'),
          color: k.color('color'),
          options: const [
            TravelRadioOption(
              value: 0,
              label: 'Every message',
              hint: 'Including group chats',
            ),
            TravelRadioOption(
              value: 1,
              label: 'Mentions only',
              hint: 'When someone names you',
            ),
            TravelRadioOption(
              value: 2,
              label: 'Daily digest',
              hint: 'One summary at 6 p.m.',
            ),
            TravelRadioOption(
              value: 3,
              label: 'Nothing',
              hint: 'Check when you like',
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
TravelRadioGroup<String>(
  value: _plan,
  onChanged: (plan) => setState(() => _plan = plan),
  rowHeight: ${k.numCode('row')},
  radioSize: ${k.numCode('size')},
  color: ${k.colorCode('color')},
  options: const [
    TravelRadioOption(value: 'month', label: 'Monthly'),
    TravelRadioOption(value: 'year', label: 'Yearly', hint: 'Two months free'),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Daily digest');
      await s.wait(750);
      await s.tap('Nothing');
      await s.wait(700);
      await s.tap('Every message');
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'expandable-settings',
    name: 'Expandable settings tile',
    component: 'ExpandableTile',
    file: 'expandable_tile',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A settings row opens into its options. Rows drop in one by one and the chevron flattens on its way over.',
    approach: 'A controller drives the height factor and a staggered interval per child. The chevron is painted, so instead of rotating it passes through a flat line.',
    apis: [
      'AnimationController',
      'Align.heightFactor',
      'Interval',
      'CustomPainter',
    ],
    performance:
        'Children are only built while the tile is at least partly open.',
    accessibility: 'The header exposes an expanded state. Closed content is not in the tree at all.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['accordion', 'disclosure', 'collapse', 'section'],
    hint: 'Open a section',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 520, min: 200, max: 1600),
      RangeKnob('radius', 'Corner radius', 18, min: 0, max: 30, unit: ' px'),
    ],
    demo: (context, k) => ListView(
      padding: const EdgeInsets.all(18),
      children: [
        for (final (title, sub, icon, rows) in const [
          (
            'Privacy',
            'Who can find you',
            Icons.lock_outline_rounded,
            ['Profile visibility', 'Read receipts', 'Blocked accounts'],
          ),
          (
            'Playback',
            'Quality and downloads',
            Icons.graphic_eq_rounded,
            ['Streaming quality', 'Crossfade'],
          ),
          (
            'Storage',
            '4.2 GB used',
            Icons.folder_open_rounded,
            ['Clear cache', 'Manage downloads'],
          ),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: ExpandableTile(
              title: title,
              subtitle: sub,
              duration: k.ms('duration'),
              radius: k.number('radius'),
              leading: Icon(icon, color: Theme.of(context).colorScheme.primary),
              children: [
                for (final row in rows)
                  SizedBox(
                    height: 46,
                    child: Row(
                      children: [
                        const SizedBox(width: 48),
                        Expanded(child: Text(row)),
                        const Icon(Icons.chevron_right_rounded, size: 20),
                        const SizedBox(width: 8),
                      ],
                    ),
                  ),
              ],
            ),
          ),
      ],
    ),
    code: (k) =>
        '''
ExpandableTile(
  title: 'Privacy',
  subtitle: 'Who can find you',
  leading: const Icon(Icons.lock_outline_rounded),
  duration: ${k.msCode('duration')},
  radius: ${k.numCode('radius')},
  children: const [
    ListTile(title: Text('Profile visibility')),
    ListTile(title: Text('Read receipts')),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Privacy');
      await s.wait(1200);
      await s.tap('Privacy');
      await s.wait(700);
      await s.tap('Playback');
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'unfolding-dropdown',
    name: 'Unfolding dropdown',
    component: 'UnfoldDropdown',
    file: 'unfold_dropdown',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The menu swings down on a hinge from the field, and its options settle in after it.',
    approach: 'OverlayPortal places the menu above everything while a CompositedTransformFollower keeps it attached to the field, even in a scroll view. A perspective rotation about the top edge supplies the hinge.',
    apis: [
      'OverlayPortal',
      'CompositedTransformFollower',
      'Matrix4.rotateX',
      'AnimationController',
    ],
    performance: 'The overlay exists only while the menu is visible. Meant for short lists; use a sheet for more than about ten options.',
    accessibility: 'The field reports expanded and collapsed. Options are buttons with a selected state, 48 px tall.',
    curve: SpringCurve(damping: 0.72),
    curveName: 'SpringCurve(damping: 0.72)',
    keywords: ['select', 'menu', 'picker', 'combobox'],
    hint: 'Open the menu',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 460, min: 200, max: 1600),
      RangeKnob('radius', 'Corner radius', 16, min: 6, max: 26, unit: ' px'),
      ColorKnob('accent', 'Accent', Color(0xFF2C5FD6)),
    ],
    state: "String? _city = 'Lisbon';",
    demo: (context, k) => Hold(
      'Lisbon',
      (context, value, set) => Align(
        alignment: const Alignment(0, -0.72),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 34),
          child: UnfoldDropdown<String>(
            key: const ValueKey('dropdown'),
            items: const ['Lisbon', 'Kyoto', 'Tbilisi', 'Oaxaca'],
            value: value,
            onChanged: set,
            labelOf: (v) => v,
            iconOf: (_) => Icons.place_outlined,
            duration: k.ms('duration'),
            radius: k.number('radius'),
            accentColor: k.color('accent'),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
UnfoldDropdown<String>(
  items: const ['Lisbon', 'Kyoto', 'Tbilisi'],
  value: _city,
  onChanged: (city) => setState(() => _city = city),
  labelOf: (city) => city,
  duration: ${k.msCode('duration')},
  radius: ${k.numCode('radius')},
  accentColor: ${k.colorCode('accent')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('dropdown');
      await s.wait(1100);
      await s.tap('Tbilisi');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'balloon-slider',
    name: 'Balloon slider',
    component: 'BalloonSlider',
    file: 'balloon_slider',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'A balloon inflates with the value and trails behind the drag as if it were on a string.',
    approach: 'The thumb is exactly at the finger. The balloon has its own loose spring toward the same point, and the distance between the two becomes its tilt. No velocity tracking is needed.',
    apis: [
      'SpringSimulation',
      'CustomPainter',
      'Transform.rotate',
      'Semantics.onIncrease',
    ],
    performance:
        'Rebuilds a small stack during a drag. The balloon is one path.',
    accessibility: 'A semantic slider with increase and decrease actions and spoken values. The hit area is 48 px tall.',
    keywords: ['range', 'seek', 'value', 'tooltip'],
    hint: 'Drag the handle quickly',
    knobs: const [
      RangeKnob('track', 'Track', 10, min: 4, max: 20, unit: ' px'),
      RangeKnob('thumb', 'Thumb', 30, min: 20, max: 42, unit: ' px'),
      ColorKnob('color', 'Colour', Color(0xFF2C5FD6)),
    ],
    state: 'double _volume = 30;',
    demo: (context, k) => Hold(
      30.0,
      (context, value, set) => Sheet(
        padding: const EdgeInsets.fromLTRB(22, 78, 22, 26),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            BalloonSlider(
              key: const ValueKey('slider'),
              value: value,
              onChanged: set,
              trackHeight: k.number('track'),
              thumbSize: k.number('thumb'),
              color: k.color('color'),
              balloonSize: 54,
              semanticLabel: 'Volume',
            ),
            const SizedBox(height: 6),
            const Text('Volume'),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
BalloonSlider(
  value: _volume,
  onChanged: (value) => setState(() => _volume = value),
  trackHeight: ${k.numCode('track')},
  thumbSize: ${k.numCode('thumb')},
  color: ${k.colorCode('color')},
  semanticLabel: 'Volume',
)''',
    script: (s) async {
      await s.wait(300);
      await s.path(
        const Offset(131, 213),
        [const Offset(140, 0), const Offset(-40, 0), const Offset(70, 0)],
        ms: 560,
        settle: 500,
      );
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'notification-bell',
    name: 'Notification bell',
    component: 'NotificationBell',
    file: 'notification_bell',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The bell rings when the count goes up, with the clapper swinging a beat behind.',
    approach: 'Bell and clapper are two pendulums with the same decay. Delaying the clapper by a few percent is enough to make the drawing read as a bell. The badge springs in and rolls its number.',
    apis: ['CustomPainter', 'AnimationController', 'AnimatedSwitcher'],
    performance: 'Paints for about a second per ring, then stops. Counts that go down do not ring.',
    accessibility: 'A live region announces the unread count. Reduced motion only updates the badge.',
    keywords: ['alert', 'badge', 'ring', 'unread'],
    hint: 'Send a notification',
    knobs: const [
      RangeKnob('size', 'Size', 96, min: 32, max: 140, unit: ' px'),
      RangeKnob('swing', 'Swing', 0.42, min: 0.1, max: 0.9, decimals: 2),
      RangeKnob.ms('duration', 'Ring time', 1300, min: 500, max: 3000),
    ],
    state: 'int _unread = 0;',
    demo: (context, k) => Hold(
      0,
      (context, count, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 210,
            child: Center(
              child: NotificationBell(
                count: count,
                size: k.number('size'),
                swing: k.number('swing'),
                duration: k.ms('duration'),
              ),
            ),
          ),
          Wrap(
            spacing: 8,
            alignment: WrapAlignment.center,
            children: [
              FilledButton(
                onPressed: () => set(count + 1),
                child: const Text('Notify'),
              ),
              FilledButton.tonal(
                onPressed: () => set(0),
                child: const Text('Mark read'),
              ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
NotificationBell(
  count: _unread,
  size: ${k.numCode('size')},
  swing: ${k.numCode('swing', 2)},
  duration: ${k.msCode('duration')},
  onPressed: () => setState(() => _unread = 0),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Notify');
      await s.wait(1200);
      await s.tap('Notify');
      await s.wait(1300);
      await s.tap('Mark read');
      await s.wait(700);
    },
  ),
];
