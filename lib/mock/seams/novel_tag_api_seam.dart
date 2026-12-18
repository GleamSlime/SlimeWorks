import 'dart:convert';

import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_rust/rust/api/novel_reader.dart' as rust;

MockNovelData get _m => MockNovelData.instance;

final Map<String, Map<String, dynamic>> _mockTagRules =
    <String, Map<String, dynamic>>{};
String? _mockLastTagScanJobId;
Map<String, dynamic>? _mockLastTagScanStatus;
int _mockTagRuleSequence = 0;

/// 列出书库标签规则（返回规则 JSON 数组）。
Future<String> listNovelTagRules() async {
  if (MockMode.enabled) {
    return jsonEncode(_mockTagRules.values.toList());
  }
  return rust.listNovelTagRules();
}

/// 保存书库标签规则（新建或编辑，返回规则 JSON）。
Future<String> saveNovelTagRule({required String ruleJson}) async {
  if (MockMode.enabled) {
    final decoded = jsonDecode(ruleJson);
    final rule = Map<String, dynamic>.from(decoded as Map);
    var id = (rule['id'] ?? '').toString().trim();
    if (id.isEmpty) {
      id = 'mock-tag-${++_mockTagRuleSequence}';
    }
    rule['id'] = id;
    final keywords = rule['keywords'];
    rule['keywords'] = keywords is Iterable
        ? keywords
              .map((item) => item.toString().trim())
              .where((item) => item.isNotEmpty)
              .toList()
        : <String>[];
    _mockTagRules[id] = rule;
    return jsonEncode(rule);
  }
  return rust.saveNovelTagRule(ruleJson: ruleJson);
}

/// 删除书库标签规则并移除书籍上的同名标签（返回受影响书籍数）。
Future<int> deleteNovelTagRule({required String ruleId}) async {
  if (MockMode.enabled) {
    final rule = _mockTagRules.remove(ruleId);
    if (rule == null) {
      throw StateError('标签规则不存在: $ruleId');
    }
    final tagName = (rule['name'] ?? '').toString();
    var removed = 0;
    for (final novel in List.of(_m.novels)) {
      if (!novel.tags.contains(tagName)) continue;
      _m.updateTags(
        novel.id,
        novel.tags.where((tag) => tag != tagName).toList(),
      );
      removed++;
    }
    return removed;
  }
  return rust.deleteNovelTagRule(ruleId: ruleId);
}

/// 启动全库标签扫描任务（模拟模式下同步完成）。
Future<String> startNovelTagScan({required String ruleId}) async {
  if (MockMode.enabled) {
    final rule = _mockTagRules[ruleId];
    if (rule == null) {
      throw StateError('标签规则不存在: $ruleId');
    }
    final tagName = (rule['name'] ?? '').toString();
    final regexText = (rule['regex'] ?? '').toString().trim();
    final keywords = (rule['keywords'] as List<dynamic>? ?? const <dynamic>[])
        .map((item) => item.toString().trim().toLowerCase())
        .where((item) => item.isNotEmpty)
        .toList();
    final regex = regexText.isEmpty
        ? null
        : RegExp(regexText, caseSensitive: false);
    var matched = 0;
    var added = 0;
    var removed = 0;
    final novels = List.of(_m.novels);
    for (final novel in novels) {
      final content = _m.contents[novel.filePath];
      final text = content == null
          ? novel.title
          : content.chapters
                .map((chapter) => '${chapter.title}\n${chapter.content}')
                .join('\n');
      final lowered = text.toLowerCase();
      final isMatch =
          (regex?.hasMatch(text) ?? false) ||
          keywords.any((keyword) => lowered.contains(keyword));
      final hasTag = novel.tags.contains(tagName);
      if (isMatch) matched++;
      if (isMatch && !hasTag) {
        _m.updateTags(novel.id, <String>[...novel.tags, tagName]);
        added++;
      } else if (!isMatch && hasTag) {
        _m.updateTags(
          novel.id,
          novel.tags.where((tag) => tag != tagName).toList(),
        );
        removed++;
      }
    }
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final jobId = 'mock-tag-scan-${++_mockTagRuleSequence}';
    _mockLastTagScanJobId = jobId;
    _mockLastTagScanStatus = <String, dynamic>{
      'job_id': jobId,
      'rule_id': ruleId,
      'tag_name': tagName,
      'state': 'completed',
      'total': novels.length,
      'completed': novels.length,
      'matched': matched,
      'added': added,
      'removed': removed,
      'failed': 0,
      'current_title': novels.isEmpty ? '' : novels.last.title,
      'error': null,
      'started_at': now,
      'finished_at': now,
    };
    return jsonEncode(_mockLastTagScanStatus);
  }
  return rust.startNovelTagScan(ruleId: ruleId);
}

/// 查询标签扫描进度（无任务返回 `null` JSON）。
Future<String> getNovelTagScanStatus({String? jobId}) async {
  if (MockMode.enabled) {
    final status = _mockLastTagScanStatus;
    if (status == null) return 'null';
    if (jobId != null && jobId.isNotEmpty && _mockLastTagScanJobId != jobId) {
      return 'null';
    }
    return jsonEncode(status);
  }
  return rust.getNovelTagScanStatus(jobId: jobId);
}
