import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_session.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_ui.dart';

void main() {
  group('videoBackgroundPlaybackPolicy', () {
    test('iOS 关闭 media_kit 的退后台自动暂停，保留后台声音', () {
      final policy = videoBackgroundPlaybackPolicy(TargetPlatform.iOS);
      expect(policy.pauseUponEnteringBackground, isFalse);
      expect(policy.activateAudioSessionOnPlay, isTrue);
    });

    test('Android/桌面保持 media_kit 默认的退后台暂停', () {
      expect(
        videoBackgroundPlaybackPolicy(TargetPlatform.android)
            .pauseUponEnteringBackground,
        isTrue,
      );
      expect(
        videoBackgroundPlaybackPolicy(TargetPlatform.macOS)
            .pauseUponEnteringBackground,
        isTrue,
      );
    });
  });

  group('videoSliderValueMs', () {
    test('旧拖动目标在换源后收敛到新 duration，避免 Slider 越界', () {
      expect(
        videoSliderValueMs(scrubMs: 60000, positionMs: 0, durationMs: 1000),
        1000,
      );
      expect(
        videoSliderValueMs(positionMs: 5000, durationMs: 0),
        1,
      );
      expect(
        videoSliderValueMs(scrubMs: 20000, positionMs: 10000, durationMs: 60000),
        20000,
      );
    });
  });

  group('video desktop layout', () {
    testWidgets('分支隐藏与恢复时通知视频页', (tester) async {
      final visibility = <bool>[];
      Widget build(bool enabled) => MaterialApp(
        home: TickerMode(
          enabled: enabled,
          child: VideoRouteVisibility(
            onVisibilityChanged: visibility.add,
            child: const SizedBox(),
          ),
        ),
      );

      await tester.pumpWidget(build(true));
      visibility.clear();
      await tester.pumpWidget(build(false));
      expect(visibility, [false]);
      await tester.pumpWidget(build(true));
      expect(visibility, [false, true]);
    });

    test('速度等设置收起后，控制栏只保留一行高度', () {
      expect(videoControlBarHeightForWidth, 48);
    });

    testWidgets('窄屏与宽屏都保持单行，全屏始终是最后一个操作', (tester) async {
      Widget build(double width) {
        return WidgetsApp(
          color: const Color(0xFF000000),
          builder: (context, child) => Align(
            alignment: Alignment.bottomCenter,
            child: SizedBox(
              width: width,
              child: VideoControlBar(
                leading: const [
                  SizedBox(key: Key('play'), width: 48, height: 48),
                  SizedBox(key: Key('time'), width: 110, height: 20),
                ],
                trailing: const [
                  SizedBox(key: Key('more'), width: 48, height: 48),
                  SizedBox(key: Key('fullscreen'), width: 48, height: 48),
                ],
                actions: List.generate(
                  3,
                  (i) => SizedBox(key: Key('action-$i'), width: 48, height: 48),
                ),
              ),
            ),
          ),
        );
      }

      await tester.pumpWidget(build(320));
      expect(tester.takeException(), isNull);
      final timeFittedBox = find.ancestor(
        of: find.byKey(const Key('time')),
        matching: find.byType(FittedBox),
      ).first;
      expect(tester.getSize(timeFittedBox).width, greaterThan(0));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(build(360));
      expect(tester.takeException(), isNull);
      final playCenter = tester.getCenter(find.byKey(const Key('play')));
      final firstActionCenter = tester.getCenter(find.byKey(const Key('action-0')));
      final fullscreenLeft = tester.getTopLeft(find.byKey(const Key('fullscreen')));
      final moreRight = tester.getTopRight(find.byKey(const Key('more')));
      expect(firstActionCenter.dy, closeTo(playCenter.dy, 0.01));
      expect(tester.getSize(find.byKey(const Key('action-0'))).width, 48);
      expect(fullscreenLeft.dx, greaterThanOrEqualTo(moreRight.dx));

      await tester.pumpWidget(build(1200));
      final widePlayCenter = tester.getCenter(find.byKey(const Key('play')));
      final wideFirstActionCenter = tester.getCenter(find.byKey(const Key('action-0')));
      expect(wideFirstActionCenter.dy, closeTo(widePlayCenter.dy, 0.01));
    });

    testWidgets('更多菜单收纳速度、填充和窗口化，不包含全屏', (tester) async {
      var rate = 1.0;
      var fit = BoxFit.contain;
      var windowCalls = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.darkTheme,
          home: Scaffold(
            body: VideoPlaybackMoreMenu(
              rate: 1.0,
              readRate: () => rate,
              fit: fit,
              readFit: () => fit,
              showFit: true,
              windowLabel: '窗口化',
              onRateSelected: (value) => rate = value,
              onToggleFit: () => fit =
                  fit == BoxFit.cover ? BoxFit.contain : BoxFit.cover,
              onWindow: () => windowCalls++,
            ),
          ),
        ),
      );

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('播放速度'), findsOneWidget);
      expect(find.text('填充屏幕'), findsOneWidget);
      expect(find.text('窗口化'), findsOneWidget);
      expect(find.text('全屏'), findsNothing);

      await tester.tap(find.text('播放速度'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('1.5x'));
      await tester.pumpAndSettle();
      expect(rate, 1.5);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('1.5x'), findsOneWidget);
      await tester.tap(find.text('填充屏幕'));
      await tester.pumpAndSettle();
      expect(fit, BoxFit.cover);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      expect(find.text('适应屏幕'), findsOneWidget);
      await tester.tap(find.text('适应屏幕'));
      await tester.pumpAndSettle();
      expect(fit, BoxFit.contain);

      await tester.tap(find.byTooltip('更多'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('窗口化'));
      await tester.pumpAndSettle();
      expect(windowCalls, 1);
    });

    test('手动取消最大化后，下一次点击仍是进入而不是退出全屏', () {
      expect(
        shouldExitDesktopFullscreen(
          maximized: false,
          ownFullscreen: true,
          immersive: true,
        ),
        isFalse,
      );
      expect(
        shouldExitDesktopFullscreen(
          maximized: true,
          ownFullscreen: true,
          immersive: true,
        ),
        isTrue,
      );
      expect(
        shouldExitDesktopFullscreen(
          maximized: true,
          ownFullscreen: false,
          immersive: true,
        ),
        isTrue,
      );
      expect(
        shouldExitDesktopFullscreen(
          maximized: false,
          ownFullscreen: false,
          immersive: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepDesktopFullscreenOwnership(
          maximized: false,
          ownFullscreen: true,
        ),
        isFalse,
      );
      expect(
        shouldKeepDesktopFullscreenOwnership(
          maximized: true,
          ownFullscreen: true,
        ),
        isTrue,
      );
    });

    test('下载速率角标按未缩放的菜单按钮高度让位，覆盖 601px 窄桌面', () {
      // 601px 时 scaleW(4)/scaleW(8) 约为 1.4/2.9；IconButton 仍保留
      // Material 最小触摸高度，不能用缩放后的 56 作为整个顶栏高度。
      const titleBarTop = 1.4;
      const titleBarHeight = kMinInteractiveDimension;
      final top = videoStatsBadgeTopBelowTitleBar(
        viewPaddingTop: 0,
        titleBarTop: titleBarTop,
        titleBarHeight: titleBarHeight,
        gap: 2.9,
      );
      expect(top, greaterThan(titleBarTop + titleBarHeight));
      expect(top, closeTo(52.3, 0.01));
      expect(
        videoStatsBadgeTopBelowTitleBar(
          viewPaddingTop: 47,
          titleBarTop: titleBarTop,
          titleBarHeight: titleBarHeight,
          gap: 2.9,
        ),
        closeTo(99.3, 0.01),
      );
    });
  });

  group('isNowPlayingArtworkSource', () {
    test('远程封面与本地图片可读取', () {
      expect(isNowPlayingArtworkSource('http://node/node/cover?path=/a.mp4'), isTrue);
      expect(isNowPlayingArtworkSource('/tmp/folder.jpg'), isTrue);
      expect(isNowPlayingArtworkSource('file:///tmp/folder.PNG'), isTrue);
    });

    test('本地媒体文件不能当封面整段读取', () {
      expect(isNowPlayingArtworkSource('/tmp/video.mp4'), isFalse);
      expect(isNowPlayingArtworkSource('/tmp/audio.flac'), isFalse);
      expect(isNowPlayingArtworkSource(null), isFalse);
      expect(isNowPlayingArtworkSource(''), isFalse);
    });
  });

  group('parsePipStartResult', () {
    test('兼容旧原生层的 Bool 返回', () {
      expect(parsePipStartResult(true).started, isTrue);
      expect(parsePipStartResult(false).started, isFalse);
    });

    test('读取新原生层的 ok/message', () {
      final ok = parsePipStartResult({'ok': true, 'message': null});
      expect(ok.started, isTrue);
      final failed = parsePipStartResult({
        'ok': false,
        'message': '视频加载失败，无法进入画中画',
      });
      expect(failed.started, isFalse);
      expect(failed.message, contains('加载失败'));
    });

    test('空返回按失败处理且有可读原因', () {
      final outcome = parsePipStartResult(null);
      expect(outcome.started, isFalse);
      expect(outcome.message, isNotNull);
    });
  });

  group('shouldFallbackFromAvPlayback', () {
    test('仅尚未出画/播放的 AVPlayer 允许自动回退一次', () {
      expect(
        shouldFallbackFromAvPlayback(
          engine: VideoEngineKind.avPlayer,
          alreadyUsed: false,
          hasFirstFrame: false,
          isPlaying: false,
        ),
        isTrue,
      );
      expect(
        shouldFallbackFromAvPlayback(
          engine: VideoEngineKind.avPlayer,
          alreadyUsed: true,
          hasFirstFrame: false,
          isPlaying: false,
        ),
        isFalse,
      );
    });

    test('media_kit 不回退，已正常出画/播放的抖动也不重建播放器', () {
      expect(
        shouldFallbackFromAvPlayback(
          engine: VideoEngineKind.mediaKit,
          alreadyUsed: false,
          hasFirstFrame: false,
          isPlaying: false,
        ),
        isFalse,
      );
      for (final values in [(true, false), (false, true), (true, true)]) {
        expect(
          shouldFallbackFromAvPlayback(
            engine: VideoEngineKind.avPlayer,
            alreadyUsed: false,
            hasFirstFrame: values.$1,
            isPlaying: values.$2,
          ),
          isFalse,
        );
      }
    });
  });

  group('resolveVideoCenterStatus', () {
    test('首帧未到且 buffering 初值为 false 时仍显示加载，不显示播放键', () {
      expect(
        resolveVideoCenterStatus(
          hasFirstFrame: false,
          isPlaying: false,
          isBuffering: false,
          hasError: false,
        ),
        VideoCenterStatus.loading,
      );
    });

    test('首帧已到但正在缓冲时继续显示加载', () {
      expect(
        resolveVideoCenterStatus(
          hasFirstFrame: true,
          isPlaying: false,
          isBuffering: true,
          hasError: false,
        ),
        VideoCenterStatus.loading,
      );
    });

    test('系统打断导致暂停且不在缓冲时显示继续播放入口', () {
      expect(
        resolveVideoCenterStatus(
          hasFirstFrame: true,
          isPlaying: false,
          isBuffering: false,
          hasError: false,
        ),
        VideoCenterStatus.paused,
      );
    });

    test('播放中隐藏中央按钮，错误优先于加载状态', () {
      expect(
        resolveVideoCenterStatus(
          hasFirstFrame: true,
          isPlaying: true,
          isBuffering: false,
          hasError: false,
        ),
        VideoCenterStatus.hidden,
      );
      expect(
        resolveVideoCenterStatus(
          hasFirstFrame: false,
          isPlaying: false,
          isBuffering: true,
          hasError: true,
        ),
        VideoCenterStatus.error,
      );
    });
  });

  group('videoPreloadPolicy', () {
    test('远程 HTTP 源限制预读并启用网络超时，避免无限占用节点连接', () {
      final policy = videoPreloadPolicy(isRemote: true);
      expect(policy.forwardBytes, 256 * 1024 * 1024);
      expect(policy.backBytes, 64 * 1024 * 1024);
      expect(policy.cacheSecs, 60);
      expect(policy.readaheadSecs, 60);
      expect(policy.networkTimeoutSecs, 15);
    });

    test('桌面本地文件保留整段预读且不设置网络超时', () {
      final policy = videoPreloadPolicy(isRemote: false);
      expect(policy.forwardBytes, 2 * 1024 * 1024 * 1024);
      expect(policy.backBytes, 512 * 1024 * 1024);
      expect(policy.cacheSecs, isNull);
      expect(policy.readaheadSecs, isNull);
      expect(policy.networkTimeoutSecs, isNull);
    });

    test('移动端本地文件也必须有界缓存，不能按桌面策略吞掉数 GB 内存', () {
      final policy = videoPreloadPolicy(isRemote: false, isMobile: true);
      // 一小时以上的连续播放不能让 demuxer 缓存持续增长到 GB 级。
      expect(policy.forwardBytes, lessThanOrEqualTo(256 * 1024 * 1024));
      expect(policy.backBytes, lessThanOrEqualTo(64 * 1024 * 1024));
      expect(policy.cacheSecs, isNotNull);
      expect(policy.readaheadSecs, isNotNull);
      expect(policy.networkTimeoutSecs, isNull);
    });

    test('移动端远程源沿用有界缓存并保留网络超时', () {
      final policy = videoPreloadPolicy(isRemote: true, isMobile: true);
      expect(policy.forwardBytes, lessThanOrEqualTo(256 * 1024 * 1024));
      expect(policy.backBytes, lessThanOrEqualTo(64 * 1024 * 1024));
      expect(policy.cacheSecs, 60);
      expect(policy.readaheadSecs, 60);
      expect(policy.networkTimeoutSecs, 15);
    });
  });

  test('锁屏封面只在首次就绪、发送成功或换源后携带，失败允许重试', () {
    final tracker = NowPlayingArtworkTracker();
    final first = Uint8List.fromList([1, 2, 3]);
    final second = Uint8List.fromList([4, 5, 6]);

    expect(tracker.artworkForUpdate(null), isNull);
    expect(tracker.artworkForUpdate(first), same(first));
    // 通道尚未确认发送成功时，下一次 tick 仍需重试。
    expect(tracker.artworkForUpdate(first), same(first));
    tracker.markArtworkSent(first);
    expect(tracker.artworkForUpdate(first), isNull);

    // 换源/切换到另一个视频后允许发送新封面
    expect(tracker.artworkForUpdate(second), same(second));
    tracker.markArtworkSent(second);
    expect(tracker.artworkForUpdate(second), isNull);

    // 重建播放器后原生 NowPlaying 信息可能已被清空，允许重发
    tracker.reset();
    expect(tracker.artworkForUpdate(first), same(first));
  });

  test('异步任务闸门：上一次未结束时跳过本次，结束后恢复执行', () async {
    final gate = AsyncTaskGate();
    final firstDone = Completer<void>();
    var runs = 0;

    final first = gate.run(() async {
      runs++;
      await firstDone.future;
    });
    await Future<void>.delayed(Duration.zero);
    await gate.run(() async => runs++);
    expect(runs, 1);

    firstDone.complete();
    await first;
    await gate.run(() async => runs++);
    expect(runs, 2);
  });

  test('常亮控制器合并重复状态，并在暂停/退出时恢复', () async {
    const channel = MethodChannel('test/keep_screen_on');
    final calls = <MethodCall>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() {
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, null);
    });

    final controller = VideoKeepScreenOnController(channel: channel);
    await controller.setEnabled(true);
    await controller.setEnabled(true);
    await controller.setEnabled(false);

    expect(calls.map((c) => c.method).toList(), ['setKeepScreenOn', 'setKeepScreenOn']);
    expect(calls[0].arguments, {'enabled': true});
    expect(calls[1].arguments, {'enabled': false});
  });

  test('横屏全屏波形高度收紧，竖屏保持 28', () {
    expect(videoWaveformBarHeight(isFullscreen: false), 28);
    expect(videoWaveformBarHeight(isFullscreen: true), lessThan(28));
    expect(videoWaveformBarHeight(isFullscreen: true), 20);
  });

  testWidgets('只听模式保留同一个控制子树，黑色画面层不拦截触摸', (tester) async {
    final controlsKey = GlobalKey();
    final controls = SizedBox(key: controlsKey, child: const Text('controls'));

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: buildVideoControls(controls: controls, audioOnly: true),
      ),
    );

    expect(find.byKey(controlsKey), findsOneWidget);
    expect(find.text('controls'), findsOneWidget);
    expect(find.byType(ColoredBox), findsOneWidget);
    expect(
      tester.widget<IgnorePointer>(
        find.ancestor(of: find.byType(ColoredBox), matching: find.byType(IgnorePointer)),
      ).ignoring,
      isTrue,
    );

    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: buildVideoControls(controls: controls, audioOnly: false),
      ),
    );
    expect(find.byKey(controlsKey), findsOneWidget);
    expect(find.byType(ColoredBox), findsNothing);
  });
}
