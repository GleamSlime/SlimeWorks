import 'dart:async';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_localizations/flutter_localizations.dart'
    show GlobalWidgetsLocalizations;
import 'package:cupertino_ui/cupertino_ui.dart'
    show GlobalCupertinoLocalizations;
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/services/page_state_lifecycle.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';
import 'package:slime_works/core/viewmodels/base_page.dart';
import 'package:slime_works/core/viewmodels/base_viewmodel.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

class _TestViewModel extends BaseViewModel {
  void emitError(String message) => setError(message);
}

class _TestPage extends BasePage<_TestViewModel> {
  const _TestPage({
    this.failFirst = true,
    this.initFuture,
    this.stateKey,
    this.exportedFilters = const {},
    this.keepChromeDuringLoading = false,
  });
  final bool failFirst;
  final Future<void>? initFuture;
  final String? stateKey;
  final Map<String, Object?> exportedFilters;
  final bool keepChromeDuringLoading;

  @override
  State<_TestPage> createState() => _TestPageState();
}

class _TestPageState extends BasePageState<_TestViewModel, _TestPage> {
  int loads = 0;
  Map<String, Object?>? restoredFilters;

  @override
  String? get pageStateKey => widget.stateKey;

  @override
  Map<String, Object?> exportPageState() => widget.exportedFilters;

  @override
  void restorePageState(Map<String, Object?> filters) {
    restoredFilters = filters;
  }

  @override
  _TestViewModel createViewModel() => _TestViewModel();

  @override
  bool get showAppBar => false;

  @override
  Widget buildContent(BuildContext context) => const Text('页面内容');

  @override
  Widget buildLoadingContent(BuildContext context) {
    if (!widget.keepChromeDuringLoading) {
      return super.buildLoadingContent(context);
    }
    return const Column(
      children: [
        Text('稳定筛选栏'),
        Expanded(child: ListSkeleton()),
      ],
    );
  }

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
  late FeedbackCenter feedback;

  setUp(() {
    feedback = FeedbackCenter();
    FeedbackStore.overrideForTest(feedback);
  });

  tearDown(() {
    FeedbackStore.overrideForTest(null);
    feedback.dispose();
  });

  testWidgets('ViewModel 错误进入统一 Toast，并只消费一次', (tester) async {
    await tester.pumpWidget(
      GetMaterialApp(
        home: FeedbackPortal(child: const _TestPage(failFirst: false)),
      ),
    );
    await tester.pumpAndSettle();

    final state = tester.state<BasePageState<_TestViewModel, _TestPage>>(
      find.byType(_TestPage),
    );
    state.viewModel.emitError('保存失败，请重试');
    await tester.pump();
    await tester.pump();

    expect(feedback.toasts.single.title, '保存失败，请重试');
    expect(feedback.toasts.single.tone, FeedbackTone.error);
    expect(state.viewModel.errorMessage, isNull);

    state.viewModel.emitError('保存失败，请重试');
    await tester.pump();
    await tester.pump();
    expect(feedback.toasts, hasLength(1));
    for (final toast in feedback.toasts.toList()) {
      feedback.dismissToast(toast.id);
    }
  });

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

  testWidgets('页面可在首屏骨架期间保留稳定筛选区域', (tester) async {
    final completer = Completer<void>();
    await tester.pumpWidget(
      GetMaterialApp(
        localizationsDelegates: const [
          GlobalMaterialLocalizations.delegate,
          GlobalWidgetsLocalizations.delegate,
          GlobalCupertinoLocalizations.delegate,
        ],
        home: _TestPage(
          failFirst: false,
          initFuture: completer.future,
          keepChromeDuringLoading: true,
        ),
      ),
    );
    await tester.pump();
    expect(find.text('稳定筛选栏'), findsOneWidget);
    expect(find.byType(ListSkeleton), findsOneWidget);
    expect(find.text('页面内容'), findsNothing);
    completer.complete();
    await tester.pumpAndSettle();
    expect(find.text('页面内容'), findsOneWidget);
    expect(find.text('稳定筛选栏'), findsNothing);
  });

  testWidgets('冷启动筛选等待快照就绪并按页面隔离恢复', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/test',
        filters: const {
          'test_page.sort': 'name_asc',
          'other_page.sort': 'updated_desc',
        },
        savedAt: DateTime.now(),
      ),
      allowedFilterKeys: PageStateLifecycleState.restorableFilterKeys,
    );
    final router = GoRouter(
      initialLocation: '/test',
      routes: [
        GoRoute(
          path: '/test',
          builder: (_, _) => const _TestPage(
            failFirst: false,
            stateKey: 'test_page',
            exportedFilters: {'sort': 'name_asc'},
          ),
        ),
      ],
    );
    await tester.pumpWidget(
      MaterialApp.router(
        routerConfig: router,
        builder: (context, child) => PageStateLifecycle(
          router: router,
          restoration: restoration,
          isRouteSupported: (_) => true,
          child: child ?? const SizedBox.shrink(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final state = tester.state<_TestPageState>(find.byType(_TestPage));
    expect(state.restoredFilters, {'sort': 'name_asc'});
    expect(state.loads, 1);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    await tester.pump();
    final raw = await SharedPreferences.getInstance();
    expect(
      raw.getString(pageStateSnapshotStorageKey),
      contains('test_page.sort'),
    );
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
