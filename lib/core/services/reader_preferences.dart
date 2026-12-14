import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/theme/app_colors.dart';

class ReaderPreferencesData {
  const ReaderPreferencesData({
    this.fontSize = 20,
    this.lineHeight = 1.4,
    this.paperColor = AppReaderPaper.snow,
    this.curlPageTurn = true,
  });

  final double fontSize;
  final double lineHeight;
  final Color paperColor;

  /// 移动端使用纸张卷曲翻页；桌面双栏和旧滑动模式可分别关闭。
  final bool curlPageTurn;
}

class ReaderPreferences {
  const ReaderPreferences._();

  static const _fontSizeKey = 'reader_preferences_font_size';
  static const _lineHeightKey = 'reader_preferences_line_height';
  static const _paperColorKey = 'reader_preferences_paper_color';
  static const _curlPageTurnKey = 'reader_preferences_curl_page_turn';

  static Future<ReaderPreferencesData> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ReaderPreferencesData(
      fontSize: (prefs.getDouble(_fontSizeKey) ?? 20).clamp(16.0, 40.0),
      lineHeight: (prefs.getDouble(_lineHeightKey) ?? 1.4).clamp(0.7, 3.75),
      paperColor: Color(
        prefs.getInt(_paperColorKey) ?? AppReaderPaper.snow.toARGB32(),
      ),
      curlPageTurn: prefs.getBool(_curlPageTurnKey) ?? true,
    );
  }

  static Future<void> saveFontSize(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_fontSizeKey, value.clamp(16.0, 40.0));
  }

  static Future<void> saveLineHeight(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_lineHeightKey, value.clamp(0.7, 3.75));
  }

  static Future<void> savePaperColor(Color value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_paperColorKey, value.toARGB32());
  }

  static Future<void> saveCurlPageTurn(bool value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_curlPageTurnKey, value);
  }
}
