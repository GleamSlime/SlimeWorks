import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/markdown/models/markdown_backup_models.dart';

void main() {
  test('媒体试点 action 与 Rust 分发分支一致', () {
    final source = File('rust/src/node_server/handlers.rs').readAsStringSync();
    for (final action in NodeActions.mediaPilot) {
      expect(source, contains('"$action"'), reason: 'Rust 缺少 action: $action');
    }
  });

  test('最近阅读 action 与 Rust 分支、超时及节点调用一致', () {
    final handlers = File(
      'rust/src/node_server/handlers.rs',
    ).readAsStringSync();
    expect(handlers, contains('"${NodeActions.listRecentNovels}"'));
    final service = File(
      'lib/core/services/node/node_settings_service.dart',
    ).readAsStringSync();
    expect(service, contains('NodeActions.listRecentNovels'));
    expect(
      service,
      isNot(contains("action: '${NodeActions.listRecentNovels}'")),
    );
    final options = NodeSettingsService()
        .nodeCallOptionsForActionForTest(NodeActions.listRecentNovels);
    expect(options, isNotNull);
    expect(options!.sendTimeout, const Duration(seconds: 12));
    expect(options.receiveTimeout, const Duration(seconds: 20));
  });

  test('远程字幕任务 action 与 Rust 分支及请求通道策略一致', () {
    final handlers = File('rust/src/node_server/handlers.rs').readAsStringSync();
    final subtitleSource = File('rust/src/node_server/subtitle_tasks.rs').readAsStringSync();
    expect(handlers, contains('action.starts_with("subtitle_task_")'));
    for (final action in <String>[
      NodeActions.subtitleTaskStart,
      NodeActions.subtitleTaskStatus,
      NodeActions.subtitleTaskCancel,
    ]) {
      expect(subtitleSource, contains('"$action"'));
      final options = NodeSettingsService().nodeCallOptionsForActionForTest(action);
      expect(options, isNotNull, reason: '缺少节点调用参数: $action');
    }
    // 启动/取消属于控制写操作，不跨 LAN/WAN 重放；状态查询可走只读重试。
    expect(NodeActionTimeouts.preventsFallback(NodeActions.subtitleTaskStart), isTrue);
    expect(NodeActionTimeouts.preventsFallback(NodeActions.subtitleTaskCancel), isTrue);
    expect(NodeActionTimeouts.preventsFallback(NodeActions.subtitleTaskStatus), isFalse);
    // 节点缺少本地 ASR 引擎时自动部署，并把部署阶段纳入状态回报供任务坞展示。
    expect(subtitleSource, contains('ensure_local_engine_ready'));
    expect(subtitleSource, contains('asr_api::deploy_all()'));
    expect(subtitleSource, contains('"deploying"'));
  });

  test('Markdown action 与 Rust 分发分支一致', () {
    final source = File('rust/src/node_server/handlers.rs').readAsStringSync();
    final markdownSource = File(
      'rust/markdown_module/src/lib.rs',
    ).readAsStringSync();
    final backupSource = File(
      'rust/markdown_module/src/backup.rs',
    ).readAsStringSync();
    expect(source, contains('action.starts_with("markdown_")'));
    final markdownBranchStart = source.indexOf(
      'action if action.starts_with("markdown_")',
    );
    expect(markdownBranchStart, isNonNegative);
    final markdownBranch = source.substring(
      markdownBranchStart,
      source.indexOf('// ── 设备唤醒', markdownBranchStart),
    );
    expect(markdownBranch, contains('ledger_blocking("文档库"'));
    expect(markdownBranch, contains('crate::api::markdown::dispatch'));
    for (final action in NodeActions.markdown.where(
      (action) => !action.startsWith('markdown_backup_'),
    )) {
      expect(
        markdownSource,
        contains('"$action"'),
        reason: 'Rust 缺少 action: $action',
      );
    }
    final actionBlock = RegExp(
      r'pub const ACTIONS[^=]*=\s*&\[(.*?)\];',
      dotAll: true,
    ).firstMatch(backupSource)?.group(1);
    expect(actionBlock, isNotNull, reason: 'backup.rs 缺少 ACTIONS');
    final rustActions = RegExp(r'"(markdown_backup_[a-z_]+)"')
        .allMatches(actionBlock!)
        .map((match) => match.group(1)!)
        .toSet();
    final dartBackupActions = <String>{
      MarkdownBackupActions.getConfig,
      MarkdownBackupActions.saveConfig,
      MarkdownBackupActions.setSecret,
      MarkdownBackupActions.clearSecret,
      MarkdownBackupActions.getStatus,
      MarkdownBackupActions.testSmtp,
      MarkdownBackupActions.run,
    };
    expect(
      NodeActions.markdown.where((action) => action.startsWith('markdown_backup_')),
      unorderedEquals(rustActions),
    );
    expect(dartBackupActions, unorderedEquals(rustActions));
    expect(rustActions, hasLength(7));
    expect(NodeActions.markdown.toSet(), hasLength(NodeActions.markdown.length));
  });

  test('备份长任务使用长超时，秘密写入日志固定打码', () {
    final serviceSource = File(
      'lib/core/services/node/node_settings_service.dart',
    ).readAsStringSync();
    expect(serviceSource, contains('NodeActionTimeouts.optionsFor(action)'));
    expect(
      File('lib/core/services/node/node_actions.dart').readAsStringSync(),
      contains('Duration(minutes: 30)'),
    );
    final logSource = File(
      'lib/core/services/debug_log/debug_log_service.dart',
    ).readAsStringSync();
    expect(logSource, contains('NodeActions.markdownBackupSetSecret'));
    expect(logSource, contains('summary[entry.key] = DebugLogRedactor.mask'));

    final nodes = NodeSettingsService();
    for (final action in [
      NodeActions.markdownBackupTestSmtp,
      NodeActions.markdownBackupRun,
    ]) {
      final options = nodes.nodeCallOptionsForActionForTest(action)!;
      expect(options.sendTimeout, const Duration(seconds: 30));
      expect(options.receiveTimeout, const Duration(minutes: 30));
    }
    expect(
      nodes.nodeCallOptionsForActionForTest(
        NodeActions.markdownBackupGetConfig,
      ),
      isNull,
    );
  });

  test('打开书籍与章节正文不设接收超时上限', () {
    final nodes = NodeSettingsService();
    for (final action in ['get_novel_content', 'get_chapter_content']) {
      final options = nodes.nodeCallOptionsForActionForTest(action);
      expect(options, isNotNull, reason: '$action 不应回落 12 秒默认超时');
      // Dio 以 Duration.zero（<= 0）表示关闭接收超时，避免大章节加载被误杀。
      expect(options!.receiveTimeout, Duration.zero);
    }
    expect(nodes.nodeCallOptionsForActionForTest('get_node_info'), isNull);
  });

  test('全文搜索与命中展开不设超时', () {
    final nodes = NodeSettingsService();
    for (final action in [
      'search_in_novel',
      'search_all_novels',
      NodeActions.searchAllNovelsPage,
      NodeActions.searchNovelsByTitle,
      NodeActions.ensureNovelSearchIndex,
      NodeActions.getNovelSearchIndexStatus,
    ]) {
      final options = nodes.nodeCallOptionsForActionForTest(action);
      expect(options, isNotNull, reason: '$action 不应回落默认超时');
      // 跨隧道建连与慢盘大书扫描都不可预期，三档超时全部关闭
      expect(options!.connectTimeout, Duration.zero, reason: action);
      expect(options.sendTimeout, Duration.zero, reason: action);
      expect(options.receiveTimeout, Duration.zero, reason: action);
    }
    // 书名搜索 action 必须与 Rust 分发分支一致
    expect(
      File('rust/src/node_server/handlers.rs').readAsStringSync(),
      contains('"${NodeActions.searchNovelsByTitle}"'),
    );
  });

  test('NodeActions 不重复登记', () {
    expect(NodeActions.mediaPilot.toSet(), hasLength(NodeActions.mediaPilot.length));
  });

  test('输入法与剪切板 action 与 Rust 分发分支一致且 Dart 列表无重复', () {
    final imeSource = File('rust/ime_module/src/api.rs').readAsStringSync();
    final clipboardSource = File(
      'rust/clipboard_module/src/api.rs',
    ).readAsStringSync();

    // Dart 列表内不得重复登记。
    expect(NodeActions.ime.toSet(), hasLength(NodeActions.ime.length));
    expect(
      NodeActions.clipboard.toSet(),
      hasLength(NodeActions.clipboard.length),
    );

    // 每个 Dart 常量都必须在对应 Rust api.rs 中存在。
    for (final action in NodeActions.ime) {
      expect(action.startsWith('ime_'), isTrue, reason: action);
      expect(
        imeSource,
        contains('"$action"'),
        reason: 'ime api.rs 缺少 action: $action',
      );
    }
    for (final action in NodeActions.clipboard) {
      expect(action.startsWith('clipboard_'), isTrue, reason: action);
      expect(
        clipboardSource,
        contains('"$action"'),
        reason: 'clipboard api.rs 缺少 action: $action',
      );
    }

    // 反向校验：Rust match 分支中的 action 必须都登记到 Dart 列表，避免单侧新增。
    final rustImeActions = RegExp(
      r'"(ime_[a-z_]+)"\s*=>',
    ).allMatches(imeSource).map((match) => match.group(1)!).toSet();
    final rustClipboardActions = RegExp(
      r'"(clipboard_[a-z_]+)"\s*=>',
    ).allMatches(clipboardSource).map((match) => match.group(1)!).toSet();
    expect(rustImeActions, unorderedEquals(NodeActions.ime));
    expect(rustClipboardActions, unorderedEquals(NodeActions.clipboard));
  });

  test('媒体试点调用点使用 NodeActions 常量', () {
    final source = File('lib/core/services/node/node_settings_service.dart').readAsStringSync();
    for (final action in NodeActions.mediaPilot) {
      expect(source, isNot(contains("action: '$action'")), reason: action);
      expect(source, isNot(contains("'action': '$action'")), reason: action);
    }
  });
}
