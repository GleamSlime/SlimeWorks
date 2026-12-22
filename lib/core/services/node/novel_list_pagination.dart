/// 远程书库列表分页拉取。
///
/// 新版节点支持 `limit`/`offset` 与 `folder_id`（按文件夹懒加载，避免整库遍历）；
/// 旧节点忽略 `folder_id` 仍返回混合文件夹的全量书籍：一旦首页出现不属于
/// 当前范围的书就立即停止翻页，不把整个书库逐页遍历完。
/// 若旧节点恰好整页大小后重复返回同一页，用首条 id 去重兜底避免死循环。
Future<List<Map<String, dynamic>>> fetchPagedNodeNovels(
  Future<Map<String, dynamic>> Function(
    String action,
    Map<String, dynamic> params,
  ) callNode, {
  String? folderId,
}) async {
  // 按文件夹拉取时页大小降为 200：旧节点不支持 folder_id 时首屏数据量可控。
  final pageSize = folderId == null ? 2000 : 200;
  final novels = <Map<String, dynamic>>[];
  final seenIds = <String>{};
  var offset = 0;
  while (true) {
    final response = await callNode('list_novels', <String, dynamic>{
      'with_cover': false,
      'limit': pageSize,
      'offset': offset,
      'folder_id': ?folderId,
    });
    final data = response['data'];
    if (data is! List) return novels;
    final page = data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final firstId = page.isEmpty ? null : page.first['id'];
    if (firstId is String && seenIds.contains(firstId)) break;
    // 旧节点忽略 folder_id：返回了范围外的书，说明无法按文件夹过滤，停止翻页。
    final scopeIgnored =
        folderId != null &&
        page.any(
          (item) => (item['folder_id']?.toString() ?? '') != folderId,
        );
    for (final item in page) {
      final id = item['id'];
      if (id is String && !seenIds.add(id)) continue;
      novels.add(item);
    }
    if (scopeIgnored || page.length != pageSize) break;
    offset += page.length;
  }
  return novels;
}
