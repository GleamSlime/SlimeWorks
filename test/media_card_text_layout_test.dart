import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';

import 'helpers/page_golden.dart';

/// 第二行正文 / 标题的回归测试。
///
/// 旧实现里标题 `Flexible` 与正文 `Expanded` 平分文字区剩余高度，两行正文
/// 只拿到一半高度，第二行会被固定卡片高度裁掉；同时几何没有计入系统文字缩放，
/// 1.2× 时文字区不够高。
void main() {
  setUpAll(() async {
    await loadAppFonts();
    if (!getIt.isRegistered<MediaPrefsService>()) {
      getIt.registerSingleton<MediaPrefsService>(MediaPrefsService());
    }
  });

  tearDownAll(() async {
    if (getIt.isRegistered<MediaPrefsService>()) {
      await getIt.unregister<MediaPrefsService>();
    }
  });

  const longBody = '媒体目录名称很长需要第二行文字完整显示';
  const longTitle = '很长的媒体文件标题需要第二行完整显示';

  Future<void> pumpCard(
    WidgetTester tester, {
    required Widget card,
    required bool withFoot,
    required int titleLines,
    required double textScale,
  }) async {
    await pumpAppPage(
      tester,
      Builder(
        builder: (outer) {
          final mediaQuery = MediaQuery.of(
            outer,
          ).copyWith(textScaler: TextScaler.linear(textScale));
          return MediaQuery(
            data: mediaQuery,
            child: Builder(
              builder: (context) {
                final width = MediaCutoutGeometry.maxCellWidth;
                final scale = MediaCutoutGeometry.textScaleOf(context);
                final height =
                    width /
                    MediaCutoutGeometry.aspectFor(
                      width,
                      withFoot: withFoot,
                      titleLines: titleLines,
                      textScale: scale,
                    );
                return Center(
                  child: SizedBox(width: width, height: height, child: card),
                );
              },
            ),
          );
        },
      ),
      designSize: const Size(1920, 1080),
    );
    await tester.pump();
  }

  Widget buildCard({
    required bool withFoot,
    required int titleMaxLines,
    required String title,
    required String body,
  }) {
    return MediaCutoutCard(
      media: const ColoredBox(color: Color(0xFF777777)),
      label: withFoot ? '集合' : '图片',
      title: title,
      titleMaxLines: titleMaxLines,
      body: body,
      withFoot: withFoot,
      footName: withFoot ? '本机' : null,
      footReadout: withFoot ? '1.2 GB' : null,
    );
  }

  RenderParagraph paragraphOf(WidgetTester tester, String text) {
    return tester.renderObject<RenderParagraph>(find.text(text));
  }

  testWidgets('有页脚卡片正文第二行完整显示', (tester) async {
    await pumpCard(
      tester,
      card: buildCard(
        withFoot: true,
        titleMaxLines: 1,
        title: '集合标题',
        body: longBody,
      ),
      withFoot: true,
      titleLines: 1,
      textScale: 1.0,
    );

    final body = paragraphOf(tester, longBody);
    final expectedLine = AppTheme.metrics.fontSize11 * 1.5;
    expect(body.didExceedMaxLines, isFalse);
    expect(body.size.height, greaterThanOrEqualTo(expectedLine * 2 - 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('系统文字放大 1.2 时有页脚正文第二行仍完整', (tester) async {
    await pumpCard(
      tester,
      card: buildCard(
        withFoot: true,
        titleMaxLines: 1,
        title: '集合标题',
        body: longBody,
      ),
      withFoot: true,
      titleLines: 1,
      textScale: 1.2,
    );

    final body = paragraphOf(tester, longBody);
    final expectedLine = AppTheme.metrics.fontSize11 * 1.2 * 1.5;
    expect(body.didExceedMaxLines, isFalse);
    expect(body.size.height, greaterThanOrEqualTo(expectedLine * 2 - 0.5));
    expect(tester.takeException(), isNull);
  });

  testWidgets('无页脚资源卡两行标题完整显示（1.0 / 1.2）', (tester) async {
    for (final scale in <double>[1.0, 1.2]) {
      await pumpCard(
        tester,
        card: buildCard(
          withFoot: false,
          titleMaxLines: 2,
          title: longTitle,
          body: 'JPG · 1.2 MB',
        ),
        withFoot: false,
        titleLines: 2,
        textScale: scale,
      );

      final title = paragraphOf(tester, longTitle);
      final expectedLine = AppTheme.metrics.fontSize13 * scale * 1.45;
      expect(title.didExceedMaxLines, isFalse, reason: 'textScale=$scale');
      expect(
        title.size.height,
        greaterThanOrEqualTo(expectedLine * 2 - 0.5),
        reason: 'textScale=$scale',
      );
      expect(tester.takeException(), isNull, reason: 'textScale=$scale');
    }
  });
}
