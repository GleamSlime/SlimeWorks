import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// 输入法皮肤包（与 `native/shared/themes/*.json` 同构）单套色板。
class ThemePackPalette {
  const ThemePackPalette({
    required this.background,
    required this.keyBackground,
    required this.functionKeyBackground,
    required this.keyPressed,
    required this.keyText,
    required this.textSecondary,
    required this.candidateBackground,
    required this.candidateSelectedBackground,
    required this.candidateSelectedText,
    required this.accent,
    required this.border,
    required this.shadow,
    required this.cornerRadiusKey,
    required this.cornerRadiusCandidate,
  });

  final String background;
  final String keyBackground;
  final String functionKeyBackground;
  final String keyPressed;
  final String keyText;
  final String textSecondary;
  final String candidateBackground;
  final String candidateSelectedBackground;
  final String candidateSelectedText;
  final String accent;
  final String border;
  final String shadow;
  final double cornerRadiusKey;
  final double cornerRadiusCandidate;

  static const List<String> colorKeys = [
    'background',
    'key_background',
    'function_key_background',
    'key_pressed',
    'key_text',
    'text_secondary',
    'candidate_background',
    'candidate_selected_background',
    'candidate_selected_text',
    'accent',
    'border',
    'shadow',
  ];

  /// 预览用：按语义返回 12 个色值。
  Map<String, String> get colorMap => {
    'background': background,
    'key_background': keyBackground,
    'function_key_background': functionKeyBackground,
    'key_pressed': keyPressed,
    'key_text': keyText,
    'text_secondary': textSecondary,
    'candidate_background': candidateBackground,
    'candidate_selected_background': candidateSelectedBackground,
    'candidate_selected_text': candidateSelectedText,
    'accent': accent,
    'border': border,
    'shadow': shadow,
  };

  Map<String, dynamic> toJson() => {
    'background': background,
    'key_background': keyBackground,
    'function_key_background': functionKeyBackground,
    'key_pressed': keyPressed,
    'key_text': keyText,
    'text_secondary': textSecondary,
    'candidate_background': candidateBackground,
    'candidate_selected_background': candidateSelectedBackground,
    'candidate_selected_text': candidateSelectedText,
    'accent': accent,
    'border': border,
    'shadow': shadow,
    'corner_radius_key': cornerRadiusKey,
    'corner_radius_candidate': cornerRadiusCandidate,
  };

  static ThemePackPalette? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final map = raw.cast<String, dynamic>();
    final colors = <String, String>{};
    for (final key in colorKeys) {
      final value = map[key];
      if (value is! String || !isValidHexColor(value)) return null;
      colors[key] = value;
    }
    final radiusKey = _toDouble(map['corner_radius_key']) ?? 9.0;
    final radiusCandidate = _toDouble(map['corner_radius_candidate']) ?? 14.0;
    if (radiusKey < 0 || radiusCandidate < 0) return null;
    return ThemePackPalette(
      background: colors['background']!,
      keyBackground: colors['key_background']!,
      functionKeyBackground: colors['function_key_background']!,
      keyPressed: colors['key_pressed']!,
      keyText: colors['key_text']!,
      textSecondary: colors['text_secondary']!,
      candidateBackground: colors['candidate_background']!,
      candidateSelectedBackground: colors['candidate_selected_background']!,
      candidateSelectedText: colors['candidate_selected_text']!,
      accent: colors['accent']!,
      border: colors['border']!,
      shadow: colors['shadow']!,
      cornerRadiusKey: radiusKey,
      cornerRadiusCandidate: radiusCandidate,
    );
  }

  static double? _toDouble(Object? raw) {
    if (raw is num) return raw.toDouble();
    if (raw is String) return double.tryParse(raw);
    return null;
  }

  /// 校验 `#RGB` / `#RRGGBB` / `#RRGGBBAA`。
  static bool isValidHexColor(String raw) {
    var hex = raw.trim();
    if (!hex.startsWith('#')) return false;
    hex = hex.substring(1);
    if (![3, 6, 8].contains(hex.length)) return false;
    return RegExp(r'^[0-9a-fA-F]+$').hasMatch(hex);
  }
}

/// 输入法皮肤包（亮/暗两套色板）。
class ThemePack {
  const ThemePack({
    required this.schemaVersion,
    required this.id,
    required this.name,
    required this.light,
    required this.dark,
    this.appAccentPreset,
  });

  final int schemaVersion;
  final String id;
  final String name;
  final ThemePackPalette light;
  final ThemePackPalette dark;
  final String? appAccentPreset;

  static const int supportedSchemaVersion = 1;
  static final RegExp _idPattern = RegExp(r'^[a-z0-9_]{2,32}$');

  static bool isValidId(String id) => _idPattern.hasMatch(id);

  /// 解析并校验皮肤包 JSON 字符串；不合法返回 null。
  static ThemePack? parse(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return fromJson(decoded.cast<String, dynamic>());
    } catch (_) {
      return null;
    }
  }

  static ThemePack? fromJson(Map<String, dynamic> map) {
    final version = map['schema_version'];
    if (version != supportedSchemaVersion) return null;
    final id = map['id'];
    if (id is! String || !isValidId(id)) return null;
    final name = map['name'];
    final displayName = (name is String && name.trim().isNotEmpty) ? name.trim() : id;
    final light = ThemePackPalette.fromJson(map['light']);
    final dark = ThemePackPalette.fromJson(map['dark']);
    if (light == null || dark == null) return null;
    return ThemePack(
      schemaVersion: supportedSchemaVersion,
      id: id,
      name: displayName,
      light: light,
      dark: dark,
      appAccentPreset: map['app_accent_preset'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
    'schema_version': schemaVersion,
    'id': id,
    'name': name,
    if (appAccentPreset != null) 'app_accent_preset': appAccentPreset,
    'light': light.toJson(),
    'dark': dark.toJson(),
  };

  String encodePretty() => const JsonEncoder.withIndent('  ').convert(toJson());

  /// 从本地文件读取并校验皮肤包。
  static Future<ThemePack?> importFromFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final raw = await file.readAsString();
    return parse(raw);
  }

  /// 导出皮肤包到指定 JSON 文件路径；成功返回 true。
  Future<bool> exportToFile(String path) async {
    try {
      final file = File(path);
      await file.parent.create(recursive: true);
      await file.writeAsString(encodePretty());
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 把导入的皮肤包写入应用本地皮肤目录（`<support>/ime_themes/<id>.json`），返回文件路径。
  Future<String> saveToLocalWorkshop() async {
    final support = await getApplicationSupportDirectory();
    final dir = Directory('${support.path}/ime_themes');
    await dir.create(recursive: true);
    final file = File('${dir.path}/$id.json');
    await file.writeAsString(encodePretty());
    return file.path;
  }

  /// 列出本地皮肤工坊目录中已导入的皮肤包。
  static Future<List<ThemePack>> listLocalWorkshop() async {
    try {
      final support = await getApplicationSupportDirectory();
      final dir = Directory('${support.path}/ime_themes');
      if (!await dir.exists()) return const [];
      final packs = <ThemePack>[];
      await for (final entity in dir.list()) {
        if (entity is File && entity.path.endsWith('.json')) {
          final pack = await importFromFile(entity.path);
          if (pack != null) packs.add(pack);
        }
      }
      packs.sort((a, b) => a.id.compareTo(b.id));
      return packs;
    } catch (_) {
      return const [];
    }
  }
}
