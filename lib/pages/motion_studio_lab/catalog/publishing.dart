import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.publishing;

/// The confirmed state of something that takes a moment to confirm.
enum _Stage { before, waiting, after }

final List<MotionEntry> publishingEntries = [
  MotionEntry(
    id: 'press-reveal',
    name: 'Press reveal',
    component: 'PressReveal',
    file: 'press_reveal',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'A roller turns the draft into the finished page. It is exactly as far down as the work is.',
    approach: 'Both pages are clipped at the same line, which a spring moves towards the real progress. Marks on the roller are placed by the distance it has rolled, so it never slips.',
    apis: ['SpringBuilder', 'CustomClipper', 'CustomPainter', 'LinearGradient'],
    performance:
        'Two rectangular clips and one painter. Neither page is rebuilt.',
    accessibility: 'Reports the percentage. Only the page that applies can be read out: the draft until it is done, then the result.',
    keywords: ['publish', 'upload', 'progress', 'release', 'before after'],
    hint: 'Publish the draft',
    knobs: const [
      RangeKnob('roller', 'Roller', 26, min: 14, max: 44, unit: ' px'),
      ColorKnob('color', 'Ink', Color(0xFF8C6FE0)),
    ],
    state: 'double _progress = 0;',
    demo: (context, k) => _Press(k: k),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _progress = 1),
  child: PressReveal(
    progress: _progress,
    rollerHeight: ${k.numCode('roller')},
    inkColor: ${k.colorCode('color')},
    draft: const SizedBox(
      width: 170,
      height: 240,
      child: ColoredBox(color: Colors.white),
    ),
    finished: const ColoredBox(color: Color(0xFF21405B)),
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Publish');
      await s.wait(3500);
      await s.tap('Back to draft');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'unlock-text',
    name: 'Unlock the rest',
    component: 'UnlockText',
    file: 'unlock_text',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'A chapter covered word by word. When access is confirmed the covers draw back in reading order.',
    approach: 'Every hidden word has a cover of its own size from text layout. Letters under a cover are clipped away rather than painted over, so none show through a translucent colour.',
    apis: [
      'TextPainter',
      'Path.combine',
      'TweenAnimationBuilder',
      'CustomPainter',
    ],
    performance:
        'Text is laid out once. A frame is one clip and a few dozen boxes.',
    accessibility: 'While locked, only the free part is read, followed by a note that the rest is locked.',
    keywords: ['paywall', 'premium', 'chapter', 'redacted', 'teaser', 'access'],
    hint: 'Unlock the chapter',
    knobs: const [
      RangeKnob.ms('duration', 'Uncovering', 1500, min: 500, max: 3000),
      RangeKnob('free', 'Free letters', 62, min: 0, max: 120),
    ],
    state: 'bool _access = false;',
    demo: (context, k) => _Locked(k: k),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _access = !_access),
  child: UnlockText(
    text: 'The first lines are free. The rest waits until you have access.',
    unlocked: _access,
    free: ${k.numCode('free')},
    duration: ${k.msCode('duration')},
    gate: const Chip(label: Text('Unlock')),
  ),
)''',
    script: (s) async {
      await s.wait(600);
      await s.tap('Unlock chapter');
      await s.wait(3000);
      await s.tap('Lock again');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'receipt-print',
    name: 'Receipt print',
    component: 'ReceiptPrint',
    file: 'receipt_print',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The receipt feeds out of its slot line by line, pausing at each the way small printers do.',
    approach: 'The paper is finished from the start and sits above a clip. Its travel is cut into as many steps as there are lines, each with a run and a rest.',
    apis: [
      'AnimationController',
      'FractionalTranslation',
      'ClipRect',
      'CustomPainter',
    ],
    performance: 'The paper is cached and only moved.',
    accessibility: 'The lines can be read once it is printed. With reduced motion it is simply there.',
    keywords: ['payment', 'invoice', 'purchase', 'checkout', 'order', 'total'],
    hint: 'Pay, then wait for the confirmation',
    knobs: const [
      RangeKnob.ms('line', 'Per line', 190, min: 80, max: 420),
      ColorKnob('color', 'Slot', Color(0xFF2B2636)),
    ],
    state: 'bool _paid = false;',
    demo: (context, k) => _Receipt(k: k),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _paid = !_paid),
  child: ReceiptPrint(
    printed: _paid,
    title: 'Thank you',
    lines: const [
      ReceiptLine('The Salt Road', '6.90'),
      ReceiptLine('Total', '6.90', strong: true),
    ],
    perLine: ${k.msCode('line')},
    slotColor: ${k.colorCode('color')},
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('Pay 11.40');
      await s.wait(3400);
      await s.tap('Again');
      await s.wait(700);
    },
  ),
  MotionEntry(
    id: 'membership-card',
    name: 'Membership card',
    component: 'MembershipCard',
    file: 'membership_card',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Only an outline until the membership starts. Then colour pours in from the corner and light runs over it once.',
    approach: 'The colour is clipped to a front that starts wavy and straightens as it arrives. Each line of text changes ink at the moment the colour passes beneath it.',
    apis: [
      'TweenAnimationBuilder',
      'CustomPainter',
      'PathMetric',
      'LinearGradient',
    ],
    performance: 'One painter that is still before and after.',
    accessibility: 'Read as one card with its name, holder and status.',
    keywords: ['subscription', 'tier', 'plan', 'supporter', 'premium', 'renew'],
    hint: 'Start or end the membership',
    knobs: const [
      ColorKnob('color', 'Card', Color(0xFF4B2F8F)),
      RangeKnob.ms('duration', 'Pouring', 1300, min: 500, max: 2600),
    ],
    state: 'bool _member = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, on, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            MembershipCard(
              active: on,
              title: 'Friend of the press',
              holder: 'Mara Lind',
              status: on ? 'Renews 1 March' : 'Not started',
              color: k.color('color'),
              duration: k.ms('duration'),
            ),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: () => set(!on),
              child: Text(on ? 'End membership' : 'Start membership'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _member = !_member),
  child: MembershipCard(
    active: _member,
    title: 'Friend of the press',
    holder: 'Mara Lind',
    status: _member ? 'Renews 1 March' : 'Not started',
    color: ${k.colorCode('color')},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Start membership');
      await s.wait(2100);
      await s.tap('End membership');
      await s.wait(1200);
    },
  ),
];

/// Uploads a pretend draft in uneven steps, as real uploads arrive.
class _Press extends StatefulWidget {
  const _Press({required this.k});
  final KnobValues k;

  @override
  State<_Press> createState() => _PressState();
}

class _PressState extends State<_Press> with SingleTickerProviderStateMixin {
  late final AnimationController _work = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2400),
    animationBehavior: AnimationBehavior.preserve,
  );

  @override
  void dispose() {
    _work.dispose();
    super.dispose();
  }

  static double _received(double t) {
    const steps = [
      (0.05, 0.12),
      (0.2, 0.34),
      (0.42, 0.45),
      (0.6, 0.8),
      (1.0, 1.0),
    ];
    var done = 0.0;
    for (final (at, amount) in steps) {
      if (t >= at) done = amount;
    }
    return done;
  }

  @override
  Widget build(BuildContext context) => FittedBox(
    fit: BoxFit.scaleDown,
    child: AnimatedBuilder(
      animation: _work,
      builder: (context, _) {
        final done = _work.isCompleted;
        final busy = _work.isAnimating;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            PressReveal(
              progress: _received(_work.value),
              rollerHeight: widget.k.number('roller'),
              inkColor: widget.k.color('color'),
              draft: Container(
                width: 176,
                height: 250,
                color: const Color(0xFFFBF6EA),
                padding: const EdgeInsets.all(18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'the salt road\n(third draft)',
                      textScaler: TextScaler.noScaling,
                      style: TextStyle(
                        fontFamily: Fonts.serif,
                        fontSize: 17,
                        fontStyle: FontStyle.italic,
                        color: Color(0xFF33261C),
                      ),
                    ),
                    const SizedBox(height: 16),
                    for (final wide in const [1.0, 0.92, 0.97, 0.6, 1.0, 0.86])
                      FractionallySizedBox(
                        widthFactor: wide,
                        child: Container(
                          height: 5,
                          margin: const EdgeInsets.only(bottom: 13),
                          color: const Color(0x3333261C),
                        ),
                      ),
                  ],
                ),
              ),
              finished: const BookCover(0, radius: 0),
            ),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: busy
                  ? null
                  : () => done
                        ? setState(() => _work.value = 0)
                        : _work.forward(from: 0),
              child: Text(
                done
                    ? 'Back to draft'
                    : busy
                    ? 'Publishing…'
                    : 'Publish',
              ),
            ),
          ],
        );
      },
    ),
  );
}

/// Runs [confirm] after a moment, as a server would.
class _Confirm extends StatefulWidget {
  const _Confirm({required this.builder});
  final Widget Function(
    BuildContext context,
    _Stage stage,
    VoidCallback ask,
    VoidCallback reset,
  )
  builder;

  @override
  State<_Confirm> createState() => _ConfirmState();
}

class _ConfirmState extends State<_Confirm>
    with SingleTickerProviderStateMixin {
  late final AnimationController _server = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 700),
    animationBehavior: AnimationBehavior.preserve,
  )..addStatusListener((_) => setState(() {}));

  @override
  void dispose() {
    _server.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
    context,
    _server.isCompleted
        ? _Stage.after
        : _server.isAnimating
        ? _Stage.waiting
        : _Stage.before,
    () => _server.forward(from: 0),
    () => _server.value = 0,
  );
}

class _Locked extends StatelessWidget {
  const _Locked({required this.k});
  final KnobValues k;

  @override
  Widget build(BuildContext context) => _Confirm(
    builder: (context, stage, ask, reset) => FittedBox(
      fit: BoxFit.scaleDown,
      child: SizedBox(
        width: 306,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            UnlockText(
              text: '${Prose.orchard} She counted seven before she went in.',
              unlocked: stage == _Stage.after,
              free: k.number('free').round(),
              duration: k.ms('duration'),
              style: Prose.style(context, 18),
              gate: Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: FilledButton.icon(
                  onPressed: stage == _Stage.before ? ask : null,
                  style: FilledButton.styleFrom(
                    disabledBackgroundColor: const Color(0xFFCFC6E4),
                    disabledForegroundColor: const Color(0xFF45376B),
                  ),
                  icon: const Icon(Icons.lock_rounded, size: 18),
                  label: Text(
                    stage == _Stage.before ? 'Unlock chapter' : 'Checking…',
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            TextButton(
              onPressed: stage == _Stage.after ? reset : null,
              child: const Text('Lock again'),
            ),
          ],
        ),
      ),
    ),
  );
}

class _Receipt extends StatelessWidget {
  const _Receipt({required this.k});
  final KnobValues k;

  @override
  Widget build(BuildContext context) => _Confirm(
    builder: (context, stage, ask, reset) => FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ReceiptPrint(
            printed: stage == _Stage.after,
            title: 'Thank you',
            perLine: k.ms('line'),
            slotColor: k.color('color'),
            lines: const [
              ReceiptLine('The Salt Road', '6.90'),
              ReceiptLine('Low Tide', '3.50'),
              ReceiptLine('For the author', '1.00'),
              ReceiptLine('Total', '11.40', strong: true),
            ],
            footer: const Text('Yours to read, on every device'),
          ),
          const SizedBox(height: 18),
          FilledButton(
            onPressed: switch (stage) {
              _Stage.before => ask,
              _Stage.waiting => null,
              _Stage.after => reset,
            },
            child: Text(switch (stage) {
              _Stage.before => 'Pay 11.40',
              _Stage.waiting => 'Confirming…',
              _Stage.after => 'Again',
            }),
          ),
        ],
      ),
    ),
  );
}
