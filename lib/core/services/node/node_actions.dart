import 'package:dio/dio.dart';

/// 客户端与 Rust 节点分发共用的 action 名称。
///
/// 新增 action 时先在这里登记，避免调用点和日志各自拼裸字符串。
abstract final class NodeActions {
  static const String listMediaFolders = 'list_media_folders';

  /// 小说库：按需补生成文件夹合成封面（缓存缺失时批量触发一次）。
  static const String ensureNovelFolderCovers = 'ensure_novel_folder_covers';
  /// 小说库正文分页搜索（FTS5 侧车索引，未就绪时节点自动降级扫描）。
  static const String searchAllNovelsPage = 'search_all_novels_page';
  /// 小说库书名模糊搜索（覆盖节点完整书库，不依赖客户端懒加载的目录缓存）。
  static const String searchNovelsByTitle = 'search_novels_by_title';
  static const String getNovelSearchIndexStatus = 'get_novel_search_index_status';
  static const String ensureNovelSearchIndex = 'ensure_novel_search_index';
  static const String listRecentNovels = 'list_recent_novels';
  // ── 书库标签管理与全库扫描 ──
  static const String listNovelTagRules = 'list_novel_tag_rules';
  static const String saveNovelTagRule = 'save_novel_tag_rule';
  static const String deleteNovelTagRule = 'delete_novel_tag_rule';
  static const String startNovelTagScan = 'start_novel_tag_scan';
  static const String getNovelTagScanStatus = 'get_novel_tag_scan_status';
  static const String getNovelDetails = 'get_novel_details';
  static const String addNovelReadingSeconds = 'add_novel_reading_seconds';
  static const String getNovelReadingStats = 'get_novel_reading_stats';
  static const String recommendNovels = 'recommend_novels';
  static const String listSmartFolders = 'list_smart_folders';
  static const String getNovelSearchHistory = 'get_novel_search_history';
  static const String addNovelSearchHistory = 'add_novel_search_history';
  static const String clearNovelSearchHistory = 'clear_novel_search_history';
  static const String getMediaCollectionItems = 'get_media_collection_items';
  static const String checkMediaPathsExist = 'check_media_paths_exist';
  static const String scanMediaFolders = 'scan_media_folders';
  static const String rescanMediaFolder = 'rescan_media_folder';
  static const String importMediaFolder = 'import_media_folder';
  static const String listDirectories = 'list_directories';
  static const String createDirectory = 'create_directory';
  static const String renameDirectory = 'rename_directory';

  static const String markdownGetTree = 'markdown_get_tree';
  static const String markdownCreateFolder = 'markdown_create_folder';
  static const String markdownRenameFolder = 'markdown_rename_folder';
  static const String markdownMoveFolder = 'markdown_move_folder';
  static const String markdownDeleteFolder = 'markdown_delete_folder';
  static const String markdownCreateDocument = 'markdown_create_document';
  static const String markdownGetDocument = 'markdown_get_document';
  static const String markdownSaveDocument = 'markdown_save_document';
  static const String markdownRenameDocument = 'markdown_rename_document';
  static const String markdownMoveDocument = 'markdown_move_document';
  static const String markdownDeleteDocument = 'markdown_delete_document';
  static const String markdownUploadImage = 'markdown_upload_image';
  static const String markdownGetImage = 'markdown_get_image';
  static const String markdownUploadStart = 'markdown_upload_start';
  static const String markdownUploadChunk = 'markdown_upload_chunk';
  static const String markdownUploadComplete = 'markdown_upload_complete';
  static const String markdownUploadAbort = 'markdown_upload_abort';
  static const String markdownDownloadChunk = 'markdown_download_chunk';
  static const String markdownEncryptFolder = 'markdown_encrypt_folder';
  static const String markdownDecryptFolder = 'markdown_decrypt_folder';
  static const String markdownUnlockFolder = 'markdown_unlock_folder';
  static const String markdownLockFolder = 'markdown_lock_folder';
  static const String markdownCopyDocument = 'markdown_copy_document';
  static const String markdownBackupGetConfig = 'markdown_backup_get_config';
  static const String markdownBackupSaveConfig = 'markdown_backup_save_config';
  static const String markdownBackupSetSecret = 'markdown_backup_set_secret';
  static const String markdownBackupClearSecret =
      'markdown_backup_clear_secret';
  static const String markdownBackupGetStatus = 'markdown_backup_status';
  static const String markdownBackupTestSmtp = 'markdown_backup_test_smtp';
  static const String markdownBackupRun = 'markdown_backup_run';

  /// 旧节点未实现备份 action 属于版本差异，业务层会提示升级，不应记成故障。
  static bool isExpectedUnsupported(String action, Object error) {
    if (!action.startsWith('markdown_backup_')) return false;
    final text = error.toString();
    return text.contains('markdown_unknown_action') ||
        text.contains('markdown_backup_unsupported') ||
        text.contains('markdown_backup_not_supported');
  }

