import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/music_player/components/immersive_player_screen.dart';
import 'package:slime_works/view_models/music_player_viewmodel.dart';
import 'package:slime_rust/rust/api/music_player.dart' as music_api;

/// 只覆盖 UI 需要的回调与状态，避免测试里触发 media_kit Player 的原生初始化。
class _FakeMusicPlayerViewModel extends MusicPlayerViewModel {
  int togglePlayPauseCalls = 0;
  int playPreviousCalls = 0;
  int playNextCalls = 0;
  final List<int> seekCalls = <int>[];
  final List<int> volumeCalls = <int>[];
  final List<int> playItemCalls = <int>[];
  int lyricsToggles = 0;
  int cyclePlayModeCalls = 0;
  int toggleWaveformCalls = 0;
  int exitImmersiveCalls = 0;

  @override
  Future<void> togglePlayPause() async {
    togglePlayPauseCalls++;
    isPlaying.value = !isPlaying.value;
  }

  @override
  void playPrevious() {
    playPreviousCalls++;
  }

  @override
  void playNext() {
    playNextCalls++;
  }

  @override
  Future<void> seekTo(int positionMs) async {
    seekCalls.add(positionMs);
    currentPositionMs.value = positionMs;
  }

  @override
  Future<void> setVolume(int v) async {
    volumeCalls.add(v);
    volume.value = v.clamp(0, 100);
  }

  @override
  Future<void> playItem(int index) async {
    playItemCalls.add(index);
    currentIndex.value = index;
  }

  @override
  void toggleLyricsPanel() {
    lyricsToggles++;
    showLyricsPanel.value = !showLyricsPanel.value;
  }

  @override
  void cyclePlayMode() {
    cyclePlayModeCalls++;
  }

  @override
  void toggleWaveformMode() {
    toggleWaveformCalls++;
  }

  @override
  void exitImmersiveMode() {
    exitImmersiveCalls++;
  }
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
  durationMs: BigInt.from(317000),
);

_FakeMusicPlayerViewModel _vm() {
  final vm = _FakeMusicPlayerViewModel();
  vm.currentItems.assignAll([
    _item('感情生活', artist: '王菲'),
    _item('但愿人长久', artist: '王菲'),
  ]);
  vm.currentIndex.value = 0;
  vm.currentTitle.value = '感情生活';
  vm.currentArtist.value = '王菲';
  vm.currentPositionMs.value = 63000;
  vm.durationMs.value = 317000;
  vm.volume.value = 60;
  return vm;
}

Future<void> _pumpPlayer(
  WidgetTester tester,
  _FakeMusicPlayerViewModel vm, {
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.reset);

  await tester.pumpWidget(
    ScreenMetricsScope(
      designSize: size,
      builder: (context, _) {
        AppTheme.resetMetrics();
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: AppTheme.darkTheme,
          home: Scaffold(body: ImmersivePlayerScreen(viewModel: vm)),
        );
      },
    ),
  );
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

