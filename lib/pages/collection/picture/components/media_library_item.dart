import 'package:slime_works/pages/collection/picture/components/smart_folder.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/view_models/novel_library_viewmodel.dart'
    show kNovelSupportedExtensions;

sealed class MediaLibraryItem {
  String get id;
}

/// 集合封面只有路径；书籍不能按普通图片或音视频路径处理。
bool isBookMediaPath(String? path) {
  if (path == null || path.isEmpty) return false;
  return kNovelSupportedExtensions.contains(
    path.split('.').last.toLowerCase(),
  );
}

class MediaLibraryFolderItem extends MediaLibraryItem {
  MediaLibraryFolderItem(this.folder);

  final media_api.MediaFolder folder;

  @override
  String get id => folder.id;
}

class MediaLibraryCollectionItem extends MediaLibraryItem {
  MediaLibraryCollectionItem(this.collection);

  final media_api.MediaCollection collection;

  @override
  String get id => collection.id;
}

class MediaLibrarySmartFolderItem extends MediaLibraryItem {
  MediaLibrarySmartFolderItem(this.smartFolder);

  final SmartFolder smartFolder;

  @override
  String get id => smartFolder.id;
}
