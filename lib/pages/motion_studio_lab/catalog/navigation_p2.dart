part of 'navigation.dart';

final List<MotionEntry> _navigationEntriesP2 = [
  MotionEntry(
    id: 'container-transform',
    name: 'Container transform',
    component: 'ContainerMorph',
    file: 'container_morph',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A card becomes the page it links to. Bounds, corners and colour move as one surface.',
    approach: 'A transparent PageRoute draws a Material whose rectangle runs from the card to the full screen. Both contents are laid out at their final size and scaled to the moving width, so text never re-wraps mid-transition.',
    apis: ['PageRoute', 'Rect.lerp', 'OverflowBox', 'Material'],
    performance: 'The card content is dropped once the page has faded in. The page is built once and only scaled.',
    accessibility: 'The card is a normal ink-well button. System back reverses the transform.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['shared element', 'open container', 'card', 'detail'],
    hint: 'Open a card',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 520, min: 200, max: 1800),
      RangeKnob('radius', 'Card radius', 22, min: 0, max: 40, unit: ' px'),
    ],
    demo: (context, k) => ListView(
      padding: const EdgeInsets.all(16),
      children: [
        for (final (seed, title, place) in const [
          (1, 'Fjord cabins', 'Norway'),
          (0, 'Desert tents', 'Morocco'),
          (4, 'River huts', 'Laos'),
        ])
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ContainerMorph(
              duration: k.ms('duration'),
              closedRadius: k.number('radius'),
              closedColor: Theme.of(context).colorScheme.surface,
              closedBuilder: (context, _) => SizedBox(
                height: 116,
                child: Row(
                  children: [
                    SizedBox(width: 116, child: Scenery(seed)),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            title,
                            style: const TextStyle(
                              fontSize: 19,
                              letterSpacing: -0.3,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          Text(place),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              openBuilder: (context, close) =>
                  _Detail(seed: seed, title: title, onBack: close),
            ),
          ),
      ],
    ),
    code: (k) =>
        '''
ContainerMorph(
  duration: ${k.msCode('duration')},
  closedRadius: ${k.numCode('radius')},
  closedBuilder: (context, open) => const ListTile(title: Text('Fjord cabins')),
  openBuilder: (context, close) => Scaffold(
    appBar: AppBar(leading: BackButton(onPressed: close)),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Desert tents');
      await s.wait(1300);
      await s.tap(BackButton);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'arc-hero',
    name: 'Arc hero',
    component: 'ArcHero',
    file: 'arc_hero',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A shared element that travels on an arc, lifts off the page at the midpoint and lands softly.',
    approach: 'Wraps Hero with an eased MaterialRectArcTween and a flight shuttle that blends the corner radii of both ends and raises a shadow in proportion to the height of the arc.',
    apis: ['Hero', 'MaterialRectArcTween', 'flightShuttleBuilder'],
    performance:
        'One child in flight on the overlay, the same as a plain Hero.',
    accessibility: 'Hero semantics are unchanged. The route decides the duration, so use a fade route where motion is reduced.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['shared element', 'transition', 'image'],
    hint: 'Tap a picture',
    fullBleed: true,
    knobs: const [
      RangeKnob('elevation', 'Lift', 18, min: 0, max: 40, unit: ' px'),
      RangeKnob('radius', 'Thumb radius', 20, min: 0, max: 60, unit: ' px'),
    ],
    demo: (context, k) => ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Column(
        children: [
          const DemoBar('Postcards'),
          Expanded(
            child: GridView.count(
              crossAxisCount: 3,
              padding: const EdgeInsets.all(14),
              mainAxisSpacing: 10,
              crossAxisSpacing: 10,
              children: [
                for (var i = 0; i < 9; i++)
                  Semantics(
                    button: true,
                    label: 'Postcard ${i + 1}',
                    child: GestureDetector(
                      key: ValueKey('thumb$i'),
                      onTap: () => Navigator.of(context).push(
                        SharedAxisRoute<void>(
                          axis: SharedAxis.fadeThrough,
                          duration: const Duration(milliseconds: 560),
                          builder: (context) => Material(
                            color: Theme.of(context).colorScheme.surface,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const DemoBar('', leading: BackButton()),
                                Padding(
                                  padding: const EdgeInsets.fromLTRB(
                                    16,
                                    0,
                                    16,
                                    16,
                                  ),
                                  child: SizedBox(
                                    height: 230,
                                    width: double.infinity,
                                    child: ArcHero(
                                      tag: 'card$i',
                                      elevation: k.number('elevation'),
                                      radius: 30,
                                      child: Scenery(i),
                                    ),
                                  ),
                                ),
                                const Padding(
                                  padding: EdgeInsets.symmetric(horizontal: 20),
                                  child: Text(
                                    'Wish you were here',
                                    style: TextStyle(
                                      fontSize: 23,
                                      letterSpacing: -0.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                      child: ArcHero(
                        tag: 'card$i',
                        elevation: k.number('elevation'),
                        radius: k.number('radius'),
                        child: Scenery(i),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
// Use the same tag on both routes.
ArcHero(
  tag: 'postcard-7',
  radius: ${k.numCode('radius')},
  elevation: ${k.numCode('elevation')},
  child: Image.asset('assets/postcard.jpg', fit: BoxFit.cover),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('thumb5');
      await s.wait(1200);
      await s.tap(BackButton);
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'drag-to-dismiss',
    name: 'Drag to dismiss route',
    component: 'DragDismissRoute',
    file: 'drag_dismiss_route',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pull a page down to shrink it and see what is behind. Let go early and it springs back; keep going and it leaves.',
    approach: 'The route is translucent and draws its own dim. Two unbounded controllers track the drag; scale, corner radius and dim are all functions of its distance. Past the threshold the route pops from wherever the page is.',
    apis: ['PageRoute', 'SpringSimulation', 'GestureDetector', 'Listener'],
    performance: 'The page moves as one layer. The previous route stays alive underneath, which is the cost of being able to peek at it.',
    accessibility: 'The gesture is an addition. Keep a visible back or close button on the page, as the demo does.',
    keywords: ['interactive back', 'swipe back', 'modal', 'gesture', 'pull'],
    hint: 'Open it, then pull it down',
    fullBleed: true,
    knobs: const [
      RangeKnob('distance', 'Threshold', 140, min: 60, max: 240, unit: ' px'),
      RangeKnob('scale', 'Smallest scale', 0.72, min: 0.4, max: 1, decimals: 2),
    ],
    demo: (context, k) => _RouteDemo(
      open: (context, _, _) => Navigator.of(context).push(
        DragDismissRoute<void>(
          dismissDistance: k.number('distance'),
          minScale: k.number('scale'),
          builder: (context) => _Detail(
            seed: 2,
            title: 'Evening swim',
            onBack: () => Navigator.of(context).pop(),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
FilledButton(
  onPressed: () => Navigator.of(context).push(
    DragDismissRoute<void>(
      dismissDistance: ${k.numCode('distance')},
      minScale: ${k.numCode('scale', 2)},
      builder: (context) => const Scaffold(),
    ),
  ),
  child: const Text('Open'),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Open');
      await s.wait(800);
      await s.drag(const Offset(180, 100), const Offset(20, 90), ms: 520);
      await s.wait(600);
      await s.drag(const Offset(180, 100), const Offset(-30, 190), ms: 700);
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'page-effects',
    name: 'Page effects',
    component: 'EffectPageView',
    file: 'page_effects',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Swipe between pages as faces of a cube, as sinking layers, or as records in a rack.',
    approach: 'A normal PageView supplies the physics. Each page reads its distance from centre and turns it into a perspective matrix. The cube hinges on the shared edge and shades faces as they turn away.',
    apis: ['PageView', 'PageController', 'Matrix4.rotateY', 'AnimatedBuilder'],
    performance: 'Pages are repaint boundaries, so turning them only recomposites. Two pages are visible at a time, three in the carousel.',
    accessibility: 'Reduced motion falls back to a plain PageView, with the same scroll semantics.',
    keywords: ['cube', 'carousel', 'depth', 'gesture', 'pager', '3d'],
    hint: 'Swipe sideways',
    fullBleed: true,
    knobs: const [
      ChoiceKnob('effect', 'Effect', PageEffect.values, PageEffect.cube),
      RangeKnob(
        'perspective',
        'Perspective',
        1.2,
        min: 0.2,
        max: 3,
        decimals: 1,
      ),
    ],
    demo: (context, k) => EffectPageView(
      effect: k.choice('effect'),
      perspective: k.number('perspective') / 1000,
      itemCount: 5,
      itemBuilder: (context, i) => Padding(
        padding: k.choice<PageEffect>('effect') == PageEffect.carousel
            ? const EdgeInsets.symmetric(vertical: 50)
            : EdgeInsets.zero,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(
            k.choice<PageEffect>('effect') == PageEffect.carousel ? 26 : 0,
          ),
          child: Scenery(
            i,
            child: Align(
              alignment: const Alignment(-0.85, 0.85),
              child: Text(
                const ['Dusk', 'Fjord', 'Violet hour', 'Blossom', 'Valley'][i],
                style: const TextStyle(
                  fontSize: 38,
                  letterSpacing: -1.2,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
EffectPageView(
  effect: ${k.choice<PageEffect>('effect')},
  perspective: ${(k.number('perspective') / 1000).toStringAsFixed(4)},
  itemCount: 3,
  itemBuilder: (context, index) => ColoredBox(
    color: Colors.primaries[index],
    child: Center(child: Text('Page \$index')),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.drag(const Offset(320, 200), const Offset(-280, 0), ms: 1200);
      await s.wait(500);
      await s.drag(const Offset(320, 200), const Offset(-280, 0), ms: 900);
      await s.wait(700);
    },
  ),
];