void main() {
  testWidgets('关键布局：封面方形、标题/作者层级与各区块自上而下排布', (tester) async {
    final vm = _vm();
    await _pumpPlayer(tester, vm);

    expect(tester.takeException(), isNull);
    expect(find.text('感情生活'), findsOneWidget);
    expect(find.text('王菲'), findsOneWidget);
    expect(find.text('1:03'), findsOneWidget);
    expect(find.text('-4:14'), findsOneWidget);

    final cover = find.byKey(const ValueKey('immersive-cover'));
    expect(cover, findsOneWidget);
    final coverSize = tester.getSize(cover);
    expect(coverSize.width, closeTo(coverSize.height, 0.01));
    final coverBox = tester.widget<Container>(cover);
    final decoration = coverBox.decoration! as BoxDecoration;
    expect(decoration.borderRadius, AppTheme.metrics.radiusCard);

    final coverRect = tester.getRect(cover);
    final titleRect = tester.getRect(find.byKey(const ValueKey('immersive-title')));
    final progressRect = tester.getRect(find.byKey(const ValueKey('immersive-progress')));
    final controlsRect = tester.getRect(find.byKey(const ValueKey('music_player_toggle')));
    final volumeRect = tester.getRect(find.byKey(const ValueKey('immersive-volume')));
    final actionsRect = tester.getRect(find.byKey(const ValueKey('immersive-queue')));

    expect(titleRect.top, greaterThan(coverRect.bottom));
    expect(progressRect.top, greaterThan(titleRect.bottom));
    expect(controlsRect.top, greaterThan(progressRect.bottom));
    expect(volumeRect.top, greaterThan(controlsRect.bottom));
    expect(actionsRect.top, greaterThan(volumeRect.bottom));
    expect(find.byKey(const ValueKey('immersive-more')), findsOneWidget);
    expect(find.byKey(const ValueKey('immersive-grabber')), findsOneWidget);
  });

  testWidgets('播放/暂停、上一首、下一首绑定现有控制器回调', (tester) async {
    final vm = _vm();
    await _pumpPlayer(tester, vm);

    await tester.tap(find.byKey(const ValueKey('music_player_toggle')));
    await tester.pump();
    expect(vm.togglePlayPauseCalls, 1);
    expect(vm.isPlaying.value, isTrue);

    await tester.tap(find.byKey(const ValueKey('music_player_toggle')));
    await tester.pump();
    expect(vm.togglePlayPauseCalls, 2);
    expect(vm.isPlaying.value, isFalse);

    await tester.tap(find.byKey(const ValueKey('music_player_prev')));
    await tester.pump();
    expect(vm.playPreviousCalls, 1);

    await tester.tap(find.byKey(const ValueKey('music_player_next')));
    await tester.pump();
    expect(vm.playNextCalls, 1);
  });

  testWidgets('进度拖动和音量拖动调用现有 seekTo / setVolume', (tester) async {
    final vm = _vm();
    await _pumpPlayer(tester, vm);

    final progress = find.byKey(const ValueKey('immersive-progress'));
    final progressRect = tester.getRect(progress);
    await tester.tapAt(Offset(progressRect.left + progressRect.width * 0.5, progressRect.center.dy));
    await tester.pump();
    expect(vm.seekCalls, isNotEmpty);
    expect(vm.seekCalls.last, greaterThan((vm.durationMs.value * 0.4).toInt()));
    expect(vm.seekCalls.last, lessThan((vm.durationMs.value * 0.6).toInt()));

    final volume = find.byKey(const ValueKey('immersive-volume'));
    final volumeRect = tester.getRect(volume);
    await tester.tapAt(Offset(volumeRect.left + volumeRect.width * 0.25, volumeRect.center.dy));
    await tester.pump();
    expect(vm.volumeCalls, isNotEmpty);
    expect(vm.volumeCalls.last, inInclusiveRange(15, 35));
  });

  testWidgets('歌词入口与播放队列入口保持可用', (tester) async {
    final vm = _vm();
    await _pumpPlayer(tester, vm);

    await tester.tap(find.byKey(const ValueKey('immersive-lyrics')));
    await tester.pump();
    expect(vm.lyricsToggles, 1);
    expect(vm.showLyricsPanel.value, isTrue);

    await tester.tap(find.byKey(const ValueKey('immersive-queue')));
    await tester.pumpAndSettle();
    expect(find.text('播放队列'), findsOneWidget);
    expect(find.text('但愿人长久'), findsOneWidget);
    await tester.tap(find.text('但愿人长久'));
    await tester.pumpAndSettle();
    expect(vm.playItemCalls, [1]);
  });

  testWidgets('窄窗 320x520 不溢出，宽屏居中限宽', (tester) async {
    final vm = _vm();
    await _pumpPlayer(tester, vm, size: const Size(320, 520));

    expect(tester.takeException(), isNull);
    expect(find.byKey(const ValueKey('music_player_toggle')), findsOneWidget);
    expect(find.byKey(const ValueKey('immersive-queue')), findsOneWidget);
    final coverSize = tester.getSize(find.byKey(const ValueKey('immersive-cover')));
    expect(coverSize.width, lessThanOrEqualTo(320));

    await _pumpPlayer(tester, vm, size: const Size(1280, 800));
    expect(tester.takeException(), isNull);
    final wideCover = tester.getSize(find.byKey(const ValueKey('immersive-cover')));
    expect(wideCover.width, lessThan(1280 * 0.5));
  });
}
