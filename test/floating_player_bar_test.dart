import 'package:cupertino_native_better/cupertino_native_better.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/components/window/desktop_layout.dart';
import 'package:slime_works/components/window/floating_player_bar.dart';
import 'package:slime_works/components/window/mobile_navigation.dart';
import 'package:slime_works/core/platform/native_glass.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;

import 'helpers/page_golden.dart';

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      const MethodChannel('cupertino_native'),
      null,
    );
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
    NativeGlass.debugReset();
  });

  group('悬浮播放条显隐判据', () {
    test('仅当有当前曲目且正在播放时显示', () {
      // 无曲目 / 停止（下标回到 -1）
      expect(
        floatingPlayerBarActive(
          currentIndex: -1,
          itemCount: 0,
          isPlaying: true,
        ),
        isFalse,
      );
      expect(
        floatingPlayerBarActive(
          currentIndex: -1,
          itemCount: 3,
          isPlaying: true,
        ),
        isFalse,
      );
      // 越界保护
      expect(
        floatingPlayerBarActive(
          currentIndex: 2,
          itemCount: 2,
          isPlaying: true,
        ),
        isFalse,
      );
      // 暂停时隐藏
      expect(
        floatingPlayerBarActive(
          currentIndex: 0,
          itemCount: 2,
          isPlaying: false,
        ),
        isFalse,
      );
      expect(
        floatingPlayerBarActive(
          currentIndex: 0,
          itemCount: 2,
          isPlaying: true,
        ),
        isTrue,
      );
    });
  });

  group('FloatingPlayerBar 组件', () {
    testWidgets('无曲目与暂停时隐藏，活动播放时显示封面、标题与作者', (tester) async {
      final controller = _FakeMusicPlayerViewModel();
      await tester.pumpWidget(_wrapHost(controller));
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsNothing);

      controller.currentItems.value = [_item()];
      controller.currentIndex.value = 0;
      controller.currentTitle.value = '感情生活';
      controller.currentArtist.value = '王菲';
      controller.isPlaying.value = true;
      await tester.pump();
      await tester.pumpAndSettle();

      expect(find.byType(FloatingPlayerBar), findsOneWidget);
      expect(find.text('感情生活'), findsOneWidget);
      expect(find.text('王菲'), findsOneWidget);
      expect(find.byTooltip('暂停'), findsOneWidget);

      // 暂停后隐藏
      controller.isPlaying.value = false;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsNothing);

      // 恢复播放后再次出现
      controller.isPlaying.value = true;
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsOneWidget);

      // 清空曲目 / 停止播放后隐藏
      controller.currentIndex.value = -1;
      controller.currentItems.clear();
      await tester.pump();
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsNothing);
    });

    testWidgets('播放/暂停与下一曲回调直接调用现有控制器方法', (tester) async {
      final controller = _vmWithTrack();
      await tester.pumpWidget(_wrapHost(controller));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(controller.toggleCount, 1);

      await tester.tap(find.byTooltip('下一曲'));
      await tester.pump();
      expect(controller.nextCount, 1);
    });

    testWidgets('复用 GlassFloat / GlassSurface 玻璃材质与主题圆角', (tester) async {
      final controller = _vmWithTrack();
      await tester.pumpWidget(_wrapHost(controller));
      await tester.pumpAndSettle();

      expect(find.byType(GlassFloat), findsOneWidget);
      final glassFloat = tester.widget<GlassFloat>(find.byType(GlassFloat));
      expect(glassFloat.borderRadius, AppTheme.metrics.radiusOverlay);

      final surfaceFinder = find.byType(GlassSurface);
      expect(surfaceFinder, findsOneWidget);
      final surface = tester.widget<GlassSurface>(surfaceFinder);
      // 与悬浮工具条共用面板档材质：着色 / 描边 / 投影 / 顶缘高光都来自主题 token，
      // 而不是另写一套 BackdropFilter 或手写颜色。
      expect(surface.asPanel, isTrue);
      expect(surface.borderRadius, AppTheme.metrics.radiusOverlay);
      expect(surface.elevated, isTrue);
      expect(surface.tint, isNull);
      expect(surface.borderColor, isNull);
      final animatedSize = tester.widget<AnimatedSize>(
        find
            .ancestor(
              of: find.byType(FloatingPlayerBar),
              matching: find.byType(AnimatedSize),
            )
            .first,
      );
      expect(animatedSize.clipBehavior, Clip.none);
    });

    testWidgets('能力可用时使用原生 LiquidGlassContainer 并映射主题 token', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      NativeGlass.debugSetLiquidGlassContainerAvailable(true);
      final controller = _vmWithTrack();
      await tester.pumpWidget(_wrapHost(controller));
      // 插件 debug 模式会等待 PlatformViewGuard 的延迟帧，先推进时钟避免残留 timer。
      await tester.pump(const Duration(milliseconds: 600));
      await tester.pumpAndSettle();

      expect(find.byType(LiquidGlassContainer), findsOneWidget);
      expect(find.byType(GlassFloat), findsNothing);
      expect(find.byType(GlassSurface), findsNothing);

      final container = tester.widget<LiquidGlassContainer>(
        find.byType(LiquidGlassContainer),
      );
      final semantic = AppSemantic.of(
        tester.element(find.byType(FloatingPlayerBar)),
      );
      final m = AppTheme.metrics;
      expect(container.config.effect, CNGlassEffect.regular);
      expect(container.config.shape, CNGlassEffectShape.rect);
      expect(container.config.cornerRadius, m.radiusOverlay.topLeft.x);
      expect(container.config.tint, semantic.glassPanelTint);
      expect(container.config.interactive, isFalse);
      expect(container.config.appearance, CNGlassAppearance.adaptive);
      expect(container.autoHideOnModal, isTrue);

      final borderBox = tester.widget<DecoratedBox>(
        find.byKey(const ValueKey('floating-player-bar-border')),
      );
      final borderDecoration = borderBox.decoration as BoxDecoration;
      expect(borderDecoration.borderRadius, m.radiusOverlay);
      final border = borderDecoration.border! as Border;
      expect(border.top.color, semantic.glassBorder);
      expect(border.top.width, scaleW(1));

      // 内容层仍在玻璃之上，按钮交互不变。
      expect(find.text('感情生活'), findsOneWidget);
      expect(find.text('王菲'), findsOneWidget);
      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(controller.toggleCount, 1);
      await tester.tap(find.byTooltip('下一曲'));
      await tester.pump();
      expect(controller.nextCount, 1);
    });

    testWidgets('旧壳未注册平台视图工厂时回退 GlassFloat 且不创建原生容器', (
      tester,
    ) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('cupertino_native');
      messenger.setMockMethodCallHandler(channel, (call) async {
        return switch (call.method) {
          'getPlatformVersion' => 'iOS 26.0',
          'getMajorOSVersion' => 26,
          _ => null,
        };
      });
      messenger.setMockMethodCallHandler(SystemChannels.platform_views, (
        call,
      ) async {
        if (call.method == 'create') {
          throw PlatformException(code: 'unregistered_view_type');
        }
        return null;
      });
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        messenger.setMockMethodCallHandler(SystemChannels.platform_views, null);
      });

      final controller = _vmWithTrack();
      await tester.pumpWidget(_wrapHost(controller));
      await tester.pumpAndSettle();

      // 旧壳仍能返回版本（available=true），但容器能力探测必须为 false。
      expect(NativeGlass.available, isTrue);
      expect(NativeGlass.liquidGlassContainerAvailable, isFalse);
      expect(find.byType(LiquidGlassContainer), findsNothing);
      expect(find.byType(GlassFloat), findsOneWidget);
      expect(find.byType(GlassSurface), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.byTooltip('暂停'));
      await tester.pump();
      expect(controller.toggleCount, 1);
    });

    testWidgets('窄窗下宽度受约束且不溢出', (tester) async {
      final controller = _vmWithTrack();
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.lightTheme,
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 260,
                child: FloatingPlayerBarHost(controller: controller),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.byType(FloatingPlayerBar), findsOneWidget);
    });

    testWidgets('外层隐藏条件或全屏路由不允许时同步隐藏', (tester) async {
      final controller = _vmWithTrack();
      await tester.pumpWidget(
        _wrapHost(
          controller,
          host: FloatingPlayerBarHost(
            controller: controller,
            visible: false,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(FloatingPlayerBar), findsNothing);
    });
  });

  group('底部导航避让与路由联动', () {
    testWidgets('悬浮条浮在底栏上方、不溢出且不挡 nav 点击', (tester) async {
      SharedPreferences.setMockInitialValues({});
      Get.reset();
      tester.view.physicalSize = const Size(375, 812);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);
      registerPageServices();
      final controller = _vmWithTrack();
      Get.put<MusicPlayerViewModel>(controller, permanent: true);
      GetIt.instance<DesktopScreenProvider>().setWidth(375);
      final sidebar = SidebarController();
      Get.put<SidebarController>(sidebar, permanent: true);
      sidebar.initMobileMode();
      addTearDown(() async {
        Get.reset();
        await GetIt.instance.reset();
      });

      final router = GoRouter(
        initialLocation: '/dashboard',
        routes: [
          ShellRoute(
            builder: (context, state, child) => MobileLayout(child: child),
            routes: [
              GoRoute(
                path: '/dashboard',
                builder: (context, state) =>
                    const Scaffold(body: Text('概览正文')),
              ),
              GoRoute(
                path: '/collection/library',
                builder: (context, state) =>
                    const Scaffold(body: Text('书库正文')),
              ),
              GoRoute(
                path: '/manga/read/:comicId/:epsOrder',
                builder: (context, state) =>
                    const Scaffold(body: Text('阅读正文')),
              ),
            ],
          ),
        ],
      );
      addTearDown(router.dispose);

      await tester.pumpWidget(
        MaterialApp.router(
          theme: AppTheme.lightTheme,
          routerConfig: router,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(FloatingPlayerBar), findsOneWidget);
      expect(find.byType(MobileBottomNav), findsOneWidget);
      final barRect = tester.getRect(find.byType(FloatingPlayerBar));
      final navRect = tester.getRect(find.byType(MobileBottomNav));
      // 留出安全区与 nav 高度：播放条整体位于底栏上边缘之上。
      expect(barRect.bottom, lessThanOrEqualTo(navRect.top));
      // 左右留白且不超出窗口。
      expect(barRect.left, greaterThan(0));
      expect(barRect.right, lessThan(375));

      // 点击 tab 仍由底部导航接收，播放条不拦截。
      await tester.tap(
        find
            .descendant(
              of: find.byType(MobileBottomNav),
              matching: find.byType(InkWell),
            )
            .at(1),
      );
      await tester.pumpAndSettle();
      expect(router.state.uri.path, '/collection/library');
      expect(find.text('书库正文'), findsOneWidget);
      expect(find.byType(FloatingPlayerBar), findsOneWidget);

      // 进入底栏隐藏的全屏页时，悬浮条同步隐藏。
      router.go('/manga/read/1/1');
      await tester.pumpAndSettle();
      expect(find.byType(MobileBottomNav), findsNothing);
      expect(find.byType(FloatingPlayerBar), findsNothing);
    });
  });
}

