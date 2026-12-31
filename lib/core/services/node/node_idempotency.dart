import 'dart:math';

/// 写操作幂等键：一次逻辑调用生成一个 operation_id，自动重试复用同一个值，
/// 节点据此识别重复请求，避免超时重试或重复点击造成重复写入。
abstract final class NodeOperationId {
  static final Random _random = Random.secure();

  static String generate() {
    final time = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final nonce = List<int>.generate(
      12,
      (_) => _random.nextInt(256),
    ).map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
    return 'op_${time}_$nonce';
  }
}

/// 判断 action 是否会改变节点状态，只有这类请求才附带 operation_id。
///
/// 采用“模块前缀 + 写动词”规则而不是维护全量 action 清单，避免新增写 action
/// 时漏配；读请求不附 operation_id，防止节点缓存大体积只读响应。
abstract final class NodeActionIdempotency {
  static const Set<String> _modulePrefixes = <String>{
    'markdown_',
    'ledger_',
    'mijia_',
    'compression_',
    'subtitle_',
    'novel_',
    'ime_',
    'clipboard_',
  };

  static const Set<String> _writeVerbs = <String>{
    'add_',
    'apply_',
    'backfill_',
    'cancel_',
    'clear_',
    'confirm_',
    'copy_',
    'create_',
    'decrypt_',
    'delete_',
    'encrypt_',
    'import_',
    'lock_',
    'login_',
    'logout_',
    'move_',
    'pause_',
    'push_',
    'remove_',
    'report_',
    'rename_',
    'rescan_',
    'resume_',
    'retry_',
    'save_',
    'scan_',
    'set_',
    'start_',
    'stop_',
    'unlock_',
    'update_',
    'upload_',
    'write_',
  };

  static const Set<String> _explicitWriteActions = <String>{
    'markdown_backup_set_secret',
    'markdown_backup_clear_secret',
    'markdown_backup_save_config',
    'markdown_backup_run',
    'subtitle_task_start',
    'subtitle_task_cancel',
    'mijia_login',
    'mijia_logout',
    'ledger_fetch_emails',
    // 个人词条管理 op 混有读写，统一按写操作附带 operation_id（读 op 不受影响）。
    'ime_user_dict_manage',
    // 以下 action 的动词后直接结束（没有 `_` 后缀），前缀+动词规则匹配不到。
    'clipboard_push',
    'clipboard_delete',
    'clipboard_clear',
  };

  static bool isWriteAction(String action) {
    if (_explicitWriteActions.contains(action)) return true;
    var suffix = action;
    for (final prefix in _modulePrefixes) {
      if (action.startsWith(prefix)) {
        suffix = action.substring(prefix.length);
        break;
      }
    }
    return _writeVerbs.any(suffix.startsWith);
  }
}
