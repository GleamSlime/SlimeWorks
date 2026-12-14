import 'package:get/get.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/services/novel_annotation_repository.dart';

class NovelAnnotationController extends GetxController {
  final NovelAnnotationRepository repository;
  final String novelId;

  final annotations = <NovelAnnotation>[].obs;
  final isLoading = false.obs;
  final isWorking = false.obs;
  final errorMessage = ''.obs;
  final jumpTarget = Rxn<NovelAnnotation>();
  final annotationActivation = Rxn<NovelAnnotation>();

  ReaderAnnotationSelection? pendingSelection;

  /// 选区是否仍在交互。普通字段不驱动 UI，只供阅读器暂停空闲沉浸计时。
  final selectionActive = false.obs;
  String? selectedAnnotationId;
  int _mutationVersion = 0;

  NovelAnnotationController({required this.repository, required this.novelId});

  int get count => annotations.length;

  List<NovelAnnotation> forChapter(int chapterIndex) {
    return annotations
        .where((annotation) => annotation.chapterIndex == chapterIndex)
        .toList();
  }

  Future<void> load() async {
    if (isLoading.value) return;
    isLoading.value = true;
    errorMessage.value = '';
    try {
      final version = _mutationVersion;
      final loaded = await repository.list(novelId);
      if (version == _mutationVersion) _replaceAll(loaded);
    } catch (error) {
      errorMessage.value = error.toString();
      rethrow;
    } finally {
      isLoading.value = false;
    }
  }

  void setSelection(ReaderAnnotationSelection? selection) {
    pendingSelection = selection?.trimmed();
    selectionActive.value = pendingSelection != null;
  }

  void clearSelection() {
    pendingSelection = null;
    selectionActive.value = false;
  }

  void requestJump(NovelAnnotation annotation) {
    jumpTarget.value = annotation;
  }

  void activateAnnotation(NovelAnnotation annotation) {
    annotationActivation.value = annotation;
  }

  Future<NovelAnnotation> createBookmark() async {
    final selection = pendingSelection;
    if (selection == null) throw StateError('请先选择正文');
    final annotation = await _create(
      selection: selection,
      kind: NovelAnnotationKind.bookmark,
      color: 0xFFBA69C0,
    );
    clearSelection();
    return annotation;
  }

  Future<NovelAnnotation> createHighlight(int color) async {
    final selection = pendingSelection;
    if (selection == null) throw StateError('请先选择正文');
    final annotation = await _create(
      selection: selection,
      kind: NovelAnnotationKind.highlight,
      color: color,
    );
    clearSelection();
    return annotation;
  }

  Future<NovelAnnotation> createThought({
    required int color,
    required String note,
  }) async {
    final selection = pendingSelection;
    if (selection == null) throw StateError('请先选择正文');
    final text = note.trim();
    if (text.isEmpty) throw StateError('想法不能为空');
    final annotation = await _create(
      selection: selection,
      kind: NovelAnnotationKind.thought,
      color: color,
      note: text,
    );
    clearSelection();
    return annotation;
  }

  Future<NovelAnnotation> updateThought({
    required String annotationId,
    required String note,
  }) async {
    final current = _find(annotationId);
    final text = note.trim();
    if (text.isEmpty) throw StateError('想法不能为空');
    return _save(
      current.copyWith(note: text, updatedAt: DateTime.now().toUtc()),
    );
  }

  Future<NovelAnnotation> updateColor({
    required String annotationId,
    required int color,
  }) async {
    final current = _find(annotationId);
    if (current.kind == NovelAnnotationKind.bookmark) {
      throw StateError('书签使用固定颜色');
    }
    return _save(
      current.copyWith(color: color, updatedAt: DateTime.now().toUtc()),
    );
  }

  Future<void> delete(String annotationId) async {
    try {
      isWorking.value = true;
      errorMessage.value = '';
      await repository.delete(annotationId);
      _mutationVersion++;
      annotations.removeWhere((annotation) => annotation.id == annotationId);
      if (selectedAnnotationId == annotationId) selectedAnnotationId = null;
    } catch (error) {
      errorMessage.value = error.toString();
      rethrow;
    } finally {
      isWorking.value = false;
    }
  }

  Future<NovelAnnotation> _create({
    required ReaderAnnotationSelection selection,
    required NovelAnnotationKind kind,
    required int color,
    String? note,
  }) {
    final now = DateTime.now().toUtc();
    return _save(
      NovelAnnotation(
        id: '',
        novelId: novelId,
        chapterId: selection.chapterId,
        chapterIndex: selection.chapterIndex,
        start: selection.start,
        end: selection.end,
        quote: selection.quote,
        kind: kind,
        color: color,
        note: note,
        createdAt: now,
        updatedAt: now,
      ),
    );
  }

  Future<NovelAnnotation> _save(NovelAnnotation annotation) async {
    try {
      isWorking.value = true;
      errorMessage.value = '';
      final saved = await repository.upsert(annotation);
      _mutationVersion++;
      final index = annotations.indexWhere((entry) => entry.id == saved.id);
      if (index >= 0) {
        annotations[index] = saved;
      } else {
        annotations.add(saved);
      }
      _sort();
      selectedAnnotationId = saved.id;
      return saved;
    } catch (error) {
      errorMessage.value = error.toString();
      rethrow;
    } finally {
      isWorking.value = false;
    }
  }

  NovelAnnotation _find(String id) {
    for (final annotation in annotations) {
      if (annotation.id == id) return annotation;
    }
    throw StateError('批注不存在或已删除');
  }

  void _replaceAll(List<NovelAnnotation> loaded) {
    annotations
      ..clear()
      ..addAll(loaded);
    _sort();
  }

  void _sort() {
    annotations.sort((a, b) {
      final chapter = a.chapterIndex.compareTo(b.chapterIndex);
      if (chapter != 0) return chapter;
      final start = a.start.compareTo(b.start);
      if (start != 0) return start;
      return a.createdAt.compareTo(b.createdAt);
    });
  }
}
