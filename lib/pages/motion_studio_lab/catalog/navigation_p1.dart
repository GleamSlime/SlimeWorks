part of 'navigation.dart';

final List<MotionEntry> _navigationEntriesP1 = [
  MotionEntry(
    id: 'bottom-navigation-morph',
    name: 'Morphing bottom bar',
    component: 'MorphingBottomBar',
    file: 'morphing_bottom_bar',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The selection pill stretches toward the tab you tapped, then its tail catches up.',
    approach: 'The left and right edges of the pill are separate springs. Whichever edge leads the move gets the stiffer one, and that difference in timing is the stretch. Slots resize on a third spring to make room for the label.',
    apis: [
      'SpringSimulation',
      'Positioned',
      'TweenAnimationBuilder',
      'LayoutBuilder',
    ],
    performance: 'A handful of positioned boxes, with no clipping layers beyond the labels. Nothing ticks at rest.',
    accessibility: 'Every destination is a labelled button with a selected state, including those showing only an icon.',
    keywords: ['tab bar', 'pill', 'indicator', 'bottom nav'],
    hint: 'Tap through the tabs',
    fullBleed: true,
    knobs: const [
      ColorKnob('pill', 'Pill', Color(0xFF0C7A69)),
      RangeKnob('radius', 'Corner radius', 26, min: 8, max: 34, unit: ' px'),
      RangeKnob('flex', 'Selected width', 2.1, min: 1.2, max: 3, decimals: 1),
    ],
    state: 'int _index = 0;',
    demo: (context, k) => Hold(
      0,
      (context, index, set) => Column(
        children: [
          Expanded(child: _Pages(index: index)),
          Padding(
            padding: const EdgeInsets.all(16),
            child: MorphingBottomBar(
              currentIndex: index,
              onChanged: set,
              pillColor: k.color('pill'),
              selectedColor: Colors.white,
              radius: k.number('radius'),
              selectedFlex: k.number('flex'),
              height: 68,
              backgroundColor: Theme.of(context).colorScheme.surface,
              items: const [
                MorphingBarItem(icon: Icons.home_rounded, label: 'Home'),
                MorphingBarItem(icon: Icons.search_rounded, label: 'Search'),
                MorphingBarItem(icon: Icons.favorite_rounded, label: 'Saved'),
                MorphingBarItem(icon: Icons.person_rounded, label: 'You'),
              ],
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
MorphingBottomBar(
  currentIndex: _index,
  onChanged: (index) => setState(() => _index = index),
  pillColor: ${k.colorCode('pill')},
  radius: ${k.numCode('radius')},
  selectedFlex: ${k.numCode('flex', 1)},
  items: const [
    MorphingBarItem(icon: Icons.home_rounded, label: 'Home'),
    MorphingBarItem(icon: Icons.search_rounded, label: 'Search'),
    MorphingBarItem(icon: Icons.person_rounded, label: 'You'),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(Icons.favorite_rounded);
      await s.wait(750);
      await s.tap(Icons.person_rounded);
      await s.wait(750);
      await s.tap(Icons.home_rounded);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'liquid-tab-transition',
    name: 'Liquid navigation bar',
    component: 'LiquidNavBar',
    file: 'liquid_nav_bar',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The bubble sinks through the bar, the dip slides across, and it surfaces holding the new icon.',
    approach: 'One controller runs two functions: horizontal travel of the dip and vertical dive of the bubble. The dip becomes shallower while the bubble is under, so the surface looks as if it closes and reopens.',
    apis: ['CustomPainter', 'Path.cubicTo', 'AnimationController'],
    performance: 'One path and one circle per frame. A tap during travel starts the next move from the current position.',
    accessibility: 'Destinations are labelled buttons with selected states. Reduced motion moves the bubble instantly.',
    keywords: ['curved', 'tab bar', 'bubble', 'notch'],
    hint: 'Tap an icon',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 720, min: 300, max: 1800),
      RangeKnob('bubble', 'Bubble', 54, min: 44, max: 64, unit: ' px'),
      ColorKnob('color', 'Bubble colour', Color(0xFF0C7A69)),
    ],
    state: 'int _index = 0;',
    demo: (context, k) => Hold(
      0,
      (context, index, set) => Column(
        children: [
          Expanded(child: _Pages(index: index)),
          LiquidNavBar(
            icons: const [
              Icons.home_rounded,
              Icons.search_rounded,
              Icons.favorite_rounded,
              Icons.person_rounded,
            ],
            labels: const ['Home', 'Search', 'Saved', 'You'],
            currentIndex: index,
            onChanged: set,
            duration: k.ms('duration'),
            bubbleSize: k.number('bubble'),
            bubbleColor: k.color('color'),
            selectedIconColor: Colors.white,
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
LiquidNavBar(
  icons: const [Icons.home_rounded, Icons.search_rounded, Icons.person_rounded],
  labels: const ['Home', 'Search', 'You'],
  currentIndex: _index,
  onChanged: (index) => setState(() => _index = index),
  duration: ${k.msCode('duration')},
  bubbleSize: ${k.numCode('bubble')},
  bubbleColor: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(const Offset(225, 368));
      await s.wait(1000);
      await s.tap(const Offset(315, 368));
      await s.wait(1000);
      await s.tap(const Offset(45, 368));
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'floating-dock',
    name: 'Floating dock',
    component: 'FloatingDock',
    file: 'floating_dock',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'Icons swell under your finger as you slide along the dock. Release to choose.',
    approach: 'Tile scale is a Gaussian of its distance from the finger, so the bulge moves continuously instead of stepping from tile to tile. A spring fades the whole effect in and out.',
    apis: [
      'GestureDetector',
      'MouseRegion',
      'SpringSimulation',
      'Transform.scale',
    ],
    performance: 'Rebuilds a short row on pointer moves. Tiles scale by transform; only their widths affect layout.',
    accessibility: 'Each tile is a labelled button that works with a single activation. Reduced motion disables the swell and keeps the label bubble.',
    keywords: ['macos', 'magnify', 'floating', 'hover'],
    hint: 'Slide across the dock',
    fullBleed: true,
    knobs: const [
      RangeKnob(
        'magnification',
        'Magnification',
        0.65,
        min: 0,
        max: 1.2,
        decimals: 2,
      ),
      RangeKnob('reach', 'Reach', 1.35, min: 0.6, max: 2.5, decimals: 2),
    ],
    state: 'int _index = 0;',
    demo: (context, k) => Hold(
      1,
      (context, index, set) => Column(
        children: [
          Expanded(child: _Pages(index: index)),
          Padding(
            padding: const EdgeInsets.only(bottom: 26),
            child: FloatingDock(
              key: const ValueKey('dock'),
              selectedIndex: index,
              onSelected: set,
              magnification: k.number('magnification'),
              reach: k.number('reach'),
              items: const [
                DockItem(
                  icon: Icons.inbox_rounded,
                  label: 'Inbox',
                  color: Color(0xFF2C5FD6),
                ),
                DockItem(
                  icon: Icons.photo_rounded,
                  label: 'Photos',
                  color: Color(0xFFD9481F),
                ),
                DockItem(
                  icon: Icons.headphones_rounded,
                  label: 'Music',
                  color: Color(0xFFC32A5E),
                ),
                DockItem(
                  icon: Icons.map_rounded,
                  label: 'Maps',
                  color: Color(0xFF0C7A69),
                ),
                DockItem(
                  icon: Icons.note_alt_rounded,
                  label: 'Notes',
                  color: Color(0xFF9A6100),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
FloatingDock(
  selectedIndex: _index,
  onSelected: (index) => setState(() => _index = index),
  magnification: ${k.numCode('magnification', 2)},
  reach: ${k.numCode('reach', 2)},
  items: const [
    DockItem(icon: Icons.inbox_rounded, label: 'Inbox', color: Color(0xFF2C5FD6)),
    DockItem(icon: Icons.photo_rounded, label: 'Photos', color: Color(0xFFD9481F)),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.path(
        'dock',
        [const Offset(214, 0), const Offset(50, 0), const Offset(168, 0)],
        at: const Alignment(-0.8, 0),
        ms: 1000,
        settle: 200,
      );
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'radial-menu',
    name: 'Radial menu',
    component: 'RadialMenu',
    file: 'radial_menu',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A floating button deals its actions out along an arc, each one unwinding as it arrives.',
    approach: 'Actions share one controller through staggered intervals. Opening uses a spring, closing a plain ease in reverse order, so the last one out is the first one home.',
    apis: [
      'AnimationController',
      'Offset.fromDirection',
      'Interval',
      'Transform',
    ],
    performance: 'One ticker. Actions are transformed, never laid out again.',
    accessibility: 'Actions carry tooltips and leave the semantics tree while closed. The main button states whether it opens or closes the menu.',
    curve: SpringCurve(damping: 0.58),
    curveName: 'SpringCurve(damping: 0.58)',
    keywords: ['fab', 'speed dial', 'floating action button'],
    hint: 'Tap the button',
    knobs: const [
      RangeKnob('radius', 'Radius', 124, min: 90, max: 170, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 560, min: 200, max: 1500),
    ],
    demo: (context, k) => RadialMenu(
      radius: k.number('radius'),
      duration: k.ms('duration'),
      actions: [
        for (final (icon, label, color) in const [
          (Icons.photo_camera_rounded, 'Camera', Color(0xFFD9481F)),
          (Icons.mic_rounded, 'Voice note', Color(0xFFC32A5E)),
          (Icons.edit_rounded, 'Write', Color(0xFF5B4FE0)),
          (Icons.place_rounded, 'Location', Color(0xFF2C5FD6)),
        ])
          RadialAction(
            icon: icon,
            label: label,
            color: color,
            onPressed: () {},
          ),
      ],
    ),
    code: (k) =>
        '''
RadialMenu(
  radius: ${k.numCode('radius')},
  duration: ${k.msCode('duration')},
  actions: [
    RadialAction(
      icon: Icons.photo_camera_rounded,
      label: 'Camera',
      onPressed: () {},
    ),
    RadialAction(
      icon: Icons.edit_rounded,
      label: 'Write',
      onPressed: () {},
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(FloatingActionButton);
      await s.wait(1100);
      await s.tap(Icons.edit_rounded);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'perspective-drawer',
    name: 'Perspective drawer',
    component: 'PerspectiveDrawer',
    file: 'perspective_drawer',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The page swings back into the screen to uncover the menu, following your finger the whole way.',
    approach: 'An unbounded controller holds the open fraction. Drags write to it directly and releases hand their velocity to a spring. Page transform and menu stagger are both derived from that single number.',
    apis: [
      'Matrix4',
      'AnimationController.unbounded',
      'SpringSimulation',
      'GestureDetector',
    ],
    performance: 'The page sits in a RepaintBoundary and is moved as a texture, so its complexity does not matter.',
    accessibility: 'The closed menu is excluded from focus and semantics. While open, the page absorbs input and a tap on it closes the drawer.',
    keywords: ['side menu', 'hamburger', '3d', 'sidebar'],
    hint: 'Drag from the left edge',
    fullBleed: true,
    knobs: const [
      RangeKnob('angle', 'Angle', 0.42, min: 0, max: 0.9, decimals: 2),
      RangeKnob('scale', 'Scale', 0.8, min: 0.6, max: 1, decimals: 2),
      RangeKnob('slide', 'Slide', 0.62, min: 0.45, max: 0.8, decimals: 2),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold(
      false,
      (context, open, set) => PerspectiveDrawer(
        isOpen: open,
        onChanged: set,
        angle: k.number('angle'),
        scale: k.number('scale'),
        slide: k.number('slide'),
        backgroundColor: const Color(0xFF0B3D37),
        menuItems: [
          for (final (icon, label) in const [
            (Icons.home_rounded, 'Home'),
            (Icons.bookmark_rounded, 'Library'),
            (Icons.download_rounded, 'Offline'),
            (Icons.tune_rounded, 'Settings'),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 13),
              child: Row(
                children: [
                  Icon(icon, color: const Color(0xFF9FD8CB)),
                  const SizedBox(width: 14),
                  Text(
                    label,
                    style: const TextStyle(
                      fontSize: 19,
                      fontWeight: FontWeight.w600,
                      color: Colors.white,
                    ),
                  ),
                ],
              ),
            ),
        ],
        child: Material(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            children: [
              DemoBar(
                'Library',
                leading: IconButton(
                  tooltip: 'Menu',
                  onPressed: () => set(!open),
                  icon: LineMorphIcon(
                    glyph: open ? LineGlyph.close : LineGlyph.menu,
                    size: 24,
                  ),
                ),
              ),
              const Expanded(child: _Tiles()),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
PerspectiveDrawer(
  isOpen: _open,
  onChanged: (open) => setState(() => _open = open),
  angle: ${k.numCode('angle', 2)},
  scale: ${k.numCode('scale', 2)},
  slide: ${k.numCode('slide', 2)},
  menuItems: const [
    ListTile(title: Text('Home')),
    ListTile(title: Text('Settings')),
  ],
  child: const Scaffold(body: Center(child: Text('Page'))),
)''',
    script: (s) async {
      await s.wait(400);
      await s.drag(const Offset(14, 210), const Offset(230, 0), ms: 700);
      await s.wait(900);
      await s.tap(const Offset(300, 220));
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'elastic-tabs',
    name: 'Elastic tabs',
    component: 'ElasticTabBar',
    file: 'elastic_tab_bar',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The underline stretches across both tabs like elastic, thins out, then snaps to its new width.',
    approach: 'The indicator edges read TabController.animation through two different intervals, one leaving early and one arriving late. Because the source is the controller, it stays glued to a TabBarView during a swipe.',
    apis: [
      'TabController.animation',
      'AnimatedBuilder',
      'Interval',
      'TextPainter',
    ],
    performance: 'Label widths are measured on build. Per-frame work is one positioned box and a colour blend per label.',
    accessibility: 'Tabs are buttons with a selected state. With reduced motion the underline slides without stretching.',
    keywords: ['tab bar', 'underline', 'indicator', 'swipe'],
    hint: 'Tap a tab or swipe the page',
    fullBleed: true,
    knobs: const [
      RangeKnob('tension', 'Tension', 0.55, min: 0, max: 1, decimals: 2),
      RangeKnob('height', 'Indicator', 5, min: 2, max: 10, unit: ' px'),
    ],
    state: 'late final _tabs = TabController(length: 3, vsync: this);',
    demo: (context, k) => Keep(
      create: (vsync) => TabController(length: 3, vsync: vsync),
      dispose: (c) => c.dispose(),
      builder: (context, tabs) => ColoredBox(
        color: Theme.of(context).colorScheme.surface,
        child: Column(
          children: [
            const SizedBox(height: 8),
            ElasticTabBar(
              controller: tabs,
              tabs: const ['Posts', 'Collections', 'About'],
              tension: k.number('tension'),
              indicatorHeight: k.number('height'),
            ),
            Expanded(
              child: TabBarView(
                controller: tabs,
                children: [
                  for (final seed in const [0, 2, 1])
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: Scenery(seed),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
Column(
  children: [
    ElasticTabBar(
      controller: _tabs,
      tabs: const ['Posts', 'Collections', 'About'],
      tension: ${k.numCode('tension', 2)},
      indicatorHeight: ${k.numCode('height')},
    ),
    Expanded(
      child: TabBarView(
        controller: _tabs,
        children: const [Text('Posts'), Text('Collections'), Text('About')],
      ),
    ),
  ],
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Collections');
      await s.wait(800);
      await s.drag(const Offset(300, 240), const Offset(-240, 0), ms: 900);
      await s.wait(700);
      await s.tap('Posts');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'shared-axis-route',
    name: 'Shared axis route',
    component: 'SharedAxisRoute',
    file: 'shared_axis_route',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Fade, slide and scale page transitions in which both pages move together along one axis.',
    approach: 'A PageRouteBuilder uses the primary animation for the arriving page and the secondary one for the page being covered. The old content is gone by 35%, so two pages of text never overlap legibly.',
    apis: ['PageRouteBuilder', 'secondaryAnimation', 'Transform', 'Opacity'],
    performance: 'Transform and opacity only. Fading a very complex page costs a full-screen layer for a few hundred milliseconds.',
    accessibility: 'Reduced motion keeps the fade and removes the travel. System back and route semantics behave normally.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['page transition', 'fade', 'slide', 'scale', 'material'],
    hint: 'Open the next page',
    fullBleed: true,
    knobs: const [
      ChoiceKnob('axis', 'Axis', SharedAxis.values, SharedAxis.horizontal),
      RangeKnob('distance', 'Travel', 48, min: 10, max: 160, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 420, max: 1500),
    ],
    demo: (context, k) => _RouteDemo(
      open: (context, builder, _) => Navigator.of(context).push(
        SharedAxisRoute<void>(
          builder: builder,
          axis: k.choice('axis'),
          distance: k.number('distance'),
          duration: k.ms('duration'),
        ),
      ),
    ),
    code: (k) =>
        '''
FilledButton(
  onPressed: () => Navigator.of(context).push(
    SharedAxisRoute<void>(
      axis: ${k.choice<SharedAxis>('axis')},
      distance: ${k.numCode('distance')},
      duration: ${k.msCode('duration')},
      builder: (context) => const Scaffold(),
    ),
  ),
  child: const Text('Next'),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Open');
      await s.wait(1100);
      await s.tap(BackButton);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'circular-reveal-route',
    name: 'Circular reveal route',
    component: 'CircularRevealRoute',
    file: 'circular_reveal_route',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The next page opens as a circle from the button you pressed, washed in that button\'s colour.',
    approach: 'A CustomClipper grows a circle from the origin to the farthest corner, computed for the actual page size. A colour overlay starts opaque and clears as the circle passes, which ties the page to its trigger.',
    apis: ['PageRouteBuilder', 'CustomClipper', 'ClipPath'],
    performance: 'The clip is dropped once the page is fully open. Clipping a page is moderately expensive, so keep the duration short.',
    accessibility: 'Falls back to a plain fade under reduced motion.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['page transition', 'ripple', 'clip', 'fab'],
    hint: 'Press the round button',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 620, min: 250, max: 1800),
      ColorKnob('color', 'Wash', Color(0xFF0C7A69)),
    ],
    demo: (context, k) => _RouteDemo(
      round: true,
      open: (context, builder, trigger) => Navigator.of(context).push(
        CircularRevealRoute<void>(
          builder: builder,
          origin: CircularRevealRoute.centerOf(trigger),
          startRadius: 28,
          color: k.color('color'),
          duration: k.ms('duration'),
        ),
      ),
    ),
    code: (k) =>
        '''
Builder(
  builder: (buttonContext) => FloatingActionButton(
    onPressed: () => Navigator.of(context).push(
      CircularRevealRoute<void>(
        origin: CircularRevealRoute.centerOf(buttonContext),
        startRadius: 28,
        color: ${k.colorCode('color')},
        duration: ${k.msCode('duration')},
        builder: (context) => const Scaffold(),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(FloatingActionButton);
      await s.wait(1200);
      await s.tap(BackButton);
      await s.wait(1100);
    },
  ),
];
