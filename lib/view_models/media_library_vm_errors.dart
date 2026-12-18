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
  /// 本机模式会联合展示本机与已启用节点，但节点是附加来源：节点失败不阻断
  /// 本机空态/列表，也不在本机模式展示节点断开提示。
  /// 选中具体节点后则只以该节点为准，不能被上一次本机错误覆盖。
  Object? get browseLibraryError => nodeSettingsService.isRemoteMode
      ? remoteLibraryError.value
      : localLibraryError;

  /// 浏览区顶部的非阻断提示；本机模式下不展示附加节点的断开/重连失败提示。
  Object? get browseInlineError => nodeSettingsService.isRemoteMode
      ? remoteLibraryError.value
      : localLibraryError;

  /// 顶部提示是否值得展示；无数据时由整页错误态承担，本机模式不提示节点错误。
  bool get showBrowseInlineError => browseInlineError != null && hasBrowseData;
}

extension MediaLibraryBrowsePresence on MediaLibraryViewModel {
  bool get hasBrowseData =>
      folders.isNotEmpty ||
      remoteFolders.isNotEmpty ||
      collections.isNotEmpty ||
      remoteCollections.isNotEmpty ||
      smartFolders.isNotEmpty;
}
