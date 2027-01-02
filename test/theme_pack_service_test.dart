import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/ime/theme_pack_service.dart';

const _sample = '''
{
  "schema_version": 1,
  "id": "custom_pack",
  "name": "自定义皮肤",
  "light": {
    "background": "#F5F6F3", "key_background": "#FFFFFF", "function_key_background": "#E8EAE6",
    "key_pressed": "#D9E8DC", "key_text": "#1F2A24", "text_secondary": "#65706A",
    "candidate_background": "#FFFFFF", "candidate_selected_background": "#2F8F5B",
    "candidate_selected_text": "#FFFFFF", "accent": "#2F8F5B", "border": "#DDE2DC",
    "shadow": "#1F2A241F", "corner_radius_key": 9, "corner_radius_candidate": 14
  },
  "dark": {
    "background": "#171A18", "key_background": "#242925", "function_key_background": "#30352F",
    "key_pressed": "#2F8F5B", "key_text": "#F2F5F2", "text_secondary": "#A4AEA7",
    "candidate_background": "#242925", "candidate_selected_background": "#3FAE73",
    "candidate_selected_text": "#0E1711", "accent": "#3FAE73", "border": "#3A413B",
    "shadow": "#00000059", "corner_radius_key": 9, "corner_radius_candidate": 14
  }
}
''';

void main() {
  group('ThemePack', () {
    test('解析合法皮肤包并保留亮暗两套色板', () {
      final pack = ThemePack.parse(_sample);
      expect(pack, isNotNull);
      expect(pack!.id, 'custom_pack');
      expect(pack.name, '自定义皮肤');
      expect(pack.light.accent, '#2F8F5B');
      expect(pack.dark.accent, '#3FAE73');
      expect(pack.light.cornerRadiusKey, 9);
      expect(pack.light.colorMap.length, 12);
    });

    test('encodePretty 与 parse 往返一致', () {
      final pack = ThemePack.parse(_sample)!;
      final round = ThemePack.parse(pack.encodePretty());
      expect(round, isNotNull);
      expect(round!.toJson(), pack.toJson());
      expect(pack.encodePretty(), contains('"schema_version": 1'));
    });

    test('拒绝非法 schema_version / id / 颜色 / 缺字段', () {
      expect(ThemePack.parse(_sample.replaceFirst('"schema_version": 1', '"schema_version": 2')), isNull);
      expect(ThemePack.parse(_sample.replaceFirst('"custom_pack"', '"Bad Id!"')), isNull);
      expect(ThemePack.parse(_sample.replaceFirst('#2F8F5B', '#XYZ123')), isNull);
      expect(ThemePack.parse(_sample.replaceFirst('"dark": {', '"dark_removed": {')), isNull);
      expect(ThemePack.parse('not json'), isNull);
      expect(ThemePack.parse('[]'), isNull);
    });

    test('hex 颜色校验支持 #RGB / #RRGGBB / #RRGGBBAA', () {
      expect(ThemePackPalette.isValidHexColor('#FFF'), isTrue);
      expect(ThemePackPalette.isValidHexColor('#FFFFFF'), isTrue);
      expect(ThemePackPalette.isValidHexColor('#FFFFFFFF'), isTrue);
      expect(ThemePackPalette.isValidHexColor('FFFFFF'), isFalse);
      expect(ThemePackPalette.isValidHexColor('#FFFF'), isFalse);
      expect(ThemePackPalette.isValidHexColor('#GGGGGG'), isFalse);
    });

    test('缺少 name 时回退 id，负圆角被拒绝', () {
      final noName = ThemePack.parse(_sample.replaceFirst('"name": "自定义皮肤",', ''));
      expect(noName?.name, 'custom_pack');
      final negativeRadius = ThemePack.parse(_sample.replaceFirst('"corner_radius_key": 9', '"corner_radius_key": -1'));
      expect(negativeRadius, isNull);
    });
  });
}
