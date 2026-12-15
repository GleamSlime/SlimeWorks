import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/reader_preferences.dart';
import 'package:slime_works/core/services/reader_search_history.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/pages/novel_reader/components/reader_chrome.dart';
import 'package:slime_works/pages/novel_reader/components/reader_settings_sheet.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('正文搜索历史跨书籍共享并去重保序', () async {
    await ReaderSearchHistory.saveAndReturn(['旧书关键词', '共同关键词']);
    await ReaderSearchHistory.saveAndReturn(['新书关键词', '共同关键词']);

    final history = await ReaderSearchHistory.load(legacyKey: 'another-book');

    expect(history, ['新书关键词', '共同关键词', '旧书关键词']);
  });

  test('旧版单本书搜索历史迁移到全局历史', () async {
    SharedPreferences.setMockInitialValues({
      'reader_search_history_global': jsonEncode(['全局关键词']),
      'novel_search_history:node-a:book-a': jsonEncode(['本书关键词']),
    });

    final history = await ReaderSearchHistory.load(
      legacyKey: 'novel_search_history:node-a:book-a',
    );
    final prefs = await SharedPreferences.getInstance();

    expect(history, ['全局关键词', '本书关键词']);
    expect(prefs.getString('novel_search_history:node-a:book-a'), isNull);
    expect(
      jsonDecode(prefs.getString('reader_search_history_global')!),
      history,
    );
  });

  test('阅读字号行距与纸色保存后重新读取', () async {
    await ReaderPreferences.saveFontSize(24);
    await ReaderPreferences.saveLineHeight(2.1);
    await ReaderPreferences.savePaperColor(AppReaderPaper.graphite);
    await ReaderPreferences.saveCurlPageTurn(false);

    final restored = await ReaderPreferences.load();

    expect(restored.fontSize, 24);
    expect(restored.lineHeight, 2.1);
    expect(restored.paperColor, AppReaderPaper.graphite);
    expect(restored.curlPageTurn, isFalse);
  });

  test('自定义纸张色保存恢复，正文前景按亮度保持对比', () async {
    const custom = Color(0xFF31456B);
    await ReaderPreferences.savePaperColor(custom);

    final restored = await ReaderPreferences.load();
    expect(restored.paperColor, custom);
    expect(AppReaderPaper.isDark(restored.paperColor), isTrue);
    expect(
      AppReaderPaper.foregroundFor(restored.paperColor),
      const Color(0xFFE8E3DA),
    );
  });

  test('阅读设置越界值被限制到可用范围，字号最小为 10', () async {
    await ReaderPreferences.saveFontSize(8);
    final tooSmall = await ReaderPreferences.load();
    expect(tooSmall.fontSize, 10);

    await ReaderPreferences.saveFontSize(100);
    await ReaderPreferences.saveLineHeight(0.5);

    final restored = await ReaderPreferences.load();

    expect(restored.fontSize, 40);
    expect(restored.lineHeight, 0.7);
  });

  test('阅读设置默认字号为 16', () async {
    final restored = await ReaderPreferences.load();
    expect(restored.fontSize, 16);
    expect(restored.lineHeight, 1.4);
    expect(restored.paperColor, AppReaderPaper.snow);
    expect(restored.curlPageTurn, isTrue);
    expect(AppReaderPaper.presets, [
      Color(0xFFFFFFFF),
      Color(0xFFF7F0DE),
      Color(0xFFD3FFD7),
      Color(0xFFC6E2FF),
      // 暗色深读模式：最后一位是石墨纸
      Color(0xFF1F1F1F),
    ]);
  });

  testWidgets('字号滑块拖到最左端发送 10，默认 16 位于五分之一处', (tester) async {
    final sizes = <double>[];
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderSettingsSheet(
            fontSize: ReaderPreferences.defaultFontSize,
            lineHeightPixels: 22.4,
            paperColor: AppReaderPaper.snow,
            onFontSizeChanged: sizes.add,
            onLineHeightChanged: (_) {},
            onPaperColorChanged: (_) {},
          ),
        ),
      ),
    );

    final slider = find.byType(ReaderSettingsSlider).first;
    final box = tester.getRect(slider);
    await tester.tapAt(Offset(box.left + 16, box.center.dy));
    await tester.pump();

    expect(sizes, contains(10));
    expect(ReaderPreferences.fontSizeToSlider(16), 0.2);
    expect(ReaderPreferences.fontSizeToSlider(10), 0);
    expect(ReaderPreferences.fontSizeFromSlider(0.2), 16);
    expect(ReaderPreferences.fontSizeFromSlider(7 / 30), 17);
    expect(ReaderPreferences.fontSizeFromSlider(8 / 30), 18);
  });

  testWidgets('RK 字号滑块点击后吸附到最近整数档', (tester) async {
    double? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Center(
            child: SizedBox(
              width: 320,
              child: ReaderSettingsSlider(
                value: 0.5,
                divisions: 25,
                paperColor: Colors.white,
                thumbLabel: '28',
                onChanged: (value) => selected = value,
              ),
            ),
          ),
        ),
      ),
    );
    final slider = find.byType(ReaderSettingsSlider);
    final box = tester.getRect(slider);
    await tester.tapAt(Offset(box.left + box.width * 0.62, box.center.dy));
    await tester.pump();
    expect(selected, isNotNull);
    expect(
      ((selected! * 24 + 16) - (selected! * 24 + 16).round()).abs(),
      lessThan(0.0001),
    );
    expect(selected! * 24, closeTo((selected! * 24).round(), 0.0001));
  });

  testWidgets('阅读设置可以关闭仿真翻页', (tester) async {
    var curl = true;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderSettingsSheet(
            fontSize: 20,
            lineHeightPixels: 28,
            paperColor: AppReaderPaper.snow,
            curlPageTurn: curl,
            onFontSizeChanged: (_) {},
            onLineHeightChanged: (_) {},
            onPaperColorChanged: (_) {},
            onCurlPageTurnChanged: (value) => curl = value,
          ),
        ),
      ),
    );

    expect(find.text('仿真翻页'), findsOneWidget);
    await tester.tap(find.text('仿真翻页'));
    await tester.pump();
    expect(curl, isFalse);
    expect(tester.widget<Switch>(find.byType(Switch)).value, isFalse);
  });

  testWidgets('阅读设置可输入十六进制自定义背景色', (tester) async {
    Color? selected;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: ReaderSettingsSheet(
            fontSize: 20,
            lineHeightPixels: 28,
            paperColor: AppReaderPaper.snow,
            onFontSizeChanged: (_) {},
            onLineHeightChanged: (_) {},
            onPaperColorChanged: (value) => selected = value,
          ),
        ),
      ),
    );

    await tester.tap(find.text('自定义背景'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('reader-custom-color-hex')),
      '31456B',
    );
    await tester.tap(find.text('应用'));
    await tester.pumpAndSettle();

    expect(selected, const Color(0xFF31456B));
  });

  testWidgets('移动端沉浸模式隐藏系统栏并在退出阅读器后恢复', (tester) async {
    final calls = <MethodCall>[];
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        calls.add(call);
        return null;
      },
    );
    addTearDown(() {
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);

    await tester.pumpWidget(
      const MaterialApp(
        home: ReaderImmersiveSystemUi(
          immersive: false,
          child: SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpWidget(
      const MaterialApp(
        home: ReaderImmersiveSystemUi(
          immersive: true,
          child: SizedBox.expand(),
        ),
      ),
    );
    await tester.pumpWidget(const SizedBox.expand());

    final modes = calls
        .where((call) => call.method == 'SystemChrome.setEnabledSystemUIMode')
        .map((call) => call.arguments as String)
        .toList();
    expect(modes, [
      'SystemUiMode.edgeToEdge',
      'SystemUiMode.immersiveSticky',
      'SystemUiMode.edgeToEdge',
    ]);
  });
}
