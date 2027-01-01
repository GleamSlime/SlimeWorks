import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.finance;

final List<MotionEntry> financeEntries = [
  MotionEntry(
    id: 'transfer-flow',
    name: 'Transfer flow',
    component: 'TransferFlow',
    file: 'transfer_flow',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Coins spin along the line between two people until the bank answers, then the line seals or turns back.',
    approach: 'One controller loops coins along a curve while the phase is sending. When the result arrives, a second runs the ending: the last coin draws a solid line to the recipient, or reaches halfway and returns. The party who ends up with the money is the one that reacts.',
    apis: [
      'CustomPainter',
      'AnimationController.repeat',
      'PathMetric.extractPath',
      'Interval',
    ],
    performance: 'A single painter in a RepaintBoundary. It only ticks while sending or resolving.',
    accessibility: 'A live region announces each phase. Results differ by icon and by the shape of the line, not only colour.',
    keywords: ['payment', 'send money', 'bank', 'transaction', 'processing'],
    hint: 'Send some money',
    knobs: const [
      RangeKnob('coins', 'Coins', 3, min: 1, max: 6),
      RangeKnob('arc', 'Arc', 34, min: 0, max: 50, unit: ' px'),
      RangeKnob.ms('period', 'Crossing', 1500, min: 700, max: 3000),
    ],
    state: 'TransferPhase _phase = TransferPhase.idle;',
    demo: (context, k) => Hold(
      TransferPhase.idle,
      (context, phase, set) => Sheet(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TransferFlow(
              phase: phase,
              coins: k.number('coins').round(),
              arc: k.number('arc'),
              period: k.ms('period'),
              from: const Portrait(1),
              to: const Portrait(2),
            ),
            Text(
              switch (phase) {
                TransferPhase.idle => 'Send \$240 to Kofi',
                TransferPhase.sending => 'Sending \$240',
                TransferPhase.success => 'Kofi has \$240',
                TransferPhase.failed => 'Returned to you',
              },
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  onPressed: () => set(TransferPhase.sending),
                  child: const Text('Send'),
                ),
                TextButton(
                  onPressed: () => set(TransferPhase.success),
                  child: const Text('Accept'),
                ),
                TextButton(
                  onPressed: () => set(TransferPhase.failed),
                  child: const Text('Decline'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
TransferFlow(
  phase: _phase,
  coins: ${k.numCode('coins')},
  arc: ${k.numCode('arc')},
  period: ${k.msCode('period')},
  from: const CircleAvatar(child: Text('M')),
  to: const CircleAvatar(child: Text('K')),
  onResolved: () => setState(() => _phase = TransferPhase.idle),
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Send');
      await s.wait(1900);
      await s.tap('Accept');
      await s.wait(1700);
      await s.tap('Send');
      await s.wait(1300);
      await s.tap('Decline');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'wallet-stack',
    name: 'Wallet stack',
    component: 'WalletStack',
    file: 'wallet_stack',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'Tap a card and it slides out of the pile while the others drop to the bottom, one just behind the next.',
    approach: 'Each card has a target position and scale worked out from the selection, and a spring to get there. Springs further down the pile are slightly slower, which gives the stagger. Changing your mind mid-flight redirects every card with its current speed.',
    apis: ['SpringBuilder', 'LayoutBuilder', 'Transform.translate'],
    performance: 'Cards are laid out once and then only translated and scaled.',
    accessibility: 'Each card is a named button with a selected state. Tapping the drawn card puts it back.',
    keywords: ['card', 'bank', 'pay', 'account switch', 'credit'],
    hint: 'Tap a card, then tap it again',
    fullBleed: true,
    knobs: const [
      RangeKnob('peek', 'Peek', 54, min: 24, max: 80, unit: ' px'),
      RangeKnob('tucked', 'Tucked peek', 12, min: 4, max: 20, unit: ' px'),
      RangeKnob('radius', 'Corners', 20, min: 8, max: 32, unit: ' px'),
    ],
    state: 'int? _card;',
    demo: (context, k) => Hold<int?>(
      null,
      (context, card, set) => Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 316),
          child: WalletStack(
            selected: card,
            onSelected: set,
            height: 350,
            peek: k.number('peek'),
            tuckedPeek: k.number('tucked'),
            radius: k.number('radius'),
            labels: const ['Joint account', 'Travel', 'Everyday', 'Savings'],
            cards: const [
              _BankCard('Joint', '4 210', Color(0xFF1E4D3A), Color(0xFF7CC8A0)),
              _BankCard(
                'Travel',
                '1 385',
                Color(0xFFE2A33B),
                Color(0xFF6B3E07),
              ),
              _BankCard(
                'Everyday',
                '642',
                Color(0xFF2D3A8C),
                Color(0xFFAEB9FF),
              ),
              _BankCard(
                'Savings',
                '18 900',
                Color(0xFFD9583B),
                Color(0xFFFFE0D2),
              ),
            ],
          ),
        ),
      ),
    ),
    code: (k) =>
        '''
WalletStack(
  selected: _card,
  onSelected: (i) => setState(() => _card = i),
  peek: ${k.numCode('peek')},
  tuckedPeek: ${k.numCode('tucked')},
  radius: ${k.numCode('radius')},
  labels: const ['Joint', 'Travel', 'Everyday'],
  cards: const [
    ColoredBox(color: Color(0xFF1E4D3A)),
    ColoredBox(color: Color(0xFFE2A33B)),
    ColoredBox(color: Color(0xFF2D3A8C)),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('Travel');
      await s.wait(1200);
      await s.tap('Travel');
      await s.wait(900);
      await s.tap('Everyday');
      await s.wait(1200);
      await s.tap('Everyday');
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'scan-frame',
    name: 'Scan frame',
    component: 'ScanFrame',
    file: 'scan_frame',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'A viewfinder sweeps for a code, then snaps onto it and its corners grow until they close.',
    approach: 'While searching, the brackets breathe and a line with a fading tail sweeps both ways. Given the position of a code, a spring moves the frame from the centre onto it and the brackets extend into a full outline. The camera is yours: this is only the overlay.',
    apis: [
      'CustomPainter',
      'Rect.lerp',
      'PathFillType.evenOdd',
      'AnimationController',
    ],
    performance:
        'Paints in its own layer above the camera, which is never rebuilt.',
    accessibility: 'A live region says Searching, then Code found. Reduced motion shows a still frame that jumps to the code.',
    keywords: ['qr', 'barcode', 'camera', 'payment', 'scanner'],
    hint: 'Find the code',
    fullBleed: true,
    loops: true,
    knobs: const [
      RangeKnob('inset', 'Inset', 44, min: 20, max: 90, unit: ' px'),
      RangeKnob('corner', 'Corner length', 30, min: 12, max: 60, unit: ' px'),
      RangeKnob.ms('lock', 'Lock-on', 620, min: 250, max: 1500),
    ],
    state: 'Rect? _code;',
    demo: (context, k) => Hold<Rect?>(
      null,
      (context, code, set) => Stack(
        fit: StackFit.expand,
        children: [
          ScanFrame(
            found: code,
            inset: k.number('inset'),
            cornerLength: k.number('corner'),
            lockDuration: k.ms('lock'),
            child: const CustomPaint(
              painter: _CounterPainter(),
              child: SizedBox.expand(),
            ),
          ),
          Align(
            alignment: const Alignment(0, 0.92),
            child: FilledButton.tonal(
              key: const ValueKey('scan'),
              onPressed: () => set(
                code == null
                    ? const Rect.fromLTRB(0.53, 0.27, 0.81, 0.522)
                    : null,
              ),
              child: Text(code == null ? 'Find the code' : 'Scan again'),
            ),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
ScanFrame(
  found: _code,
  inset: ${k.numCode('inset')},
  cornerLength: ${k.numCode('corner')},
  lockDuration: ${k.msCode('lock')},
  onLocked: () => debugPrint('Open the payment sheet'),
  // Your camera preview goes here.
  child: const ColoredBox(color: Colors.black, child: SizedBox.expand()),
)''',
    script: (s) async {
      await s.wait(2300);
      await s.tap('scan');
      await s.wait(1500);
      await s.tap('scan');
      await s.wait(1100);
    },
  ),
  MotionEntry(
    id: 'coin-jar',
    name: 'Coin jar',
    component: 'CoinJar',
    file: 'coin_jar',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Coins drop into a savings jar, knock against each other and settle into a pile that is never quite the same twice.',
    approach: 'A small position-based physics simulation: gravity, circle collisions solved in five passes, a rounded floor and a narrow neck. It runs in fixed 120 Hz steps whatever the display does, and the ticker stops a quarter of a second after the last coin comes to rest.',
    apis: ['Ticker', 'CustomPainter', 'ValueNotifier'],
    performance: 'Collision work grows with the square of the coin count. Forty is comfortable; keep it under a hundred.',
    accessibility: 'Reports coins and capacity. Under reduced motion the simulation runs out of sight and only the result is shown.',
    keywords: ['savings', 'goal', 'piggy bank', 'physics', 'money'],
    hint: 'Save something',
    knobs: const [
      RangeKnob('gravity', 'Gravity', 2400, min: 600, max: 4000),
      RangeKnob('bounce', 'Bounce', 0.32, min: 0, max: 0.6, decimals: 2),
    ],
    state: 'int _saved = 6;',
    demo: (context, k) => Hold(
      6,
      (context, saved, set) => FittedBox(
        fit: BoxFit.scaleDown,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CoinJar(
              count: saved,
              gravity: k.number('gravity'),
              bounce: k.number('bounce'),
            ),
            const SizedBox(height: 24),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                FilledButton.tonal(
                  onPressed: () => set(math.max(0, saved - 8)),
                  child: const Text('Spend'),
                ),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => set(math.min(40, saved + 8)),
                  child: const Text('Save'),
                ),
              ],
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
CoinJar(
  count: _saved,
  capacity: 40,
  gravity: ${k.numCode('gravity')},
  bounce: ${k.numCode('bounce', 2)},
)''',
    script: (s) async {
      await s.wait(300);
      await s.tap('Save');
      await s.wait(1300);
      await s.tap('Save');
      await s.wait(1800);
      await s.tap('Spend');
      await s.wait(900);
    },
  ),
  MotionEntry(
    id: 'budget-split',
    name: 'Budget split',
    component: 'BudgetSplit',
    file: 'budget_split',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'One stacked bar comes apart into labelled rows you can compare, and folds back into the total.',
    approach: 'Every segment has two rectangles: its place in the total and its row in the comparison. A staggered tween moves it between them, lowest row first, so segments never cross. Because the marks persist, the eye can follow a category from one view to the other.',
    apis: ['TweenAnimationBuilder', 'Rect.lerp', 'Interval', 'Stack'],
    performance: 'Animates layout for a handful of boxes. Fine for a card, not meant for hundreds of rows.',
    accessibility: 'Reads as one element with every category and amount, and an expanded state.',
    keywords: ['expense', 'spending', 'breakdown', 'categories', 'chart'],
    hint: 'Tap the bar',
    knobs: const [
      RangeKnob('bar', 'Bar height', 34, min: 16, max: 56, unit: ' px'),
      RangeKnob('row', 'Row height', 50, min: 44, max: 58, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2200),
    ],
    state: 'bool _split = false;',
    demo: (context, k) => Hold(
      false,
      (context, split, set) => Sheet(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('March', style: TextStyle(fontSize: 14, height: 1.2)),
            const Text(
              '\$2,150',
              style: TextStyle(
                fontSize: 32,
                height: 1.2,
                letterSpacing: -1,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 10),
            BudgetSplit(
              expanded: split,
              onTap: () => set(!split),
              barHeight: k.number('bar'),
              rowHeight: k.number('row'),
              duration: k.ms('duration'),
              shares: _shares,
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
BudgetSplit(
  expanded: _split,
  onTap: () => setState(() => _split = !_split),
  barHeight: ${k.numCode('bar')},
  rowHeight: ${k.numCode('row')},
  duration: ${k.msCode('duration')},
  shares: const [
    BudgetShare('Rent', 980, Color(0xFF12704A)),
    BudgetShare('Food', 520, Color(0xFFE2A33B)),
    BudgetShare('Travel', 390, Color(0xFFD9583B)),
    BudgetShare('Other', 260, Color(0xFF4C63C9)),
  ],
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap(BudgetSplit);
      await s.wait(1900);
      await s.tap(BudgetSplit);
      await s.wait(1400);
    },
  ),
];

const _shares = [
  BudgetShare('Rent', 980, Color(0xFF12704A)),
  BudgetShare('Food', 520, Color(0xFFE2A33B)),
  BudgetShare('Travel', 390, Color(0xFFD9583B)),
  BudgetShare('Other', 260, Color(0xFF4C63C9)),
];

class _BankCard extends StatelessWidget {
  const _BankCard(this.name, this.balance, this.color, this.mark);
  final String name;
  final String balance;
  final Color color;
  final Color mark;

  @override
  Widget build(BuildContext context) {
    final ink = color.computeLuminance() > 0.4
        ? const Color(0xFF14171F)
        : Colors.white;
    return CustomPaint(
      painter: _CardPainter(color, mark),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
        child: DefaultTextStyle.merge(
          style: TextStyle(color: ink, height: 1.2),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      maxLines: 1,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  Text(
                    '€$balance',
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
              const Spacer(),
              const Text('•••• 2071', style: TextStyle(fontSize: 15)),
            ],
          ),
        ),
      ),
    );
  }
}

class _CardPainter extends CustomPainter {
  const _CardPainter(this.color, this.mark);
  final Color color;
  final Color mark;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = color);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..color = mark.withValues(alpha: 0.5);
    for (var i = 1; i < 5; i++) {
      canvas.drawCircle(
        Offset(size.width * 0.92, size.height * 0.98),
        22.0 * i,
        line,
      );
    }
  }

  @override
  bool shouldRepaint(_CardPainter old) =>
      old.color != color || old.mark != mark;
}

/// A café counter with a payment code on a stand, seen through a camera.
class _CounterPainter extends CustomPainter {
  const _CounterPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    canvas
      ..drawRect(Offset.zero & size, Paint()..color = const Color(0xFF6E8F86))
      ..drawRect(
        Rect.fromLTWH(0, h * 0.66, w, h),
        Paint()..color = const Color(0xFFB98452),
      )
      ..drawRect(
        Rect.fromLTWH(0, h * 0.66, w, 10),
        Paint()..color = const Color(0xFFD8A673),
      );
    // Cup.
    final cup = Path()
      ..moveTo(w * 0.14, h * 0.5)
      ..lineTo(w * 0.4, h * 0.5)
      ..cubicTo(w * 0.4, h * 0.68, w * 0.36, h * 0.72, w * 0.27, h * 0.72)
      ..cubicTo(w * 0.18, h * 0.72, w * 0.14, h * 0.68, w * 0.14, h * 0.5)
      ..close();
    canvas
      ..drawArc(
        Rect.fromLTWH(w * 0.35, h * 0.52, w * 0.12, h * 0.12),
        -1.4,
        2.9,
        false,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 8
          ..color = const Color(0xFFF7EBDD),
      )
      ..drawPath(cup, Paint()..color = const Color(0xFFF7EBDD));
    // Stand and code.
    final card = Rect.fromLTRB(w * 0.49, h * 0.2, w * 0.85, h * 0.7);
    canvas.drawRRect(
      RRect.fromRectAndRadius(card, const Radius.circular(12)),
      Paint()..color = Colors.white,
    );
    final box = Rect.fromLTRB(w * 0.53, h * 0.27, w * 0.81, h * 0.522);
    const n = 17;
    final u = box.width / n;
    final ink = Paint()..color = const Color(0xFF14171F);
    final random = math.Random(5);
    bool finder(int x, int y) =>
        (x < 6 && y < 6) || (x > n - 7 && y < 6) || (x < 6 && y > n - 7);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        if (finder(x, y) || random.nextDouble() < 0.5) continue;
        canvas.drawRect(
          Rect.fromLTWH(box.left + x * u, box.top + y * u, u + 0.3, u + 0.3),
          ink,
        );
      }
    }
    for (final (x, y) in const [(0, 0), (n - 5, 0), (0, n - 5)]) {
      final o = box.topLeft + Offset(x * u, y * u);
      canvas
        ..drawRect(
          (o & Size.square(u * 5)).deflate(u / 2),
          Paint()
            ..style = PaintingStyle.stroke
            ..strokeWidth = u
            ..color = ink.color,
        )
        ..drawRect(
          Rect.fromLTWH(o.dx + u * 1.75, o.dy + u * 1.75, u * 1.5, u * 1.5),
          ink,
        );
    }
    for (final (y, len) in const [(0.57, 0.22), (0.61, 0.14)]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(w * 0.53, h * y, w * len, 6),
          const Radius.circular(3),
        ),
        Paint()..color = const Color(0xFFCBD0D9),
      );
    }
  }

  @override
  bool shouldRepaint(_CounterPainter old) => false;
}
