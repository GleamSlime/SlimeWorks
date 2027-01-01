import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';
import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.paper;

final List<MotionEntry> paperEntries = [
  MotionEntry(
    id: 'ink-reveal',
    name: 'Ink reveal',
    component: 'InkReveal',
    file: 'ink_reveal',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.implicit,
    summary: 'A picture soaks into the paper from a few drops with uneven edges, until they meet.',
    approach: 'The clip is made of blobs whose outline is a circle plus three waves. Each spreads fast, slows as the paper drinks, then grows together with the others to the edge. A seed fixes where they fall.',
    apis: ['CustomClipper', 'TweenAnimationBuilder', 'Path.quadraticBezierTo'],
    performance: 'One path clip over a cached child, and none at all once it is fully shown.',
    accessibility: 'Hidden content is out of reach until revealed. With reduced motion it appears at once.',
    keywords: ['wash', 'watercolour', 'mask', 'blot', 'transition', 'splash'],
    hint: 'Tap the picture',
    knobs: const [
      RangeKnob.ms('duration', 'Soaking', 1600, min: 500, max: 3200),
      RangeKnob('drops', 'Drops', 7, min: 1, max: 14),
      RangeKnob('rough', 'Rough edges', 0.14, min: 0, max: 0.35, decimals: 2),
    ],
    state: 'bool _visible = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, visible, set) => Semantics(
        button: true,
        label: 'Illustration',
        child: GestureDetector(
          onTap: () => set(!visible),
          child: AspectRatio(
            aspectRatio: 0.84,
            child: ColoredBox(
              color: const Color(0xFFFBF5E6),
              child: Padding(
                padding: const EdgeInsets.all(18),
                child: InkReveal(
                  visible: visible,
                  duration: k.ms('duration'),
                  drops: k.number('drops').round(),
                  roughness: k.number('rough'),
                  child: const Scenery(1),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _visible = !_visible),
  child: ColoredBox(
    color: const Color(0xFFFBF5E6),
    child: InkReveal(
      visible: _visible,
      duration: ${k.msCode('duration')},
      drops: ${k.numCode('drops')},
      roughness: ${k.numCode('rough', 2)},
      child: const SizedBox(
        width: 240,
        height: 300,
        child: ColoredBox(color: Color(0xFF2A7468)),
      ),
    ),
  ),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap(InkReveal);
      await s.wait(2100);
      await s.tap(InkReveal);
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'wax-seal',
    name: 'Wax seal',
    component: 'WaxSeal',
    file: 'wax_seal',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Wax pours and spreads, a brass seal comes down and leaves its print. Tap the finished seal and it cracks in two.',
    approach: 'Sealing is one timeline of three overlapping acts. Breaking clips the same wax twice along one jagged line and lets the halves turn and fall apart, so the crack always fits.',
    apis: ['AnimationController', 'CustomClipper', 'RadialGradient', 'Path'],
    performance: 'Small painters. At rest nothing runs.',
    accessibility: 'A labelled toggle. With reduced motion the seal is whole or gone without the steps between.',
    keywords: ['letter', 'finish', 'certificate', 'emblem', 'break', 'confirm'],
    hint: 'Seal it, then break it',
    knobs: const [
      ColorKnob('color', 'Wax', Color(0xFFA32330)),
      RangeKnob('size', 'Size', 104, min: 60, max: 130, unit: ' px'),
      RangeKnob.ms('duration', 'Sealing', 1350, min: 700, max: 2600),
    ],
    state: 'bool _sealed = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, sealed, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: SizedBox(
          width: 300,
          height: 210,
          child: CustomPaint(
            painter: const _EnvelopePainter(),
            child: Align(
              alignment: const Alignment(0, 0.12),
              child: WaxSeal(
                sealed: sealed,
                onChanged: set,
                color: k.color('color'),
                size: k.number('size'),
                sealDuration: k.ms('duration'),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
WaxSeal(
  sealed: _sealed,
  onChanged: (v) => setState(() => _sealed = v),
  color: ${k.colorCode('color')},
  size: ${k.numCode('size')},
  sealDuration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(WaxSeal);
      await s.wait(2100);
      await s.tap(WaxSeal);
      await s.wait(1200);
    },
  ),
  MotionEntry(
    id: 'letter-unfold',
    name: 'Letter unfold',
    component: 'LetterUnfold',
    file: 'letter_unfold',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A letter folded in three opens at the top, then at the bottom, and lies flat.',
    approach: 'The page is shown through three windows, the outer two hinged on the middle one. Past a right angle a panel shows its blank back. When everything is flat the panels give way to the plain page.',
    apis: [
      'Matrix4.rotateX',
      'OverflowBox',
      'ClipRect',
      'TweenAnimationBuilder',
    ],
    performance: 'While folding, the page is built three times. Keep it light, and avoid text fields inside.',
    accessibility: 'A button that reports whether it is open. The text can be read only once it is.',
    keywords: ['paper', 'fold', 'invitation', 'open', 'note', '3d'],
    hint: 'Tap the letter',
    knobs: const [
      RangeKnob.ms('duration', 'Unfolding', 1300, min: 500, max: 2800),
      RangeKnob('depth', 'Perspective', 12, min: 2, max: 22),
    ],
    state: 'bool _open = false;',
    demo: (context, k) => Hold<bool>(
      false,
      (context, open, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: LetterUnfold(
          open: open,
          onTap: () => set(!open),
          perspective: k.number('depth') / 10000,
          duration: k.ms('duration'),
          child: const Padding(
            padding: EdgeInsets.fromLTRB(24, 26, 24, 12),
            child: Text(
              'Dear Ines,\n\nthe pears are in. I saved you the crate from the lower rows, and the lamp you left on the step.\n\nCome before the frost does.\n\nTomas',
              textScaler: TextScaler.noScaling,
              style: TextStyle(
                fontFamily: Fonts.serif,
                fontSize: 15,
                height: 1.5,
                fontStyle: FontStyle.italic,
                color: Color(0xFF33261C),
              ),
            ),
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
LetterUnfold(
  open: _open,
  onTap: () => setState(() => _open = !_open),
  duration: ${k.msCode('duration')},
  perspective: ${(k.number('depth') / 10000).toStringAsFixed(4)},
  child: const Center(child: Text('Come before the frost does.')),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap(LetterUnfold);
      await s.wait(2100);
      await s.tap(LetterUnfold);
      await s.wait(1500);
    },
  ),
  MotionEntry(
    id: 'flourish',
    name: 'Chapter flourish',
    component: 'Flourish',
    file: 'flourish',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'An ornament for the end of a chapter, drawn from the middle outwards with a broad pen. Three designs.',
    approach: 'A single curve is walked with its tangent, and an outline is built around it that swells in the middle and on the way down, like a nib. The left half is the right one mirrored.',
    apis: ['PathMetric', 'Tangent', 'CustomPainter', 'TweenAnimationBuilder'],
    performance: 'One filled path, mirrored. Still once drawn.',
    accessibility: 'Purely decorative and hidden from screen readers.',
    keywords: ['ornament', 'divider', 'calligraphy', 'line', 'section', 'end'],
    hint: 'Choose a design',
    replayOnTune: true,
    knobs: const [
      RangeKnob.ms('duration', 'Drawing', 1400, min: 500, max: 3000),
      RangeKnob('nib', 'Pen', 4.5, min: 1.5, max: 9, unit: ' px', decimals: 1),
    ],
    state: 'bool _done = true;',
    demo: (context, k) => Hold<int>(
      0,
      (context, at, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 300,
              child: Text(
                'By evening he had found three more, and he slept with the door open.',
                textAlign: TextAlign.center,
                style: Prose.style(context, 18),
              ),
            ),
            const SizedBox(height: 26),
            SizedBox(
              width: 280,
              height: 72,
              child: Stack(
                children: [
                  for (final style in FlourishStyle.values)
                    _Drawn(
                      on: style.index == at,
                      builder: (on) => Flourish(
                        visible: on,
                        style: style,
                        size: const Size(280, 72),
                        nib: k.number('nib'),
                        duration: k.ms('duration'),
                        color: Theme.of(context).colorScheme.primary,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final (i, name) in const [
                  'Scroll',
                  'Wave',
                  'Vine',
                ].indexed)
                  TextButton(onPressed: () => set(i), child: Text(name)),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
GestureDetector(
  onTap: () => setState(() => _done = !_done),
  child: Flourish(
    visible: _done,
    style: FlourishStyle.scroll,
    nib: ${k.numCode('nib', 1)},
    duration: ${k.msCode('duration')},
  ),
)''',
    script: (s) async {
      await s.wait(1500);
      await s.tap('Wave');
      await s.wait(1900);
      await s.tap('Vine');
      await s.wait(1900);
      await s.tap('Scroll');
      await s.wait(700);
    },
  ),
];

/// Starts undrawn, so that the first ornament is drawn on arrival too.
class _Drawn extends StatefulWidget {
  const _Drawn({required this.on, required this.builder});
  final bool on;
  final Widget Function(bool on) builder;

  @override
  State<_Drawn> createState() => _DrawnState();
}

class _DrawnState extends State<_Drawn> {
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _ready = true);
    });
  }

  @override
  Widget build(BuildContext context) => widget.builder(_ready && widget.on);
}

class _EnvelopePainter extends CustomPainter {
  const _EnvelopePainter();

  @override
  void paint(Canvas canvas, Size size) {
    const paper = Color(0xFFE9D9B8);
    final box = RRect.fromRectAndRadius(
      Offset.zero & size,
      const Radius.circular(8),
    );
    final flap = Path()
      ..moveTo(2, 2)
      ..lineTo(size.width / 2 - 12, size.height * 0.54)
      ..quadraticBezierTo(
        size.width / 2,
        size.height * 0.6,
        size.width / 2 + 12,
        size.height * 0.54,
      )
      ..lineTo(size.width - 2, 2)
      ..close();
    canvas
      ..drawShadow(Path()..addRRect(box), Colors.black45, 6, false)
      ..drawRRect(box, Paint()..color = paper)
      ..drawPath(
        Path()
          ..moveTo(0, size.height)
          ..lineTo(size.width / 2, size.height * 0.44)
          ..lineTo(size.width, size.height)
          ..close(),
        Paint()..color = Color.lerp(paper, Colors.black, 0.05)!,
      )
      ..drawShadow(flap, Colors.black54, 2.5, false)
      ..drawPath(flap, Paint()..color = Color.lerp(paper, Colors.white, 0.28)!);
  }

  @override
  bool shouldRepaint(_EnvelopePainter old) => false;
}
