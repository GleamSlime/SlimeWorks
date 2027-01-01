import 'package:material_ui/material_ui.dart';

import 'motion_script.dart';

/// Groups in the library, in display order.
enum MotionCategory {
  authentication(
    'Authentication',
    'Sign-in, sign-up, codes and onboarding',
    Color(0xFF5B4FE0),
    Color(0xFFE1DEFF),
  ),
  profile(
    'Profile',
    'Avatars, headers, counters and badges',
    Color(0xFFD9481F),
    Color(0xFFFFDDCF),
  ),
  navigation(
    'Navigation',
    'Bars, drawers, routes and page gestures',
    Color(0xFF0C7A69),
    Color(0xFFCBE9E1),
  ),
  settings(
    'Settings and UI',
    'Toggles, inputs, dialogs and states',
    Color(0xFF2C5FD6),
    Color(0xFFD5E3FB),
  ),
  loading(
    'Loading',
    'Progress, skeletons and refresh',
    Color(0xFF9A6100),
    Color(0xFFFAE7B6),
  ),
  microinteractions(
    'Microinteractions',
    'The small confirmations',
    Color(0xFFC32A5E),
    Color(0xFFFBD6E2),
  ),
  advanced(
    'Creative',
    'Physics, particles, liquid and depth',
    Color(0xFFF0A93C),
    Color(0xFF1B2038),
  ),
  commerce(
    'Shopping',
    'Carts, prices, coupons and deliveries',
    Color(0xFF8A3FA8),
    Color(0xFFF1E0F7),
  ),
  finance(
    'Finance',
    'Transfers, wallets, budgets and savings',
    Color(0xFF12704A),
    Color(0xFFD5EFDF),
  ),
  travel(
    'Maps and travel',
    'Routes, markers, bearings and departures',
    Color(0xFF0B6A9E),
    Color(0xFFCFE9F5),
  ),
  messaging(
    'Messaging',
    'Typing, voice notes, reactions and stories',
    Color(0xFF3D55E8),
    Color(0xFFDEE4FF),
  ),
  media(
    'Audio and media',
    'Players, spectra, waveforms and lyrics',
    Color(0xFFFF7F5C),
    Color(0xFF211825),
  ),
  charts(
    'Charts',
    'Data that moves without losing its meaning',
    Color(0xFF2B4C86),
    Color(0xFFDFE8F3),
  ),
  learning(
    'Learning',
    'Quizzes, word building, handwriting and lessons',
    Color(0xFFA85200),
    Color(0xFFFFE8CB),
  ),
  wellness(
    'Wellness',
    'Breathing, hydration and effort',
    Color(0xFF0D747D),
    Color(0xFFD0EFEE),
  ),
  weather(
    'Weather',
    'Skies, sun and wind',
    Color(0xFF35659A),
    Color(0xFFD8E7F5),
  ),
  productivity(
    'Productivity',
    'Calendars, ordering, focus and streaks',
    Color(0xFF6546C4),
    Color(0xFFE9E2FC),
  ),
  gaming(
    'Games',
    'Prizes, levels, loot and rankings',
    Color(0xFFFFC53D),
    Color(0xFF251C42),
  ),
  security(
    'Security',
    'Scans, locks and hidden content',
    Color(0xFF356B2E),
    Color(0xFFE0EDD9),
  ),
  assistant(
    'AI assistants',
    'Listening, thinking, streaming and working',
    Color(0xFFA596FF),
    Color(0xFF15172C),
  ),
  home(
    'Smart home',
    'Heat, light and shade',
    Color(0xFF8A5424),
    Color(0xFFF3E7D8),
  ),
  reading(
    'Reading',
    'Pages, highlights, chapters and type',
    Color(0xFF8C3B2A),
    Color(0xFFF3E3DA),
  ),
  discovery(
    'Discovery',
    'Topics, shelves and filtered grids',
    Color(0xFF1F6F78),
    Color(0xFFD6EBEA),
  ),
  writing(
    'Writing',
    'Formatting, saving and corrections',
    Color(0xFF3F4FA3),
    Color(0xFFE2E6F4),
  ),
  collections(
    'Collections',
    'Lists, folders and bookmarks',
    Color(0xFF9A3B6B),
    Color(0xFFF6E0EA),
  ),
  community(
    'Community',
    'Threads, groups, ratings and polls',
    Color(0xFF2F6B4F),
    Color(0xFFDCEDE2),
  ),
  achievements(
    'Goals and habits',
    'Stamps, milestones and piles of finished books',
    Color(0xFF8A5A00),
    Color(0xFFFBEBC4),
  ),
  publishing(
    'Publishing and access',
    'Going live, unlocking, receipts and memberships',
    Color(0xFF5A3E9B),
    Color(0xFFE9E1F6),
  ),
  feedback(
    'Notices',
    'Stacked updates, connection and sent reports',
    Color(0xFF2A62A8),
    Color(0xFFDCE8F6),
  ),
  paper(
    'Paper and ink',
    'Letters, seals, ink and ornament',
    Color(0xFF7A2E2E),
    Color(0xFFEFE6D6),
  ),
  generative(
    'Generative art',
    'Patterns grown from rules',
    Color(0xFFD9431E),
    Color(0xFFEFEBE1),
  ),
  fluid(
    'Fluid and ripples',
    'Water, ink and liquid metal',
    Color(0xFF5FD0C5),
    Color(0xFF0A2229),
  ),
  particles(
    'Particles',
    'Swarms, dust and points that take shape',
    Color(0xFFFFB454),
    Color(0xFF14151F),
  ),
  backdrops(
    'Cinematic backdrops',
    'Skies, light and colour to set behind a screen',
    Color(0xFF8FE3B0),
    Color(0xFF0B1620),
  ),
  dimension(
    'Depth and 3D',
    'Solids, globes and blocks with real perspective',
    Color(0xFF2B50E0),
    Color(0xFFE4E8F2),
  ),
  kinetic(
    'Kinetic type',
    'Words that move as shapes',
    Color(0xFFC8202F),
    Color(0xFFF3EFE6),
  ),
  light(
    'Light and energy',
    'Beams, sparks and foil',
    Color(0xFFFF9D5C),
    Color(0xFF110F16),
  ),
  touch(
    'Touch art',
    'Pictures that answer to fingers',
    Color(0xFF4FC3D9),
    Color(0xFF101722),
  ),
  scenes(
    'Scene changes',
    'Ways from one screen to the next',
    Color(0xFFB4532A),
    Color(0xFFEDE6DC),
  ),
  digital(
    'Screen and optics',
    'Tubes, print dots, mirrors and glitches',
    Color(0xFF9BE38C),
    Color(0xFF0E1411),
  ),
  compositions(
    'Compositions',
    'Complete pieces with a beginning and an end',
    Color(0xFFF2C14E),
    Color(0xFF0F1016),
  );

