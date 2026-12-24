import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/music_player/components/bottom_player_bar.dart';
import 'package:slime_works/pages/music_player/components/playlist_sidebar.dart';
import 'package:slime_works/pages/music_player/music_player_screen.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;
import 'package:slime_works/view_models/music_player_viewmodel.dart';

import 'helpers/page_golden.dart';

/// 只覆盖 UI 字段与回调，避免测试触发 media_kit 与 FFI。
class _FakeMusicPlayerViewModel extends MusicPlayerViewModel {
  // 跳过真实 onInit 里的 media_kit 原生初始化（测试环境没有 libmpv）。
  @override
  // ignore: must_call_super
  void onInit() {}
}

music_api.MusicItem _item(String title, {String? artist}) => music_api.MusicItem(
  id: title,
  playlistId: 'p1',
  title: title,
  artist: artist,
  filePath: '/tmp/$title.mp3',
  fileSize: BigInt.from(1024),
  modifiedAt: 0,
  order: 0,
  isFavorite: false,
  hasCue: false,
  durationMs: BigInt.from(180000),
);

_FakeMusicPlayerViewModel _vm({bool withCurrent = false}) {
  final vm = _FakeMusicPlayerViewModel();
  if (withCurrent) {
    vm.currentItems.assignAll([_item('测试曲目', artist: '测试歌手')]);
    vm.currentIndex.value = 0;
    vm.currentTitle.value = '测试曲目';
    vm.currentArtist.value = '测试歌手';
    vm.currentPositionMs.value = 30000;
    vm.durationMs.value = 180000;
    vm.volume.value = 60;
  }
  return vm;
}

void main() {
  testWidgets('桌面播放器：主区单圆角面板，播放列表注入外壳业务菜单', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
    final vm = _vm();
    Get.put<MusicPlayerViewModel>(vm, permanent: true);

    await pumpAppPage(tester, const MusicPlayerScreen());
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('music-main-panel')), findsOneWidget);
    // 业务菜单挂到 ScreenChrome，页面内容里不再渲染第二份侧栏。
    expect(find.byType(PlaylistSidebar), findsNothing);
    final chrome = getIt<DesktopScreenProvider>().screenChrome.value.data;
    expect(chrome.hasBusinessSidebar, isTrue);
    expect(chrome.businessSidebarTitle, '播放列表');
    expect(chrome.businessSidebar, isA<PlaylistSidebar>());

    final panel = tester.widget<Container>(find.byKey(const ValueKey('music-main-panel')));
    final decoration = panel.decoration! as BoxDecoration;
    expect(decoration.borderRadius, AppTheme.metrics.radiusPanel);
    expect(find.text('全部音乐'), findsOneWidget);
  });

  testWidgets('桌面播放器窄窗 1024x720 布局不溢出', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
    final vm = _vm();
    Get.put<MusicPlayerViewModel>(vm, permanent: true);

    await pumpAppPage(
      tester,
      const MusicPlayerScreen(),
      size: const Size(1024, 720),
      designSize: const Size(1440, 900),
    );
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('music-main-panel')), findsOneWidget);
    expect(find.text('全部音乐'), findsOneWidget);
  });

  testWidgets('底部播放条：全局圆角玻璃样式、播放条显隐动画与列表面板入口', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
    final vm = _vm(withCurrent: true);
    var playlistTapped = false;

    await pumpAppPage(
      tester,
      Scaffold(
        backgroundColor: Colors.transparent,
        body: Column(
          children: [
            const Spacer(),
            BottomPlayerBar(
              viewModel: vm,
              onShowPlaylists: () => playlistTapped = true,
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    final bar = find.byKey(const ValueKey('bottom-player-bar'));
    expect(bar, findsOneWidget);
    final animatedSize = tester.widget<AnimatedSize>(
      find.ancestor(of: bar, matching: find.byType(AnimatedSize)).first,
    );
    expect(animatedSize.clipBehavior, Clip.none);
    final container = tester.widget<Container>(
      find.descendant(of: bar, matching: find.byType(Container)).first,
    );
    expect((container.decoration! as BoxDecoration).borderRadius, AppTheme.metrics.radiusPanel);

    await tester.tap(find.byKey(const ValueKey('bottom-player-playlists')));
    expect(playlistTapped, isTrue);

    // 清空当前曲目后播放条动画收起。
    vm.currentIndex.value = -1;
    await tester.pump();
    await tester.pump(AppMotion.slow + const Duration(milliseconds: 150));
    expect(find.byKey(const ValueKey('bottom-player-bar')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('播放列表业务菜单：保持新建目录/播放列表入口与空态', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Get.reset();
    AppTheme.fontScaleObs.value = 1.0;
    final vm = _vm();

    await pumpAppPage(
      tester,
      Align(
        alignment: Alignment.topLeft,
        child: SizedBox(
          width: 260,
          height: 640,
          child: PlaylistSidebar(viewModel: vm),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(AppMotion.base + const Duration(milliseconds: 100));

    expect(tester.takeException(), isNull);
    expect(find.text('播放列表'), findsOneWidget);
    expect(find.text('暂无内容'), findsOneWidget);
    expect(find.text('新建子目录'), findsOneWidget);
    expect(find.text('新建播放列表'), findsOneWidget);

    await tester.tap(find.text('新建子目录'));
    await tester.pump();
    expect(find.text('新建子目录'), findsWidgets);
    expect(find.byType(AlertDialog), findsOneWidget);
  });
}
