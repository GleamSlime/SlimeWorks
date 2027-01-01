import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

part 'profile_p1.dart';
part 'profile_p2.dart';

const _c = MotionCategory.profile;

const _bio =
    'Ceramicist and part-time cartographer. I map the clay pits of the lower valley and turn what I find into bowls. '
    'Currently working through a set of forty glazes named after rivers, most of which have come out green. '
    'The studio is open on Thursdays, and there is usually soup.';

final List<MotionEntry> profileEntries = [
  ..._profileEntriesP1,
  ..._profileEntriesP2,
];

class _Stamp extends StatelessWidget {
  const _Stamp(this.text, this.color);
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
    decoration: BoxDecoration(
      color: color,
      borderRadius: BorderRadius.circular(12),
    ),
    child: Text(
      text,
      style: const TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w700,
        color: Colors.white,
      ),
    ),
  );
}