  static const List<String> markdown = [
    markdownGetTree,
    markdownCreateFolder,
    markdownRenameFolder,
    markdownMoveFolder,
    markdownDeleteFolder,
    markdownCreateDocument,
    markdownGetDocument,
    markdownSaveDocument,
    markdownRenameDocument,
    markdownMoveDocument,
    markdownDeleteDocument,
    markdownUploadImage,
    markdownGetImage,
    markdownUploadStart,
    markdownUploadChunk,
    markdownUploadComplete,
    markdownUploadAbort,
    markdownDownloadChunk,
    markdownEncryptFolder,
    markdownDecryptFolder,
    markdownUnlockFolder,
    markdownLockFolder,
    markdownCopyDocument,
    markdownBackupGetConfig,
    markdownBackupSaveConfig,
    markdownBackupSetSecret,
    markdownBackupClearSecret,
    markdownBackupGetStatus,
    markdownBackupTestSmtp,
    markdownBackupRun,
  ];

  // ── 自适应压缩（PRD docs/PRD/2026-12-15-自适应压缩-prd.md §4.8）──
  static const String compressionGetCapabilities = 'compression_get_capabilities';
  static const String compressionAddDirectory = 'compression_add_directory';
  static const String compressionUpdateDirectory = 'compression_update_directory';
  static const String compressionSetConcurrency = 'compression_set_concurrency';
  static const String compressionGetStatus = 'compression_get_status';
  static const String compressionListJobs = 'compression_list_jobs';
  static const String compressionCancelJob = 'compression_cancel_job';
  static const String compressionCancelDirectory = 'compression_cancel_directory';
  static const String compressionListDeleteCandidates =
      'compression_list_delete_candidates';
  static const String compressionConfirmDelete = 'compression_confirm_delete';
  static const String compressionRetryJob = 'compression_retry_job';
  static const String compressionRetryDirectory = 'compression_retry_directory';
  static const String compressionClearFinished = 'compression_clear_finished';
  static const String compressionRemoveDirectory = 'compression_remove_directory';

  static const List<String> compression = [
    compressionGetCapabilities,
    compressionAddDirectory,
    compressionUpdateDirectory,
    compressionSetConcurrency,
    compressionGetStatus,
    compressionListJobs,
    compressionCancelJob,
    compressionCancelDirectory,
    compressionListDeleteCandidates,
    compressionConfirmDelete,
    compressionRetryJob,
    compressionRetryDirectory,
    compressionClearFinished,
    compressionRemoveDirectory,
  ];

  // ── 远程节点字幕识别/翻译后台任务 ──
  static const String subtitleTaskStart = 'subtitle_task_start';
  static const String subtitleTaskStatus = 'subtitle_task_status';
  static const String subtitleTaskCancel = 'subtitle_task_cancel';

  /// 系统 Widget 统一只读快照（电力 / 米家）。
  static const String widgetGetSnapshot = 'widget_get_snapshot';

  static const List<String> mediaPilot = [
    listMediaFolders,
    listSmartFolders,
    getMediaCollectionItems,
    checkMediaPathsExist,
    scanMediaFolders,
    rescanMediaFolder,
    importMediaFolder,
    listDirectories,
    createDirectory,
    renameDirectory,
  ];
}

/// 按 action 放宽普通节点请求的 12 秒默认超时。
///
/// 独立于服务类，便于网络策略契约测试直接覆盖；未列出的 action 返回 null。
abstract final class NodeActionTimeouts {
  static const Set<String> markdownBackupLongTaskActions = <String>{
    NodeActions.markdownBackupTestSmtp,
    NodeActions.markdownBackupRun,
  };

  static bool isSecretWrite(String action) =>
      action == NodeActions.markdownBackupSetSecret ||
      action == NodeActions.markdownBackupClearSecret;

  /// 秘密请求，以及失败后可能已经执行的写入/控制操作，不得换地址重放。
  /// 账本与米家采用“只读白名单”，避免新增写 action 时漏进重放集合。
  static bool preventsFallback(String action) {
    if (isSecretWrite(action)) return true;
    const sensitiveActions = <String>{
      'ledger_list_folders',
      'ledger_check_rule',
      'ledger_backfill_rule',
      'ledger_fetch_emails',
      'ledger_test_connection',
      'mijia_login',
      NodeActions.addNovelReadingSeconds,
      NodeActions.saveNovelTagRule,
      NodeActions.deleteNovelTagRule,
      NodeActions.startNovelTagScan,
      NodeActions.addNovelSearchHistory,
      NodeActions.clearNovelSearchHistory,
      NodeActions.subtitleTaskStart,
      NodeActions.subtitleTaskCancel,
    };
    if (sensitiveActions.contains(action)) return true;
    if (action.startsWith('ledger_')) {
      const readOnlyPrefixes = <String>[
        'ledger_list_',
        'ledger_stats_',
        'ledger_count_',
        'ledger_has_',
        'ledger_pending_',
        'ledger_get_',
      ];
      const readOnlyActions = <String>{
        'ledger_check_duplicate',
        'ledger_templates',
        'ledger_email_transactions',
        'ledger_scheduler_status',
        'ledger_rule_detail',
        'ledger_version',
      };
      return !readOnlyActions.contains(action) &&
          !readOnlyPrefixes.any(action.startsWith);
    }
    if (action.startsWith('mijia_')) {
      return !action.startsWith('mijia_get_');
    }
    return false;
  }

