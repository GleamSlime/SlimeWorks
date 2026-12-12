import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

class _TestViewModel extends BaseViewModel {}

class _TestPage extends BasePage<_TestViewModel> {
  const _TestPage({this.failFirst = true, this.initFuture});
  final bool failFirst;
  final Future<void>? initFuture;

  @override
  State<_TestPage> createState() => _TestPageState();
}

class _TestPageState extends BasePageState<_TestViewModel, _TestPage> {
  int loads = 0;

  @override
  _TestViewModel createViewModel() => _TestViewModel();

  @override
  bool get showAppBar => false;

  @override
  Widget buildContent(BuildContext context) => const Text('页面内容');

  @override
  Future<void> onPageInit() async {
    loads++;
    if (widget.initFuture != null) await widget.initFuture;
    if (widget.failFirst && loads == 1) {
      throw const SocketException('offline');
    }
  }
}

void main() {
  testWidgets('首屏加载使用结构骨架，失败显示网络状态并可重试', (tester) async {
    final completer = Completer<void>();
    await tester.pumpWidget(
      GetMaterialApp(
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: _TestPage(failFirst: false, initFuture: completer.future),
      ),
    );
    await tester.pump();
    expect(find.byType(ListSkeleton), findsOneWidget);
    completer.complete();
    await tester.pumpAndSettle();
    expect(find.text('页面内容'), findsOneWidget);
  });

  testWidgets('断网错误不泄露原始异常，重试后恢复内容', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: _TestPage(),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byType(AsyncErrorView), findsOneWidget);
    expect(find.text('当前网络不可用'), findsOneWidget);
    expect(find.textContaining('SocketException'), findsNothing);

    await tester.tap(find.text('重新加载'));
    await tester.pumpAndSettle();
    expect(find.text('页面内容'), findsOneWidget);
  });
}
