part of 'node_settings_service.dart';

/// 节点侧按需图片 URL 构造（封面与 EPUB 章节图），统一走 ?sw_auth 查询鉴权。
extension NodeSettingsServiceImageUrls on NodeSettingsService {
  /// 构造远程小说封面的按需 URL（GET /node/novel_cover）。
  ///
  /// 与 buildNodeMediaUrl 同一授权口径：Image.network 注不了自定义请求头，
  /// 摘要放 `?sw_auth=<sha256>` 查询参数；节点侧按 novel_id 反查库内封面路径，
  /// 不接受任意文件路径。节点不存在时返回 null（调用方显示占位）。
  String? buildNodeNovelCoverUrl({
    required String nodeId,
    required String novelId,
    int? width,
    int? cacheBuster,
  }) {
    final node = getNodeById(nodeId);
    if (node == null) return null;
    final normalized = _normalizeBaseUrl(_baseUrlFor(node));
    final params = <String, String>{'novel_id': novelId};
    if (width != null && width > 0) {
      params['width'] = width.toString();
    }
    // 封面被替换后节点按 id 覆盖写同名文件，URL 不变会导致客户端缓存旧图；
    // 用书籍 modified_at 作为缓存版本号拼进 URL
    if (cacheBuster != null && cacheBuster > 0) {
      params['v'] = cacheBuster.toString();
    }
    final digest = _authDigestForUrl(normalized);
    if (digest != null) {
      params[NodeSettingsService._authQueryParamName] = digest;
    }
    final uri = Uri.parse(
      '$normalized/node/novel_cover',
    ).replace(queryParameters: params);
    return uri.toString();
  }

  /// 构造远程 EPUB 章节图片的按需 URL（GET /node/novel_epub_image）。
  ///
  /// 与封面接口同一鉴权口径（`?sw_auth` 摘要），节点按 novel_id 反查书库，
  /// `resource` 是 EPUB 内部图片条目名；`cacheBuster` 取书籍 modified_at，
  /// 避免换书后命中旧图缓存。
  String? buildNodeNovelEpubImageUrl({
    required String nodeId,
    required String novelId,
    required String resource,
    int? cacheBuster,
  }) {
    if (novelId.isEmpty || resource.isEmpty) return null;
    final node = getNodeById(nodeId);
    if (node == null) return null;
    final normalized = _normalizeBaseUrl(_baseUrlFor(node));
    final params = <String, String>{
      'novel_id': novelId,
      'resource': resource,
    };
    if (cacheBuster != null && cacheBuster > 0) {
      params['v'] = cacheBuster.toString();
    }
    final digest = _authDigestForUrl(normalized);
    if (digest != null) {
      params[NodeSettingsService._authQueryParamName] = digest;
    }
    final uri = Uri.parse(
      '$normalized/node/novel_epub_image',
    ).replace(queryParameters: params);
    return uri.toString();
  }
}