music_api.MusicItem _item({
  String title = '感情生活',
  String? artist = '王菲',
}) {
  return music_api.MusicItem(
    id: 'm1',
    playlistId: 'p1',
    title: title,
    artist: artist,
    filePath: '/tmp/ganqing.mp3',
    fileSize: BigInt.from(1024),
    modifiedAt: 0,
    order: 0,
    isFavorite: false,
    hasCue: false,
    durationMs: BigInt.from(214000),
  );
}

_FakeMusicPlayerViewModel _vmWithTrack() {
  final controller = _FakeMusicPlayerViewModel();
  controller.currentItems.value = [_item()];
  controller.currentTitle.value = '感情生活';
  controller.currentArtist.value = '王菲';
  controller.currentIndex.value = 0;
  controller.isPlaying.value = true;
  return controller;
}

Widget _wrapHost(
  MusicPlayerViewModel controller, {
  FloatingPlayerBarHost? host,
}) {
  return MaterialApp(
    theme: AppTheme.lightTheme,
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(
          width: 360,
          child:
              host ??
              FloatingPlayerBarHost(
                controller: controller,
                maxWidth: 320,
                margin: const EdgeInsets.all(12),
              ),
        ),
      ),
    ),
  );
}

/// 测试替身：跳过 media_kit 初始化与关闭，只保留播放状态与可断言的回调。
class _FakeMusicPlayerViewModel extends MusicPlayerViewModel {
  int toggleCount = 0;
  int nextCount = 0;

  @override
  // 测试不初始化 media_kit；调用 super 会加载原生 mpv。
  // ignore: must_call_super
  void onInit() {}

  @override
  void onClose() {}

  @override
  Future<void> togglePlayPause() async {
    toggleCount++;
  }

  @override
  void playNext() {
    nextCount++;
  }
}
