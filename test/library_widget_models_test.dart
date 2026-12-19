import 'dart:async';
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/widget/library_widget_snapshot.dart';
import 'package:slime_works/core/services/widget/widget_snapshot.dart';
import 'package:slime_works/core/services/widget/widget_snapshot_fetcher.dart';

Map<String, dynamic> _libraryEnvelope({
  String title = '星海旅人',
  String state = 'ok',
  int count = 1,
}) {
  Map<String, dynamic> book(String id) => <String, dynamic>{
    'id': id,
    'title': '$title-$id',
    'author': '作者甲',
    'format': 'txt',
    'progress': 0.42,
    'last_read_at': 1765432100,
    'added_at': 1765000000,
    'reading_seconds': 3600,
    'is_favorite': true,
  };
  final books = [if (count > 0) book('book-a'), if (count > 1) book('book-b')];
  return <String, dynamic>{
    'schema_version': 1,
    'kind': 'library',
    'generated_at': 1765432200,
    'state': state,
    'data': {
      'library': {
        'count': count,
        'favorites': books,
        'longest_reading': books,
        'recent_reading': books,
        'continue_reading': books,
        'recent_imports': books,
      },
    },
  };
}

class _FakeFetcher implements WidgetSnapshotFetcher {
  final List<Map<String, dynamic>> queue = [];
  final List<Object> errors = [];
  final List<({String kind, String nodeId, bool local})> calls = [];
  Completer<Map<String, dynamic>>? pending;