  const MotionCategory(this.label, this.blurb, this.accent, this.stage);

  final String label;
  final String blurb;

  /// Accent given to components on this category's stages.
  final Color accent;

  /// Stage backdrop in the light theme.
  final Color stage;

  /// Categories about light and glow are staged in the dark in both themes.
  bool get alwaysDark => stage.computeLuminance() < 0.2;

  /// Whether this belongs to the motion graphics half of the library.
  bool get isArt => index >= generative.index;

  Color backdrop(Brightness brightness) =>
      brightness == Brightness.light || alwaysDark
      ? stage
      : Color.lerp(const Color(0xFF12151D), accent, 0.2)!;
}

enum Complexity {
  simple('Simple'),
  intermediate('Intermediate'),
  advanced('Advanced');

  const Complexity(this.label);
  final String label;
}

/// How a component is driven.
enum Technique {
  /// The component is a function of its inputs; changing one animates it.
  implicit(
    'Implicit',
    'Value-driven. Change a property and it animates; there is no controller to manage.',
  ),

  /// The component owns a controller, ticker, route or scroll position.
  explicit(
    'Explicit',
    'Timeline-driven. A controller, ticker, route or scroll position runs it, and the component manages its lifecycle.',
  );

  const Technique(this.label, this.explanation);
  final String label;
  final String explanation;
}

/// A tunable property exposed on the preview screen.
sealed class Knob {
  const Knob(this.id, this.label);
  final String id;
  final String label;
  Object get initial;
}

class RangeKnob extends Knob {
  const RangeKnob(
    super.id,
    super.label,
    this.initial, {
    required this.min,
    required this.max,
    this.unit = '',
    this.decimals = 0,
  });

  /// A duration in milliseconds.
  const RangeKnob.ms(
    String id,
    String label,
    double initial, {
    double min = 100,
    double max = 3000,
  }) : this(id, label, initial, min: min, max: max, unit: ' ms');

  @override
  final double initial;
  final double min;
  final double max;
  final String unit;
  final int decimals;

  String format(double value) => '${value.toStringAsFixed(decimals)}$unit';
}

class ColorKnob extends Knob {
  const ColorKnob(super.id, super.label, this.initial);

  @override
  final Color initial;

  static const palette = [
    Color(0xFF5B4FE0),
    Color(0xFF2C5FD6),
    Color(0xFF0C7A69),
    Color(0xFFF0A93C),
    Color(0xFFD9481F),
    Color(0xFFC32A5E),
  ];

