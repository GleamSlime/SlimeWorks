import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_layout_service.dart';
import 'package:slime_works/pages/dashboard/dashboard_widget_catalog.dart';
import 'package:slime_works/pages/dashboard_screen.dart';

import 'helpers/page_golden.dart';

class _FakeFilePicker extends FilePicker {
  List<PlatformFile> files = <PlatformFile>[];
  String? savePath;
  Uint8List? savedBytes;

  @override
  Future<FilePickerResult?> pickFiles({
    String? dialogTitle,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Function(FilePickerStatus)? onFileLoading,
    bool allowCompression = true,
    int compressionQuality = 0,
    bool allowMultiple = false,
    bool withData = false,
    bool withReadStream = false,
    bool lockParentWindow = false,
    bool readSequential = false,
  }) async {
    return FilePickerResult(files);
  }

  @override
  Future<String?> saveFile({
    String? dialogTitle,
    String? fileName,
    String? initialDirectory,
    FileType type = FileType.any,
    List<String>? allowedExtensions,
    Uint8List? bytes,
    bool lockParentWindow = false,
  }) async {
    savedBytes = bytes;
    return savePath;
  }
}

Map<String, dynamic> _importDocument() {
  return <String, dynamic>{
    'schemaVersion': 2,
    'revision': 7,
    'updatedAt': '2026-12-18T10:00:00Z',
    'sections': [
      {
        'id': 'section_imported',
        'title': '导入分区',
        'items': [
          {
            'widgetId': DashboardWidgets.memory,
            'size': 'wide',
            'config': <String, dynamic>{},
          },
        ],
      },
    ],
  };
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeFilePicker picker;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Get.reset();
    if (getIt.isRegistered<DashboardLayoutService>()) {
      getIt.unregister<DashboardLayoutService>();
    }
    registerPageServices();
    final nodes = getIt<NodeSettingsService>();
    nodes.activeNodeId.value = '';
    nodes.remoteNodes.clear();
    Get.put(
      SidebarController()..selectedRoute.value = const DashboardRoute().location,
    );
    picker = _FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(() async {
    Get.reset();
  });

  testWidgets('通过顶部菜单导入布局文件并更新当前布局', (tester) async {
    final text = jsonEncode(_importDocument());
    final bytes = Uint8List.fromList(utf8.encode(text));
    picker.files = [
      PlatformFile(name: 'layout.json', size: bytes.length, bytes: bytes),
    ];

    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 8);

    await tester.tap(find.byKey(const ValueKey('dashboard-layout-menu')));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    expect(find.text('导出布局'), findsOneWidget);
    expect(find.text('导入布局'), findsOneWidget);

    await tester.tap(find.text('导入布局'));
    for (var index = 0; index < 20; index++) {
      await tester.pump(const Duration(milliseconds: 80));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      if (getIt<DashboardLayoutService>().sections.any(
        (section) => section.title == '导入分区',
      )) {
        break;
      }
    }

    final service = getIt<DashboardLayoutService>();
    expect(service.sections.single.title, '导入分区');
    expect(service.widgetIds, [DashboardWidgets.memory]);
    expect(find.text('导入分区'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });

  testWidgets('通过顶部菜单导出当前布局为 JSON 文件', (tester) async {
    final tempDir = Directory.systemTemp.createTempSync('dashboard_export');
    addTearDown(() => tempDir.deleteSync(recursive: true));
    picker.savePath = '${tempDir.path}/layout.json';

    await pumpAppPage(
      tester,
      const DashboardScreen(),
      size: const Size(1280, 1000),
      withTopBar: true,
    );
    await advance(tester, steps: 8);

    await tester.tap(find.byKey(const ValueKey('dashboard-layout-menu')));
    await tester.pumpAndSettle(const Duration(milliseconds: 300));
    await tester.tap(find.text('导出布局'));
    for (var index = 0; index < 20; index++) {
      await tester.pump(const Duration(milliseconds: 80));
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      final candidate = File(picker.savePath!);
      if (candidate.existsSync() && candidate.lengthSync() > 2) break;
    }

    final saved = File(picker.savePath!);
    expect(saved.existsSync(), isTrue);
    expect(saved.lengthSync(), greaterThan(2));
    final decoded = jsonDecode(saved.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['schemaVersion'], 2);
    expect(decoded['sections'], isA<List>());
    expect(picker.savedBytes, isNotNull);
    expect(tester.takeException(), isNull);

    await unmountPage(tester);
  });
}
