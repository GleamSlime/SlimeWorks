import 'node_protocol.dart';
import 'node_settings_service.dart';
import 'node_transport.dart';

/// 构造远程书库文件夹合成封面的 URL（GET /node/novel_folder_cover）。
///
/// 与 `buildNodeNovelCoverUrl` 同一授权口径：`Image.network` 注不了自定义
/// 请求头，摘要放 `?sw_auth=<sha256>` 查询参数。节点只在扫描/导入/内容变更时
/// 刷新缓存，因此一张文件夹卡只发一次网络请求，不再逐本拉 6 张封面。
String? buildNodeNovelFolderCoverUrl(
  NodeSettingsService service, {
  required String nodeId,
  required String folderId,
  int? cacheBuster,
}) {
  if (folderId.isEmpty) return null;
  final node = service.getNodeById(nodeId);
  if (node == null) return null;
  final normalized = NodeUrls.normalize(service.getNodeEffectiveBaseUrl(nodeId));
  if (normalized.isEmpty) return null;
  final params = <String, String>{'folder_id': folderId};
  // 节点重写缓存文件后 cover_version 变化，拼进 URL 让客户端图片缓存失效
  if (cacheBuster != null && cacheBuster > 0) {
    params['v'] = cacheBuster.toString();
  }
  final authCode = service.authCodeForUrl(normalized);
  if (authCode != null && authCode.isNotEmpty) {
    params[NodeAuth.queryParamName] = NodeSettingsService.authCodeDigest(
      authCode,
    );
  }
  return Uri.parse(
    '$normalized/node/novel_folder_cover',
  ).replace(queryParameters: params).toString();
}