  List<Color> get options =>
      [initial, ...palette.where((c) => c != initial)].take(6).toList();
}

class ChoiceKnob<T extends Enum> extends Knob {
  const ChoiceKnob(super.id, super.label, this.options, this.initial);

  final List<T> options;
  @override
  final T initial;
}

class SwitchKnob extends Knob {
  const SwitchKnob(super.id, super.label, {this.initial = false});
  @override
  final bool initial;
}

/// Current knob settings, with typed access.
class KnobValues {
  KnobValues(List<Knob> knobs, [Map<String, Object> overrides = const {}])
    : _values = {
        for (final knob in knobs) knob.id: overrides[knob.id] ?? knob.initial,
      };

  final Map<String, Object> _values;

  double number(String id) => _values[id]! as double;
  Duration ms(String id) => Duration(milliseconds: number(id).round());
  Color color(String id) => _values[id]! as Color;
  bool flag(String id) => _values[id]! as bool;
  T choice<T extends Enum>(String id) => _values[id]! as T;

  // Dart source for the code sample.
  String msCode(String id) =>
      'const Duration(milliseconds: ${number(id).round()})';
  String numCode(String id, [int decimals = 0]) =>
      number(id).toStringAsFixed(decimals);
  String colorCode(String id) =>
      'const Color(0x${color(id).toARGB32().toRadixString(16).padLeft(8, '0').toUpperCase()})';
}

typedef DemoBuilder = Widget Function(BuildContext context, KnobValues k);

/// Everything the showcase, the docs and the GIF recorder know about one
/// component.
class MotionEntry {
  const MotionEntry({
    required this.id,
    required this.name,
    required this.component,
    required this.file,
    required this.category,
    required this.complexity,
    required this.technique,
    required this.summary,
    required this.approach,
    required this.apis,
    required this.performance,
    required this.accessibility,
    required this.demo,
    required this.code,
    required this.script,
    this.state = '',
    this.hint,
    this.knobs = const [],
    this.replayOnTune = false,
    this.fullBleed = false,
    this.loops = false,
    this.curve,
    this.curveName,
    this.keywords = const [],
  });

  /// URL-safe name; also the file name of the GIF and the documentation page.
  final String id;
  final String name;

  /// Public class or function that developers call.
  final String component;

  /// File name inside the category's source folder.
  final String file;
  final MotionCategory category;
  final Complexity complexity;
  final Technique technique;
  final String summary;
  final String approach;

  /// Framework APIs worth reading about to understand the implementation.
  final List<String> apis;
  final String performance;
  final String accessibility;
  final DemoBuilder demo;

  /// Widget expression for the code sample, reflecting the current knobs.
  final String Function(KnobValues k) code;

  /// Fields the code sample expects on the surrounding `State`.
  final String state;

  /// Gestures that show the component off.
  final Future<void> Function(MotionScript s) script;

  /// One line telling visitors how to interact.
  final String? hint;
  final List<Knob> knobs;

  /// Whether tuning restarts the demo. Set for entrances.
  final bool replayOnTune;

  /// Whether the demo fills the stage like a phone screen.
  final bool fullBleed;

  /// Whether the component never comes to rest.
  final bool loops;

  /// Main easing, plotted on the preview screen.
  final Curve? curve;
  final String? curveName;
  final List<String> keywords;

  String get sourcePath => 'lib/src/${category.name}/$file.dart';

  /// Whether the piece can fill the whole screen.
  bool get immersive => category.isArt && fullBleed;

  String get gifPath => 'doc/assets/animations/${category.name}/$id.gif';

  String fullCode(KnobValues k) => [
    "import 'package:flutter_motion_studio/flutter_motion_studio.dart';",
    if (state.isNotEmpty) state.trim(),
    code(k).trim(),
  ].join('\n\n');

  /// How well [query] fits, or 0 if any of its words is missing.
  ///
  /// Words in the name count most, then keywords, then everything else.
  int relevance(String query) {
    final words = query.toLowerCase().split(RegExp(r'\s+'))
      ..removeWhere((w) => w.isEmpty);
    final title = '$name $component'.toLowerCase();
    final tags = keywords.join(' ').toLowerCase();
    final rest = [
      category.name,
      category.label,
      technique.label,
      complexity.label,
      summary,
      ...apis,
    ].join(' ').toLowerCase();
    var score = 1;
    for (final word in words) {
      if (title.contains(word)) {
        score += 100;
      } else if (tags.contains(word)) {
        score += 10;
      } else if (rest.contains(word)) {
        score += 1;
      } else {
        return 0;
      }
    }
    return score;
  }

  bool matches(String query) => relevance(query) > 0;
}