  @override
  Future<Map<String, dynamic>> fetch({
    required String kind,
    required String nodeId,
    required bool local,
    String did = '',
  }) async {
    calls.add((kind: kind, nodeId: nodeId, local: local));
    final pending = this.pending;
    if (pending != null) {
      this.pending = null;
      return pending.future;
    }
    if (errors.isNotEmpty) throw errors.removeAt(0);
    if (queue.isNotEmpty) return queue.removeAt(0);
    return _libraryEnvelope(state: 'no_data', count: 0);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('书库小组件快照模型', () {
    test('解析五类分类并保留基础字段', () {
      final snapshot = LibraryWidgetSnapshot.fromEnvelope(_libraryEnvelope());
      expect(snapshot.state, 'ok');
      expect(snapshot.count, 1);
      for (final category in LibraryWidgetCategory.values) {
        final books = snapshot.booksFor(category);
        expect(books, hasLength(1), reason: category.name);
        expect(books.single.title, '星海旅人-book-a');
        expect(books.single.progress, 0.42);
        expect(books.single.readingSeconds, 3600);
        expect(books.single.isFavorite, isTrue);
      }
    });

    test('拒绝不支持的 schema 与错误 kind', () {
      final badSchema = _libraryEnvelope()..['schema_version'] = 2;
      expect(
        () => LibraryWidgetSnapshot.fromEnvelope(badSchema),
        throwsFormatException,
      );
      final badKind = _libraryEnvelope()..['kind'] = 'power';
      expect(
        () => LibraryWidgetSnapshot.fromEnvelope(badKind),
        throwsFormatException,
      );
    });

    test('兼容平铺 data 与缺失字段的容错', () {
      final snapshot = LibraryWidgetSnapshot.fromEnvelope(<String, dynamic>{
        'schema_version': 1,
        'kind': 'library',
        'state': 'ok',
        'data': {
          'count': 1,
          'favorites': [
            {'id': 'a', 'title': '旧节点书', 'progress': '0.5'},
          ],
        },
      });
      final books = snapshot.booksFor(LibraryWidgetCategory.favorites);
      expect(books.single.title, '旧节点书');
      expect(books.single.progress, 0.5);
      expect(snapshot.booksFor(LibraryWidgetCategory.recent), isEmpty);
    });
  });

  group('书库小组件深链与隐私', () {
    test('五类深链映射到书库页并拒绝未知分区', () {
      for (final section in kLibraryWidgetDeepLinkSections) {
        expect(
          WidgetDeepLink.parse(
            Uri.parse('slimeworks://widget/library/$section'),
          )?.location,
          '/collection/library',
        );
      }
      expect(
        WidgetDeepLink.parse(Uri.parse('slimeworks://widget/library/unknown')),
        isNull,
      );
      expect(
        WidgetDeepLink.parse(
          Uri.parse('slimeworks://widget/library/favorites/extra'),
        ),
        isNull,
      );
    });

    test('隐私快照移除书库书名与数量', () {
      final hidden = buildPrivateWidgetSnapshot(_libraryEnvelope());
      final encoded = jsonEncode(hidden);
      expect(hidden['privacy_hidden'], isTrue);
      expect(encoded, isNot(contains('星海旅人')));
      expect(encoded, isNot(contains('作者甲')));
      expect((hidden['data'] as Map).containsKey('library'), isFalse);
    });

    test('Bundle 编码支持携带 library 快照', () {
      final bundle = encodeWidgetSnapshotBundle(
        power: null,
        mijia: null,
        library: _libraryEnvelope(),
      );
      expect(bundle, contains('"library"'));
      expect(bundle, contains('星海旅人'));
    });
  });

  group('LibraryWidgetService', () {
    late NodeSettingsService nodes;
    late _FakeFetcher fetcher;

    setUp(() {
      nodes = NodeSettingsService();
      fetcher = _FakeFetcher();
    });

    test('本机模式拉取 library 快照并暴露加载态', () async {
      final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
      addTearDown(service.dispose);
      fetcher.queue.add(_libraryEnvelope());
      final future = service.refresh();
      expect(service.loading.value, isTrue);
      await future;
      expect(service.loading.value, isFalse);
      expect(service.failed.value, isFalse);
      expect(service.snapshot.value?.count, 1);
      expect(fetcher.calls.single.kind, 'library');
      expect(fetcher.calls.single.local, isTrue);
    });

    test('远程节点跟随全局节点并丢弃切换前旧响应', () async {
      nodes.activeNodeId.value = 'node-a';
      final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
      addTearDown(service.dispose);
      final completer = Completer<Map<String, dynamic>>();
      fetcher.pending = completer;
      final oldRequest = service.refresh();
      await Future<void>.delayed(Duration.zero);
      expect(fetcher.calls.last.nodeId, 'node-a');
      expect(fetcher.calls.last.local, isFalse);

      // 切换节点后旧响应不得写回，新节点请求使用新 nodeId。
      fetcher.queue.add(_libraryEnvelope(title: '本机书'));
      nodes.activeNodeId.value = '';
      completer.complete(_libraryEnvelope(title: '旧节点书'));
      await oldRequest;
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(
        service.snapshot.value
            ?.booksFor(LibraryWidgetCategory.recent)
            .single
            .title,
        '本机书-book-a',
      );
      expect(fetcher.calls.last.local, isTrue);
    });

    test('刷新失败保留旧快照并标记可重试错误', () async {
      final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
      addTearDown(service.dispose);
      fetcher.queue.add(_libraryEnvelope());
      await service.refresh();
      fetcher.errors.add(const WidgetSnapshotFetchException.offline());
      await service.refresh();
      expect(service.failed.value, isTrue);
      expect(service.errorCode.value, 'offline');
      expect(service.snapshot.value?.count, 1);
    });

    test('失败后重试成功并清除错误码与加载态', () async {
      final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
      addTearDown(service.dispose);
      fetcher.errors.add(const WidgetSnapshotFetchException.offline());
      await service.refresh();
      expect(service.failed.value, isTrue);
      expect(service.errorCode.value, 'offline');
      expect(service.snapshot.value, isNull);

      fetcher.queue.add(_libraryEnvelope());
      await service.refresh(force: true);
      expect(service.failed.value, isFalse);
      expect(service.errorCode.value, isEmpty);
      expect(service.loading.value, isFalse);
      expect(service.snapshot.value?.count, 1);
    });

    test('空库快照正常标记为空数据而不是失败', () async {
      final service = LibraryWidgetService(nodes: nodes, fetcher: fetcher);
      addTearDown(service.dispose);
      fetcher.queue.add(_libraryEnvelope(state: 'no_data', count: 0));
      await service.refresh();
      expect(service.failed.value, isFalse);
      expect(service.snapshot.value?.isEmpty, isTrue);
      expect(service.snapshot.value?.count, 0);
    });

    test('阅读时长变化去抖刷新，销毁后计时器不再回写', () async {
      final seconds = <String, int>{}.obs;
      final service = LibraryWidgetService(
        nodes: nodes,
        fetcher: fetcher,
        readingSeconds: seconds,
        statsDebounce: const Duration(milliseconds: 10),
      );
      addTearDown(service.dispose);
      seconds['book-a'] = 60;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fetcher.calls.length, 1);
      service.dispose();
      seconds['book-a'] = 120;
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(fetcher.calls.length, 1);
    });
  });
}
