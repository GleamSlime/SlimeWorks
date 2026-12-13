part of 'media_library_viewmodel.dart';

/// 浏览层和集合详情的最近加载错误；成功加载对应数据时清空。
mixin _MediaLibraryLoadErrors {
  final collectionItemsError = Rxn<Object>();
  final localFoldersError = Rxn<Object>();
  final localCollectionsError = Rxn<Object>();
  final remoteLibraryError = Rxn<Object>();

  Object? get localLibraryError =>
      localFoldersError.value ?? localCollectionsError.value;
  Object? get browseLibraryError =>
      localLibraryError ?? remoteLibraryError.value;
}

extension MediaLibraryBrowsePresence on MediaLibraryViewModel {
  bool get hasBrowseData =>
      folders.isNotEmpty ||
      remoteFolders.isNotEmpty ||
      collections.isNotEmpty ||
      remoteCollections.isNotEmpty ||
      smartFolders.isNotEmpty;
}
