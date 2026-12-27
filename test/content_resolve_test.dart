import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/animations/content_resolve.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';

const Key _overlayKey = ValueKey<String>('content-resolve-overlay');

Widget _host(Widget child, {bool disableAnimations = false}) {
  return ScreenMetricsScope(
    designSize: const Size(400, 800),
    builder: (context, _) {
      AppTheme.resetMetrics();
      return MaterialApp(
        theme: AppTheme.lightTheme,
        home: MediaQuery(
          data: MediaQueryData(
            size: const Size(400, 800),
            disableAnimations: disableAnimations,
          ),
          child: Scaffold(
            body: SingleChildScrollView(
              child: Padding(padding: const EdgeInsets.all(16), child: child),
            ),
          ),
        ),
      );
    },
  );
}

Widget _sample({bool block = true}) {
  return Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (block)
        ContentResolvePiece(
          block: true,
          radius: 12,
          child: Container(
            width: 200,
            height: 90,
            color: const Color(0xFFE0D2BC),
          ),
        ),
      ContentResolvePiece(child: const Text('Chunky wool throw, oat')),
      const SizedBox(height: 8),
      ContentResolvePiece(
        child: const Text(
          'Knitted from soft merino in a loose, airy weave that drapes over a sofa arm.',
        ),
      ),
    ],
  );
}

void main() {
  testWidgets('loading 显示骨架遮罩，去掉 loading 后逐块解析并回调', (tester) async {
    var loading = true;
    var resolved = 0;
    late StateSetter setState;
    final semantics = tester.ensureSemantics();

    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setStateFn) {
            setState = setStateFn;
            return SizedBox(
              width: 320,
              child: ContentResolve(
                loading: loading,
                label: '生成中',
                onResolved: () => resolved++,
                child: _sample(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 240));

    expect(find.byKey(_overlayKey), findsOneWidget);
    expect(find.bySemanticsLabel('生成中…'), findsOneWidget);

    setState(() => loading = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();

    expect(resolved, 1);
    expect(find.byKey(_overlayKey), findsNothing);
    semantics.dispose();
  });

  testWidgets('解析完成后再次 loading 会折回骨架并可再次解析', (tester) async {
    var loading = false;
    var resolved = 0;
    late StateSetter setState;

    await tester.pumpWidget(
      _host(
        StatefulBuilder(
          builder: (context, setStateFn) {
            setState = setStateFn;
            return SizedBox(
              width: 320,
              child: ContentResolve(
                loading: loading,
                onResolved: () => resolved++,
                child: _sample(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(resolved, 0);

    setState(() => loading = true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.byKey(_overlayKey), findsOneWidget);

    setState(() => loading = false);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 1400));
    await tester.pump();
    expect(resolved, 1);
    expect(find.byKey(_overlayKey), findsNothing);
  });

  testWidgets('disableAnimations 时骨架静态显示且解析立即完成', (tester) async {
    var loading = true;
    var resolved = 0;
    late StateSetter setState;

    await tester.pumpWidget(
      _host(
        disableAnimations: true,
        StatefulBuilder(
          builder: (context, setStateFn) {
            setState = setStateFn;
            return SizedBox(
              width: 320,
              child: ContentResolve(
                loading: loading,
                speed: 2,
                order: ContentResolveOrder.random,
                onResolved: () => resolved++,
                child: _sample(),
              ),
            );
          },
        ),
      ),
    );
    await tester.pump();
    expect(find.byKey(_overlayKey), findsOneWidget);

    setState(() => loading = false);
    await tester.pump();
    await tester.pump();
    expect(resolved, 1);
    expect(find.byKey(_overlayKey), findsNothing);
  });
}
