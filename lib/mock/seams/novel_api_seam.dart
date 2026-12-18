import 'dart:async';
import 'dart:convert';

import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_detection_service.dart';
import 'package:slime_works/core/services/ollama/ollama_models.dart';
import 'package:slime_works/core/services/ollama/ollama_service.dart';
import 'package:slime_works/mock/data/novel_mock_data.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_rust/rust/api/novel_reader.dart'
    show
        KeywordApplyBatchResult,
        KeywordRuleInput,
        NovelDetectionDocument,
        NovelDetectionSample,
        NovelChapter,
        NovelContent,
        NovelFolder,
        NovelMetadata,
        NovelSearchResult,
        ScanBatchResult,
        SearchBatchResult,
        SearchMatch;
import 'package:slime_rust/rust/api/novel_reader.dart' as rust;

export 'package:slime_rust/rust/api/novel_reader.dart'
    show
        KeywordApplyBatchResult,
        KeywordRuleInput,
        NovelChapter,
        NovelContent,
        NovelFolder,
        NovelFormat,
        NovelMetadata,
        NovelSearchResult,
        ScanBatchResult,
        SearchBatchResult,
        SearchMatch;

MockNovelData get _m => MockNovelData.instance;

List<NovelMetadata> scanNovelsFolder({required String folderPath}) {
  if (MockMode.enabled) {
    return <NovelMetadata>[_m.addFromPath('$folderPath/演示书籍.epub')];
  }
  return rust.scanNovelsFolder(folderPath: folderPath);
}

List<NovelMetadata> getAllNovels() {
  if (MockMode.enabled) return List<NovelMetadata>.of(_m.novels);
  return rust.getAllNovels();
}

List<NovelMetadata> addNovel({required List<String> filePaths}) {
  if (MockMode.enabled) {
    return filePaths.map((p) => _m.addFromPath(p)).toList();
  }
  return rust.addNovel(filePaths: filePaths);
}

List<NovelMetadata> addNovelToFolder({
  required List<String> filePaths,
  required String folderId,
}) {
  if (MockMode.enabled) {
    return filePaths.map((p) => _m.addFromPath(p, folderId: folderId)).toList();
  }
  return rust.addNovelToFolder(filePaths: filePaths, folderId: folderId);
}

void removeNovel({required String novelId}) {
  if (MockMode.enabled) {
    _m.remove(novelId);
    return;
  }
  rust.removeNovel(novelId: novelId);
}

void removeNovelWithFile({required String novelId}) {
  if (MockMode.enabled) {
    _m.remove(novelId);
    return;
  }
  rust.removeNovelWithFile(novelId: novelId);
}

/// 清空书库。[clearAiCache] 为 false 时保留 AI 标签缓存，
/// 重新导入同一份文件（按内容 MD5）能直接复用已解析好的类型标签。
void clearAllNovels({required bool clearAiCache}) {
  if (MockMode.enabled) {
    _m.novels.clear();
    return;
  }
  rust.clearAllNovels(clearAiCache: clearAiCache);
}

Future<String> getNovelRecommendations({
  required int offset,
  required int limit,
}) async {
  if (MockMode.enabled) {
    return jsonEncode(<String, dynamic>{
      'items': const <Map<String, dynamic>>[],
      'offset': offset,
      'limit': limit,
      'total': 0,
      'has_more': false,
    });
  }
  return rust.getNovelRecommendations(
    offset: BigInt.from(offset),
    limit: BigInt.from(limit),
  );
}

Future<NovelContent> getNovelContent({required String filePath}) async {
  if (MockMode.enabled) {
    final content = _m.contents[filePath];
    if (content != null) return content;
    final meta = _m.addFromPath(filePath);
    return _m.contents[meta.filePath]!;
  }
  return rust.getNovelContent(filePath: filePath);
}

/// 只取章节数，不把整本正文序列化回 Dart。
Future<int> countNovelChapters({required String filePath}) async {
  if (MockMode.enabled) {
    final content = await getNovelContent(filePath: filePath);
    return content.chapters.length;
  }
  return rust.countNovelChapters(filePath: filePath);
}

