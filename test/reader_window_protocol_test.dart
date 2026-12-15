import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/core/services/reader_window_protocol.dart';

NovelMetadata _novel() => NovelMetadata(
  id: 'remote:node-1:raw-book',
  title: '窗口测试书',
  author: '作者',
  filePath: '/books/test.txt',
  format: NovelFormat.epub,
  fileSize: BigInt.from(1024),
  modifiedAt: 12,
  addedAt: 13,
  progress: 0.25,
  lastReadAt: 14,
  coverPath: '/books/cover.jpg',
  folderId: 'folder-1',
  customOrder: 3,
  isFavorite: true,
  tags: const ['小说'],
  notes: '备注',
);

void main() {
  test('本机阅读窗口参数可往返且保留书籍元数据', () {
    final payload = ReaderWindowPayload.local(_novel());
    final restored = ReaderWindowPayload.decode(payload.toJson());

    expect(restored.kind, ReaderWindowKind.localReader);
    expect(restored.nodeId, isNull);
    expect(restored.novel.id, _novel().id);
    expect(restored.novel.title, _novel().title);
    expect(restored.novel.format, NovelFormat.epub);
    expect(restored.novel.progress, 0.25);
    expect(restored.novel.coverPath, '/books/cover.jpg');
    expect(restored.novel.tags, ['小说']);
    expect(restored.novel.notes, '备注');
  });

  test('远程阅读窗口保留节点身份但不携带授权码', () {
    final payload = ReaderWindowPayload.remote(
      _novel(),
      nodeId: 'node-1',
      nodeName: '客厅 NAS',
    );
    final json = payload.toJson();
    final restored = ReaderWindowPayload.decode(json);

    expect(restored.kind, ReaderWindowKind.remoteReader);
    expect(restored.nodeId, 'node-1');
    expect(restored.nodeName, '客厅 NAS');
    expect(json.toString(), isNot(contains('authCode')));
    expect(json.toString(), isNot(contains('token')));
  });

  test('拒绝错误版本、非 Map 和缺失书籍字段', () {
    expect(
      () => ReaderWindowPayload.decode(const {'version': 99}),
      throwsFormatException,
    );
    expect(() => ReaderWindowPayload.decode('bad'), throwsFormatException);
    expect(
      () => ReaderWindowPayload.decode(const {
        'version': 1,
        'kind': 'local-reader',
      }),
      throwsFormatException,
    );
  });

  test('macOS 原生隐藏通道与 Dart 契约一致', () {
    final swift = File(
      'macos/Runner/MainFlutterWindow.swift',
    ).readAsStringSync();

    expect(swift, contains('"$kAppWindowVisibilityChannel"'));
    expect(swift, contains('"$kHideAllWindowsMethod"'));
    expect(swift, contains('NSApp.hide(nil)'));
  });

  test('窗口 ID 按节点和原始书籍稳定生成且不含路径', () {
    final local = ReaderWindowPayload.local(_novel());
    final remote = ReaderWindowPayload.remote(
      _novel(),
      nodeId: 'node-1',
      nodeName: 'NAS',
    );

    expect(local.windowId, 'local:remote:node-1:raw-book');
    expect(remote.windowId, 'remote:node-1:raw-book');
    expect(remote.windowId, isNot(contains('/books')));
    expect(
      ReaderWindowPayload.remote(
        _novel(),
        nodeId: 'node-1',
        nodeName: 'NAS',
      ).windowId,
      remote.windowId,
    );
  });
}