  static Options? optionsFor(String action) {
    if (action.startsWith('ledger_')) {
      return Options(
        connectTimeout: const Duration(seconds: 6),
        receiveTimeout: const Duration(seconds: 60),
      );
    }
    if (action.startsWith('mijia_')) {
      return Options(
        connectTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 30),
      );
    }
    if (markdownBackupLongTaskActions.contains(action)) {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 30),
      );
    }
    if (action == 'list_novels') {
      return Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 45),
      );
    }
    if (action == NodeActions.listRecentNovels) {
      return Options(
        sendTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
      );
    }
    // 推荐：10 万本书首次懒建倒排索引可能略慢，但结果只返回当页少量 id。
    if (action == NodeActions.recommendNovels) {
      return Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 30),
      );
    }
    // 全文搜索（含展开结果取命中章节）：节点要解压 EPUB 并逐章扫描，慢盘/大书上
    // 远超默认 12s；跨公网/隧道建连也可能超过默认 3s，这里连接、发送与接收都不设上限。
    // Dio 需要显式 Duration.zero 才能覆盖 BaseOptions 默认值（传 null 会继续继承）。
    if (action == 'search_in_novel' ||
        action == 'search_all_novels' ||
        action == NodeActions.searchAllNovelsPage ||
        action == NodeActions.searchNovelsByTitle ||
        action == NodeActions.ensureNovelSearchIndex ||
        action == NodeActions.getNovelSearchIndexStatus) {
      return Options(
        connectTimeout: Duration.zero,
        sendTimeout: Duration.zero,
        receiveTimeout: Duration.zero,
      );
    }
    if (action == NodeActions.ensureNovelFolderCovers) {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 2),
      );
    }
    if (action == 'scan_novel_folder' ||
        action == 'import_novels' ||
        action == 'sample_novel_for_detection') {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 10),
      );
    }
    // 章节数补齐：节点要逐本解析书籍（TXT 分词/EPUB 开包）。
    if (action == 'compute_chapter_counts') {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 2),
      );
    }
    // 打开书籍取章节目录、按章取正文不设超时上限：大篇幅章节/慢盘/慢网下
    // 固定 2 分钟仍会误杀正常解析。Dio 的 Options 需要显式 Duration.zero 才能
    // 覆盖 BaseOptions 的 12 秒默认值（传 null 会继续继承），<=0 时不启动接收计时器。
    if (action == 'get_novel_content' ||
        action == 'get_chapter_content' ||
        action == NodeActions.getNovelDetails) {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: Duration.zero,
      );
    }
    if (action.startsWith('manga_')) {
      return Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 30),
      );
    }
    // 能力探测要实际调用 ffmpeg/ffprobe -version 并枚举编码器，冷启动可能较慢。
    if (action == NodeActions.compressionGetCapabilities) {
      return Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 60),
      );
    }
    // 添加目录包含路径校验与扫描批次创建，大目录首次建库可能超过默认 12 秒。
    if (action == NodeActions.compressionAddDirectory) {
      return Options(
        sendTimeout: const Duration(seconds: 20),
        receiveTimeout: const Duration(seconds: 60),
      );
    }
    // 远程节点字幕任务：启动只做路径校验并派发后台线程，状态查询高频但轻量。
    if (action == NodeActions.subtitleTaskStart ||
        action == NodeActions.subtitleTaskCancel) {
      return Options(
        connectTimeout: const Duration(seconds: 6),
        sendTimeout: const Duration(seconds: 12),
        receiveTimeout: const Duration(seconds: 20),
      );
    }
    if (action == NodeActions.subtitleTaskStatus) {
      return Options(
        connectTimeout: const Duration(seconds: 6),
        sendTimeout: const Duration(seconds: 8),
        receiveTimeout: const Duration(seconds: 12),
      );
    }
    // 远程拖拽导入与重扫都可能遍历数万文件并逐条入库。
    if (action == 'import_media_folder' || action == 'rescan_media_folder') {
      return Options(
        sendTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 10),
      );
    }
    return null;
  }
}
