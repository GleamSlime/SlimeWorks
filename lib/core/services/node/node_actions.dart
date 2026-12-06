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
