/// 远程书库列表分页拉取。
///
/// 新版节点支持 `limit`/`offset` 与 `folder_id`（按文件夹懒加载，避免整库遍历）；
/// 旧节点忽略 `folder_id` 仍返回混合文件夹的全量书籍：检测到范围外的书后
/// 自动切换回全量分页，保证不会只返回第一页的 200 本。
/// 若旧节点恰好整页大小后重复返回同一页，用首条 id 去重兜底避免死循环。
Future<List<Map<String, dynamic>>> fetchPagedNodeNovels(
  Future<Map<String, dynamic>> Function(
    String action,
    Map<String, dynamic> params,
  ) callNode, {
  String? folderId,
}) async {
  // 按文件夹拉取时先用小页，旧节点忽略 folder_id 时首屏数据量可控；
  // 一旦发现返回了范围外的书，说明旧节点无法按文件夹过滤，切换回 2000 全量分页，
  // 保证不会把书库截断成 200 本。
  var effectiveFolderId = folderId;
  var pageSize = folderId == null ? 2000 : 200;
  final novels = <Map<String, dynamic>>[];
  final seenIds = <String>{};
  var offset = 0;
  while (true) {
    final response = await callNode('list_novels', <String, dynamic>{
      'with_cover': false,
      'limit': pageSize,
      'offset': offset,
      'folder_id': ?effectiveFolderId,
    });
    final data = response['data'];
    if (data is! List) return novels;
    final page = data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final firstId = page.isEmpty ? null : page.first['id'];
    if (firstId is String && seenIds.contains(firstId)) break;
    final scopeIgnored =
        effectiveFolderId != null &&
        page.any(
          (item) =>
              (item['folder_id']?.toString() ?? '') != effectiveFolderId,
        );
    for (final item in page) {
      final id = item['id'];
      if (id is String && !seenIds.add(id)) continue;
      novels.add(item);
    }
    offset += page.length;
    if (scopeIgnored) {
      // 旧节点不支持 folder_id：后续按全量分页拉完，避免只拿到 200 本。
      effectiveFolderId = null;
      pageSize = 2000;
      continue;
    }
    if (page.length != pageSize) break;
  }
  return novels;
}
