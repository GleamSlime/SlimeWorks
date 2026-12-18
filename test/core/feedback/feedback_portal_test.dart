import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;

void main() {
  late FeedbackCenter center;

  setUp(() {
    center = FeedbackCenter();
    FeedbackStore.overrideForTest(center);
  });

  tearDown(() {
    FeedbackStore.overrideForTest(null);
    center.dispose();
  });

  Widget buildApp() {
    return MaterialApp(
      theme: ThemeData(useMaterial3: true),
      home: const FeedbackPortal(
        child: Scaffold(
          appBar: PreferredSize(
            preferredSize: Size.fromHeight(56),
            child: SizedBox(
              height: 56,
              child: ColoredBox(color: Color(0xFFEEEEEE)),
            ),
          ),
          body: SizedBox(key: ValueKey('content'), height: 400),
        ),
      ),
    );
  }

  testWidgets('全局 Message 覆盖 AppBar，且不改变内容顶部位置', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());

    final topBefore = tester
        .getTopLeft(find.byKey(const ValueKey('content')))
        .dy;
    final appBarBefore = tester.getTopLeft(find.byType(SizedBox).first).dy;

    AppFeedback.showMessage(
      key: 'node-offline',
      tone: FeedbackTone.warning,
      title: '节点连接中断',
      body: '当前使用本机数据',
    );
    await tester.pump();

    expect(find.text('节点连接中断'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('content'))).dy,
      topBefore,
    );
    expect(tester.getTopLeft(find.byType(SizedBox).first).dy, appBarBefore);

    final messageRect = tester.getRect(
      find.byKey(const ValueKey('global-message-node-offline')),
    );
    final appBarRect = tester.getRect(find.byType(PreferredSize));
    expect(messageRect.top, lessThan(appBarRect.bottom));
    expect(messageRect.height, greaterThan(0));

    AppFeedback.clearMessage('node-offline');
    await tester.pump();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('content'))).dy,
      topBefore,
    );
  });

  testWidgets('Toast 显示标题、重复次数并可关闭', (tester) async {
    await tester.pumpWidget(buildApp());
    AppFeedback.success('已保存', key: 'save');
    AppFeedback.success('已保存', key: 'save');
    await tester.pumpAndSettle();

    expect(find.textContaining('已保存'), findsOneWidget);
    expect(find.textContaining('×2'), findsOneWidget);
    await tester.tap(find.byTooltip('关闭提示'));
    await tester.pump();
    // 退场动画期间卡片仍在原位置收缩，结束后才从树中移除。
    expect(find.textContaining('已保存'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(find.textContaining('已保存'), findsNothing);
  });

  testWidgets('Toast 开始退场后立即禁止重复操作', (tester) async {
    var actionCalls = 0;
    await tester.pumpWidget(buildApp());
    center.showToast(
      FeedbackToast(
        title: '已移入回收站',
        action: FeedbackAction(
          id: 'undo',
          label: '撤销',
          onPressed: () async => actionCalls++,
        ),
      ),
    );
    await tester.pumpAndSettle();

    final action = find.text('撤销');
    final focusNode = Focus.of(tester.element(action));
    focusNode.requestFocus();
    await tester.pump();
    expect(focusNode.hasPrimaryFocus, isTrue);

    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(actionCalls, 1);

    // 退场动画仍在进行，但卡片已不属于可操作的活动提示。
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(actionCalls, 1);
    await tester.tap(action, warnIfMissed: false);
    await tester.pump();
    expect(actionCalls, 1);

    await tester.pumpAndSettle();
  });

  testWidgets('Toast 相对窗口水平居中，新增条目推动旧条目下移', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());

    AppFeedback.success('第一条', key: 'first');
    await tester.pumpAndSettle();
    final firstId = center.toasts.single.id;
    final firstCard = find.byKey(ValueKey('toast-card-$firstId'));
    final firstRectBefore = tester.getRect(firstCard);
    final windowWidth = tester.getSize(find.byType(MaterialApp)).width;
    final contentCenter = (scaleW(16) + windowWidth - scaleW(16)) / 2;
    expect(firstRectBefore.center.dx, closeTo(contentCenter, 1));

    AppFeedback.success('第二条', key: 'second');
    final secondId = center.toasts.first.id;
    final secondCard = find.byKey(ValueKey('toast-card-$secondId'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));
    // 新 Toast 插入顶部，第一条在高度动画过程中被向下推。
    final firstRectDuring = tester.getRect(firstCard);
    expect(firstRectDuring.top, greaterThan(firstRectBefore.top));

    await tester.pumpAndSettle();
    final firstRectAfter = tester.getRect(firstCard);
    final secondRect = tester.getRect(secondCard);
    expect(secondRect.bottom, lessThanOrEqualTo(firstRectAfter.top));
    expect(firstRectAfter.top, greaterThan(firstRectBefore.top));
    expect(tester.getRect(secondCard).center.dx, closeTo(contentCenter, 1));
  });

  testWidgets('删除中间 Toast 时，后续条目随高度收缩平滑上移', (tester) async {
    await tester.pumpWidget(buildApp());
    AppFeedback.success('第一条');
    AppFeedback.success('第二条');
    AppFeedback.success('第三条');
    await tester.pumpAndSettle();

    // 新提示插入顶部，因此视觉顺序为第三条、第二条、第一条。
    final middleId = center.toasts[1].id;
    final bottomId = center.toasts[2].id;
    final middleCard = find.byKey(ValueKey('toast-card-$middleId'));
    final bottomCard = find.byKey(ValueKey('toast-card-$bottomId'));
    final middleHeight = tester.getSize(middleCard).height;
    final bottomBefore = tester.getTopLeft(bottomCard).dy;

    center.dismissToast(middleId);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(middleCard, findsOneWidget);
    expect(tester.getTopLeft(bottomCard).dy, lessThan(bottomBefore));

    await tester.pumpAndSettle();
    expect(middleCard, findsNothing);
    final bottomAfter = tester.getTopLeft(bottomCard).dy;
    expect(bottomAfter, closeTo(bottomBefore - middleHeight - scaleW(8), 1));
  });

  testWidgets('删除顶部 Toast 时，下一条移动到原顶部位置', (tester) async {
    await tester.pumpWidget(buildApp());
    AppFeedback.success('第一条');
    AppFeedback.success('第二条');
    AppFeedback.success('第三条');
    await tester.pumpAndSettle();

    final topId = center.toasts[0].id;
    final nextId = center.toasts[1].id;
    final topCard = find.byKey(ValueKey('toast-card-$topId'));
    final nextCard = find.byKey(ValueKey('toast-card-$nextId'));
    final topBefore = tester.getTopLeft(topCard).dy;
    final nextBefore = tester.getTopLeft(nextCard).dy;

    center.dismissToast(topId);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 80));

    expect(topCard, findsOneWidget);
    expect(tester.getTopLeft(nextCard).dy, lessThan(nextBefore));

    await tester.pumpAndSettle();
    expect(topCard, findsNothing);
    expect(tester.getTopLeft(nextCard).dy, closeTo(topBefore, 1));
  });

  testWidgets('Dialog 往返后保留页面且不破坏根 Overlay', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: FeedbackPortal(
          child: Scaffold(
            body: Builder(
              builder: (context) => ElevatedButton(
                onPressed: () => showDialog<void>(
                  context: context,
                  builder: (dialogContext) => AlertDialog(
                    title: const Text('编辑'),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(dialogContext).pop(),
                        child: const Text('关闭'),
                      ),
                    ],
                  ),
                ),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('关闭'));
    await tester.pumpAndSettle();

    expect(find.text('open'), findsOneWidget);
    expect(find.text('编辑'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('MaterialApp.builder 根层刷新通知时保留页面 State', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        builder: (context, child) =>
            FeedbackPortal(child: child ?? const SizedBox.shrink()),
        home: const _StatefulProbe(),
      ),
    );

    final state = tester.state<_StatefulProbeState>(
      find.byType(_StatefulProbe),
    );
    expect(state.buildCount, 1);

    center.showToast(const FeedbackToast(title: '第一条'));
    await tester.pump();
    center.showToast(const FeedbackToast(title: '第二条'));
    await tester.pump();

    expect(find.text('第一条'), findsOneWidget);
    expect(find.text('第二条'), findsOneWidget);
    expect(
      tester.state<_StatefulProbeState>(find.byType(_StatefulProbe)),
      same(state),
    );
    expect(state.buildCount, 1);
    expect(tester.takeException(), isNull);
  });

  testWidgets('局部 Message 只出现在所属作用域', (tester) async {
    final other = Object();
    await tester.pumpWidget(
      MaterialApp(
        home: FeedbackPortal(
          child: Column(
            children: [
              FeedbackScopeHost(
                owner: #first,
                child: Builder(
                  builder: (context) {
                    return Column(
                      children: [
                        ElevatedButton(
                          onPressed: () =>
                              AppFeedback.of(context).showMessageLocal(
                                key: 'error',
                                tone: FeedbackTone.error,
                                title: '局部错误',
                              ),
                          child: const Text('trigger'),
                        ),
                        const LocalFeedbackHost(owner: #first),
                      ],
                    );
                  },
                ),
              ),
              FeedbackScopeHost(owner: other, child: const Text('other')),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('trigger'));
    await tester.pump();

    expect(find.text('局部错误'), findsOneWidget);
    expect(center.messagesForOwner(#first), hasLength(1));
    expect(center.messagesForOwner(other), isEmpty);
    expect(center.messages, isEmpty);
  });
}

class _StatefulProbe extends StatefulWidget {
  const _StatefulProbe();

  @override
  State<_StatefulProbe> createState() => _StatefulProbeState();
}

class _StatefulProbeState extends State<_StatefulProbe> {
  int buildCount = 0;

  @override
  Widget build(BuildContext context) {
    buildCount++;
    return const Scaffold(body: Text('page'));
  }
}
