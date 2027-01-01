part of 'settings.dart';

final List<MotionEntry> _settingsEntriesP2 = [
  MotionEntry(
    id: 'spring-dialog',
    name: 'Spring dialog',
    component: 'showSpringDialog',
    file: 'spring_dialog',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A dialog springs out of the button that opened it while the page behind falls out of focus.',
    approach: 'A RawDialogRoute whose transition starts at the anchor widget\'s position. Opening uses a spring; closing uses a short plain ease, because a dialog you dismissed should not ask for attention.',
    apis: ['RawDialogRoute', 'BackdropFilter', 'SpringCurve'],
    performance: 'The backdrop blur is the expensive part. Set barrierBlur to 0 on low-end devices.',
    accessibility: 'Barrier label, focus trap and back handling come from the route. Reduced motion fades without blur or travel.',
    curve: SpringCurve(damping: 0.62),
    curveName: 'SpringCurve(damping: 0.62)',
    keywords: ['alert', 'modal', 'popup', 'confirm'],
    hint: 'Open the dialog',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 560, min: 200, max: 1600),
      RangeKnob('damping', 'Damping', 0.62, min: 0.35, max: 0.95, decimals: 2),
      RangeKnob('blur', 'Blur', 6, min: 0, max: 20),
    ],
    demo: (context, k) => Column(
      children: [
        const DemoBar('Drafts'),
        const Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 18),
            child: ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(22)),
              child: Scenery(2),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(18),
          child: Align(
            alignment: Alignment.centerRight,
            child: Builder(
              builder: (anchor) => FilledButton(
                style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () => showSpringDialog<void>(
                  context: context,
                  anchor: anchor,
                  useRootNavigator: false,
                  duration: k.ms('duration'),
                  damping: k.number('damping'),
                  barrierBlur: k.number('blur'),
                  builder: (context) => Padding(
                    padding: const EdgeInsets.fromLTRB(22, 22, 14, 12),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Delete this draft?',
                          style: TextStyle(
                            fontSize: 21,
                            letterSpacing: -0.4,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'You can restore it from the bin for 30 days.',
                        ),
                        const SizedBox(height: 14),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            TextButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Keep it'),
                            ),
                            const SizedBox(width: 6),
                            FilledButton(
                              onPressed: () => Navigator.of(context).pop(),
                              child: const Text('Delete'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
                child: const Text('Delete draft'),
              ),
            ),
          ),
        ),
      ],
    ),
    code: (k) =>
        '''
Builder(
  builder: (anchor) => FilledButton(
    onPressed: () => showSpringDialog<void>(
      context: context,
      anchor: anchor, // the dialog grows from here
      duration: ${k.msCode('duration')},
      damping: ${k.numCode('damping', 2)},
      barrierBlur: ${k.numCode('blur')},
      builder: (context) => const Padding(
        padding: EdgeInsets.all(24),
        child: Text('Delete this draft?'),
      ),
    ),
    child: const Text('Delete draft'),
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Delete draft');
      await s.wait(1300);
      await s.tap('Keep it');
      await s.wait(800);
    },
  ),
  MotionEntry(
    id: 'elastic-sheet',
    name: 'Elastic bottom sheet',
    component: 'showElasticSheet',
    file: 'elastic_sheet',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A bottom sheet that stretches when over-pulled, recoils, and leaves when flicked down.',
    approach: 'The sheet position is an unbounded controller in units of its own height. Above rest, drag deltas shrink exponentially and the sheet is scaled from its base, so it stretches and never shows a gap underneath.',
    apis: [
      'PopupRoute',
      'SpringSimulation',
      'GestureDetector',
      'FractionalTranslation',
    ],
    performance:
        'Moves by transform. Content is laid out once, when the sheet opens.',
    accessibility: 'The barrier dismisses with a label and system back closes it. Reduced motion fades it in at rest.',
    keywords: ['modal', 'drawer', 'rubber band', 'drag'],
    hint: 'Open it, then pull up and flick down',
    fullBleed: true,
    knobs: const [
      RangeKnob('radius', 'Corner radius', 30, min: 0, max: 44, unit: ' px'),
      RangeKnob('bounce', 'Bounce', 0.18, min: 0, max: 0.6, decimals: 2),
    ],
    demo: (context, k) => Column(
      children: [
        const DemoBar('Photos'),
        const Expanded(
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: 18),
            child: ClipRRect(
              borderRadius: BorderRadius.all(Radius.circular(22)),
              child: Scenery(4),
            ),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(18),
          child: FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(50),
            ),
            onPressed: () => showElasticSheet<void>(
              context: context,
              useRootNavigator: false,
              radius: k.number('radius'),
              spring: SpringDescription.withDurationAndBounce(
                duration: const Duration(milliseconds: 380),
                bounce: k.number('bounce'),
              ),
              builder: (context) => Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Share to',
                      style: TextStyle(
                        fontSize: 21,
                        letterSpacing: -0.4,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        for (var i = 0; i < 4; i++)
                          Column(
                            children: [
                              ClipOval(
                                child: SizedBox.square(
                                  dimension: 62,
                                  child: Portrait(i),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(const ['Dario', 'Lena', 'Kofi', 'Maren'][i]),
                            ],
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            child: const Text('Share'),
          ),
        ),
      ],
    ),
    code: (k) =>
        '''