Future<NovelDetectionDocument> sampleNovelForDetection({
  required String filePath,
  required String title,
  String? author,
  required BigInt maxSampleChars,
  required BigInt maxSamples,
}) async {
  if (MockMode.enabled) {
    final content = _m.contents[filePath];
    final chapters = content?.chapters ?? const <NovelChapter>[];
    final limit = maxSampleChars.toInt();
    final samples = <int>{0, chapters.length ~/ 2, chapters.length - 1}
        .where((index) => index >= 0 && index < chapters.length)
        .take(maxSamples.toInt())
        .map((index) {
          final chapter = chapters[index];
          final text = (chapter.content ?? '').trim();
          return NovelDetectionSample(
            chapterIndex: chapter.index,
            chapterTitle: chapter.title,
            position: index == 0
                ? '（开头）'
                : index == chapters.length - 1
                ? '（结尾）'
                : '（中部）',
            content: text.length > limit ? text.substring(0, limit) : text,
          );
        })
        .toList();
    return NovelDetectionDocument(
      title: title,
      author: author,
      totalChapters: BigInt.from(chapters.length),
      sampledChapters: BigInt.from(samples.length),
      samples: samples,
    );
  }
  return rust.sampleNovelForDetection(
    filePath: filePath,
    title: title,
    author: author,
    maxSampleChars: maxSampleChars,
    maxSamples: maxSamples,
  );
}

Future<String> getChapterContent({
  required String filePath,
  required BigInt chapterIndex,
}) async {
  if (MockMode.enabled) {
    final content = _m.contents[filePath];
    if (content == null) return '演示章节内容尚未生成。';
    final i = chapterIndex.toInt();
    if (i < 0 || i >= content.chapters.length) return '';
    return content.chapters[i].content ?? '';
  }
  return rust.getChapterContent(filePath: filePath, chapterIndex: chapterIndex);
}

Future<List<SearchMatch>> searchInNovel({
  required String filePath,
  required String keyword,
}) async {
  if (MockMode.enabled) {
    final novel = _m.byPath(filePath);
    if (novel == null) return const <SearchMatch>[];
    return _m.searchIn(novel, keyword);
  }
  return rust.searchInNovel(filePath: filePath, keyword: keyword);
}

void updateReadingProgress({
  required String novelId,
  required double progress,
}) {
  if (MockMode.enabled) {
    _m.updateProgress(novelId, progress);
    return;
  }
  rust.updateReadingProgress(novelId: novelId, progress: progress);
}

NovelFolder createFolder({required String name}) {
  if (MockMode.enabled) return _m.createFolder(name);
  return rust.createFolder(name: name);
}

NovelFolder createChildFolder({
  required String name,
  required String parentId,
}) {
  if (MockMode.enabled) return _m.createFolder(name, parentId: parentId);
  return rust.createChildFolder(name: name, parentId: parentId);
}

List<NovelFolder> getAllFolders() {
  if (MockMode.enabled) return List<NovelFolder>.of(_m.folders);
  return rust.getAllFolders();
}

List<NovelFolder> getChildFolders({required String parentId}) {
  if (MockMode.enabled) return _m.childFolders(parentId);
  return rust.getChildFolders(parentId: parentId);
}

void deleteFolder({required String folderId}) {
  if (MockMode.enabled) {
    _m.deleteFolder(folderId);
    return;
  }
  rust.deleteFolder(folderId: folderId);
}

void deleteFolderWithNovels({required String folderId}) {
  if (MockMode.enabled) {
    _m.deleteFolder(folderId, withNovels: true);
    return;
  }
  rust.deleteFolderWithNovels(folderId: folderId);
}

void moveNovelToFolder({required String novelId, String? folderId}) {
  if (MockMode.enabled) {
    _m.moveNovel(novelId, folderId);
    return;
  }
  rust.moveNovelToFolder(novelId: novelId, folderId: folderId);
}

/// 按需补生成文件夹合成封面缓存（缓存缺失时触发；异步执行不阻塞 UI）。
Future<void> ensureNovelFolderCovers({required List<String> folderIds}) async {
  if (MockMode.enabled || folderIds.isEmpty) return;
  await rust.ensureNovelFolderCovers(folderIds: folderIds);
}

void updateNovelOrder({required String novelId, required int order}) {
  if (MockMode.enabled) return;
  rust.updateNovelOrder(novelId: novelId, order: order);
}

