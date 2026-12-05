import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_ui.dart';

void main() {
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

    test('本地文件保留整段预读且不设置网络超时', () {
      final policy = videoPreloadPolicy(isRemote: false);
      expect(policy.forwardBytes, 2 * 1024 * 1024 * 1024);
      expect(policy.backBytes, 512 * 1024 * 1024);
      expect(policy.cacheSecs, isNull);
      expect(policy.readaheadSecs, isNull);
      expect(policy.networkTimeoutSecs, isNull);
    });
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
