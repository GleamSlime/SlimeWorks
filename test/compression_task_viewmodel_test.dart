import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';
import 'package:slime_works/view_models/compression/compression_task_viewmodel.dart';

class _FakeBackend implements CompressionBackend {
  final List<Map<String, dynamic>> calls = [];
  final Set<String> removedDirectories = {};
  bool failRemove = false;
  int listCalls = 0;
  Completer<void>? blockNextList;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    calls.add(Map<String, dynamic>.from(params));
    if (action == 'compression_remove_directory' && failRemove) {
      throw const CompressionException('目录还有未完成任务，不能移除');
    }
    if (action == 'compression_remove_directory') {
      removedDirectories.add(params['directory_id'].toString());
    }
    if (action == 'compression_get_status') {
      return <String, dynamic>{
        'dirs': [
          if (!removedDirectories.contains('dir-1'))
            {'id': 'dir-1', 'rootPath': '/media/a', 'total': 1, 'completed': 1},
        ],
        'totals': {'total': 1, 'completed': 1},
      };
    }
    if (action == 'compression_clear_finished') {
      return <String, dynamic>{'removed': 1};
    }
    if (action == 'compression_list_jobs') {
      listCalls++;
      final blocker = blockNextList;
      if (blocker != null) {
        blockNextList = null;
        await blocker.future;
      }
      return <String, dynamic>{'jobs': <Object?>[], 'hasMore': false};
    }
    return <String, dynamic>{};
  }
}

void main() {
  late _FakeBackend backend;
  late CompressionService service;
  late CompressionStatusController status;
  late CompressionTaskViewModel vm;

  setUp(() async {
    Get.reset();
    backend = _FakeBackend();
    service = CompressionService(localBackend: backend);
    status = CompressionStatusController(service);
    Get.put(status, permanent: true);
    vm = CompressionTaskViewModel(service: service, statusController: status);
    await vm.onInitAsync();
    await Future<void>.delayed(Duration.zero);
    backend.calls.clear();
  });

  tearDown(() {
    vm.onClose();
    status.onClose();
    Get.reset();
  });

  test('移除目录成功后重新读取状态，目录立即消失', () async {
    await vm.removeDirectory('dir-1');

    expect(backend.removedDirectories, {'dir-1'});
    expect(
      backend.calls.map((params) => params['directory_id']),
      contains('dir-1'),
    );
    expect(status.status.value?.directories, isEmpty);
    expect(vm.lastActionError.value, isEmpty);
  });

  test('清空终态记录发送全量清理并刷新文件列表', () async {
    final removed = await vm.clearFinished();

    expect(removed, 1);
    expect(backend.calls, isNotEmpty);
    expect(vm.jobs, isEmpty);
    expect(vm.lastActionError.value, isEmpty);
  });

  test('移除失败保留可见错误，不伪装成功', () async {
    backend.failRemove = true;

    await vm.removeDirectory('dir-1');

    expect(vm.lastActionError.value, '目录还有未完成任务，不能移除');
    expect(status.status.value?.directories, hasLength(1));
  });

  test('状态 dataVersion 变化后自动刷新当前文件列表', () async {
    final before = backend.calls
        .where((params) => params.containsKey('limit'))
        .length;
    status.status.value = CompressionStatus.fromJson({
      'dirs': [
        {
          'id': 'dir-active',
          'rootPath': '/media/a',
          'total': 1,
          'running': 1,
        },
      ],
      'totals': const <String, dynamic>{'running': 1},
      'dataVersion': 42,
    });
    await Future<void>.delayed(const Duration(milliseconds: 50));

    final after = backend.calls
        .where((params) => params.containsKey('limit'))
        .length;
    expect(after, greaterThan(before));
  });

  test('文件请求途中发生状态更新时，结束后补拉最新列表', () async {
    final blocker = Completer<void>();
    backend.blockNextList = blocker;
    final before = backend.listCalls;
    final pending = vm.refreshJobs();
    await Future<void>.delayed(Duration.zero);

    status.status.value = CompressionStatus.fromJson({
      'dirs': [
        {
          'id': 'dir-active',
          'rootPath': '/media/a',
          'total': 1,
          'running': 1,
        },
      ],
      'totals': const <String, dynamic>{'running': 1},
      'dataVersion': 43,
    });
    await Future<void>.delayed(Duration.zero);
    expect(backend.listCalls, before + 1);

    blocker.complete();
    await pending;
    await Future<void>.delayed(const Duration(milliseconds: 50));

    expect(backend.listCalls, before + 2);
  });
}