void batchUpdateNovelOrders({required List<String> novelIds}) {
  if (MockMode.enabled) return;
  rust.batchUpdateNovelOrders(novelIds: novelIds);
}

void renameNovel({required String novelId, required String title}) {
  if (MockMode.enabled) {
    _m.rename(novelId, title);
    return;
  }
  rust.renameNovel(novelId: novelId, title: title);
}

void setNovelFavorite({required String novelId, required bool isFavorite}) {
  if (MockMode.enabled) {
    _m.setFavorite(novelId, isFavorite);
    return;
  }
  rust.setNovelFavorite(novelId: novelId, isFavorite: isFavorite);
}

String listNovelAnnotations({required String novelId}) {
  if (MockMode.enabled) {
    final annotations = _m.annotationsFor(novelId);
    return jsonEncode(
      annotations.map((annotation) => annotation.toJson()).toList(),
    );
  }
  return rust.listNovelAnnotations(novelId: novelId);
}

String upsertNovelAnnotation({required String annotationJson}) {
  if (MockMode.enabled) {
    final annotation = NovelAnnotation.fromJson(
      jsonDecode(annotationJson) as Map<String, dynamic>,
    );
    return jsonEncode(_m.upsertAnnotation(annotation).toJson());
  }
  return rust.upsertNovelAnnotation(annotationJson: annotationJson);
}

bool deleteNovelAnnotation({required String annotationId}) {
  if (MockMode.enabled) return _m.deleteAnnotation(annotationId);
  return rust.deleteNovelAnnotation(annotationId: annotationId);
}

void updateNovelTags({required String novelId, required List<String> tags}) {
  if (MockMode.enabled) {
    _m.updateTags(novelId, tags);
    return;
  }
  rust.updateNovelTags(novelId: novelId, tags: tags);
}

Future<void> updateNovelCover({
  required String novelId,
  required String imagePath,
}) async {
  if (MockMode.enabled) {
    _m.updateCover(novelId, imagePath);
    return;
  }
  await rust.updateNovelCover(novelId: novelId, imagePath: imagePath);
}

void updateNovelAuthor({required String novelId, required String author}) {
  if (MockMode.enabled) {
    _m.updateInfo(novelId, author: author);
    return;
  }
  rust.updateNovelAuthor(novelId: novelId, author: author);
}

void updateNovelNotes({required String novelId, required String notes}) {
  if (MockMode.enabled) {
    _m.updateInfo(novelId, notes: notes);
    return;
  }
  rust.updateNovelNotes(novelId: novelId, notes: notes);
}

void updateNovelInfo({
  required String novelId,
  String? title,
  String? author,
  String? notes,
  List<String>? tags,
}) {
  if (MockMode.enabled) {
    _m.updateInfo(
      novelId,
      title: title,
      author: author,
      notes: notes,
      tags: tags,
    );
    return;
  }
  rust.updateNovelInfo(
    novelId: novelId,
    title: title,
    author: author,
    notes: notes,
    tags: tags,
  );
}

void clearNovelCache({required String filePath}) {
  if (MockMode.enabled) return;
  rust.clearNovelCache(filePath: filePath);
}

void renameFolder({required String folderId, required String name}) {
  if (MockMode.enabled) {
    _m.renameFolder(folderId, name);
    return;
  }
  rust.renameFolder(folderId: folderId, name: name);
}

void batchUpdateFolderOrders({required List<String> folderIds}) {
  if (MockMode.enabled) return;
  rust.batchUpdateFolderOrders(folderIds: folderIds);
}

void cancelSearch() {
  if (MockMode.enabled) return;
  rust.cancelSearch();
}

Set<String>? _mockFolderScope(String? folderId) {
  if (folderId == null || folderId.isEmpty) return null;
  final children = <String, List<String>>{};
  for (final folder in _m.folders) {
    final parentId = folder.parentId;
    if (parentId == null || parentId.isEmpty) continue;
    (children[parentId] ??= <String>[]).add(folder.id);
  }
  final scope = <String>{folderId};
  final stack = <String>[folderId];
  while (stack.isNotEmpty) {
    final current = stack.removeLast();
    for (final child in children[current] ?? const <String>[]) {
      if (scope.add(child)) stack.add(child);
    }
  }
  return scope;
}

