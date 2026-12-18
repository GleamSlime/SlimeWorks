import 'package:file_picker/file_picker.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/ncm_decrypt_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/ncm_decrypt/components/ncm_folder_picker_dialog.dart';

class _FakeFilePicker extends FilePicker {
  final List<String?> directoryResults = <String?>[];
  PlatformFile? fileToPick;

  @override
  Future<String?> getDirectoryPath({
    String? dialogTitle,
    bool lockParentWindow = false,
    String? initialDirectory,
  }) async {
    return directoryResults.isEmpty ? null : directoryResults.removeAt(0);
  }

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
    final file = fileToPick;
    if (file == null) return null;
    return FilePickerResult([file]);
  }
}

class _FakeNcmService extends NcmDecryptService {
  final List<Map<String, Object?>> starts = <Map<String, Object?>>[];
  List<NcmFileInfo> files = const [];

  @override
  Future<List<NcmFileInfo>> scanFiles(String dirPath) async => files;

  @override
  Future<void> startDecrypt({
    required String sourceDir,
    required bool deleteAfterDecrypt,
    String? outputDir,
    List<String>? files,
  }) async {
    starts.add({
      'sourceDir': sourceDir,
      'deleteAfterDecrypt': deleteAfterDecrypt,
      'outputDir': outputDir,
      'files': files,
    });
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeFilePicker picker;
  late _FakeNcmService service;

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    Get.reset();
    if (getIt.isRegistered<NcmDecryptService>()) {
      getIt.unregister<NcmDecryptService>();
    }
    service = _FakeNcmService()
      ..files = const [
        NcmFileInfo(path: '/music/a.ncm', fileName: 'a.ncm', fileSize: 1024),
      ];
    getIt.registerSingleton<NcmDecryptService>(service);
    picker = _FakeFilePicker();
    FilePicker.platform = picker;
  });

  tearDown(Get.reset);

  Future<void> openDialog(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.lightTheme,
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              key: const ValueKey('open-dialog'),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => const NcmFolderPickerDialog(),
              ),
              child: const Text('打开'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('open-dialog')));
    await tester.pumpAndSettle();
  }

  testWidgets('选择自定义输出目录后传给解密服务', (tester) async {
    picker.directoryResults.addAll(['/music/source', '/music/output']);
    await openDialog(tester);

    await tester.tap(find.byKey(const ValueKey('ncm-source-pick')));
    await tester.pumpAndSettle();
    expect(find.text('a.ncm'), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ncm-output-pick')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ncm-output-path'))).data,
      '/music/output',
    );
    expect(find.byKey(const ValueKey('ncm-output-clear')), findsOneWidget);

    await tester.tap(find.text('开始解密'));
    await tester.pumpAndSettle();
    expect(service.starts.length, 1);
    expect(service.starts.single['sourceDir'], '/music/source');
    expect(service.starts.single['deleteAfterDecrypt'], isFalse);
    expect(service.starts.single['outputDir'], '/music/output');
    expect(tester.takeException(), isNull);
  });

  testWidgets('输出目录与源目录相同时按同目录输出并支持恢复默认', (tester) async {
    picker.directoryResults.addAll(['/music/source/', '/music/source']);
    await openDialog(tester);

    await tester.tap(find.byKey(const ValueKey('ncm-source-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ncm-output-pick')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ncm-output-path'))).data,
      '与源文件夹相同',
    );
    expect(find.byKey(const ValueKey('ncm-output-clear')), findsNothing);

    await tester.tap(find.text('开始解密'));
    await tester.pumpAndSettle();
    expect(service.starts.single['outputDir'], isNull);

    // 再次打开并选择不同输出目录后，可用「恢复默认」清空
    picker.directoryResults.addAll(['/music/source', '/music/output']);
    service.starts.clear();
    await openDialog(tester);
    await tester.tap(find.byKey(const ValueKey('ncm-source-pick')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ncm-output-pick')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('ncm-output-clear')), findsOneWidget);

    await tester.tap(find.byKey(const ValueKey('ncm-output-clear')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ncm-output-path'))).data,
      '与源文件夹相同',
    );
    await tester.tap(find.text('开始解密'));
    await tester.pumpAndSettle();
    expect(service.starts.single['outputDir'], isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('选择单个 .ncm 文件后复用队列并只解密该文件', (tester) async {
    picker.fileToPick = PlatformFile(
      name: 'single.ncm',
      size: 2048,
      path: '/music/single.ncm',
    );
    await openDialog(tester);

    await tester.tap(find.byKey(const ValueKey('ncm-file-pick')));
    await tester.pumpAndSettle();
    expect(
      tester.widget<Text>(find.byKey(const ValueKey('ncm-source-path'))).data,
      '/music/single.ncm',
    );
    expect(find.text('已选择 1 个 NCM 文件'), findsOneWidget);

    await tester.tap(find.text('开始解密'));
    await tester.pumpAndSettle();
    expect(service.starts.length, 1);
    expect(service.starts.single['sourceDir'], '/music');
    expect(service.starts.single['outputDir'], isNull);
    expect(service.starts.single['files'], ['/music/single.ncm']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('选择非 .ncm 文件时拒绝并保留禁用状态', (tester) async {
    picker.fileToPick = PlatformFile(
      name: 'song.mp3',
      size: 32,
      path: '/music/song.mp3',
    );
    await openDialog(tester);

    await tester.tap(find.byKey(const ValueKey('ncm-file-pick')));
    await tester.pumpAndSettle();
    expect(find.textContaining('仅支持解密 .ncm 文件'), findsOneWidget);
    final startButton = tester.widget<ElevatedButton>(
      find.widgetWithText(ElevatedButton, '开始解密'),
    );
    expect(startButton.onPressed, isNull);
    expect(service.starts, isEmpty);
    expect(tester.takeException(), isNull);
  });
}
