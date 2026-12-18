/// 书库首页「更多」列表类型：我的收藏 / 阅读时间最长 / 最近阅读。
enum LibraryHomeCollectionKind {
  favorites(
    routeValue: 'favorites',
    title: '我的收藏',
    subtitle: '全部收藏的书籍',
  ),
  mostRead(
    routeValue: 'most-read',
    title: '阅读时间最长',
    subtitle: '按累计阅读时长排序',
  ),
  recent(
    routeValue: 'recent',
    title: '最近阅读',
    subtitle: '按最近阅读时间排序',
  );

  const LibraryHomeCollectionKind({
    required this.routeValue,
    required this.title,
    required this.subtitle,
  });

  /// 路由路径中携带的稳定标识。
  final String routeValue;

  final String title;
  final String subtitle;

  /// 解析路由标识，未知值回退到我的收藏。
  static LibraryHomeCollectionKind fromRouteValue(String? raw) {
    for (final kind in values) {
      if (kind.routeValue == raw) return kind;
    }
    return favorites;
  }
}
