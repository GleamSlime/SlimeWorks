import 'package:slime_rust/rust/api/novel_reader.dart' as rust;
import 'package:slime_works/mock/mock_mode.dart';

/// 同步探测本地书籍封面缩略图是否已生成（只读 stat，不触发生成）。
///
/// 返回当前源封面版本对应的缓存文件路径；缺失/无封面返回 null，
/// 由封面组件回退源封面并异步触发批量生成。
String? readyNovelCoverThumbnailPath({
  required String novelId,
  required int width,
}) {
  if (MockMode.enabled) return null;
  try {
    return rust.readyNovelCoverThumbnailPath(novelId: novelId, width: width);
  } catch (_) {
    // FRB 尚未初始化（如纯 Widget 测试）时回退源封面，不影响渲染
    return null;
  }
}

/// 批量按需生成本地书籍封面缩略图（Rust 侧 spawn_blocking + 限并发）。
Future<List<String?>> ensureNovelCoverThumbnails({
  required List<String> novelIds,
  required int width,
}) async {
  if (MockMode.enabled || novelIds.isEmpty) {
    return List<String?>.filled(novelIds.length, null);
  }
  return rust.ensureNovelCoverThumbnails(
    novelIds: novelIds,
    width: width,
  );
}
