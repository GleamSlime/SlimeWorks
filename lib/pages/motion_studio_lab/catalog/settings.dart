import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'demo_kit.dart';
import 'entry.dart';

part 'settings_p1.dart';
part 'settings_p2.dart';

const _c = MotionCategory.settings;

final List<MotionEntry> settingsEntries = [
  ..._settingsEntriesP1,
  ..._settingsEntriesP2,
];
