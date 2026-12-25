import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_idempotency.dart';

void main() {
  group('NodeActionIdempotency', () {
    test('识别常见写操作并排除只读操作', () {
      for (final action in <String>[
        'save_dashboard_layout',
        'create_directory',
        'rename_directory',
        'import_media_folder',
        'save_novel_tag_rule',
        'delete_novel_tag_rule',
        'add_novel_reading_seconds',
        'add_novel_search_history',
        'markdown_save_document',
        'markdown_create_folder',
        'markdown_backup_set_secret',
        'ledger_add_transaction',
        'mijia_login',
        'compression_cancel_job',
        'subtitle_task_start',
        'create_novel_ai_task',
      ]) {
        expect(
          NodeActionIdempotency.isWriteAction(action),
          isTrue,
          reason: action,
        );
      }
      for (final action in <String>[
        'ping',
        'get_status',
        'list_novels',
        'list_media_folders',
        'search_all_novels',
        'markdown_get_tree',
        'markdown_get_document',
        'markdown_download_chunk',
        'ledger_get_transactions',
        'ledger_list_folders',
        'mijia_get_devices',
        'compression_get_status',
        'compression_list_jobs',
        'subtitle_task_status',
        'get_novel_search_history',
      ]) {
        expect(
          NodeActionIdempotency.isWriteAction(action),
          isFalse,
          reason: action,
        );
      }
    });
  });

  group('NodeOperationId', () {
    test('生成格式稳定且互不重复的幂等键', () {
      final pattern = RegExp(r'^op_[0-9a-z]+_[0-9a-f]{24}$');
      final ids = List<String>.generate(200, (_) => NodeOperationId.generate());
      for (final id in ids) {
        expect(id, matches(pattern));
        expect(id.length, lessThanOrEqualTo(128));
      }
      expect(ids.toSet().length, ids.length);
    });
  });
}