List<NovelMetadata> _mockNovelsInScope(String? folderId) {
  final scope = _mockFolderScope(folderId);
  if (scope == null) return _m.novels;
  return _m.novels
      .where((n) => n.folderId != null && scope.contains(n.folderId))
      .toList();
}

Future<List<SearchBatchResult>> searchInAllNovelsBatched({
  required String keyword,
  required BigInt batchSize,
  String? folderId,
}) async {
  if (MockMode.enabled) {
    final books = _mockNovelsInScope(folderId);
    final results = <NovelSearchResult>[];
    for (final novel in books) {
      final hits = _m.searchIn(novel, keyword);
      if (hits.isNotEmpty) {
        results.add(
          NovelSearchResult(novel: novel, matchCount: BigInt.from(hits.length)),
        );
      }
    }
    return <SearchBatchResult>[
      SearchBatchResult(
        results: results,
        completed: BigInt.from(books.length),
        total: BigInt.from(books.length),
        isFinished: true,
      ),
    ];
  }
  return rust.searchInAllNovelsBatched(
    keyword: keyword,
    batchSize: batchSize,
    folderId: folderId,
  );
}

Future<List<NovelSearchResult>> searchInAllNovels({
  required String keyword,
  String? folderId,
}) async {
  if (MockMode.enabled) {
    return _mockNovelsInScope(folderId)
        .where((n) => _m.searchIn(n, keyword).isNotEmpty)
        .map(
          (n) => NovelSearchResult(
            novel: n,
            matchCount: BigInt.from(_m.searchIn(n, keyword).length),
          ),
        )
        .toList();
  }
  return rust.searchInAllNovels(keyword: keyword, folderId: folderId);
}

Future<List<ScanBatchResult>> scanNovelsFolderBatched({
  required String folderPath,
  required BigInt batchSize,
}) async {
  if (MockMode.enabled) {
    final added = <NovelMetadata>[_m.addFromPath('$folderPath/演示书籍.epub')];
    return <ScanBatchResult>[
      ScanBatchResult(
        novels: added,
        completed: BigInt.one,
        total: BigInt.one,
        isFinished: true,
      ),
    ];
  }
  return rust.scanNovelsFolderBatched(
    folderPath: folderPath,
    batchSize: batchSize,
  );
}

Future<List<String>> organizeNovelsBySourcePath({
  required List<String> filePaths,
  required String scanRoot,
  String? targetFolderId,
}) async {
  if (MockMode.enabled) {
    final parts = scanRoot.replaceAll('\\', '/').split('/');
    var parentId = targetFolderId;
    for (final part in parts.where((part) => part.isNotEmpty)) {
      final existing = _m.folders
          .where((folder) => folder.parentId == parentId && folder.name == part)
          .firstOrNull;
      final folder = existing ?? _m.createFolder(part, parentId: parentId);
      parentId = folder.id;
    }
    for (final novel in _m.novels) {
      if (filePaths.contains(novel.filePath)) _m.moveNovel(novel.id, parentId);
    }
    return _m.novels
        .where((novel) => filePaths.contains(novel.filePath))
        .map((novel) => novel.id)
        .toList();
  }
  return await rust.organizeNovelsBySourcePath(
    filePaths: filePaths,
    scanRoot: scanRoot,
    targetFolderId: targetFolderId,
  );
}

Future<KeywordApplyBatchResult> applyKeywordRulesToAllNovelsBatch({
  required List<KeywordRuleInput> rules,
  required BigInt start,
  required BigInt batchSize,
}) async {
  if (MockMode.enabled) {
    var updated = 0;
    for (final novel in List<NovelMetadata>.of(_m.novels)) {
      final tags = <String>{...novel.tags};
      for (final rule in rules) {
        if (novel.title.contains(rule.keyword)) tags.add(rule.tag);
      }
      if (tags.length != novel.tags.length) {
        _m.updateTags(novel.id, tags.toList());
        updated++;
      }
    }
    return KeywordApplyBatchResult(
      completed: BigInt.from(_m.novels.length),
      total: BigInt.from(_m.novels.length),
      updated: BigInt.from(updated),
      isFinished: true,
    );
  }
  return rust.applyKeywordRulesToAllNovelsBatch(
    rules: rules,
    start: start,
    batchSize: batchSize,
  );
}

