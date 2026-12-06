import 'package:better_player_platform_interface/better_player_platform_interface.dart';
import 'package:flutter/foundation.dart';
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

  test('media_kit 的 0-100 音量与 AVPlayer 的 0-1 正确互换', () {
    expect(avVolumeFromMediaKit(80), closeTo(0.8, 1e-9));
    expect(mediaKitVolumeFromAv(0.8), closeTo(80, 1e-9));
    expect(avVolumeFromMediaKit(150), 1.0);
    expect(avVolumeFromMediaKit(-1), 0.0);
  });
}
