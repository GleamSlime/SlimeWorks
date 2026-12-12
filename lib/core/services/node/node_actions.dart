/// 客户端与 Rust 节点分发共用的 action 名称。
///
/// 新增 action 时先在这里登记，避免调用点和日志各自拼裸字符串。
abstract final class NodeActions {
  static const String listMediaFolders = 'list_media_folders';
  static const String listSmartFolders = 'list_smart_folders';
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
  ];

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