final _mockNovelAiTasks = <String, Map<String, dynamic>>{};
final _mockNovelAiModels = <String, Map<String, dynamic>>{};
var _mockNovelAiTaskSequence = 0;

NovelAiTaskSnapshot createNovelAiTask({
  required List<String> novelIds,
  required Map<String, dynamic> model,
  bool ignoreCache = false,
}) {
  if (!MockMode.enabled) {
    return NovelAiTaskSnapshot.fromJson(
      jsonDecode(
            rust.createNovelAiTask(
              inputJson: jsonEncode(<String, dynamic>{
                'novel_ids': novelIds,
                'model': model,
                'ignore_cache': ignoreCache,
              }),
            ),
          )
          as Map<String, dynamic>,
    );
  }
  final ids = novelIds.toSet().toList();
  final novels = ids.map(_m.byId).toList();
  if (novels.any((novel) => novel == null)) {
    throw StateError('小说不存在或已被删除');
  }
  final now = DateTime.now().toUtc();
  final task = <String, dynamic>{
    'id': 'mock-ai-${now.microsecondsSinceEpoch}-${++_mockNovelAiTaskSequence}',
    'status': 'running',
    'created_at': now.toIso8601String(),
    'updated_at': now.toIso8601String(),
    'total_books': novels.length,
    'completed_books': 0,
    'failed_books': 0,
    'total_samples': 0,
    'completed_samples': 0,
    'current_title': novels.first!.title,
    'model_label': '${model['model_name']}',
    'items': <Map<String, dynamic>>[
      for (final novel in novels)
        <String, dynamic>{
          'novel_id': novel!.id,
          'title': novel.title,
          'status': 'pending',
          'total_samples': 0,
          'completed_samples': 0,
          'error': null,
        },
    ],
  };
  _mockNovelAiTasks[task['id'] as String] = task;
  _mockNovelAiModels[task['id'] as String] = model;
  final snapshot = NovelAiTaskSnapshot.fromJson(<String, dynamic>{
    'task': task,
  });
  unawaited(_runMockNovelAiTask(task, model));
  return snapshot;
}

List<NovelAiTaskSnapshot> listNovelAiTasks() {
  if (!MockMode.enabled) {
    final decoded = jsonDecode(rust.listNovelAiTasks()) as List<dynamic>;
    return decoded
        .whereType<Map>()
        .map(
          (task) =>
              NovelAiTaskSnapshot.fromJson(Map<String, dynamic>.from(task)),
        )
        .toList();
  }
  return _mockNovelAiTasks.values
      .map(
        (task) => NovelAiTaskSnapshot.fromJson(<String, dynamic>{'task': task}),
      )
      .toList();
}

NovelAiTaskSnapshot getNovelAiTask({required String taskId}) {
  if (!MockMode.enabled) {
    return NovelAiTaskSnapshot.fromJson(
      jsonDecode(rust.getNovelAiTask(taskId: taskId)) as Map<String, dynamic>,
    );
  }
  final task = _mockNovelAiTasks[taskId];
  if (task == null) throw StateError('AI 解析任务不存在');
  return NovelAiTaskSnapshot.fromJson(<String, dynamic>{'task': task});
}

NovelAiTaskSnapshot pauseNovelAiTask({required String taskId}) {
  if (!MockMode.enabled) {
    return NovelAiTaskSnapshot.fromJson(
      jsonDecode(rust.pauseNovelAiTask(taskId: taskId)) as Map<String, dynamic>,
    );
  }
  final task = _mockNovelAiTasks[taskId];
  if (task == null) throw StateError('AI 解析任务不存在');
  if (task['status'] == 'queued' || task['status'] == 'running') {
    task['status'] = 'paused';
    for (final item in (task['items'] as List).cast<Map<String, dynamic>>()) {
      if (item['status'] == 'running') item['status'] = 'pending';
    }
    _saveMockNovelAiTask(task);
  }
  return NovelAiTaskSnapshot.fromJson(<String, dynamic>{'task': task});
}

