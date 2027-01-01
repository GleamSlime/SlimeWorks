import 'achievements.dart';
import 'advanced.dart';
import 'assistant.dart';
import 'authentication.dart';
import 'backdrops.dart';
import 'charts.dart';
import 'collections.dart';
import 'commerce.dart';
import 'community.dart';
import 'compositions.dart';
import 'digital.dart';
import 'dimension.dart';
import 'discovery.dart';
import 'entry.dart';
import 'feedback.dart';
import 'finance.dart';
import 'fluid.dart';
import 'gaming.dart';
import 'generative.dart';
import 'home.dart';
import 'kinetic.dart';
import 'learning.dart';
import 'light.dart';
import 'loading.dart';
import 'media.dart';
import 'messaging.dart';
import 'microinteractions.dart';
import 'navigation.dart';
import 'paper.dart';
import 'particles.dart';
import 'productivity.dart';
import 'profile.dart';
import 'publishing.dart';
import 'reading.dart';
import 'scenes.dart';
import 'security.dart';
import 'settings.dart';
import 'touch.dart';
import 'travel.dart';
import 'weather.dart';
import 'wellness.dart';
import 'writing.dart';

export 'entry.dart';

/// Every component in the library, in display order.
final List<MotionEntry> catalog = [
  ...authenticationEntries,
  ...profileEntries,
  ...navigationEntries,
  ...settingsEntries,
  ...loadingEntries,
  ...microinteractionEntries,
  ...advancedEntries,
  ...commerceEntries,
  ...financeEntries,
  ...travelEntries,
  ...messagingEntries,
  ...mediaEntries,
  ...chartsEntries,
  ...learningEntries,
  ...wellnessEntries,
  ...weatherEntries,
  ...productivityEntries,
  ...gamingEntries,
  ...securityEntries,
  ...assistantEntries,
  ...homeEntries,
  ...readingEntries,
  ...discoveryEntries,
  ...writingEntries,
  ...collectionsEntries,
  ...communityEntries,
  ...achievementsEntries,
  ...publishingEntries,
  ...feedbackEntries,
  ...paperEntries,
  ...generativeEntries,
  ...fluidEntries,
  ...particlesEntries,
  ...backdropsEntries,
  ...dimensionEntries,
  ...kineticEntries,
  ...lightEntries,
  ...touchEntries,
  ...scenesEntries,
  ...digitalEntries,
  ...compositionsEntries,
];

/// Categories that have something to show, in display order.
final List<MotionCategory> categories = [
  for (final c in MotionCategory.values)
    if (catalog.any((e) => e.category == c)) c,
];
