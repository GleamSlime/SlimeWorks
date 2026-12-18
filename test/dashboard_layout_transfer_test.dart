import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_document.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_transfer.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';

import 'dashboard_layout_sync_test.dart' show FakeDashboardLayoutRemote, layoutDocument;

Map<String, dynamic> _validDocumentJson({
  List<Map<String, dynamic>>? sections,
}) {
  return <String, dynamic>{
    'schemaVersion': 2,
    'revision': 9,
    'updatedAt': '2026-12-18T10:00:00Z',
    'sections': sections ??
        [
          {
            'id': 'section_metric',
            'title': '系统状态',
            'items': [
              {
                'widgetId': DashboardWidgets.cpu,
                'size': 'wide',
                'config': {'threshold': 80},
              },
            ],
          },
        ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('概览布局导入导出格式', () {
    test('导出的 JSON 可原样解析回来', () {
      final document = DashboardLayoutDocument(
        revision: 3,
        updatedAt: '2026-12-18T12:00:00Z',
        sections: [
          DashboardSection(
            id: 'section_main',
            title: '主要',
            items: [
              DashboardWidgetItem(
                widgetId: DashboardWidgets.weather,
                size: DashboardWidgetSize.wide,
                config: const {'city': '杭州', 'lat': 30.25, 'lon': 120.17},
              ),
            ],
          ),
        ],
      );
      final text = encodeDashboardLayoutTransfer(document);
      final decoded = decodeDashboardLayoutTransfer(text);
      expect(decoded.sections, document.sections);
      expect(decoded.revision, 3);
      expect(decoded.updatedAt, '2026-12-18T12:00:00Z');
    });

    test('支持带 UTF-8 BOM 的 JSON 文件', () {
      final text = '\uFEFF${jsonEncode(_validDocumentJson())}';
      final decoded = decodeDashboardLayoutTransfer(text);
      expect(decoded.widgetCount, 1);
      expect(decoded.sections.single.items.single.config['threshold'], 80);
    });

    test('拒绝非法 JSON、版本不支持或未知组件', () {
      expect(
        () => decodeDashboardLayoutTransfer('not-json'),
        throwsA(isA<FormatException>()),
      );
      final unsupported = _validDocumentJson()..['schemaVersion'] = 3;
      expect(
        () => decodeDashboardLayoutTransfer(jsonEncode(unsupported)),
        throwsFormatException,
      );
      final unknown = _validDocumentJson(
        sections: [
          {
            'id': 's1',
            'title': '主要',
            'items': [
              {
                'widgetId': 'unknown_widget',
                'size': 'default',
                'config': <String, dynamic>{},
              },
            ],
          },
        ],
      );
      expect(
        () => decodeDashboardLayoutTransfer(jsonEncode(unknown)),
        throwsFormatException,
      );
    });

    test('拒绝跨分区重复组件与超长 id/配置', () {
      final duplicate = _validDocumentJson(
        sections: [
          {
            'id': 's1',
            'title': '一',
            'items': [
              {
                'widgetId': DashboardWidgets.cpu,
                'size': 'default',
                'config': <String, dynamic>{},
              },
            ],
          },
          {
            'id': 's2',
            'title': '二',
            'items': [
              {
                'widgetId': DashboardWidgets.cpu,
                'size': 'default',
                'config': <String, dynamic>{},
              },
            ],
          },
        ],
      );
      expect(
        () => decodeDashboardLayoutTransfer(jsonEncode(duplicate)),
        throwsFormatException,
      );

      final longSectionId = _validDocumentJson(
        sections: [
          {
            'id': 's' * (dashboardLayoutMaxSectionIdChars + 1),
            'title': '一',
            'items': <Map<String, dynamic>>[],
          },
        ],
      );
      expect(
        () => decodeDashboardLayoutTransfer(jsonEncode(longSectionId)),
        throwsFormatException,
      );

      final bigConfig = _validDocumentJson(
        sections: [
          {
            'id': 's1',
            'title': '一',
            'items': [
              {
                'widgetId': DashboardWidgets.cpu,
                'size': 'default',
                'config': {'blob': 'x' * (dashboardLayoutMaxConfigBytes + 1)},
              },
            ],
          },
        ],
      );
      expect(
        () => decodeDashboardLayoutTransfer(jsonEncode(bigConfig)),
        throwsFormatException,
      );
    });
  });

  group('布局导入写入当前节点', () {
    late SharedPreferences prefs;
    late FakeDashboardLayoutRemote remote;
    late String activeNodeId;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      prefs = await SharedPreferences.getInstance();
      remote = FakeDashboardLayoutRemote();
      activeNodeId = '';
    });

    DashboardLayoutService createService() {
      return DashboardLayoutService(
        remote: remote,
        activeNodeIdReader: () => activeNodeId,
        prefs: prefs,
      );
    }

    DashboardLayoutDocument importedDoc() {
      return DashboardLayoutDocument(
        revision: 99,
        updatedAt: '2099-01-01T00:00:00Z',
        sections: [
          DashboardSection(
            id: 'section_imported',
            title: '导入分区',
            items: [
              DashboardWidgetItem(widgetId: DashboardWidgets.memory),
            ],
          ),
        ],
      );
    }

    test('本机导入保留当前 revision/updatedAt 并持久化', () async {
      final service = createService();
      await service.ensureInitialized();
      final source = service.mutationContext!;

      final applied = await service.importDocument(importedDoc(), source: source);
      expect(applied, isTrue);
      expect(service.document!.sections.single.title, '导入分区');
      expect(service.document!.revision, 0);
      expect(service.document!.updatedAt, isNull);
      expect(service.widgetIds, [DashboardWidgets.memory]);
      final stored =
          jsonDecode(prefs.getString(DashboardLayoutService.layoutV2Key)!)
              as Map<String, dynamic>;
      expect((stored['sections'] as List).single['title'], '导入分区');
    });

    test('远程导入只写当前节点，不写本机布局', () async {
      const nodeId = 'node-a';
      activeNodeId = nodeId;
      remote.documents[nodeId] = layoutDocument(
        [DashboardWidgets.cpu],
        revision: 4,
      );
      final service = createService();
      await service.ensureInitialized();
      final source = service.mutationContext!;

      final applied = await service.importDocument(importedDoc(), source: source);
      expect(applied, isTrue);
      expect(remote.savedNodeIds, [nodeId]);
      final saved = remote.savedDocuments.single;
      expect(saved.revision, 4, reason: '保留当前节点 revision');
      expect(saved.updatedAt, isNull);
      expect(saved.sections.single.title, '导入分区');
      expect(prefs.getString(DashboardLayoutService.layoutV2Key), isNull);
    });

    test('本机切换到远程后旧来源导入被拒绝，不污染远程节点', () async {
      const nodeId = 'node-a';
      remote.documents[nodeId] = layoutDocument(
        [DashboardWidgets.cpu],
        revision: 2,
      );
      final service = createService();
      await service.ensureInitialized();
      final localSource = service.mutationContext!;

      activeNodeId = nodeId;
      await service.refreshFromRemote();
      expect(service.sections.single.items.single.widgetId, DashboardWidgets.cpu);

      final applied = await service.importDocument(
        importedDoc(),
        source: localSource,
      );
      expect(applied, isFalse);
      expect(remote.savedNodeIds, isEmpty);
      expect(service.document!.sections.single.title, '主要');
    });

    test('远程切换到本机后旧远程来源导入被拒绝，不覆盖本机布局', () async {
      const nodeId = 'node-a';
      activeNodeId = nodeId;
      remote.documents[nodeId] = layoutDocument(
        [DashboardWidgets.cpu],
        revision: 2,
      );
      final service = createService();
      await service.ensureInitialized();
      final remoteSource = service.mutationContext!;

      activeNodeId = '';
      await service.refreshFromRemote();
      final before = service.document!;
      final storedBefore = prefs.getString(DashboardLayoutService.layoutV2Key);

      final applied = await service.importDocument(
        importedDoc(),
        source: remoteSource,
      );
      expect(applied, isFalse);
      expect(prefs.getString(DashboardLayoutService.layoutV2Key), storedBefore);
      expect(service.document!.sections, before.sections);
      expect(
        service.document!.sections.every((section) => section.title != '导入分区'),
        isTrue,
      );
    });
  });
}
