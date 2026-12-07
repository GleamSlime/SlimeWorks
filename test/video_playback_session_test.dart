import 'package:better_player_platform_interface/better_player_platform_interface.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_session.dart';

void main() {
  group('videoEngineForPlatform', () {
    test('iOS 使用 AVPlayer 引擎，避免 mpv 双播放器 PiP', () {
      expect(
        videoEngineForPlatform(TargetPlatform.iOS),
        VideoEngineKind.avPlayer,
      );
    });

    test('Android/桌面暂保留 media_kit', () {
      for (final platform in [
        TargetPlatform.android,
        TargetPlatform.macOS,
        TargetPlatform.windows,
        TargetPlatform.linux,
      ]) {
        expect(videoEngineForPlatform(platform), VideoEngineKind.mediaKit);
      }
    });
  });

  group('avDataSourceForSource', () {
    test('HTTP 源走 network，鉴权 query 原样保留', () {
      final source = 'http://node.local/video?path=a.mkv&auth=secret';
      final dataSource = avDataSourceForSource(source);
      expect(dataSource.sourceType, DataSourceType.network);
      expect(dataSource.uri, source);
    });

    test('本地路径转 file URI', () {
      final dataSource = avDataSourceForSource('/tmp/视频.mp4');
      expect(dataSource.sourceType, DataSourceType.file);
      expect(dataSource.uri, startsWith('file:///tmp/'));
      expect(dataSource.uri, contains('%E8%A7%86%E9%A2%91'));
    });

    test('节点媒体 URL 从 path 参数补出容器扩展名', () {
      // /node/media 自身没有扩展名，AVFoundation 必须靠这个提示判断容器。
      final dataSource = avDataSourceForSource(
        'http://node.local:8080/node/media?path=%2Fdata%2Fvideo.mp4',
      );
      expect(dataSource.videoExtension, 'mp4');
    });

    test('本地文件与无扩展名源', () {
      expect(avVideoExtensionForSource('/tmp/a.MOV'), 'mov');
      expect(
        avVideoExtensionForSource('http://node/node/media?path=/a/b.m4v'),
        'm4v',
      );
      expect(
        avVideoExtensionForSource('http://node/node/media?path=/a/noext'),
        isNull,
      );
      expect(
        avVideoExtensionForSource('http://node/node/media?path=/a/b.c'),
        'c',
      );
      expect(
        avVideoExtensionForSource('http://node/node/media?path=/a/第1.2集'),
        isNull,
      );
    });
  });

  group('avPlaybackErrorText', () {
    test('保留底层错误详情并去掉媒体 URL 中的授权摘要', () {
      final error = PlatformException(
        code: 'VideoError',
        message: 'Failed to load video: unknown error',
        details:
            'Error Domain=NSURLErrorDomain Code=-1 '
            'NSURL=http://node/media?path=/a.mp4&sw_auth=secret-token',
      );
      final text = avPlaybackErrorText(error);
      expect(text, contains('NSURLErrorDomain Code=-1'));
      expect(text, contains('path=/a.mp4'));
      expect(text, isNot(contains('secret-token')));
    });

    test('普通异常保留原始文本', () {
      expect(
        avPlaybackErrorText(StateError('bad source')),
        contains('bad source'),
      );
    });
  });

  group('isSeekPositionSettled', () {
    test('丢弃 seek 前的旧位置，接受目标附近的真实进度', () {
      expect(isSeekPositionSettled(positionMs: 12000, targetMs: 60000), isFalse);
      expect(isSeekPositionSettled(positionMs: 59000, targetMs: 60000), isTrue);
      expect(isSeekPositionSettled(positionMs: 60800, targetMs: 60000), isTrue);
    });
  });

  test('media_kit 的 0-100 音量与 AVPlayer 的 0-1 正确互换', () {
    expect(avVolumeFromMediaKit(80), closeTo(0.8, 1e-9));
    expect(mediaKitVolumeFromAv(0.8), closeTo(80, 1e-9));
    expect(avVolumeFromMediaKit(150), 1.0);
    expect(avVolumeFromMediaKit(-1), 0.0);
  });

  test('播放器诊断日志脱敏节点与 CDN 凭据', () {
    final redacted = redactPlayerDiagnostics(
      'ao error https://user:password@node.local/media?path=/a.mp4'
      '&sw_auth=node-secret&X-Amz-Signature=aws-secret&token=token-secret',
    );
    expect(redacted, contains('sw_auth=<redacted>'));
    expect(redacted, contains('X-Amz-Signature=<redacted>'));
    expect(redacted, contains('token=<redacted>'));
    expect(redacted, isNot(contains('password')));
    expect(redacted, isNot(contains('node-secret')));
    expect(redacted, isNot(contains('aws-secret')));
    expect(redacted, isNot(contains('token-secret')));
  });

  group('AudioStallDetector', () {
    final start = DateTime(2026, 12, 7, 21, 30);

    AudioStallEvaluation sample(
      AudioStallDetector detector, {
      required int second,
      required double position,
      double? audioPts,
      bool playing = true,
      bool buffering = false,
      double volume = 70,
      String trackId = '1',
      bool muted = false,
    }) {
      return detector.sample(
        at: start.add(Duration(seconds: second)),
        playing: playing,
        buffering: buffering,
        volume: volume,
        audioTrackId: trackId,
        muted: muted,
        position: Duration(milliseconds: (position * 1000).round()),
        audioPts: audioPts,
      );
    }

    test('音频时钟随画面前进时不报警', () {
      final detector = AudioStallDetector();
      for (var i = 0; i < 10; i++) {
        final result = sample(
          detector,
          second: i * 2,
          position: 10 + i * 2,
          audioPts: 10 + i * 2,
        );
        expect(result.stalled, isFalse);
      }
    });

    test('曾正常出声后，画面前进而音频时钟停滞约 6 秒才报警', () {
      final detector = AudioStallDetector();
      expect(
        sample(detector, second: 0, position: 10, audioPts: 10).stalled,
        isFalse,
      );
      expect(
        sample(detector, second: 2, position: 12, audioPts: 12).stalled,
        isFalse,
      );
      expect(
        sample(detector, second: 4, position: 14, audioPts: 12).stalled,
        isFalse,
      );
      expect(
        sample(detector, second: 6, position: 16, audioPts: 12).stalled,
        isFalse,
      );
      final result = sample(detector, second: 10, position: 20, audioPts: 12);
      expect(result.stalled, isTrue);
      expect(result.stallDuration.inSeconds, 6);
      expect(result.positionAdvance, closeTo(6, 1e-9));
      expect(result.audioClockSeen, isTrue);
    });

    test('音频时钟在正常播放中突然变为不可用也能报警', () {
      final detector = AudioStallDetector();
      sample(detector, second: 0, position: 10, audioPts: 10);
      sample(detector, second: 2, position: 12, audioPts: 12);
      sample(detector, second: 4, position: 14);
      sample(detector, second: 6, position: 16);
      final result = sample(detector, second: 10, position: 20);
      expect(result.stalled, isTrue);
      expect(result.audioClockSeen, isTrue);
    });

    test('从未读到音频时钟时不推断为故障', () {
      final detector = AudioStallDetector();
      for (var i = 0; i < 8; i++) {
        final result = sample(
          detector,
          second: i * 2,
          position: i * 2,
          audioPts: null,
        );
        expect(result.stalled, isFalse);
        expect(result.audioClockSeen, isFalse);
      }
    });

    test('暂停、缓冲、静音和关闭音轨都不报警', () {
      final detector = AudioStallDetector();
      sample(detector, second: 0, position: 10, audioPts: 10);
      sample(detector, second: 2, position: 12, audioPts: 12);
      final cases = <AudioStallEvaluation>[
        sample(detector, second: 4, position: 12, audioPts: 12, playing: false),
        sample(detector, second: 6, position: 14, audioPts: 12, buffering: true),
        sample(detector, second: 8, position: 16, audioPts: 12, volume: 0),
        sample(detector, second: 10, position: 18, audioPts: 12, muted: true),
        sample(detector, second: 12, position: 20, audioPts: null, trackId: 'no'),
        sample(detector, second: 14, position: 22, audioPts: null, trackId: ''),
      ];
      for (final result in cases) {
        expect(result.stalled, isFalse);
      }
    });

    test('seek 造成的位置跳变会重置基线', () {
      final detector = AudioStallDetector();
      sample(detector, second: 0, position: 10, audioPts: 10);
      sample(detector, second: 2, position: 12, audioPts: 12);
      sample(detector, second: 4, position: 14, audioPts: 12);
      sample(detector, second: 6, position: 16, audioPts: 12);
      expect(
        sample(detector, second: 8, position: 120, audioPts: 120).stalled,
        isFalse,
      );
      expect(
        sample(detector, second: 10, position: 118, audioPts: 118).stalled,
        isFalse,
      );
    });

    test('切换音轨后重新建立音频时钟基线', () {
      final detector = AudioStallDetector();
      sample(detector, second: 0, position: 10, audioPts: 10, trackId: '1');
      sample(detector, second: 2, position: 12, audioPts: 12, trackId: '1');
      final switched = sample(
        detector,
        second: 4,
        position: 14,
        audioPts: 14,
        trackId: '2',
      );
      expect(switched.stalled, isFalse);
      expect(switched.audioClockSeen, isTrue);
      expect(
        sample(detector, second: 6, position: 16, audioPts: 16, trackId: '2')
            .stalled,
        isFalse,
      );
    });

    test('自动音轨策略不是关闭音频', () {
      final detector = AudioStallDetector();
      final first = sample(
        detector,
        second: 0,
        position: 10,
        audioPts: 10,
        trackId: 'auto',
      );
      expect(first.audioClockSeen, isTrue);
      expect(first.stalled, isFalse);
    });
  });
}
