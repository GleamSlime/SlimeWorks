export 'package:slime_rust/rust/api/novel_reader.dart'
    show NovelFormat, NovelMetadata;

/// 书籍详情页展示的数据（来自 Rust/节点的 get_novel_details）。
class NovelChapterSummary {
  const NovelChapterSummary({required this.index, required this.title});

  final int index;
  final String title;

  factory NovelChapterSummary.fromJson(Map<String, dynamic> json) {
    final rawIndex = json['index'];
    return NovelChapterSummary(
      index: rawIndex is num
          ? rawIndex.toInt()
          : int.tryParse(rawIndex?.toString() ?? '') ?? 0,
      title: (json['title'] ?? '').toString(),
    );
  }
}

class NovelEpubExtras {
  const NovelEpubExtras({
    this.publisher,
    this.language,
    this.publishedDate,
    this.identifier,
    this.description,
    this.series,
    this.subjects = const <String>[],
  });

  final String? publisher;
  final String? language;
  final String? publishedDate;
  final String? identifier;
  final String? description;
  final String? series;
  final List<String> subjects;

  bool get isEmpty =>
      publisher == null &&
      language == null &&
      publishedDate == null &&
      identifier == null &&
      description == null &&
      series == null &&
      subjects.isEmpty;

  static String? _text(Object? raw) {
    final value = raw?.toString().trim();
    return (value == null || value.isEmpty) ? null : value;
  }

  factory NovelEpubExtras.fromJson(Map<String, dynamic> json) {
    final subjects = (json['subjects'] as List<dynamic>? ?? const <dynamic>[])
        .map((item) => item.toString().trim())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
    return NovelEpubExtras(
      publisher: _text(json['publisher']),
      language: _text(json['language']),
      publishedDate: _text(json['published_date']),
      identifier: _text(json['identifier']),
      description: _text(json['description']),
      series: _text(json['series']),
      subjects: subjects,
    );
  }
}

class NovelDetailsData {
  const NovelDetailsData({
    required this.novelId,
    required this.readingSeconds,
    required this.wordCount,
    required this.chapterCount,
    required this.chapters,
    this.epub,
  });

  final String novelId;
  final int readingSeconds;
  final int wordCount;
  final int chapterCount;
  final List<NovelChapterSummary> chapters;
  final NovelEpubExtras? epub;

  factory NovelDetailsData.fromJson(Map<String, dynamic> json) {
    int parseCount(Object? raw) {
      if (raw is num) return raw.toInt();
      return int.tryParse(raw?.toString() ?? '') ?? 0;
    }

    final rawChapters = json['chapters'] as List<dynamic>? ?? const <dynamic>[];
    final rawEpub = json['epub'];
    return NovelDetailsData(
      novelId: (json['novel_id'] ?? '').toString(),
      readingSeconds: parseCount(json['reading_seconds']),
      wordCount: parseCount(json['word_count']),
      chapterCount: parseCount(json['chapter_count']),
      chapters: rawChapters
          .whereType<Map>()
          .map((item) => NovelChapterSummary.fromJson(Map<String, dynamic>.from(item)))
          .toList(growable: false),
      epub: rawEpub is Map && rawEpub.isNotEmpty
          ? NovelEpubExtras.fromJson(Map<String, dynamic>.from(rawEpub))
          : null,
    );
  }
}
