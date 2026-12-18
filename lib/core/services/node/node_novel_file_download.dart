part of 'node_settings_service.dart';

/// 节点侧小说原文件下载（GET /node/novel_file），用于客户端离线缓存书籍。
extension NodeSettingsServiceNovelFileDownload on NodeSettingsService {
  /// 构造远程小说文件下载 URL；与封面接口同口径：`?sw_auth` 放查询摘要。
  /// 未知节点返回 null，由调用方提示节点不可用。
  String? buildNodeNovelFileUrl({
    required String nodeId,
    required String novelId,
  }) {
    final node = getNodeById(nodeId);
    if (node == null) return null;
    final normalized = _normalizeBaseUrl(_baseUrlFor(node));
    final params = <String, String>{'novel_id': novelId};
    final digest = _authDigestForUrl(normalized);
    if (digest != null) {
      params[NodeSettingsService._authQueryParamName] = digest;
    }
    return Uri.parse(
      '$normalized/node/novel_file',
    ).replace(queryParameters: params).toString();
  }

  /// 流式下载节点上的小说文件到本地路径，并按已接收字节回调进度。
  ///
  /// 节点按 novel_id 反查库内文件，接受任意已入库书籍；下载不完整时删除残片
  /// 并抛错，避免把半本书当成已缓存。
  Future<void> downloadNodeNovelFileTo({
    required String nodeId,
    required String novelId,
    required String savePath,
    void Function(int received, int total)? onProgress,
  }) async {
    final url = buildNodeNovelFileUrl(nodeId: nodeId, novelId: novelId);
    if (url == null) throw StateError('节点不存在: $nodeId');
    final file = File(savePath);
    await file.parent.create(recursive: true);
    final response = await _dio.get<ResponseBody>(
      url,
      options: Options(
        responseType: ResponseType.stream,
        receiveTimeout: const Duration(minutes: 30),
      ),
    );
    final body = response.data;
    if (body == null) {
      throw StateError('节点返回空文件');
    }
    final total =
        int.tryParse(response.headers.value('content-length') ?? '') ?? 0;
    final sink = file.openWrite();
    var received = 0;
    try {
      await for (final chunk in body.stream) {
        sink.add(chunk);
        received += chunk.length;
        onProgress?.call(received, total);
      }
      await sink.flush();
    } finally {
      await sink.close();
    }
    if (total > 0 && received != total) {
      try {
        await file.delete();
      } catch (_) {}
      throw StateError('下载不完整（$received/$total 字节）');
    }
  }
}
