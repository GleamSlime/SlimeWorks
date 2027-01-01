import 'package:material_ui/material_ui.dart';

/// Fonts bundled with the showcase.
abstract final class Fonts {
  static const text = 'Schibsted Grotesk';
  static const code = 'JetBrains Mono';

  /// Set in demos that show a page of prose.
  static const serif = 'Literata';
}

/// Vermilion pencil, used for playheads and anything that is "live".
const pencil = Color(0xFFF0442E);

/// Non-photo blue, the colour animators sketch construction lines in.
const draft = Color(0xFF7DB9E8);

const ink = Color(0xFF14171F);

ThemeData showcaseTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: const Color(0xFF4A5470),
        brightness: brightness,
      ).copyWith(
        primary: dark ? const Color(0xFFF1F3F8) : ink,
        onPrimary: dark ? ink : Colors.white,
        surface: dark ? const Color(0xFF171A22) : Colors.white,
        onSurface: dark ? const Color(0xFFF1F3F8) : ink,
        onSurfaceVariant: dark
            ? const Color(0xFFA3ABBD)
            : const Color(0xFF5A6274),
        outlineVariant: dark
            ? const Color(0xFF2C313F)
            : const Color(0xFFDCE0E7),
        outline: dark ? const Color(0xFF5B6377) : const Color(0xFF9AA2B2),
        surfaceContainerHighest: dark
            ? const Color(0xFF242936)
            : const Color(0xFFE6E9EF),
        surfaceContainerHigh: dark
            ? const Color(0xFF1E222D)
            : const Color(0xFFF4F6F9),
      );
  return _base(scheme).copyWith(
    scaffoldBackgroundColor: dark
        ? const Color(0xFF0F1117)
        : const Color(0xFFF1F3F6),
  );
}

/// Theme used inside a preview stage, tinted by [accent] so that components
/// demonstrate how they pick up a host app's colours.
ThemeData stageTheme(Color accent, Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final primary = dark ? Color.lerp(accent, Colors.white, 0.28)! : accent;
  final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness)
      .copyWith(
        primary: primary,
        onPrimary:
            ThemeData.estimateBrightnessForColor(primary) == Brightness.dark
            ? Colors.white
            : ink,
        surface: dark ? const Color(0xFF1D212C) : Colors.white,
        onSurface: dark ? const Color(0xFFF1F3F8) : ink,
        onSurfaceVariant: dark
            ? const Color(0xFFB0B7C8)
            : const Color(0xFF535B6D),
        // Quiet buttons sit on a tinted backdrop, so they are plain paper.
        secondaryContainer: dark ? const Color(0xFF2B303E) : Colors.white,
        onSecondaryContainer: dark ? const Color(0xFFF1F3F8) : ink,
      );
  return _base(scheme).copyWith(
    scaffoldBackgroundColor: scheme.surface,
    chipTheme: ChipThemeData(
      color: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? scheme.primary
            : scheme.secondaryContainer,
      ),
      side: BorderSide.none,
      shape: const StadiumBorder(),
      secondaryLabelStyle: TextStyle(
        fontFamily: Fonts.text,
        fontWeight: FontWeight.w600,
        color: scheme.onPrimary,
      ),
    ),
  );
}

ThemeData _base(ColorScheme scheme) => ThemeData(
  colorScheme: scheme,
  fontFamily: Fonts.text,
  splashFactory: InkSparkle.splashFactory,
  textTheme: const TextTheme(
    displayLarge: TextStyle(
      fontSize: 52,
      height: 1,
      letterSpacing: -2,
      fontWeight: FontWeight.w800,
    ),
    headlineMedium: TextStyle(
      fontSize: 30,
      height: 1.1,
      letterSpacing: -0.9,
      fontWeight: FontWeight.w700,
    ),
    titleLarge: TextStyle(
      fontSize: 21,
      height: 1.2,
      letterSpacing: -0.4,
      fontWeight: FontWeight.w700,
    ),
    titleMedium: TextStyle(
      fontSize: 16,
      height: 1.25,
      letterSpacing: -0.1,
      fontWeight: FontWeight.w600,
    ),
    bodyLarge: TextStyle(fontSize: 17, height: 1.5, letterSpacing: 0),
    bodyMedium: TextStyle(fontSize: 15, height: 1.5, letterSpacing: 0),
    bodySmall: TextStyle(fontSize: 13, height: 1.4, letterSpacing: 0),
    labelLarge: TextStyle(
      fontSize: 15,
      letterSpacing: 0,
      fontWeight: FontWeight.w600,
    ),
  ),
);
