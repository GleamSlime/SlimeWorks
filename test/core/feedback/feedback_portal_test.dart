import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_cards.dart';
import 'package:slime_works/core/feedback/feedback_center.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;

/// 断言卡片内部关键元素与卡片中线垂直对齐。
void expectCenteredWithCard(
  WidgetTester tester,
  Finder card,
  Finder element, {
  required String label,
}) {
  final cardCenterY = tester.getRect(card).center.dy;
  final elementCenterY = tester.getRect(element).center.dy;
  expect(
    elementCenterY,
    closeTo(cardCenterY, 1),
    reason: '$label 中心应与卡片中心一致（卡片 $cardCenterY，元素 $elementCenterY）',
  );
}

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

  Widget buildApp({MediaQueryData? media}) {
    Widget portal = const FeedbackPortal(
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
    );
    if (media != null) {
      portal = MediaQuery(data: media, child: portal);
    }
    return MaterialApp(theme: ThemeData(useMaterial3: true), home: portal);
  }

  testWidgets('全局 Message 顶部显示在安全可用区域上方，且不改变内容顶部位置', (tester) async {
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
    await tester.pumpAndSettle();

    expect(find.text('节点连接中断'), findsOneWidget);
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('content'))).dy,
      topBefore,
    );
    expect(tester.getTopLeft(find.byType(SizedBox).first).dy, appBarBefore);

    final messageRect = tester.getRect(
      find.byKey(const ValueKey('global-message-node-offline')),
    );
    expect(messageRect.top, closeTo(scaleW(8), 1));
    expect(messageRect.center.dx, closeTo(600, 1));
    expect(messageRect.height, greaterThan(0));

    AppFeedback.clearMessage('node-offline');
    await tester.pumpAndSettle();
    expect(
      tester.getTopLeft(find.byKey(const ValueKey('content'))).dy,
      topBefore,
    );
  });

  testWidgets('Toast 投影画在圆角玻璃裁剪层外，入场动画与浮层滚动不裁剪投影', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());

    AppFeedback.success('已保存', key: 'shadow-probe');
    await tester.pumpAndSettle();
    final toastId = center.toasts.single.id;
    final card = find.byKey(ValueKey('toast-card-$toastId'));
    expect(card, findsOneWidget);

    final shadowBox = find.descendant(
      of: card,
      matching: find.byWidgetPredicate((widget) {
        if (widget is! DecoratedBox) return false;
        final decoration = widget.decoration;
        return decoration is BoxDecoration &&
            (decoration.boxShadow?.isNotEmpty ?? false) &&
            decoration.borderRadius == AppTheme.metrics.radiusCard;
      }),
    );
    expect(shadowBox, findsOneWidget);
    expect(
      find.ancestor(of: shadowBox, matching: find.byType(ClipRRect)),
      findsNothing,
      reason: '投影层不能被圆角 ClipRRect 包在裁剪层内',
    );
    expect(
      find.descendant(of: shadowBox, matching: find.byType(ClipRRect)),
      findsOneWidget,
      reason: '卡片内容仍应保留圆角裁剪',
    );

    final scroll = tester.widget<SingleChildScrollView>(
      find
          .ancestor(of: card, matching: find.byType(SingleChildScrollView))
          .first,
    );
    expect(scroll.clipBehavior, Clip.none);
    final animatedSize = tester.widget<AnimatedSize>(
      find.ancestor(of: card, matching: find.byType(AnimatedSize)).first,
    );
    expect(animatedSize.clipBehavior, Clip.none);
    final sizeEntry = find.byKey(ValueKey('feedback-entry-size-toast:$toastId'));
    expect(
      find.descendant(of: sizeEntry, matching: find.byType(ClipRect)),
      findsNothing,
      reason: '入场尺寸动画不能用 ClipRect 裁掉投影',
    );
  });

  testWidgets('全局 Message 与 Toast 在键盘、安全区和导航栏占用后仍固定在顶部', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    final cases = <({String name, MediaQueryData media, double expectedTop})>[
      (
        name: 'top-safe',
        media: const MediaQueryData(
          size: Size(1200, 800),
          padding: EdgeInsets.only(top: 24, bottom: 34),
          viewPadding: EdgeInsets.only(top: 24, bottom: 34),
        ),
        expectedTop: 24,
      ),
      (
        name: 'keyboard',
        media: const MediaQueryData(
          size: Size(1200, 800),
          padding: EdgeInsets.only(top: 24),
          viewPadding: EdgeInsets.only(top: 24, bottom: 34),
          viewInsets: EdgeInsets.only(bottom: 300),
        ),
        expectedTop: 24,
      ),
      (
        name: 'system-nav',
        media: const MediaQueryData(
          size: Size(1200, 800),
          padding: EdgeInsets.only(top: 24, bottom: 48),
          viewPadding: EdgeInsets.only(top: 24, bottom: 48),
        ),
        expectedTop: 24,
      ),
    ];

    for (final item in cases) {
      await tester.pumpWidget(buildApp(media: item.media));
      AppFeedback.showMessage(
        key: item.name,
        tone: FeedbackTone.info,
        title: '提示 ${item.name}',
      );
      await tester.pumpAndSettle();
      final messageRect = tester.getRect(
        find.byKey(ValueKey('global-message-${item.name}')),
      );
      expect(
        messageRect.top,
        closeTo(item.expectedTop + scaleW(8), 1),
        reason: '${item.name} 顶部位置应避开顶部安全区',
      );

      AppFeedback.success('提示 ${item.name}', key: 'toast-${item.name}');
      await tester.pumpAndSettle();
      final toastId = center.toasts.single.id;
      final toastRect = tester.getRect(
        find.byKey(ValueKey('toast-card-$toastId')),
      );
      expect(toastRect.center.dx, closeTo(600, 1));
      // 消息 + Toast 作为同一叠加列，整体仍从顶部安全区下方开始排列。
      final stackedMessageRect = tester.getRect(
        find.byKey(ValueKey('global-message-${item.name}')),
      );
      expect(stackedMessageRect.top, closeTo(item.expectedTop + scaleW(8), 1));
      expect(toastRect.top, greaterThanOrEqualTo(stackedMessageRect.bottom));

      AppFeedback.clearMessage(item.name);
      center.dismissToast(toastId);
      await tester.pumpAndSettle();
    }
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
    expect(firstRectBefore.top, closeTo(scaleW(8), 1));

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

  testWidgets('删除中间 Toast 时，剩余条目随高度收缩平滑上移并保持顶部对齐', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    // 顶部对齐的列表收缩后，下方条目整体上移被删除条目的高度与间距。
    expect(bottomAfter, closeTo(bottomBefore - (middleHeight + scaleW(8)), 1));
  });

  testWidgets('删除顶部 Toast 时，剩余条目顶部对齐并平滑上移', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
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
    // 顶部条目移除后，下一条回到列表顶部起始位置。
    expect(tester.getTopLeft(nextCard).dy, closeTo(topBefore, 1));
  });

  testWidgets('Message 入场、退场与状态切换均播放动画', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());

    AppFeedback.showMessage(key: 'anim', tone: FeedbackTone.info, title: '处理中');
    await tester.pump();
    final sizeFinder = find.byKey(
      const ValueKey('feedback-entry-size-message:anim'),
    );
    final cardFinder = find.byKey(const ValueKey('global-message-anim'));
    expect(cardFinder, findsOneWidget);
    expect(
      tester.widget<SizeTransition>(sizeFinder).sizeFactor.value,
      lessThan(1),
    );
    await tester.pump(const Duration(milliseconds: 80));
    expect(
      tester.widget<SizeTransition>(sizeFinder).sizeFactor.value,
      inExclusiveRange(0, 1),
    );
    await tester.pumpAndSettle();
    expect(tester.widget<SizeTransition>(sizeFinder).sizeFactor.value, 1);

    // 同一 key 原位更新时播放缩放脉冲，而不是生硬替换内容。
    center.showMessage(
      const FeedbackMessage(
        key: 'anim',
        tone: FeedbackTone.warning,
        title: '处理完成',
      ),
    );
    await tester.pump();
    final scaleFinder = find.byKey(
      const ValueKey('feedback-entry-scale-message:anim'),
    );
    expect(
      tester.widget<Transform>(scaleFinder).transform.getColumn(0).x,
      lessThan(1),
    );
    expect(find.text('处理完成'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Transform>(scaleFinder).transform.getColumn(0).x,
      closeTo(1, 0.001),
    );

    center.clearMessage('anim');
    await tester.pump();
    expect(cardFinder, findsOneWidget);
    await tester.pump(const Duration(milliseconds: 80));
    expect(cardFinder, findsOneWidget);
    expect(
      tester.widget<SizeTransition>(sizeFinder).sizeFactor.value,
      lessThan(1),
    );
    await tester.pumpAndSettle();
    expect(cardFinder, findsNothing);
  });

  testWidgets('Toast 去重合并时播放状态切换动画', (tester) async {
    await tester.pumpWidget(buildApp());
    AppFeedback.success('已保存', key: 'dedupe');
    await tester.pumpAndSettle();
    final toastId = center.toasts.single.id;
    final scaleFinder = find.byKey(
      ValueKey('feedback-entry-scale-toast:$toastId'),
    );
    expect(
      tester.widget<Transform>(scaleFinder).transform.getColumn(0).x,
      closeTo(1, 0.001),
    );

    AppFeedback.success('已保存', key: 'dedupe');
    await tester.pump();
    expect(
      tester.widget<Transform>(scaleFinder).transform.getColumn(0).x,
      lessThan(1),
    );
    expect(find.textContaining('×2'), findsOneWidget);
    await tester.pumpAndSettle();
    expect(
      tester.widget<Transform>(scaleFinder).transform.getColumn(0).x,
      closeTo(1, 0.001),
    );
  });

  testWidgets('系统关闭动画时 Message 直接显示与移除', (tester) async {
    await tester.pumpWidget(
      buildApp(
        media: const MediaQueryData(
          size: Size(1200, 800),
          disableAnimations: true,
        ),
      ),
    );
    AppFeedback.showMessage(
      key: 'reduced',
      tone: FeedbackTone.info,
      title: '无动画消息',
    );
    await tester.pump();
    final sizeFinder = find.byKey(
      const ValueKey('feedback-entry-size-message:reduced'),
    );
    expect(tester.widget<SizeTransition>(sizeFinder).sizeFactor.value, 1);

    center.clearMessage('reduced');
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('global-message-reduced')), findsNothing);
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

  testWidgets('单行 Toast 图标、文字块、操作与关闭按钮相对卡片中线居中', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());
    center.showToast(
      FeedbackToast(
        title: '已保存',
        action: FeedbackAction(id: 'cancel', label: '取消'),
      ),
    );
    await tester.pumpAndSettle();

    final toast = center.toasts.single;
    final card = find.byKey(ValueKey('toast-card-${toast.id}'));
    final icon = find.descendant(
      of: card,
      matching: find.byType(FeedbackStatusIcon),
    );
    expectCenteredWithCard(tester, card, icon, label: 'Toast 图标');
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(ValueKey('toast-text-${toast.id}')),
      label: 'Toast 文字块',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(ValueKey('toast-action-${toast.id}')),
      label: 'Toast 操作按钮',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(ValueKey('toast-close-${toast.id}')),
      label: 'Toast 关闭按钮',
    );
  });

  testWidgets('单行 Message 图标、文字块、操作与关闭按钮相对卡片中线居中', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());
    AppFeedback.showMessage(
      key: 'single-msg',
      tone: FeedbackTone.warning,
      title: '节点连接中断',
      body: '当前使用本机数据',
      actions: [
        FeedbackAction(id: 'retry', label: '重试', onPressed: () async {}),
      ],
    );
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('global-message-single-msg'));
    final icon = find.descendant(
      of: card,
      matching: find.byType(FeedbackStatusIcon),
    );
    expectCenteredWithCard(tester, card, icon, label: 'Message 图标');
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(const ValueKey('message-text-single-msg')),
      label: 'Message 文字块',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(const ValueKey('message-action-single-msg-retry')),
      label: 'Message 操作按钮',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(const ValueKey('message-close-single-msg')),
      label: 'Message 关闭按钮',
    );
  });

  testWidgets('窄屏多行 Toast 带副标题、操作与关闭按钮时仍相对卡片中线居中', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(buildApp());
    center.showToast(
      FeedbackToast(
        title: '导入完成但部分条目被跳过',
        body:
            '这是一段很长的说明文字，用于验证窄屏下标题与正文换行后，'
            '图标、文字块、操作按钮和关闭按钮仍然以卡片中线为基准对齐。',
        action: FeedbackAction(id: 'cancel', label: '取消'),
      ),
    );
    await tester.pumpAndSettle();

    final toast = center.toasts.single;
    final card = find.byKey(ValueKey('toast-card-${toast.id}'));
    final textBlock = find.byKey(ValueKey('toast-text-${toast.id}'));
    expect(
      tester.getSize(textBlock).height,
      greaterThan(36),
      reason: '窄屏下标题与正文应换行形成多行文字块',
    );
    final icon = find.descendant(
      of: card,
      matching: find.byType(FeedbackStatusIcon),
    );
    expectCenteredWithCard(tester, card, icon, label: '多行 Toast 图标');
    expectCenteredWithCard(tester, card, textBlock, label: '多行 Toast 文字块');
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(ValueKey('toast-action-${toast.id}')),
      label: '多行 Toast 操作按钮',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(ValueKey('toast-close-${toast.id}')),
      label: '多行 Toast 关闭按钮',
    );
  });

  testWidgets('窄屏多行局部 Message 带副标题、操作与关闭按钮时仍相对卡片中线居中', (tester) async {
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        theme: ThemeData(useMaterial3: true),
        home: FeedbackPortal(
          child: Scaffold(
            body: FeedbackScopeHost(
              owner: #localCenter,
              child: Builder(
                builder: (context) => Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ElevatedButton(
                      onPressed: () => AppFeedback.of(context).showMessageLocal(
                        key: 'local-multi',
                        tone: FeedbackTone.error,
                        title: '导入失败',
                        body:
                            '这是一段很长的错误说明，用于验证窄屏下局部消息换行后，'
                            '图标、文字块、操作按钮和关闭按钮仍与卡片中线对齐。',
                        actions: [
                          FeedbackAction(
                            id: 'retry',
                            label: '重试',
                            onPressed: () async {},
                          ),
                        ],
                      ),
                      child: const Text('trigger-local'),
                    ),
                    const LocalFeedbackHost(owner: #localCenter),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );

    await tester.tap(find.text('trigger-local'));
    await tester.pumpAndSettle();

    final card = find.byKey(const ValueKey('local-message-local-multi'));
    final textBlock = find.byKey(const ValueKey('message-text-local-multi'));
    expect(
      tester.getSize(textBlock).height,
      greaterThan(36),
      reason: '窄屏下局部消息标题与正文应形成多行文字块',
    );
    final icon = find.descendant(
      of: card,
      matching: find.byType(FeedbackStatusIcon),
    );
    expectCenteredWithCard(tester, card, icon, label: '多行 Message 图标');
    expectCenteredWithCard(tester, card, textBlock, label: '多行 Message 文字块');
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(const ValueKey('message-action-local-multi-retry')),
      label: '多行 Message 操作按钮',
    );
    expectCenteredWithCard(
      tester,
      card,
      find.byKey(const ValueKey('message-close-local-multi')),
      label: '多行 Message 关闭按钮',
    );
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
                          onPressed: () => AppFeedback.of(context)
                              .showMessageLocal(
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
