import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

const _c = MotionCategory.commerce;

final List<MotionEntry> commerceEntries = [
  MotionEntry(
    id: 'cart-flight',
    name: 'Cart flight',
    component: 'CartFlight',
    file: 'cart_flight',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'The product leaves its card, arcs across the screen and drops into the cart, which gives under the weight.',
    approach: 'CartFlight wraps the screen and owns one controller per flight. The path is a quadratic Bézier between the real boxes of the product and the CartTarget, measured at launch, so it works in any layout. Several flights can overlap. The count changes on landing, when the eye is already on the cart.',
    apis: [
      'AnimationController',
      'RenderBox.localToGlobal',
      'Positioned.fromRect',
      'TickerProviderStateMixin',
    ],
    performance: 'Each flying widget sits in a RepaintBoundary and is only transformed. Its controller is disposed on landing.',
    accessibility: 'Flights are hidden from assistive technology and never block touches. Reduced motion skips straight to the landing callback.',
    keywords: ['add to cart', 'basket', 'shop', 'product', 'ecommerce', 'fly'],
    hint: 'Add something to the basket',
    fullBleed: true,
    knobs: const [
      RangeKnob.ms('duration', 'Flight time', 720, min: 300, max: 1800),
      RangeKnob('lift', 'Arc height', 90, min: 0, max: 160, unit: ' px'),
      RangeKnob('spin', 'Spin', -0.5, min: -3, max: 3, decimals: 1),
    ],
    state: 'int _count = 0;',
    demo: (context, k) => CartFlight(
      duration: k.ms('duration'),
      lift: k.number('lift'),
      spin: k.number('spin'),
      child: const _Shelf(),
    ),
    code: (k) =>
        '''
CartFlight(
  duration: ${k.msCode('duration')},
  lift: ${k.numCode('lift')},
  spin: ${k.numCode('spin', 1)},
  child: Column(
    children: [
      CartTarget(
        child: Badge.count(
          count: _count,
          child: const Icon(Icons.shopping_bag_outlined),
        ),
      ),
      Builder(
        builder: (context) => FilledButton(
          onPressed: () => CartFlight.of(context).fly(
            from: context,
            child: const Icon(Icons.local_cafe, size: 40),
            onLanded: () => setState(() => _count++),
          ),
          child: const Text('Add'),
        ),
      ),
    ],
  ),
)''',
    script: (s) async {
      await s.wait(400);
      await s.tap('add0');
      await s.wait(700);
      await s.tap('add1');
      await s.wait(180);
      await s.tap('add2');
      await s.wait(1700);
    },
  ),
  MotionEntry(
    id: 'price-drop',
    name: 'Price drop',
    component: 'PriceDrop',
    file: 'price_drop',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'The old price steps aside and is struck through while the new one takes its place and the saving pops in.',
    approach: 'One tween carries the amount and another carries the staging: the old price shrinks away first, the new one rises into the gap, the strike is drawn, then the saving lands. All three texts are laid out and painted together, so the row never reflows mid-change.',
    apis: ['TweenAnimationBuilder', 'TextPainter', 'Interval', 'CustomPainter'],
    performance:
        'Three short text layouts per frame while it changes and none at rest.',
    accessibility: 'Read as one phrase: the current price, then what it was. Colour is backed by the strike and the percentage.',
    keywords: ['discount', 'sale', 'offer', 'price', 'ecommerce'],
    hint: 'Apply the offer',
    knobs: const [
      RangeKnob('sale', 'Offer price', 62, min: 8, max: 80, unit: ' USD'),
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2400),
      ColorKnob('color', 'Offer colour', Color(0xFFC2304A)),
    ],
    state: 'bool _offer = false;',
    demo: (context, k) => Hold(
      false,
      (context, on, set) => Sheet(
        padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Row(
              children: [
                SizedBox(width: 54, height: 60, child: Vase(Color(0xFF8A3FA8))),
                SizedBox(width: 14),
                Expanded(
                  child: Text(
                    'Tall vase, plum',
                    style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            PriceDrop(
              price: 84,
              salePrice: on ? k.number('sale') : null,
              duration: k.ms('duration'),
              saleColor: k.color('color'),
            ),
            const SizedBox(height: 14),
            FilledButton(
              key: const ValueKey('offer'),
              onPressed: () => set(!on),
              child: Text(on ? 'Remove offer' : 'Apply offer'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
PriceDrop(
  price: 84,
  salePrice: _offer ? ${k.numCode('sale')} : null,
  duration: ${k.msCode('duration')},
  saleColor: ${k.colorCode('color')},
)''',
    script: (s) async {
      await s.wait(500);
      await s.tap('offer');
      await s.wait(2000);
      await s.tap('offer');
      await s.wait(1300);
    },
  ),
  MotionEntry(
    id: 'coupon-tear',
    name: 'Coupon tear',
    component: 'CouponTear',
    file: 'coupon_tear',
    category: _c,
    complexity: Complexity.advanced,
    technique: Technique.explicit,
    summary: 'Pull the stub and it tears along the perforation, hangs by its last fibre, then tumbles away.',
    approach: 'Dragging drives a pull controller directly. The stub is hinged at the bottom of the perforation while it is attached; past the threshold a second controller takes over with a gravity curve. Released early, it springs back. Both halves share one painter, mirrored, so the torn edges match.',
    apis: [
      'GestureDetector',
      'AnimationController.animateBack',
      'Path.arcToPoint',
      'Transform.rotate',
    ],
    performance:
        'The paper is painted once. Tearing and falling only move the stub.',
    accessibility: 'The stub is a labelled button, so the drag is optional. Reduced motion removes it at once.',
    keywords: ['voucher', 'promo', 'discount', 'ticket', 'coupon', 'code'],
    hint: 'Pull the stub down, or tap it',
    knobs: const [
      RangeKnob('pull', 'Pull needed', 90, min: 40, max: 200, unit: ' px'),
      RangeKnob('stub', 'Stub width', 96, min: 72, max: 130, unit: ' px'),
      RangeKnob.ms('fall', 'Fall', 720, min: 300, max: 1600),
    ],
    state: 'bool _used = false;',
    demo: (context, k) => Hold(
      false,
      (context, used, set) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CouponTear(
            torn: used,
            onTorn: () => set(true),
            tearDistance: k.number('pull'),
            stubWidth: k.number('stub'),
            fallDuration: k.ms('fall'),
            stub: const RotatedBox(
              quarterTurns: 1,
              child: Text(
                'Use',
                style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 12, 12),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerLeft,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '15% off',
                      style: TextStyle(
                        fontSize: 32,
                        height: 1.1,
                        letterSpacing: -1,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      child: Text(
                        used ? 'Applied to your order' : 'Glassware, this week',
                        key: ValueKey(used),
                        style: const TextStyle(fontSize: 14),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 56),
          FilledButton.tonal(
            onPressed: used ? () => set(false) : null,
            child: const Text('New coupon'),
          ),
        ],
      ),
    ),
    code: (k) =>
        '''
CouponTear(
  torn: _used,
  onTorn: () => setState(() => _used = true),
  tearDistance: ${k.numCode('pull')},
  stubWidth: ${k.numCode('stub')},
  fallDuration: ${k.msCode('fall')},
  stub: const Text('Use'),
  child: const Center(child: Text('15% off')),
)''',
    script: (s) async {
      await s.wait(400);
      await s.drag('Use', const Offset(4, 52), ms: 500, settle: 120);
      await s.wait(700);
      await s.drag('Use', const Offset(10, 110), ms: 620);
      await s.wait(1500);
      await s.tap('New coupon');
      await s.wait(1000);
    },
  ),
  MotionEntry(
    id: 'parcel-tracker',
    name: 'Parcel tracker',
    component: 'ParcelTracker',
    file: 'parcel_tracker',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.implicit,
    summary: 'A parcel hops along the order stages, crouching before each jump and stamping each stop as it lands.',
    approach: 'Everything is a function of one tweened position. Its fractional part gives the height, tilt and squash of the hop, and its distance to each stop gives that stop its fill and pop, so going back or skipping ahead needs no extra code.',
    apis: ['TweenAnimationBuilder', 'CustomPainter', 'Canvas.scale'],
    performance: 'One small painter, active only while the stage changes.',
    accessibility: 'Announces the current stage and its place in the sequence. Completed stops carry a tick as well as colour.',
    keywords: ['delivery', 'order', 'shipping', 'stepper', 'tracking'],
    hint: 'Move the parcel along',
    knobs: const [
      RangeKnob('hop', 'Hop height', 26, min: 0, max: 48, unit: ' px'),
      RangeKnob('size', 'Parcel', 34, min: 22, max: 46, unit: ' px'),
      RangeKnob.ms('duration', 'Duration', 900, min: 300, max: 2000),
    ],
    state: 'int _stage = 0;',
    demo: (context, k) => Hold(
      0,
      (context, stage, set) => Sheet(
        padding: const EdgeInsets.fromLTRB(12, 22, 12, 18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ParcelTracker(
              stages: const ['Packed', 'Sent', 'Nearby', 'Delivered'],
              current: stage,
              hopHeight: k.number('hop'),
              parcelSize: k.number('size'),
              duration: k.ms('duration'),
            ),
            const SizedBox(height: 22),
            FilledButton(
              key: const ValueKey('next'),
              onPressed: () => set((stage + 1) % 4),
              child: Text(stage == 3 ? 'Start again' : 'Next stage'),
            ),
          ],
        ),
      ),
    ),
    code: (k) =>
        '''
ParcelTracker(
  stages: const ['Packed', 'Sent', 'Nearby', 'Delivered'],
  current: _stage,
  hopHeight: ${k.numCode('hop')},
  parcelSize: ${k.numCode('size')},
  duration: ${k.msCode('duration')},
)''',
    script: (s) async {
      await s.wait(400);
      for (var i = 0; i < 4; i++) {
        await s.tap('next');
        await s.wait(1050);
      }
      await s.wait(200);
    },
  ),
  MotionEntry(
    id: 'colorway-picker',
    name: 'Colourway picker',
    component: 'ColorwayPicker',
    file: 'colorway_picker',
    category: _c,
    complexity: Complexity.intermediate,
    technique: Technique.explicit,
    summary: 'The colour you choose pours out of its swatch and floods the stage, and the product changes as the wave reaches it.',
    approach: 'A painter grows a circle with a gently wavering edge from the exact centre of the tapped swatch. The product is rebuilt in the new colour at the moment the front passes behind it, hidden by a small squash. Swatch rings are springs.',
    apis: ['CustomPainter', 'AnimationController', 'SpringBuilder', 'Interval'],
    performance: 'The flood repaints itself without rebuilding. The product builder runs during the 760 ms change only.',
    accessibility: 'Swatches are 52 px tall buttons with colour names and a selected state.',
    keywords: ['variant', 'color', 'swatch', 'product', 'option'],
    hint: 'Pick a colour',
    knobs: const [
      RangeKnob.ms('duration', 'Duration', 760, min: 300, max: 2000),
      RangeKnob(
        'tint',
        'Backdrop tint',
        0.72,
        min: 0.3,
        max: 0.95,
        decimals: 2,
      ),
    ],
    state: 'int _color = 0;',
    demo: (context, k) => Hold(
      0,
      (context, index, set) => ColorwayPicker(
        colors: _glazes,
        labels: const ['Plum', 'Moss', 'Rust', 'Harbour'],
        index: index,
        onChanged: set,
        height: 320,
        duration: k.ms('duration'),
        tint: k.number('tint'),
        builder: (context, color) =>
            SizedBox(width: 150, height: 190, child: Vase(color)),
      ),
    ),
    code: (k) =>
        '''
ColorwayPicker(
  colors: const [Color(0xFF8A3FA8), Color(0xFF4B7B4A), Color(0xFFC2562D)],
  labels: const ['Plum', 'Moss', 'Rust'],
  index: _color,
  onChanged: (i) => setState(() => _color = i),
  duration: ${k.msCode('duration')},
  tint: ${k.numCode('tint', 2)},
  builder: (context, color) => Icon(Icons.chair, size: 120, color: color),
)''',
    script: (s) async {
      await s.wait(400);
      for (final x in const [206.0, 258.0, 102.0]) {
        await s.tap(Offset(x, 322));
        await s.wait(1150);
      }
    },
  ),
];

const _glazes = [
  Color(0xFF8A3FA8),
  Color(0xFF4B7B4A),
  Color(0xFFC2562D),
  Color(0xFF2F6690),
];

class _Shelf extends StatefulWidget {
  const _Shelf();

  @override
  State<_Shelf> createState() => _ShelfState();
}

class _ShelfState extends State<_Shelf> {
  int _count = 0;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: scheme.surface,
      child: Column(
        children: [
          DemoBar(
            'Vases',
            trailing: Padding(
              padding: const EdgeInsets.only(right: 10),
              child: CartTarget(
                child: CountBadge(
                  count: _count,
                  child: const Icon(Icons.shopping_bag_outlined, size: 30),
                ),
              ),
            ),
          ),
          for (final (i, (name, price)) in const [
            ('Tall, plum', '\$84'),
            ('Bud, moss', '\$32'),
            ('Round, rust', '\$56'),
          ].indexed)
            Expanded(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 16, 0),
                child: Row(
                  children: [
                    Builder(
                      key: ValueKey('vase$i'),
                      builder: (context) => Container(
                        width: 86,
                        height: 92,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(18),
                          color: _glazes[i].withValues(alpha: 0.14),
                        ),
                        child: Vase(_glazes[i]),
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            name,
                            style: const TextStyle(
                              fontSize: 17,
                              height: 1.3,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(price),
                        ],
                      ),
                    ),
                    Builder(
                      builder: (context) => IconButton.filled(
                        key: ValueKey('add$i'),
                        tooltip: 'Add $name',
                        onPressed: () => CartFlight.of(context).fly(
                          from: _vase(context),
                          onLanded: () {
                            if (mounted) setState(() => _count++);
                          },
                          child: Vase(_glazes[i]),
                        ),
                        icon: const Icon(Icons.add),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }

  /// The picture in the same row as the button at [context].
  BuildContext _vase(BuildContext context) {
    late BuildContext found;
    context.visitAncestorElements((row) {
      if (row.widget is! Row) return true;
      void visit(Element e) {
        if (e.widget is Vase) {
          found = e;
        } else {
          e.visitChildElements(visit);
        }
      }

      row.visitChildElements(visit);
      return false;
    });
    return found;
  }
}
