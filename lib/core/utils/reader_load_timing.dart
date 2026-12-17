import 'package:slime_works/core/utils/logger.dart';

/// 阅读器首屏阶段耗时。只记录章节序号、字符数、页数与耗时，
/// 不记录正文、书名或文件路径；应用日志中心可搜索 `ReaderLoad`。
class ReaderLoadTiming {
  const ReaderLoadTiming._();

  static const Loggers _logger = Loggers(name: 'ReaderLoad');

  static void htmlText({
    required int chapter,
    required int inputChars,
    required int outputChars,
    required Duration elapsed,
  }) {
    _logger.info(
      '[ReaderLoad] chapter=$chapter stage=html_text input=$inputChars '
      'output=$outputChars elapsed=${elapsed.inMilliseconds}ms',
    );
  }

  /// 测量整章 HTML 转纯文本耗时，并返回转换结果。
  static String measureHtmlText({
    required int chapter,
    required int inputChars,
    required String Function() run,
  }) {
    final watch = Stopwatch()..start();
    final output = run();
    htmlText(
      chapter: chapter,
      inputChars: inputChars,
      outputChars: output.length,
      elapsed: watch.elapsed,
    );
    return output;
  }

  static List<T> measurePagination<T>({
    required int chapter,
    required int sourceLength,
    required bool html,
    required bool async,
    required List<T> Function() run,
  }) {
    final watch = Stopwatch()..start();
    final pages = run();
    pagination(
      chapter: chapter,
      sourceLength: sourceLength,
      html: html,
      async: async,
      pages: pages.length,
      elapsed: watch.elapsed,
    );
    return pages;
  }

  static Future<List<T>> measurePaginationAsync<T>({
    required int chapter,
    required int sourceLength,
    required bool html,
    required Future<List<T>> Function() run,
  }) async {
    final watch = Stopwatch()..start();
    final pages = await run();
    if (pages.isNotEmpty) {
      pagination(
        chapter: chapter,
        sourceLength: sourceLength,
        html: html,
        async: true,
        pages: pages.length,
        elapsed: watch.elapsed,
      );
    }
    return pages;
  }

  static void pagination({
    required int? chapter,
    required int sourceLength,
    required bool html,
    required bool async,
    required int pages,
    required Duration elapsed,
  }) {
    _logger.info(
      '[ReaderLoad] chapter=${chapter ?? '-'} stage=pagination '
      'type=${html ? 'html' : 'text'} mode=${async ? 'async' : 'sync'} '
      'chars=$sourceLength pages=$pages '
      'elapsed=${elapsed.inMilliseconds}ms',
    );
  }

  static void firstFrame({
    required int chapter,
    required int pages,
    required int pageIndex,
    required bool async,
    required Duration elapsed,
  }) {
    _logger.info(
      '[ReaderLoad] chapter=$chapter stage=first_frame pages=$pages index=$pageIndex '
      'mode=${async ? 'async' : 'sync'} elapsed=${elapsed.inMilliseconds}ms',
    );
  }
}
