import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

part 'authentication_p1.dart';
part 'authentication_p2.dart';

const _c = MotionCategory.authentication;

final List<MotionEntry> authenticationEntries = [
  ..._authenticationEntriesP1,
  ..._authenticationEntriesP2,
];
