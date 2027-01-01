import 'dart:math' as math;

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

part 'advanced_p1.dart';
part 'advanced_p2.dart';

const _c = MotionCategory.advanced;

final List<MotionEntry> advancedEntries = [
  ..._advancedEntriesP1,
  ..._advancedEntriesP2,
];

class _BankCard extends StatelessWidget {
  const _BankCard({required this.front});
  final bool front;

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(24),
    child: SizedBox(
      height: 192,
      width: double.infinity,
      child: front
          ? const Scenery(
              0,
              child: Padding(
                padding: EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Tidewater',
                      style: TextStyle(
                        fontSize: 21,
                        letterSpacing: -0.5,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    Spacer(),
                    Text(
                      '••••  ••••  ••••  4207',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ColoredBox(
              color: const Color(0xFF4E2340),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 26),
                  Container(height: 42, color: const Color(0xFF1C0C17)),
                  const SizedBox(height: 18),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 22),
                    child: Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 36,
                            decoration: BoxDecoration(
                              color: const Color(0xFFFFE2AE),
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Transform.rotate(
                          angle: -math.pi / 40,
                          child: const Text(
                            '318',
                            style: TextStyle(
                              fontSize: 20,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
    ),
  );
}