FilledButton(
  onPressed: () => showElasticSheet<void>(
    context: context,
    radius: ${k.numCode('radius')},
    spring: SpringDescription.withDurationAndBounce(
      duration: const Duration(milliseconds: 380),
      bounce: ${k.numCode('bounce', 2)},
    ),
    builder: (context) => const Padding(
      padding: EdgeInsets.all(24),
      child: Text('Share to'),
    ),
  ),
  child: const Text('Share'),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Share');
      await s.wait(900);
      await s.drag('Share to', const Offset(0, -120), ms: 500);
      await s.wait(800);
      await s.drag('Share to', const Offset(0, 120), ms: 260, flick: true);
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'toast-stack',
    name: 'Toast stack',
    component: 'ToastStack',
    file: 'toast_stack',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'New toasts push older ones back in depth, so a burst of messages never climbs over the content.',
    approach: 'Depth is just the toast\'s index from the front. Slide, scale and opacity animate implicitly when that index changes. A toast that leaves stays in the list until its exit has finished.',
    apis: [
      'AnimatedSlide',
      'AnimatedScale',
      'TweenAnimationBuilder',
      'Dismissible',
    ],
    performance: 'Three visible toasts at most by default. Timers are cancelled on dismissal and disposal.',
    accessibility: 'Each toast is a live region. Give messages with an action a longer duration, or repeat the action elsewhere.',
    keywords: ['snackbar', 'notification', 'message', 'sonner'],
    hint: 'Send a few, then swipe one away',
    fullBleed: true,
    knobs: const [
      RangeKnob('visible', 'Visible toasts', 3, min: 1, max: 5),
      RangeKnob('peek', 'Peek', 12, min: 4, max: 24, unit: ' px'),
    ],
    demo: (context, k) => ToastStack(
      visibleToasts: k.number('visible').round(),
      peek: k.number('peek'),
      child: Hold(
        0,
        (context, n, set) => Column(
          children: [
            const DemoBar('Uploads'),
            const SizedBox(height: 40),
            FilledButton(
              onPressed: () {
                ToastStack.of(context).show(
                  const [
                    ToastData(
                      message: 'Harbour.wav uploaded',
                      tone: ToastTone.success,
                    ),
                    ToastData(message: 'Link copied'),
                    ToastData(
                      message: 'Tram.wav did not upload',
                      tone: ToastTone.error,
                      actionLabel: 'Retry',
                    ),
                  ][n % 3],
                );
                set(n + 1);
              },
              child: const Text('Send toast'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
// Wrap your app or screen once.
ToastStack(
  visibleToasts: ${k.numCode('visible')},
  peek: ${k.numCode('peek')},
  child: Builder(
    builder: (context) => FilledButton(
      onPressed: () => ToastStack.of(context).show(
        const ToastData(message: 'Link copied', tone: ToastTone.success),
      ),
      child: const Text('Copy link'),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(200);
      await s.tap('Send toast');
      await s.wait(600);
      await s.tap('Send toast');
      await s.wait(600);
      await s.tap('Send toast');
      await s.wait(900);
      await s.drag(
        'Tram.wav did not upload',
        const Offset(190, 0),
        ms: 260,
        flick: true,
      );
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'empty-state',
    name: 'Empty state',
    component: 'EmptyState',
    file: 'empty_state',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'A box drops in, its flaps fall open, and a few shapes drift out while the message rises.',
    approach: 'An entrance controller handles the drop and the flaps; a second one loops the drift. The painter merges both, so the idle loop is already running when the entrance ends.',
    apis: ['CustomPainter', 'Listenable.merge', 'AnimationController'],
    performance: 'One small canvas behind a RepaintBoundary. The loop pauses when TickerMode is off, for example on a covered route.',
    accessibility: 'The illustration is decorative and hidden from semantics; title and message are plain text. Reduced motion shows the open box, still.',
    loops: true,
    keywords: ['placeholder', 'no data', 'illustration', 'box'],
    knobs: const [
      ColorKnob('color', 'Box', Color(0xFFF0A95B)),
      RangeKnob('size', 'Size', 170, min: 110, max: 184, unit: ' px'),
    ],
    replayOnTune: true,
    demo: (context, k) => EmptyState(
      color: k.color('color'),
      illustrationSize: k.number('size'),
      title: 'Nothing saved yet',
      message: 'Tap the bookmark on any recipe and it will wait for you here.',
      action: FilledButton(
        onPressed: () {},
        child: const Text('Browse recipes'),
      ),
    ),
    code: (k) =>
        '''
EmptyState(
  title: 'Nothing saved yet',
  message: 'Tap the bookmark on any recipe and it will wait for you here.',
  color: ${k.colorCode('color')},
  illustrationSize: ${k.numCode('size')},
  action: FilledButton(onPressed: () {}, child: const Text('Browse recipes')),
)''',
    script: (s) => s.wait(4200),
  ),
  MotionEntry(
    id: 'connection-error',
    name: 'Connection error state',
    component: 'ConnectionErrorState',
    file: 'connection_error_state',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A plug hangs loose and sparks. Retry pushes it home and current runs down the cable; failure throws it back out.',
    approach: 'One controller moves the plug, with an anticipating ease going in and a loose spring coming out. Another loops the bob, the sparks and the current. The cable is a curve that always ends at the plug.',
    apis: [
      'CustomPainter',
      'AnimationController',
      'PathMetric.getTangentForOffset',
    ],
    performance:
        'Two cables and a few rounded rectangles per frame. No images.',
    accessibility: 'Everything the drawing says is also in the text and the button label. Reduced motion shows only the two end states.',
    loops: true,
    keywords: ['offline', 'network', 'retry', 'error'],
    hint: 'Try again',
    knobs: const [
      ColorKnob('color', 'Cable', Color(0xFF2C5FD6)),
      RangeKnob('width', 'Width', 280, min: 180, max: 304, unit: ' px'),
    ],
    state: 'bool _retrying = false;',
    demo: (context, k) => Hold(
      false,
      (context, retrying, set) => ConnectionErrorState(
        retrying: retrying,
        color: k.color('color'),
        illustrationWidth: k.number('width'),
        onRetry: () {
          set(true);
          Future<void>.delayed(
            const Duration(milliseconds: 1900),
            () => set(false),
          );
        },
      ),
    ),
    code: (k) =>
        '''
ConnectionErrorState(
  retrying: _retrying,
  color: ${k.colorCode('color')},
  illustrationWidth: ${k.numCode('width')},
  onRetry: () async {
    setState(() => _retrying = true);
    await Future<void>.delayed(const Duration(seconds: 2)); // reconnect
    if (mounted) setState(() => _retrying = false);
  },
)''',
    script: (s) async {
      await s.wait(1300);
      await s.tap('Try again');
      await s.wait(3300);
    },
  ),
  MotionEntry(
    id: 'success-takeover',
    name: 'Success takeover',
    component: 'SuccessTakeover',
    file: 'success_takeover',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'Colour floods up from the button, a check is stamped in its centre and the details follow.',
    approach: 'A circular clip grows from a chosen alignment to the farthest corner. Ring, check, echo and text are later intervals on the same controller, each starting before the previous one ends.',
    apis: ['CustomClipper', 'AnimationController', 'Interval', 'PathMetric'],
    performance:
        'The overlay is not built until the first frame of the sequence.',
    accessibility: 'The title is a live region and the content underneath is hidden from semantics once covered. Reduced motion shows the result at once.',
    curve: MotionCurves.move,
    curveName: 'MotionCurves.move',
    keywords: ['payment', 'confirmation', 'check', 'done'],
    hint: 'Pay',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Sequence', 1700, min: 800, max: 3600),
      ColorKnob('color', 'Flood', Color(0xFF12734A)),
    ],
    state: 'bool _paid = false;',
    demo: (context, k) => Hold(
      false,
      (context, paid, set) => SuccessTakeover(
        key: ValueKey(k.ms('duration')),
        completed: paid,
        duration: k.ms('duration'),
        color: k.color('color'),
        origin: const Alignment(0, 0.86),
        title: 'Paid. See you Friday.',
        message: 'Two seats, row F. We sent the tickets to your inbox.',
        action: TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Colors.white,
            backgroundColor: Colors.white.withValues(alpha: 0.16),
            minimumSize: const Size(110, 48),
          ),
          onPressed: () => set(false),
          child: const Text('Done'),
        ),
        child: ColoredBox(
          color: Theme.of(context).colorScheme.surface,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const DemoBar('Checkout'),
              for (final (a, b) in const [
                ('2 × Balcony', '€48.00'),
                ('Booking fee', '€2.50'),
                ('Total', '€50.50'),
              ])
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 22,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          a,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: a == 'Total'
                                ? FontWeight.w700
                                : FontWeight.w400,
                          ),
                        ),
                      ),
                      Text(
                        b,
                        style: TextStyle(
                          fontSize: 17,
                          fontWeight: a == 'Total'
                              ? FontWeight.w700
                              : FontWeight.w400,
                        ),
                      ),
                    ],
                  ),
                ),
              const Spacer(),
              Padding(
                padding: const EdgeInsets.all(18),
                child: FilledButton(
                  style: FilledButton.styleFrom(
                    minimumSize: const Size.fromHeight(54),
                  ),
                  onPressed: () => set(true),
                  child: const Text('Pay €50.50'),
                ),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
SuccessTakeover(
  completed: _paid,
  title: 'Paid. See you Friday.',
  message: 'We sent the tickets to your inbox.',
  duration: ${k.msCode('duration')},
  color: ${k.colorCode('color')},
  child: Center(
    child: FilledButton(
      onPressed: () => setState(() => _paid = true),
      child: const Text('Pay'),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Pay €50.50');
      await s.wait(2700);
      await s.tap('Done');
      await s.wait(700);
    },
  ),
];
