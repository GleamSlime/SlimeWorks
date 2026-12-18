import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:slime_works/mock/seams/media_api_seam.dart' as media_api;
import 'package:slime_works/mock/seams/novel_api_seam.dart' as novel_api;
import 'package:slime_works/pages/collection/library/components/library_book_card.dart';
import 'package:slime_works/view_models/media_library_viewmodel.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';

typedef MediaNovelImporter =
    Future<List<novel_api.NovelMetadata>> Function(List<String> filePaths);
typedef MediaNovelOpenCallback =
    Future<void> Function(
      novel_api.NovelMetadata metadata, {
      required bool remote,
    });

/// Widget 测试可替换阅读器启动器；生产始终复用书库现有打开逻辑。
@visibleForTesting
MediaNovelOpenCallback? debugMediaNovelOpenerOverride;

novel_api.NovelMetadata? _findNovel(
  NovelLibraryViewModel library,
  String filePath, {
  required String? nodeId,
}) {
  if (nodeId == null) {
    for (final novel in library.novels) {
      if (novel.filePath == filePath) return novel;
    }
    return null;
  }
  for (final novel in library.remoteNovels) {
    if (novel.filePath == filePath &&
        library.getRemoteNodeId(novel.id) == nodeId) {
      return novel;
    }
  }
  return null;
}

/// 解析媒体条目对应的书库元数据。远程查找必须限定集合所属节点，
/// 避免不同节点的相同绝对路径复用另一节点的阅读进度。
@visibleForTesting
Future<novel_api.NovelMetadata> resolveMediaNovelForTest(
  media_api.MediaItem item, {
  required NovelLibraryViewModel library,
  required MediaNovelImporter importer,
  required MediaNovelOpenCallback opener,
  String? nodeId,
}) async {
  final path = item.filePath;
  var novel = _findNovel(library, path, nodeId: nodeId);
  if (novel == null) {
    final imported = await importer(<String>[path]);
    novel = _findNovel(library, path, nodeId: nodeId);
    // 测试或轻量宿主可能直接返回导入结果；远程原始 id 没有节点映射，
    // 不能在这种情况下冒充远程合成 id 打开。
    if (novel == null && nodeId == null) {
      for (final candidate in imported) {
        if (candidate.filePath == path) {
          novel = candidate;
          break;
        }
      }
    }
  }
  if (novel == null) {
    throw StateError('书籍导入后仍未在${nodeId == null ? '书库' : '节点书库'}中找到');
  }
  await opener(novel, remote: nodeId != null);
  return novel;
}

/// 媒体集合里的书籍统一入口。返回 true 表示该条目已按书籍处理，
/// 调用方不得再打开图片/视频查看器。
Future<bool> openMediaNovel(
  BuildContext context,
  media_api.MediaItem item, {
  required String collectionId,
  required MediaLibraryViewModel mediaLibrary,
}) async {
  if (item.kind != media_api.MediaKind.book) return false;
  final library = Get.isRegistered<NovelLibraryViewModel>()
      ? Get.find<NovelLibraryViewModel>()
      : Get.put(NovelLibraryViewModel(), permanent: true);
  final nodeId = mediaLibrary.getRemoteNodeId(collectionId);
  try {
    await resolveMediaNovelForTest(
      item,
      library: library,
      nodeId: nodeId,
      importer: (paths) async {
        if (nodeId == null) {
          final added = novel_api.addNovel(filePaths: paths);
          await library.loadNovels();
          return added;
        }
        await mediaLibrary.nodeSettingsService.importNodeNovels(
          nodeId: nodeId,
          filePaths: paths,
        );
        await library.refreshRemoteNovels();
        return const <novel_api.NovelMetadata>[];
      },
      opener:
          debugMediaNovelOpenerOverride ??
          (novel, {required remote}) =>
              openLibraryNovel(context, library, novel, useRootNavigator: true),
    );
  } catch (error) {
    mediaLibrary.showSnack('错误', '打开书籍失败: $error');
  }
  return true;
}
