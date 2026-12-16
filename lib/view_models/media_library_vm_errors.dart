part of 'media_library_viewmodel.dart';

/// 浏览层和集合详情的最近加载错误；成功加载对应数据时清空。
mixin _MediaLibraryLoadErrors {
  final collectionItemsError = Rxn<Object>();
  final localFoldersError = Rxn<Object>();
  final localCollectionsError = Rxn<Object>();
  final remoteLibraryError = Rxn<Object>();
}

extension MediaLibraryBrowseErrors on MediaLibraryViewModel {
  Object? get localLibraryError =>
      localFoldersError.value ?? localCollectionsError.value;

  /// 当前浏览区的阻断错误。
  ///
  /// 本机模式会联合展示本机与已启用节点，但节点是附加来源：本机读取成功时，
  /// 节点失败只通过 [browseInlineError] 提示，不能把本机空态/列表替换成整页错误。
  /// 选中具体节点后则只以该节点为准，不能被上一次本机错误覆盖。
  Object? get browseLibraryError => nodeSettingsService.isRemoteMode
      ? remoteLibraryError.value
      : localLibraryError;

  /// 浏览区顶部的非阻断提示；本机错误仍优先于附加节点错误。
  Object? get browseInlineError => nodeSettingsService.isRemoteMode
      ? remoteLibraryError.value
      : localLibraryError ?? remoteLibraryError.value;

  /// 顶部提示是否值得展示。没有任何数据时，本机错误/节点错误由整页错误态
  /// 承担；本机聚合模式的附加节点故障例外：它不阻断本机空态，需要单独提示。
  bool get showBrowseInlineError {
    if (browseInlineError == null) return false;
    if (hasBrowseData) return true;
    return !nodeSettingsService.isRemoteMode &&
        localLibraryError == null &&
        remoteLibraryError.value != null;
  }
}

extension MediaLibraryBrowsePresence on MediaLibraryViewModel {
  bool get hasBrowseData =>
      folders.isNotEmpty ||
      remoteFolders.isNotEmpty ||
      collections.isNotEmpty ||
      remoteCollections.isNotEmpty ||
      smartFolders.isNotEmpty;
}
