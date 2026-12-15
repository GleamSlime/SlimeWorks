import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/theme/app_colors.dart';

class ReaderPreferencesData {
  const ReaderPreferencesData({
    this.fontSize = ReaderPreferences.defaultFontSize,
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

  /// 字号允许 10–40 的整数档；16 只用于没有历史偏好的新用户。
  static const double minFontSize = 10;
  static const double defaultFontSize = 16;
  static const double maxFontSize = 40;
  static const int fontSizeDivisions = 30;

  static double clampFontSize(double value) =>
      value.clamp(minFontSize, maxFontSize);

  static double fontSizeToSlider(double value) =>
      (clampFontSize(value) - minFontSize) / (maxFontSize - minFontSize);

  static double fontSizeFromSlider(double value) {
    final progress = value.clamp(0.0, 1.0);
    // 与 ReaderSettingsSlider 的 30 个间隔保持同一量化规则，
    // 直接传入未吸附的点击位置时也不会产生小数字号。
    final sliderStep =
        (progress * fontSizeDivisions).round() / fontSizeDivisions;
    return minFontSize + (sliderStep * fontSizeDivisions).roundToDouble();
  }

  static const _fontSizeKey = 'reader_preferences_font_size';
  static const _lineHeightKey = 'reader_preferences_line_height';
  static const _paperColorKey = 'reader_preferences_paper_color';
  static const _curlPageTurnKey = 'reader_preferences_curl_page_turn';

  static Future<ReaderPreferencesData> load() async {
    final prefs = await SharedPreferences.getInstance();
    return ReaderPreferencesData(
      fontSize: clampFontSize(prefs.getDouble(_fontSizeKey) ?? defaultFontSize),
      lineHeight: (prefs.getDouble(_lineHeightKey) ?? 1.4).clamp(0.7, 3.75),
      paperColor: Color(
        prefs.getInt(_paperColorKey) ?? AppReaderPaper.snow.toARGB32(),
      ),
      curlPageTurn: prefs.getBool(_curlPageTurnKey) ?? true,
    );
  }

  static Future<void> saveFontSize(double value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_fontSizeKey, clampFontSize(value));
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
