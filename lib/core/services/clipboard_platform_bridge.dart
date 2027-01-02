import 'dart:convert';

import 'package:flutter/services.dart';

/// 系统剪切板的一次变化快照（由原生平台返回，可能已标记为敏感或超限）。
class ClipboardPlatformChange {
  const ClipboardPlatformChange({
    required this.changeCount,
    this.kind,
    this.text,
    this.bytes,
    this.mime = '',
    this.concealed = false,
    this.tooLarge = false,
  });

  final int changeCount;
  final String? kind;
  final String? text;
  final Uint8List? bytes;
  final String mime;

  /// 密码管理器/标记为 concealed/transient 的内容：不得采集与上传。
  final bool concealed;

  /// 超过文本/图片大小上限：不采集、不读入内存。
  final bool tooLarge;

  bool get hasContent => !concealed && !tooLarge && kind != null;
}

/// 系统剪切板原生桥接抽象：桌面端由 macOS/Windows 宿主实现，测试可注入替身。
abstract class ClipboardPlatformBridge {
  /// 探测原生实现是否可用（旧包/未支持平台返回 false，不抛异常）。
  Future<bool> probe();

  /// 读取自 [sinceChangeCount] 以来的剪切板变化；未变化返回 changeCount 相同且 kind=null。
  Future<ClipboardPlatformChange> readChange(int sinceChangeCount);

  /// 写入系统剪切板文本，返回写入后的 changeCount（用于抑制回环）。
  Future<int?> writeText(String text);

  /// 写入系统剪切板图片，返回写入后的 changeCount。
  Future<int?> writeImage(Uint8List bytes, {String mime = 'image/png'});

  /// 写入富文本（HTML + 纯文本回退）；原生不支持时返回 false，由调用方降级为纯文本。
  Future<bool> writeRichText(String text, String html) async => false;
}

/// 默认 MethodChannel 实现：通道名 `slime_works/clipboard`。
class MethodChannelClipboardBridge implements ClipboardPlatformBridge {
  MethodChannelClipboardBridge({MethodChannel channel = _defaultChannel})
    : _channel = channel;

  static const MethodChannel _defaultChannel = MethodChannel(
    'slime_works/clipboard',
  );

  final MethodChannel _channel;

  @override
  Future<bool> probe() async {
    try {
      final result = await _channel.invokeMethod<bool>(
        'isClipboardBridgeAvailable',
      );
      return result ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<ClipboardPlatformChange> readChange(int sinceChangeCount) async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'readClipboardChange',
        <String, dynamic>{'sinceChangeCount': sinceChangeCount},
      );
      if (raw == null) {
        return ClipboardPlatformChange(changeCount: sinceChangeCount);
      }
      final kind = raw['kind'] as String?;
      final b64 = raw['bytesBase64'] as String?;
      final text = raw['text'] as String?;
      return ClipboardPlatformChange(
        changeCount: (raw['changeCount'] as num?)?.toInt() ?? sinceChangeCount,
        kind: kind,
        text: text,
        bytes: b64 == null || b64.isEmpty ? null : base64Decode(b64),
        mime: (raw['mime'] as String?) ?? '',
        concealed: raw['concealed'] == true,
        tooLarge: raw['tooLarge'] == true,
      );
    } on MissingPluginException {
      return ClipboardPlatformChange(changeCount: sinceChangeCount);
    }
  }

  @override
  Future<int?> writeText(String text) async {
    try {
      return await _channel.invokeMethod<int>(
        'writeClipboardText',
        <String, dynamic>{'text': text},
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<int?> writeImage(Uint8List bytes, {String mime = 'image/png'}) async {
    try {
      return await _channel.invokeMethod<int>(
        'writeClipboardImage',
        <String, dynamic>{'bytesBase64': base64Encode(bytes), 'mime': mime},
      );
    } on MissingPluginException {
      return null;
    }
  }

  @override
  Future<bool> writeRichText(String text, String html) async {
    try {
      final change = await _channel.invokeMethod<int>(
        'writeClipboardRichText',
        <String, dynamic>{'text': text, 'html': html},
      );
      return change != null;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }
}
