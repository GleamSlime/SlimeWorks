import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';

import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/app_error.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';

/// 只覆盖媒体元数据结果，不发真实网络请求。
class _StubNodeSettingsService extends NodeSettingsService {
  bool failMetadata = false;
  bool includeSnapshot = false;

  @override
  Future<NodeMediaMetadata> fetchNodeMediaMetadata(String nodeId) async {
    if (failMetadata) {
      throw StateError('节点集合取数超时');
    }
    return NodeMediaMetadata(
      folders: includeSnapshot
          ? const [
              {'id': 'nf', 'name': '节点文件夹'},
            ]
          : const [],
      collections: const [],
      smartFolders: const [],
      takenAt: DateTime(2026, 12, 16),
      foldersOk: true,
      collectionsOk: true,
      smartFoldersOk: true,
    );
  }
}

void main() {
  final getIt = GetIt.instance;
  late _StubNodeSettingsService nodeService;
  late MediaLibraryViewModel vm;

  setUp(() async {
    await getIt.reset();
    nodeService = _StubNodeSettingsService();
    nodeService.remoteNodes.add(
      const NodeEndpoint(
        id: 'node-a',
        name: '节点A',
        apiBaseUrl: 'http://127.0.0.1:17888',
      ),
    );
    getIt
      ..registerSingleton<NodeSettingsService>(nodeService)
      ..registerSingleton<MediaPrefsService>(MediaPrefsService());
    vm = MediaLibraryViewModel();
  });

  tearDown(() async {
    vm.onClose();
    await getIt.reset();
  });

  test('本机聚合模式：本机无错误时，节点故障不阻断本机空态', () async {
    nodeService.failMetadata = true;
    await vm.refreshRemoteLibrary();

    expect(vm.remoteLibraryError.value, isNotNull);
    expect(vm.localLibraryError, isNull);
    expect(vm.browseLibraryError, isNull);
    expect(vm.browseInlineError, isNull);
    expect(vm.showBrowseInlineError, isFalse);
  });

  test('本机模式即使有节点快照也不展示节点内联提示', () async {
    nodeService.includeSnapshot = true;
    await vm.refreshRemoteLibrary();
    expect(vm.remoteFolders, isNotEmpty);

    nodeService.failMetadata = true;
    await vm.refreshRemoteLibrary();

    expect(vm.remoteLibraryError.value, isNotNull);
    expect(vm.browseInlineError, isNull);
    expect(vm.showBrowseInlineError, isFalse);
  });

  test('节点独占模式：旧本机错误不能覆盖当前节点错误', () async {
    nodeService.activeNodeId.value = 'node-a';
    vm.localFoldersError.value = StateError('旧本机文件夹错误');
    nodeService.failMetadata = true;
    await vm.refreshRemoteLibrary();

    expect(vm.browseLibraryError, same(vm.remoteLibraryError.value));
  });

  test('进入节点模式时清除旧本机错误，避免跨数据源残留', () async {
    vm.localFoldersError.value = StateError('旧本机文件夹错误');
    nodeService.activeNodeId.value = 'node-a';
    await vm.refreshAll();

    expect(vm.localFoldersError.value, isNull);
    expect(vm.localCollectionsError.value, isNull);
  });

  test('同一本机数据源自动刷新时保留现有节点提示，直到新结果返回', () async {
    nodeService.remoteNodes.clear();
    await vm.refreshAll();
    await Future<void>.delayed(Duration.zero);
    final previousError = StateError('节点仍不可用');
    vm.remoteLibraryError.value = previousError;

    final refresh = vm.refreshAll();
    expect(vm.remoteLibraryError.value, same(previousError));
    await refresh;
  });

  test('首次取数失败没有旧快照：提示暂时无法访问，不谎称已保留数据', () async {
    nodeService.activeNodeId.value = 'node-a';
    nodeService.failMetadata = true;
    await vm.refreshRemoteLibrary();

    final error = vm.remoteLibraryError.value;
    expect(error, isNotNull);
    final message = AppError.from(error).message;
    expect(message, contains('暂时无法访问'));
    expect(message, isNot(contains('已保留上次可用数据')));
    expect(message, isNot(contains('Bad state')));
  });

  test('面向用户的状态错误不暴露 Bad state 技术前缀', () {
    final message = AppError.from(StateError('节点暂时不可用')).message;
    expect(message, '节点暂时不可用');
  });

  test('已有快照后失败：明确提示保留上次可用数据', () async {
    nodeService.activeNodeId.value = 'node-a';
    nodeService.includeSnapshot = true;
    await vm.refreshRemoteLibrary();
    expect(vm.remoteFolders, isNotEmpty);

    nodeService.failMetadata = true;
    await vm.refreshRemoteLibrary();

    final message = AppError.from(vm.remoteLibraryError.value).message;
    expect(message, contains('已保留上次可用数据'));
    expect(vm.browseInlineError, same(vm.remoteLibraryError.value));
    expect(vm.showBrowseInlineError, isTrue);
  });
}
