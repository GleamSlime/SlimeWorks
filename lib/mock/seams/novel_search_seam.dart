import 'package:slime_rust/rust/api/novel_search.dart' as rust_search;
import 'package:slime_rust/rust/api/novel_search.dart'
    show SearchIndexProgress, SearchIndexStatus;
import 'package:slime_works/mock/mock_mode.dart';

/// 请求本机书库搜索侧车索引后台构建（幂等；演示模式返回禁用状态）。
Future<SearchIndexStatus> ensureNovelSearchIndex({bool force = false}) async {
  if (MockMode.enabled) {
    return SearchIndexStatus(
      state: 'disabled',
      generation: BigInt.zero,
      indexVersion: 1,
      tokenizerVersion: 'cjk-unigram-v1',
      indexedBooks: BigInt.zero,
      dirtyBooks: BigInt.zero,
      progress: SearchIndexProgress(
        phase: 'disabled',
        done: BigInt.zero,
        total: BigInt.zero,
      ),
      error: '演示模式未启用侧车索引',
    );
  }
  return rust_search.ensureNovelSearchIndex(force: force);
}
