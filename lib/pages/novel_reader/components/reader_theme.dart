import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';

/// 把阅读器子树整体染成当前纸张配色。
///
/// 阅读器的图标、弹层、状态栏都不该跟着 App 明暗主题走：用户选了羊皮纸，
/// 图标就该是羊皮纸上的墨色；选了石墨，文字和状态栏图标就该反过来。
/// 这里一次覆盖 [AppSemantic] / [ColorScheme] / 文字图标色 / 分割线，
/// 并通过 [AnnotatedRegion] 同步系统状态栏，子树里的组件无需再各自判断。
class ReaderPaperTheme extends StatelessWidget {
  const ReaderPaperTheme({
    super.key,
    required this.paperColor,
    required this.child,
  });

  final Color paperColor;
  final Widget child;

  static SystemUiOverlayStyle overlayStyleFor(Color paper) {
    final dark = AppReaderPaper.isDark(paper);
    return SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
      statusBarBrightness: dark ? Brightness.dark : Brightness.light,
      systemNavigationBarColor: paper,
      systemNavigationBarIconBrightness: dark
          ? Brightness.light
          : Brightness.dark,
      systemNavigationBarDividerColor: Colors.transparent,
    );
  }

  static AppSemantic semanticFor(Color paper) {
    final dark = AppReaderPaper.isDark(paper);
    final base = dark ? AppSemantic.dark : AppSemantic.light;
    final foreground = AppReaderPaper.foregroundFor(paper);
    final accent = AppReaderPaper.accentFor(paper);
    final panel = AppReaderPaper.panelFor(paper);

    return base.copyWith(
      isDark: dark,
      canvas: paper,
      surface: panel,
      surfaceRaised: panel,
      surfaceSunken: AppReaderPaper.sunkenFor(paper),
      surfaceHover: Color.alphaBlend(foreground.withValues(alpha: 0.06), paper),
      surfaceActive: Color.alphaBlend(foreground.withValues(alpha: 0.1), paper),
      hairline: foreground.withValues(alpha: 0.12),
      border: foreground.withValues(alpha: 0.18),
      borderStrong: foreground.withValues(alpha: 0.28),
      textPrimary: foreground,
      textSecondary: AppReaderPaper.secondaryForegroundFor(paper),
      textTertiary: AppReaderPaper.tertiaryForegroundFor(paper),
      textDisabled: foreground.withValues(alpha: 0.32),
      accent: accent,
      accentSolid: accent,
      accentOn: ThemeData.estimateBrightnessForColor(accent) == Brightness.light
          ? Colors.black
          : Colors.white,
      accentText: accent,
      accentContainer: Color.alphaBlend(
        accent.withValues(alpha: dark ? 0.2 : 0.12),
        paper,
      ),
      accentContainerBorder: accent.withValues(alpha: dark ? 0.36 : 0.28),
      accentGradient: LinearGradient(colors: [accent, accent]),
    );
  }

  @override
  Widget build(BuildContext context) {
    final base = Theme.of(context);
    final semantic = semanticFor(paperColor);
    final dark = semantic.isDark;
    final foreground = semantic.textPrimary;

    final theme = base.copyWith(
      brightness: dark ? Brightness.dark : Brightness.light,
      canvasColor: semantic.canvas,
      scaffoldBackgroundColor: semantic.canvas,
      dividerColor: semantic.hairline,
      primaryColor: semantic.accent,
      colorScheme: base.colorScheme.copyWith(
        brightness: dark ? Brightness.dark : Brightness.light,
        primary: semantic.accent,
        onPrimary: semantic.accentOn,
        primaryContainer: semantic.accentContainer,
        onPrimaryContainer: semantic.textPrimary,
        secondary: semantic.accent,
        onSecondary: semantic.accentOn,
        surface: semantic.canvas,
        onSurface: semantic.textPrimary,
        onSurfaceVariant: semantic.textSecondary,
        surfaceContainerLowest: semantic.canvas,
        surfaceContainerLow: semantic.surface,
        surfaceContainer: semantic.surface,
        surfaceContainerHigh: semantic.surface,
        surfaceContainerHighest: semantic.surfaceSunken,
        surfaceTint: Colors.transparent,
        outline: semantic.border,
        outlineVariant: semantic.hairline,
        error: semantic.danger.color,
        onError: Colors.white,
      ),
      iconTheme: base.iconTheme.copyWith(color: foreground),
      primaryIconTheme: base.primaryIconTheme.copyWith(color: foreground),
      textTheme: base.textTheme.apply(
        bodyColor: foreground,
        displayColor: foreground,
      ),
      primaryTextTheme: base.primaryTextTheme.apply(
        bodyColor: foreground,
        displayColor: foreground,
      ),
      extensions: [
        ...base.extensions.values.where(
          (extension) => extension is! AppSemantic,
        ),
        semantic,
      ],
    );

    return Theme(
      data: theme,
      child: AnnotatedRegion<SystemUiOverlayStyle>(
        value: overlayStyleFor(paperColor),
        child: child,
      ),
    );
  }
}