NovelAiTaskSnapshot resumeNovelAiTask({required String taskId}) {
  if (!MockMode.enabled) {
    return NovelAiTaskSnapshot.fromJson(
      jsonDecode(rust.resumeNovelAiTask(taskId: taskId))
          as Map<String, dynamic>,
    );
  }
  final task = _mockNovelAiTasks[taskId];
  if (task == null) throw StateError('AI 解析任务不存在');
  if (task['status'] == 'paused') {
    task['status'] = 'running';
    _saveMockNovelAiTask(task);
    final model = _mockNovelAiModels[taskId];
    if (model != null) unawaited(_runMockNovelAiTask(task, model));
  }
  return NovelAiTaskSnapshot.fromJson(<String, dynamic>{'task': task});
}

void _saveMockNovelAiTask(Map<String, dynamic> task) {
  final items = (task['items'] as List).cast<Map<String, dynamic>>();
  task['completed_books'] = items
      .where((item) => item['status'] == 'succeeded')
      .length;
  task['failed_books'] = items
      .where((item) => item['status'] == 'failed')
      .length;
  task['total_samples'] = items.fold<int>(
    0,
    (sum, item) => sum + (item['total_samples'] as int? ?? 0),
  );
  task['completed_samples'] = items.fold<int>(
    0,
    (sum, item) => sum + (item['completed_samples'] as int? ?? 0),
  );
  task['current_title'] = items
      .where((item) => item['status'] == 'running')
      .map((item) => item['title'] as String? ?? '')
      .firstOrNull;
  task['updated_at'] = DateTime.now().toUtc().toIso8601String();
}

Future<void> _runMockNovelAiTask(
  Map<String, dynamic> task,
  Map<String, dynamic> model,
) async {
  final service = NovelDetectionService(getIt.get<OllamaService>());
  final option = OllamaModelOption(
    model: OllamaModel(name: model['model_name'] as String),
    server: OllamaServer(
      url: model['server_url'] as String,
      apiKey: model['api_key'] as String?,
    ),
  );
  try {
    for (final rawItem
        in (task['items'] as List).cast<Map<String, dynamic>>()) {
      if (task['status'] == 'paused') return;
      if (rawItem['status'] == 'succeeded') continue;
      final novel = _m.byId(rawItem['novel_id'] as String);
      if (novel == null) throw StateError('小说不存在或已被删除');
      rawItem['status'] = 'running';
      _saveMockNovelAiTask(task);
      try {
        final document = await sampleNovelForDetection(
          filePath: novel.filePath,
          title: novel.title,
          author: novel.author,
          maxSampleChars: BigInt.from(1200),
          maxSamples: BigInt.from(24),
        );
        final samples = document.samples;
        rawItem['total_samples'] = samples.length;
        rawItem['completed_samples'] = 0;
        _saveMockNovelAiTask(task);
        final detected = await service.detect(
          input: NovelDetectionInput(
            title: document.title,
            author: document.author,
            totalChapters: document.totalChapters.toInt(),
            samples: samples
                .map(
                  (sample) => NovelDetectionSampleInput(
                    chapterIndex: sample.chapterIndex.toInt(),
                    chapterTitle: sample.chapterTitle,
                    position: sample.position,
                    content: sample.content,
                  ),
                )
                .toList(),
          ),
          model: option,
          onProgress: (completed, total) {
            rawItem['completed_samples'] = completed;
            _saveMockNovelAiTask(task);
          },
        );
        final tags =
            novel.tags
                .where(
                  (tag) =>
                      tag != kNovelReviewTag &&
                      tag != '待人工审核' &&
                      !tag.startsWith('类型:') &&
                      !kNovelGenres.contains(tag),
                )
                .toList()
              ..addAll(detected.tags);
        _m.updateTags(novel.id, tags);
        rawItem['status'] = 'succeeded';
        rawItem['completed_samples'] = samples.length;
      } catch (error) {
        rawItem['status'] = 'failed';
        rawItem['error'] = error.toString();
      }
      _saveMockNovelAiTask(task);
    }
    if (task['status'] == 'paused') return;
    task['status'] = (task['failed_books'] as int) == 0
        ? 'succeeded'
        : 'partial_failed';
    _saveMockNovelAiTask(task);
  } catch (error) {
    task['status'] = 'failed';
    _saveMockNovelAiTask(task);
  }
}
