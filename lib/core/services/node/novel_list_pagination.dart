/// 远程书库列表分页拉取。
///
/// 新版节点支持 `limit`/`offset`（每页最多 2000 本，避免 10 万本一次返回）；
/// 旧节点忽略未知参数会一次返回全量，此时长度大于 pageSize 直接收下；
/// 若旧节点恰好整页大小后重复返回同一页，用首条 id 去重兜底避免死循环。
Future<List<Map<String, dynamic>>> fetchPagedNodeNovels(
  Future<Map<String, dynamic>> Function(
    String action,
    Map<String, dynamic> params,
  ) callNode,
) async {
  const pageSize = 2000;
  final novels = <Map<String, dynamic>>[];
  final seenIds = <String>{};
  var offset = 0;
  while (true) {
    final response = await callNode('list_novels', <String, dynamic>{
      'with_cover': false,
      'limit': pageSize,
      'offset': offset,
    });
    final data = response['data'];
    if (data is! List) return novels;
    final page = data
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final firstId = page.isEmpty ? null : page.first['id'];
    if (firstId is String && seenIds.contains(firstId)) break;
    for (final item in page) {
      final id = item['id'];
      if (id is String && !seenIds.add(id)) continue;
      novels.add(item);
    }
    if (page.length != pageSize) break;
    offset += page.length;
  }
  return novels;
}
