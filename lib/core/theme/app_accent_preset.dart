import 'package:material_ui/material_ui.dart';

import 'app_atmosphere.dart';
import 'app_colors.dart';
import 'app_semantics.dart';

/// 可选界面强调色。
///
/// 预设是主题色的唯一注册表：设置页、持久化恢复、Material 控件、原生导航和
/// 氛围层都从这里取色。状态色（成功/警告/危险）不随强调色变化。
enum AppAccentPreset {
  amber(
    id: 'amber',
    label: '琥珀',
    lightAccent: AppBrand.accentLight,
    darkAccent: AppBrand.accentDark,
    lightText: AppBrand.accentTextLight,
    solid: AppBrand.accentSolidLight,
    lightButton: AppBrand.glow,
    lightButtonOn: AppSurfaces.lightTextPrimary,
    darkButton: AppBrand.glow,
    darkButtonOn: AppSurfaces.lightTextPrimary,
  ),
  ocean(
    id: 'ocean',
    label: '海蓝',
    lightAccent: Color(0xFF256D9C),
    darkAccent: Color(0xFF82C7F2),
    lightText: Color(0xFF1D5B84),
    solid: Color(0xFF1D5B84),
    lightButton: Color(0xFF256D9C),
    lightButtonOn: Colors.white,
    darkButton: Color(0xFF82C7F2),
    darkButtonOn: AppSurfaces.lightTextPrimary,
  ),
  forest(
    id: 'forest',
    label: '森绿',
    lightAccent: Color(0xFF3F7A4E),
    darkAccent: Color(0xFF9AD8A8),
    lightText: Color(0xFF2F623B),
    solid: Color(0xFF2F623B),
    lightButton: Color(0xFF3F7A4E),
    lightButtonOn: Colors.white,
    darkButton: Color(0xFF9AD8A8),
    darkButtonOn: AppSurfaces.lightTextPrimary,
  ),
  violet(
    id: 'violet',
    label: '雾紫',
    lightAccent: Color(0xFF7652A8),
    darkAccent: Color(0xFFC6A8F2),
    lightText: Color(0xFF65428F),
    solid: Color(0xFF65428F),
    lightButton: Color(0xFF7652A8),
    lightButtonOn: Colors.white,
    darkButton: Color(0xFFC6A8F2),
    darkButtonOn: AppSurfaces.lightTextPrimary,
  );

  const AppAccentPreset({
    required this.id,
    required this.label,
    required this.lightAccent,
    required this.darkAccent,
    required this.lightText,
    required this.solid,
    required this.lightButton,
    required this.lightButtonOn,
    required this.darkButton,
    required this.darkButtonOn,
  });

  final String id;
  final String label;
  final Color lightAccent;
  final Color darkAccent;

  /// 亮色下用于正文强调的加深档，压暖白画布满足 AA。
  final Color lightText;

  /// 需要压白字的实心图标底 / 选中底；亮暗共用同一深色档。
  final Color solid;

  final Color lightButton;
  final Color lightButtonOn;
  final Color darkButton;
  final Color darkButtonOn;

  static AppAccentPreset byId(String? id) {
    for (final preset in values) {
      if (preset.id == id) return preset;
    }
    return amber;
  }

  Color accentFor(bool isDark) => isDark ? darkAccent : lightAccent;

  Color buttonFor(bool isDark) => isDark ? darkButton : lightButton;

  Color buttonOnFor(bool isDark) => isDark ? darkButtonOn : lightButtonOn;

  /// 把预设应用到明暗语义令牌。琥珀直接返回原对象，保住既有全部色值。
  AppSemantic resolveSemantic(AppSemantic base) {
    if (this == amber) return base;
    final accent = accentFor(base.isDark);
    final text = base.isDark ? darkAccent : lightText;
    final containerAlpha = base.isDark ? 0.16 : 0.12;
    final borderAlpha = base.isDark ? 0.30 : 0.24;
    return base.copyWith(
      accent: accent,
      accentSolid: solid,
      accentText: text,
      accentContainer: Color.alphaBlend(
        accent.withValues(alpha: containerAlpha),
        base.surface,
      ),
      accentContainerBorder: Color.alphaBlend(
        accent.withValues(alpha: borderAlpha),
        base.surface,
      ),
      accentGradient: LinearGradient(
        colors: [accent, Color.lerp(accent, base.surface, 0.22)!],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
      ),
    );
  }

  /// 氛围层只替换强调端点和最后一团暖色光；冷雾、中性色与涨跌色不动。
  AppAtmosphere resolveAtmosphere(AppAtmosphere base) {
    if (this == amber) return base;
    final accent = accentFor(base.isDark);
    final deep = base.isDark
        ? Color.lerp(accent, Colors.black, 0.18)!
        : lightText;
    final washes = List<RadialGradient>.of(base.washes);
    if (washes.isNotEmpty) {
      final glow = washes.last;
      washes[washes.length - 1] = RadialGradient(
        center: glow.center,
        radius: glow.radius,
        colors: [
          for (final color in glow.colors)
            accent.withValues(alpha: color.a),
        ],
        stops: glow.stops,
        tileMode: glow.tileMode,
        focal: glow.focal,
        focalRadius: glow.focalRadius,
        transform: glow.transform,
      );
    }
    return base.copyWith(
      accent: accent,
      accentDeep: deep,
      warm: accent,
      washes: washes,
    );
  }
}
