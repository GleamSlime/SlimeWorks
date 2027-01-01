part of 'advanced.dart';

final List<MotionEntry> _advancedEntriesP2 = [
  MotionEntry(
    id: 'dot-field',
    name: 'Dot field',
    component: 'DotField',
    file: 'dot_field',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A sheet of dots on springs. Press to dent it, tap to send a ripple through.',
    approach: 'Displacements live in flat Float32Lists and are integrated per tick. Each dot is a damped spring to its home; touches push nearby dots and taps add an expanding ring of impulses. The ticker sleeps when the sheet is flat.',
    apis: ['Ticker', 'Float32List', 'CustomPainter', 'Listener'],
    performance: 'About four hundred dots at the default spacing, without per-frame allocations. Halving the spacing quadruples the work.',
    accessibility: 'Decorative. Reduced motion keeps the sheet flat.',
    fullBleed: true,
    keywords: ['grid', 'ripple', 'mesh', 'physics', 'interactive'],
    hint: 'Tap and drag anywhere',
    knobs: const [
      RangeKnob('spacing', 'Spacing', 18, min: 12, max: 36, unit: ' px'),
      RangeKnob('force', 'Force', 30, min: 5, max: 70),
      RangeKnob('damping', 'Damping', 9, min: 3, max: 26),
    ],
    demo: (context, k) => DotField(
      spacing: k.number('spacing'),
      force: k.number('force'),
      damping: k.number('damping'),
      color: const Color(0xFF5E6890),
      activeColor: const Color(0xFFFFB02E),
    ),
    code: (k) =>
        '''
DotField(
  spacing: ${k.numCode('spacing')},
  force: ${k.numCode('force')},
  damping: ${k.numCode('damping')},
  child: const Center(child: Text('Touch me')),
)''',
    script: (s) async {
      await s.wait(200);
      await s.tap(const Offset(180, 200));
      await s.wait(1000);
      await s.path(const Offset(70, 110), const [
        Offset(210, 30),
        Offset(190, 190),
        Offset(30, 200),
      ], ms: 700);
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'stacked-scroll-cards',
    name: 'Stacked scroll cards',
    component: 'StackedScrollCards',
    file: 'stacked_scroll_cards',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Cards pin at the top and sink into a pile as the next one slides over them.',
    approach: 'All cards share a Stack inside a scroll view. Each card compares its natural position with the scroll offset to get a continuous depth, and depth decides its position, scale and shade.',
    apis: ['ScrollController', 'AnimatedBuilder', 'Stack', 'Transform.scale'],
    performance: 'Only cards near the viewport and the top few of the pile are built. Each is a repaint boundary.',
    accessibility: 'Reduced motion replaces the pile with an ordinary list in the same order.',
    fullBleed: true,
    keywords: ['scroll', 'sticky', 'wallet', 'pile'],
    hint: 'Scroll the cards',
    knobs: const [
      RangeKnob('peek', 'Peek', 16, min: 0, max: 34, unit: ' px'),
      RangeKnob('scale', 'Scale step', 0.055, min: 0, max: 0.14, decimals: 3),
      RangeKnob('stacked', 'Pile size', 3, min: 1, max: 5),
    ],
    demo: (context, k) => StackedScrollCards(
      itemCount: 6,
      itemExtent: 200,
      peek: k.number('peek'),
      scaleStep: k.number('scale'),
      maxStacked: k.number('stacked').round(),
      itemBuilder: (context, i) => Scenery(
        i,
        child: Align(
          alignment: const Alignment(-0.85, 0.78),
          child: Text(
            const [
              'Dusk',
              'Fjord',
              'Violet hour',
              'Blossom',
              'Valley',
              'Ember',
            ][i],
            style: const TextStyle(
              fontSize: 32,
              letterSpacing: -1,
              fontWeight: FontWeight.w800,
              color: Colors.white,
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
StackedScrollCards(
  itemCount: 6,
  itemExtent: 200,
  peek: ${k.numCode('peek')},
  scaleStep: ${k.numCode('scale', 3)},
  maxStacked: ${k.numCode('stacked')},
  itemBuilder: (context, index) => ColoredBox(
    color: Colors.primaries[index],
    child: Center(child: Text('Card \$index')),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.drag(const Offset(180, 340), const Offset(0, -290), ms: 1300);
      await s.wait(200);
      await s.drag(const Offset(180, 340), const Offset(0, -290), ms: 1300);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'staggered-list',
    name: 'Reveal on scroll',
    component: 'RevealOnScroll',
    file: 'reveal_on_scroll',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'List rows tip up into place as they enter the screen. The first screenful arrives as a wave.',
    approach: 'Each row listens to its scroll position until it has been revealed, then unsubscribes. Rows visible on the first frame are staggered by index; rows found by scrolling start immediately, because the scroll already spaces them out.',
    apis: [
      'Scrollable.of',
      'ScrollPosition',
      'AnimationController',
      'Matrix4.rotateX',
    ],
    performance: 'Works with lazy lists. A finished row has no listener and no running ticker.',
    accessibility: 'Rows are in the semantics tree from the start. Reduced motion shows them in place.',
    curve: MotionCurves.enter,
    curveName: 'MotionCurves.enter',
    replayOnTune: true,
    fullBleed: true,
    keywords: ['stagger', 'list', 'scroll', 'entrance', 'viewport'],
    hint: 'Scroll down',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 720, min: 200, max: 2000),
      RangeKnob.ms('stagger', 'Stagger', 60, min: 0, max: 240),
      RangeKnob('tilt', 'Tilt', 0.35, min: 0, max: 1, decimals: 2),
    ],
    demo: (context, k) => ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: 14,
      itemBuilder: (context, i) => RevealOnScroll(
        index: i,
        duration: k.ms('duration'),
        stagger: k.ms('stagger'),
        beginTilt: k.number('tilt'),
        child: Container(
          height: 84,
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF2A3154),
            borderRadius: BorderRadius.circular(20),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox.square(dimension: 60, child: Scenery(i)),
              ),
              const SizedBox(width: 14),
              Text(
                const ['Ember', 'Tidal', 'Lowlight', 'Petal', 'Fern'][i % 5],
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                  color: Colors.white,
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
ListView.builder(
  itemBuilder: (context, index) => RevealOnScroll(
    index: index,
    duration: ${k.msCode('duration')},
    stagger: ${k.msCode('stagger')},
    beginTilt: ${k.numCode('tilt', 2)},
    child: ListTile(title: Text('Row \$index')),
  ),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.drag(const Offset(180, 330), const Offset(0, -280), ms: 700);
      await s.wait(500);
      await s.drag(const Offset(180, 330), const Offset(0, -280), ms: 700);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'spring-trail',
    name: 'Spring trail',
    component: 'SpringTrail',
    file: 'spring_trail',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Drag a chain of bubbles that spring after one another, then throw it to dock on either side.',
    approach: 'Each bubble is a damped spring to the one ahead, integrated by a Ticker in two half-steps for stability. On release the throw is projected to choose a side, and everyone regroups behind the leader.',
    apis: ['Ticker', 'GestureDetector', 'ValueNotifier', 'Offset'],
    performance: 'The ticker stops when the chain comes to rest. Only the bubbles rebuild, not the content below.',
    accessibility: 'The leader takes a tap callback; give it a labelled child. Reduced motion moves the group directly.',
    keywords: ['chat heads', 'physics', 'chain', 'drag', 'follow'],
    hint: 'Drag the bubbles and throw them',
    fullBleed: true,
    knobs: const [
      RangeKnob('stiffness', 'Stiffness', 320, min: 80, max: 800),
      RangeKnob('damping', 'Damping', 21, min: 6, max: 40),
      RangeKnob('size', 'Size', 72, min: 44, max: 92, unit: ' px'),
    ],
    demo: (context, k) => SpringTrail(
      key: ValueKey(k.number('size')),
      stiffness: k.number('stiffness'),
      damping: k.number('damping'),
      bubbleSize: k.number('size'),
      bubbles: const [Portrait(1), Portrait(3), Portrait(0), Portrait(4)],
    ),
    code: (k) =>
        '''
SpringTrail(
  stiffness: ${k.numCode('stiffness')},
  damping: ${k.numCode('damping')},
  bubbleSize: ${k.numCode('size')},
  bubbles: const [
    ColoredBox(color: Colors.teal),
    ColoredBox(color: Colors.orange),
    ColoredBox(color: Colors.pink),
  ],
  child: const Scaffold(),
)''',
    script: (s) async {
      await s.wait(300);
      await s.path(const Offset(310, 160), const [
        Offset(-180, -60),
        Offset(-220, 130),
        Offset(-60, 170),
        Offset(-90, 20),
      ], ms: 600);
      await s.wait(200);
      await s.drag(
        const Offset(50, 180),
        const Offset(200, 90),
        ms: 360,
        flick: true,
      );
      await s.wait(1300);
    },
  ),
];
