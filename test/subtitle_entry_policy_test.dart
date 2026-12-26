import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/asr/subtitle_entry_policy.dart';

void main() {
  test('仅音视频条目可展示字幕入口', () {
    expect(
      supportsSubtitleEntry(isAudioOrVideo: false, isRemote: false),
      isFalse,
    );
    expect(
      supportsSubtitleEntry(isAudioOrVideo: true, isRemote: false),
      isTrue,
    );
  });

  test('远程条目需映射到节点才展示字幕入口', () {
    expect(
      supportsSubtitleEntry(isAudioOrVideo: true, isRemote: true),
      isFalse,
    );
    expect(
      supportsSubtitleEntry(isAudioOrVideo: true, isRemote: true, nodeId: ''),
      isFalse,
    );
    expect(
      supportsSubtitleEntry(isAudioOrVideo: true, isRemote: true, nodeId: 'm2'),
      isTrue,
    );
  });
}
