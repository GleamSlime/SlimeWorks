import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_models.dart';
import 'package:slime_works/view_models/markdown/markdown_library_viewmodel.dart';

import 'markdown_document_viewmodel_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    await GetIt.instance.reset();
    GetIt.instance.registerSingleton<NodeSettingsService>(
      NodeSettingsService(),
    );
  });

  tearDown(() => GetIt.instance.reset());

  test('进入已加密目录前必须通过本客户端会话解锁，成功后才打开', () async {
    final service = FakeDocumentService();
    service.tree = MarkdownTree.fromJson({
      'revision': 1,
      'folders': [
        {'id': 'vault', 'name': '加密域', 'vault_id': 'v1', 'locked': false},
        {
          'id': 'child',
          'parent_id': 'vault',
          'name': '子目录',
          'vault_id': 'v1',
          'locked': false,
        },
      ],
      'documents': <Object?>[],
    });
    final vm = MarkdownLibraryViewModel(service: service);
    await vm.reload();

    expect(await vm.requestOpenFolder('vault'), isFalse);
    expect(vm.currentFolderId.value, isEmpty);
    expect(service.unlockFolderIds, isEmpty);
    expect(vm.pendingUnlockFolder.value?.id, 'vault');

    expect(await vm.unlockAndOpen('vault', 'good'), isTrue);
    expect(service.unlockFolderIds, ['vault']);
    expect(vm.currentFolderId.value, 'vault');
    expect(vm.pendingUnlockFolder.value, isNull);

    // 子目录继承同一 vault，不重复要求输入密码。
    expect(await vm.requestOpenFolder('child'), isTrue);
    expect(vm.currentFolderId.value, 'child');
    expect(service.unlockFolderIds, ['vault']);
    vm.onClose();
  });

  test('错误密码不进入目录，手动锁定后再次进入必须重新验证', () async {
    final service = FakeDocumentService();
    service.tree = MarkdownTree.fromJson({
      'revision': 1,
      'folders': [
        {'id': 'vault', 'name': '加密域', 'vault_id': 'v1', 'locked': false},
      ],
      'documents': <Object?>[],
    });
    final vm = MarkdownLibraryViewModel(service: service);
    await vm.reload();
    service.unlockError = const MarkdownException(
      'wrong',
      code: 'markdown_wrong_password',
    );

    expect(await vm.unlockAndOpen('vault', 'bad'), isFalse);
    expect(vm.currentFolderId.value, isEmpty);
    expect(vm.pendingUnlockFolder.value?.id, 'vault');

    service.unlockError = null;
    expect(await vm.unlockAndOpen('vault', 'good'), isTrue);
    await vm.lockFolder(service.tree.folders.single);
    expect(vm.isVaultUnlocked('v1'), isFalse);
    expect(await vm.requestOpenFolder('vault'), isFalse);
    expect(vm.currentFolderId.value, isEmpty);
    vm.onClose();
  });
}
