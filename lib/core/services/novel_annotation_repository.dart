import 'dart:convert';

import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/mock/seams/novel_api_seam.dart';

abstract class NovelAnnotationRepository {
  Future<List<NovelAnnotation>> list(String novelId);

  Future<NovelAnnotation> upsert(NovelAnnotation annotation);

  Future<void> delete(String annotationId);
}

class LocalNovelAnnotationRepository implements NovelAnnotationRepository {
  const LocalNovelAnnotationRepository();

  @override
  Future<List<NovelAnnotation>> list(String novelId) async {
    final json = listNovelAnnotations(novelId: novelId);
    return decodeAnnotationList(json);
  }

  @override
  Future<NovelAnnotation> upsert(NovelAnnotation annotation) async {
    final json = upsertNovelAnnotation(
      annotationJson: annotation.toJsonString(),
    );
    return NovelAnnotation.fromJson(jsonDecode(json) as Map<String, dynamic>);
  }

  @override
  Future<void> delete(String annotationId) async {
    if (!deleteNovelAnnotation(annotationId: annotationId)) {
      throw StateError('批注不存在或已删除');
    }
  }
}

class RemoteNovelAnnotationRepository implements NovelAnnotationRepository {
  final NodeSettingsService service;
  final String nodeId;

  const RemoteNovelAnnotationRepository({
    required this.service,
    required this.nodeId,
  });

  @override
  Future<List<NovelAnnotation>> list(String novelId) async {
    final response = await service.callNodeAction(
      nodeId: nodeId,
      action: 'list_novel_annotations',
      params: <String, dynamic>{'novel_id': novelId},
    );
    return decodeAnnotationList(response['data']);
  }

  @override
  Future<NovelAnnotation> upsert(NovelAnnotation annotation) async {
    final response = await service.callNodeAction(
      nodeId: nodeId,
      action: 'upsert_novel_annotation',
      params: <String, dynamic>{'annotation_json': annotation.toJsonString()},
    );
    final data = response['data'];
    if (data is! Map) {
      throw const FormatException('节点返回的批注格式无效');
    }
    return NovelAnnotation.fromJson(Map<String, dynamic>.from(data));
  }

  @override
  Future<void> delete(String annotationId) async {
    await service.callNodeAction(
      nodeId: nodeId,
      action: 'delete_novel_annotation',
      params: <String, dynamic>{'annotation_id': annotationId},
    );
  }
}

List<NovelAnnotation> decodeAnnotationList(Object? value) {
  final source = value is String ? jsonDecode(value) : value;
  if (source is! List) {
    throw const FormatException('批注列表格式无效');
  }
  return source
      .whereType<Map>()
      .map(
        (entry) => NovelAnnotation.fromJson(Map<String, dynamic>.from(entry)),
      )
      .toList();
}
