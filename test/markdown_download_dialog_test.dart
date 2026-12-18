import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/pages/markdown/widgets/markdown_download_dialog.dart';

void main() {
  testWidgets('下载弹窗展示真实百分比，取消后回传已取消结果', (tester) async {
    MarkdownDownloadOutcome? outcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                outcome = await showDialog<MarkdownDownloadOutcome>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => MarkdownDownloadProgressDialog(
                    fileName: 'report.pdf',
                    runner:
                        ({
                          required onProgress,
                          required cancelToken,
                          required onDownloaded,
                        }) async {
                          onProgress(30, 100);
                          while (!cancelToken.isCancelled) {
                            await Future<void>.delayed(
                              const Duration(milliseconds: 5),
                            );
                          }
                          cancelToken.throwIfCancelled();
                        },
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump();
    expect(
      find.byKey(const ValueKey('markdown-download-dialog')),
      findsOneWidget,
    );
    expect(find.text('30%'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('markdown-download-cancel')));
    await tester.pump();
    expect(find.text('正在取消…'), findsWidgets);
    await tester.pump(const Duration(milliseconds: 20));
    await tester.pumpAndSettle();

    expect(
      find.byKey(const ValueKey('markdown-download-dialog')),
      findsNothing,
    );
    expect(outcome?.cancelled, isTrue);
    expect(outcome?.error, isNull);
  });

  testWidgets('下载完成后弹窗回传完成结果', (tester) async {
    MarkdownDownloadOutcome? outcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                outcome = await showDialog<MarkdownDownloadOutcome>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => MarkdownDownloadProgressDialog(
                    fileName: 'report.pdf',
                    runner:
                        ({
                          required onProgress,
                          required cancelToken,
                          required onDownloaded,
                        }) async {
                          onProgress(50, 100);
                          onProgress(100, 100);
                          onDownloaded();
                        },
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(outcome?.cancelled, isFalse);
    expect(outcome?.error, isNull);
    expect(
      find.byKey(const ValueKey('markdown-download-dialog')),
      findsNothing,
    );
  });

  testWidgets('下载失败时弹窗回传错误信息', (tester) async {
    MarkdownDownloadOutcome? outcome;
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () async {
                outcome = await showDialog<MarkdownDownloadOutcome>(
                  context: context,
                  barrierDismissible: false,
                  builder: (_) => MarkdownDownloadProgressDialog(
                    fileName: 'report.pdf',
                    runner:
                        ({
                          required onProgress,
                          required cancelToken,
                          required onDownloaded,
                        }) async {
                          onProgress(10, 100);
                          throw const MarkdownException('节点断开');
                        },
                  ),
                );
              },
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('打开'));
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();

    expect(outcome?.cancelled, isFalse);
    expect(outcome?.error, isA<MarkdownException>());
  });
}
