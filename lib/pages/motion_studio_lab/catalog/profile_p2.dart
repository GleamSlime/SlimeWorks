part of 'profile.dart';

final List<MotionEntry> _profileEntriesP2 = [
  MotionEntry(
    id: 'presence-indicator',
    name: 'Presence indicator',
    component: 'PresenceDot',
    file: 'presence_dot',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Online pulses, away wanes to a crescent, busy opens a bar and offline hollows out, each morphing into the next.',
    approach: 'The dot is a circle with up to three shapes subtracted from it through Path.combine. Each cut-out has its own implicit amount, so any state can blend into any other. A controller runs only for the online pulse.',
    apis: ['Path.combine', 'TweenAnimationBuilder', 'AnimationController'],
    performance: 'Path operations on circles are cheap at this size. The pulse ticker stops in every state but online.',
    accessibility: 'Shape carries the meaning, so states are distinguishable without colour. The status name is the semantic label.',
    loops: true,
    keywords: ['status', 'online', 'away', 'busy', 'badge'],
    hint: 'Pick a status',
    knobs: const [
      RangeKnob('size', 'Size', 84, min: 20, max: 120, unit: ' px'),
      RangeKnob.ms('duration', 'Morph', 460, max: 1600),
      SwitchKnob('pulse', 'Pulse when online', initial: true),
    ],
    state: 'Presence _presence = Presence.online;',
    demo: (context, k) => Hold(
      Presence.online,
      (context, presence, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            height: 210,
            child: Center(
              child: PresenceDot(
                presence: presence,
                size: k.number('size'),
                duration: k.ms('duration'),
                pulse: k.flag('pulse'),
              ),
            ),
          ),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final p in Presence.values)
                ChoiceChip(
                  label: Text(p.name),
                  selected: p == presence,
                  showCheckmark: false,
                  onSelected: (_) => set(p),
                ),
            ],
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
PresenceDot(
  presence: _presence,
  size: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
  pulse: ${k.flag('pulse')},
  borderWidth: 3, // separates it from an avatar
)''',
    script: (s) async {
      await s.wait(1100);
      await s.tap('away');
      await s.wait(800);
      await s.tap('busy');
      await s.wait(800);
      await s.tap('offline');
      await s.wait(800);
      await s.tap('online');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'expandable-bio',
    name: 'Read more',
    component: 'ReadMoreText',
    file: 'read_more_text',
    category: _c,
    complexity: Complexity.simple,
    technique: Technique.implicit,
    summary: 'Long text opens downward while the fade on its last line dissolves, so nothing pops in.',
    approach: 'TextPainter measures the collapsed and full heights up front. One tween then drives the height and the strength of the gradient mask together. The text is laid out once at full height and never re-wraps.',
    apis: ['TextPainter', 'TweenAnimationBuilder', 'ShaderMask', 'OverflowBox'],
    performance: 'Text is measured on layout changes only. The mask adds one layer the size of the paragraph.',
    accessibility: 'Screen readers get the full text in both states. Text scaling is included in the measurement.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['bio', 'expand', 'collapse', 'paragraph'],
    hint: 'Press Read more',
    knobs: const [
      RangeKnob('lines', 'Collapsed lines', 3, min: 1, max: 6),
      RangeKnob.ms('duration', 'Duration', 480, max: 1500),
    ],
    demo: (context, k) => Sheet(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 8),
      child: ReadMoreText(
        _bio,
        collapsedLines: k.number('lines').round(),
        duration: k.ms('duration'),
        style: const TextStyle(fontSize: 15.5, height: 1.45),
      ),
    ),
    code: (k) =>
        '''
ReadMoreText(
  'Ceramicist and part-time cartographer...',
  collapsedLines: ${k.numCode('lines')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(Icons.expand_more_rounded);
      await s.wait(1300);
      await s.tap(Icons.expand_more_rounded);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'profile-swipe-deck',
    name: 'Swipe deck',
    component: 'SwipeDeck',
    file: 'swipe_deck',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Throw the top card and it leaves at the speed of your finger while the pile rises to meet you.',
    approach: 'Two unbounded controllers hold the card position. On release the finger velocity seeds a SpringSimulation, either off-screen or back to centre. The cards underneath are positioned from the same x value, so they follow the drag live.',
    apis: [
      'AnimationController.unbounded',
      'SpringSimulation',
      'GestureDetector',
      'Transform.rotate',
    ],
    performance: 'Each card has a RepaintBoundary, so a drag only recomposites. At most four cards are built.',
    accessibility: 'Accept and reject are custom semantic actions, so the deck works without gestures.',
    keywords: ['tinder', 'cards', 'stack', 'dating', 'throw'],
    hint: 'Throw the card left or right',
    knobs: const [
      RangeKnob('rotation', 'Tilt', 0.22, min: 0, max: 0.6, decimals: 2),
      RangeKnob('offset', 'Stack offset', 18, min: 6, max: 30, unit: ' px'),
    ],
    demo: (context, k) => Padding(
      padding: const EdgeInsets.fromLTRB(18, 0, 18, 44),
      child: SwipeDeck(
        itemCount: 5,
        maxRotation: k.number('rotation'),
        stackOffset: k.number('offset'),
        acceptStamp: const _Stamp('Wave', Color(0xFF0C7A69)),
        rejectStamp: const _Stamp('Pass', Color(0xFFD9481F)),
        itemBuilder: (context, i) => ClipRRect(
          borderRadius: BorderRadius.circular(26),
          child: ColoredBox(
            color: Theme.of(context).colorScheme.surface,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(child: Portrait(i)),
                Padding(
                  padding: const EdgeInsets.fromLTRB(18, 12, 18, 26),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        const [
                          'Dario, 29',
                          'Lena, 31',
                          'Kofi, 27',
                          'Maren, 33',
                          'Theo, 30',
                        ][i],
                        style: const TextStyle(
                          fontSize: 21,
                          letterSpacing: -0.4,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      Text(
                        const [
                          'Bakes at 4 a.m.',
                          'Repairs old radios',
                          'Runs the night bus',
                          'Swims in winter',
                          'Knows every ferry',
                        ][i],
                      ),
                    ],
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
SwipeDeck(
  itemCount: 5,
  maxRotation: ${k.numCode('rotation', 2)},
  stackOffset: ${k.numCode('offset')},
  onSwiped: (index, accepted) {},
  itemBuilder: (context, index) => Card(child: Text('Card \$index')),
)''',
    script: (s) async {
      await s.wait(400);
      await s.path(const Offset(180, 170), [
        const Offset(80, 10),
        const Offset(-10, 0),
      ], ms: 420);
      await s.wait(600);
      await s.drag(
        const Offset(170, 170),
        const Offset(150, -14),
        ms: 340,
        flick: true,
      );
      await s.wait(700);
      await s.drag(
        const Offset(190, 170),
        const Offset(-150, 10),
        ms: 340,
        flick: true,
      );
      await s.wait(900);
    },
  ),
];
