/// 书库标签规则：名称 + 正则 + 匹配词，任一命中即视为符合。
class NovelTagRule {
  const NovelTagRule({
    required this.id,
    required this.name,
    required this.regex,
    required this.keywords,
  });

  final String id;
  final String name;
  final String regex;
  final List<String> keywords;

  bool get hasMatcher => regex.trim().isNotEmpty || keywords.isNotEmpty;

  factory NovelTagRule.fromJson(Map<String, dynamic> json) {
    final rawKeywords = json['keywords'];
    return NovelTagRule(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      regex: (json['regex'] ?? '').toString(),
      keywords: rawKeywords is Iterable
          ? rawKeywords
                .map((item) => item.toString().trim())
                .where((item) => item.isNotEmpty)
                .toList(growable: false)
          : const <String>[],
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
    'id': id,
    'name': name,
    'regex': regex,
    'keywords': List<String>.of(keywords),
  };
}

/// 标签扫描任务状态快照（节点或本机 Rust 返回）。
class TagScanStatus {
  const TagScanStatus({
    required this.jobId,
    required this.ruleId,
    required this.tagName,
    required this.state,
    required this.total,
    required this.completed,
    required this.matched,
    required this.added,
    required this.removed,
    required this.failed,
    required this.currentTitle,
    required this.error,
    required this.startedAt,
    required this.finishedAt,
  });

  final String jobId;
  final String ruleId;
  final String tagName;

  /// running / completed / failed
  final String state;
  final int total;
  final int completed;
  final int matched;
  final int added;
  final int removed;
  final int failed;
  final String currentTitle;
  final String? error;
  final int startedAt;
  final int? finishedAt;

  bool get isRunning => state == 'running';
  bool get isCompleted => state == 'completed';
  bool get isFailed => state == 'failed';
  bool get isFinished => !isRunning;

  double get progress {
    if (total <= 0) return isRunning ? 0 : 1;
    return (completed / total).clamp(0.0, 1.0).toDouble();
  }

  factory TagScanStatus.fromJson(Map<String, dynamic> json) {
    int readInt(dynamic value) {
      if (value is num) return value.toInt();
      return int.tryParse(value?.toString() ?? '') ?? 0;
    }

    final error = json['error'];
    return TagScanStatus(
      jobId: (json['job_id'] ?? '').toString(),
      ruleId: (json['rule_id'] ?? '').toString(),
      tagName: (json['tag_name'] ?? '').toString(),
      state: (json['state'] ?? 'running').toString(),
      total: readInt(json['total']),
      completed: readInt(json['completed']),
      matched: readInt(json['matched']),
      added: readInt(json['added']),
      removed: readInt(json['removed']),
      failed: readInt(json['failed']),
      currentTitle: (json['current_title'] ?? '').toString(),
      error: error == null || error.toString().isEmpty ? null : error.toString(),
      startedAt: readInt(json['started_at']),
      finishedAt: json['finished_at'] == null
          ? null
          : readInt(json['finished_at']),
    );
  }
}
