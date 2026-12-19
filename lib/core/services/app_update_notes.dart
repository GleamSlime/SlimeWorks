import 'package:slime_works/core/services/app_update_release.dart';

/// 更新内容大类：按用户关心的变更类型分组展示。
enum AppUpdateChangeCategory { fix, feature, remove, polish, optimize, other }

/// 大类展示文案。
extension AppUpdateChangeCategoryLabel on AppUpdateChangeCategory {
  String get label => switch (this) {
    AppUpdateChangeCategory.fix => '修复',
    AppUpdateChangeCategory.feature => '新增',
    AppUpdateChangeCategory.remove => '移除',
    AppUpdateChangeCategory.polish => '美化',
    AppUpdateChangeCategory.optimize => '优化',
    AppUpdateChangeCategory.other => '其他',
  };
}

/// 单条变更（已去掉提交 hash 与 conventional commit 前缀）。
class AppUpdateChangeItem {
  const AppUpdateChangeItem({required this.category, required this.text});

  final AppUpdateChangeCategory category;
  final String text;
}

/// 同一大类下的一组变更。
class AppUpdateChangeGroup {
  const AppUpdateChangeGroup({required this.category, required this.items});

  final AppUpdateChangeCategory category;
  final List<AppUpdateChangeItem> items;
}

/// 单个版本的更新说明。
class AppUpdateVersionNotes {
  const AppUpdateVersionNotes({
    required this.version,
    required this.buildNumber,
    required this.buildTime,
    required this.groups,
  });

  final String version;
  final String buildNumber;
  final String buildTime;
  final List<AppUpdateChangeGroup> groups;

  bool get hasChanges => groups.any((group) => group.items.isNotEmpty);

  int get changeCount =>
      groups.fold(0, (total, group) => total + group.items.length);

  /// 从 Release 信息解析出该版本的展示数据。
  factory AppUpdateVersionNotes.fromRelease(AppUpdateInfo release) {
    return AppUpdateVersionNotes(
      version: release.version,
      buildNumber: release.buildNumber,
      buildTime: release.buildTime,
      groups: groupUpdateChanges(parseUpdateChangeItems(release.description)),
    );
  }
}

/// 大类固定展示顺序：修复、新增、移除、美化、优化、其他。
const List<AppUpdateChangeCategory> kAppUpdateCategoryOrder = [
  AppUpdateChangeCategory.fix,
  AppUpdateChangeCategory.feature,
  AppUpdateChangeCategory.remove,
  AppUpdateChangeCategory.polish,
  AppUpdateChangeCategory.optimize,
  AppUpdateChangeCategory.other,
];

final RegExp _headingPattern = RegExp(
  r'^\s{0,3}(#{1,6})\s+(.*?)\s*#*\s*$',
);
final RegExp _bulletPattern = RegExp(r'^\s*(?:[-*+•·]|\d+[.)])\s+(.*)$');
// 行首的完整/短提交 hash：兼容裸 hash、方括号与圆括号包裹。
final RegExp _leadingHashPattern = RegExp(
  r'^(?:'
  r'\[([0-9a-fA-F]{4,40})\]'
  r'|\(([0-9a-fA-F]{4,40})\)'
  r'|([0-9a-fA-F]{7,40})(?![0-9a-fA-F])'
  r'|(?=[0-9a-fA-F]*[0-9])[0-9a-fA-F]{4,6}(?![0-9a-fA-F])'
  r')\s*(?:[-–—:|]\s*)?',
);
// 正文中间被括号包裹的 hash，例如 “修复问题 (1f3a745a)”。
final RegExp _inlineHashPattern = RegExp(
  r'\s*[\(\[（]\s*[0-9a-fA-F]{7,40}\s*[\)\]）]',
);
// 任意 conventional commit 前缀：type(scope)!: / type: / type：。
final RegExp _conventionalPattern = RegExp(
  r'^([a-zA-Z][a-zA-Z0-9_-]*)(?:\(([^)]*)\))?\s*(!)?\s*[:：]\s*(.+)$',
);
// PR 引用与作者元信息。
final RegExp _prReferencePattern = RegExp(
  r'\s*[\(\[（]\s*#\d+(?:\s*[,，]\s*#\d+)*\s*[\)\]）]',
);
final RegExp _trailingPrPattern = RegExp(r'\s*#\d+\s*$');
final RegExp _authorMetadataPattern = RegExp(
  r'\s*(?:[\(\[（]\s*@[\w.-]+\s*[\)\]）]|\b(?:by|from)\s+@[\w.-]+)\s*',
  caseSensitive: false,
);
final RegExp _leadingAuthorPattern = RegExp(
  r'^\s*@[\w.-]+\s*[:：|]\s*',
);
final RegExp _trailingAuthorPattern = RegExp(
  r'\s*(?:[-–—|]\s*@[\w.-]+|\s+@[\w.-]+)\s*$',
);

/// 解析 Release 正文中的变更条目，去掉提交 hash、前缀、元信息和下载说明。
///
/// 同时兼容 GitHub Releases API 返回的 Markdown 正文，以及限流时网页通道
/// 提取出的纯文本（已丢失 `#` 与 `-` 标记，靠独立成行的标题识别段落）。
List<AppUpdateChangeItem> parseUpdateChangeItems(String body) {
  final lines = body.replaceAll('\r\n', '\n').split('\n');
  final items = <AppUpdateChangeItem>[];
  var inDownloads = false;
  AppUpdateChangeCategory? headingCategory;

  for (final raw in lines) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) continue;

    final heading = _headingPattern.firstMatch(raw);
    if (heading != null) {
      final level = heading.group(1)!.length;
      final text = _stripInlineMarkdown(heading.group(2)!);
      if (level <= 3 && _isDownloadsHeading(text, fromHeading: true)) {
        inDownloads = true;
        headingCategory = null;
        continue;
      }
      if (level <= 3) {
        inDownloads = false;
        headingCategory = _categoryFromHeading(text);
      }
      continue;
    }

    final bullet = _bulletPattern.firstMatch(raw);
    if (bullet == null) {
      final plain = _stripInlineMarkdown(trimmed);
      if (_isDownloadsHeading(plain)) {
        inDownloads = true;
        headingCategory = null;
        continue;
      }
      if (_isPlainCategoryHeading(plain)) {
        inDownloads = false;
        headingCategory = _categoryFromHeading(plain);
        continue;
      }
    }
    if (inDownloads) continue;
    if (_isMetadataLine(trimmed)) continue;

    final content = (bullet?.group(1) ?? trimmed).trim();
    if (_isMetadataLine(content)) continue;
    final parsed = _parseChangeItem(content, headingCategory: headingCategory);
    if (parsed != null && parsed.text.isNotEmpty) items.add(parsed);
  }
  return items;
}

/// 按固定顺序聚合同类条目，空组不返回。
List<AppUpdateChangeGroup> groupUpdateChanges(
  List<AppUpdateChangeItem> items,
) {
  final buckets = <AppUpdateChangeCategory, List<AppUpdateChangeItem>>{};
  for (final item in items) {
    buckets.putIfAbsent(item.category, () => []).add(item);
  }
  final groups = <AppUpdateChangeGroup>[];
  for (final category in kAppUpdateCategoryOrder) {
    final bucket = buckets[category];
    if (bucket == null || bucket.isEmpty) continue;
    groups.add(
      AppUpdateChangeGroup(
        category: category,
        items: List<AppUpdateChangeItem>.unmodifiable(bucket),
      ),
    );
  }
  return groups;
}

/// 聚合当前版本之后、最新版本之前的全部 Release（最新在前，含最新）。
List<AppUpdateInfo> aggregateUpdateReleases({
  required AppUpdateInfo latest,
  required List<AppUpdateInfo> releases,
  required String currentVersion,
  int? currentBuildCode,
  String currentBuildNumber = '',
}) {
  final byIdentity = <String, AppUpdateInfo>{};
  void add(AppUpdateInfo release) {
    byIdentity.putIfAbsent(release.identity, () => release);
  }

  add(latest);
  for (final release in releases) {
    add(release);
  }
  if (byIdentity.isEmpty) return const <AppUpdateInfo>[];

  final bounded = byIdentity.values
      .where((release) => _compareRelease(release, latest) <= 0)
      .toList();
  final newer = bounded
      .where(
        (release) => _isNewerThanCurrent(
          release,
          currentVersion: currentVersion,
          currentBuildCode: currentBuildCode,
          currentBuildNumber: currentBuildNumber,
        ),
      )
      .toList();
  if (newer.isEmpty) return <AppUpdateInfo>[latest];
  newer.sort((a, b) => _compareRelease(b, a));
  return newer;
}

/// 聚合多版本并解析成弹窗展示所需的版本列表。
List<AppUpdateVersionNotes> buildUpdateVersionNotes({
  required AppUpdateInfo latest,
  required List<AppUpdateInfo> releases,
  required String currentVersion,
  int? currentBuildCode,
  String currentBuildNumber = '',
}) {
  return aggregateUpdateReleases(
    latest: latest,
    releases: releases,
    currentVersion: currentVersion,
    currentBuildCode: currentBuildCode,
    currentBuildNumber: currentBuildNumber,
  ).map(AppUpdateVersionNotes.fromRelease).toList();
}

int _compareRelease(AppUpdateInfo a, AppUpdateInfo b) {
  final aCode = a.remoteBuildCode;
  final bCode = b.remoteBuildCode;
  if (aCode != null && bCode != null && aCode != bCode) {
    return aCode.compareTo(bCode);
  }
  final versionCompare = _compareVersion(a.version, b.version);
  if (versionCompare != 0) return versionCompare;
  final aDate = _buildDatePrefix(a.buildNumber);
  final bDate = _buildDatePrefix(b.buildNumber);
  if (aDate != null && bDate != null && aDate != bDate) {
    return aDate.compareTo(bDate);
  }
  final aTime = a.publishedAt;
  final bTime = b.publishedAt;
  if (aTime != null && bTime != null) {
    return aTime.compareTo(bTime);
  }
  return 0;
}

bool _isNewerThanCurrent(
  AppUpdateInfo release, {
  required String currentVersion,
  required int? currentBuildCode,
  required String currentBuildNumber,
}) {
  final releaseCode = release.remoteBuildCode;
  if (releaseCode != null && currentBuildCode != null && currentBuildCode > 0) {
    return releaseCode > currentBuildCode;
  }
  final versionCompare = _compareVersion(release.version, currentVersion);
  if (versionCompare != 0) return versionCompare > 0;
  final releaseDate = _buildDatePrefix(release.buildNumber);
  final currentDate = _buildDatePrefix(currentBuildNumber);
  if (releaseDate != null && currentDate != null) {
    return releaseDate > currentDate;
  }
  return release.buildNumber.isNotEmpty &&
      currentBuildNumber.isNotEmpty &&
      release.buildNumber != currentBuildNumber;
}

int _compareVersion(String a, String b) {
  final pa = a.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  final pb = b.split('.').map((part) => int.tryParse(part) ?? 0).toList();
  final length = pa.length > pb.length ? pa.length : pb.length;
  for (var i = 0; i < length; i++) {
    final va = i < pa.length ? pa[i] : 0;
    final vb = i < pb.length ? pb[i] : 0;
    if (va != vb) return va.compareTo(vb);
  }
  return 0;
}

int? _buildDatePrefix(String buildNumber) {
  final match = RegExp(r'^(\d{8})').firstMatch(buildNumber);
  return match == null ? null : int.tryParse(match.group(1)!);
}

bool _isDownloadsHeading(String text, {bool fromHeading = false}) {
  final normalized = text.trim().replaceAll(RegExp(r'[\s:：]'), '');
  if (fromHeading && normalized.startsWith('下载')) return true;
  return normalized == '下载' ||
      normalized == '下载方式' ||
      normalized == '下载说明' ||
      normalized == '下载链接';
}

bool _isPlainCategoryHeading(String text) {
  final normalized = text.replaceAll(RegExp(r'[\s:：（）()#*_`~]'), '');
  if (normalized.isEmpty) return false;
  for (final category in kAppUpdateCategoryOrder) {
    if (normalized == category.label) return true;
  }
  return normalized == '其他改动' ||
      normalized == '其他变更' ||
      normalized == '其他更新';
}

bool _isMetadataLine(String line) {
  final text = _stripInlineMarkdown(line)
      .replaceAll(RegExp(r'^[-–—|•·\s]+|[-–—|•·\s]+$'), '')
      .trim();
  if (text.isEmpty) return true;
  if (RegExp(r'^构建(?:号|时间)\s*[:：]').hasMatch(text)) return true;
  if (text.startsWith('SlimeWorks v')) return true;
  if (text.startsWith('提交记录')) return true;
  if (text.startsWith('没有新提交') || text.startsWith('暂无更新')) return true;
  if (RegExp(r'^…?另有\s*\d+\s*个提交').hasMatch(text)) return true;
  if (RegExp(
    r'^(?:co-authored-by|signed-off-by|reviewed-by|authored-by)\s*[:：]',
    caseSensitive: false,
  ).hasMatch(text)) {
    return true;
  }
  if (RegExp(
    r'^(?:作者|提交者|贡献者|合并人|pull\s*request|pr)\s*[:：#]',
    caseSensitive: false,
  ).hasMatch(text)) {
    return true;
  }
  return text == '---';
}

AppUpdateChangeItem? _parseChangeItem(
  String raw, {
  required AppUpdateChangeCategory? headingCategory,
}) {
  // 先去 Markdown 记号，再做 hash / conventional 前缀 / 元信息剥离。
  var text = _stripInlineMarkdown(raw);
  text = text.replaceFirst(RegExp(r'^[•·\-*+]\s*'), '').trim();
  if (text.isEmpty) return null;

  // 去掉行首 hash，兼容连续出现的 hash 原样残留。
  for (var i = 0; i < 3; i++) {
    final stripped = text.replaceFirst(_leadingHashPattern, '').trim();
    if (stripped == text) break;
    text = stripped;
    if (text.isEmpty) return null;
  }

  AppUpdateChangeCategory? conventionalCategory;
  for (var i = 0; i < 3; i++) {
    final conventional = _conventionalPattern.firstMatch(text);
    if (conventional == null) break;
    final type = conventional.group(1)!.toLowerCase();
    conventionalCategory ??= _categoryFromConventional(type);
    final body = conventional.group(4)!.trim();
    if (body.isEmpty) return null;
    text = body;
  }

  text = text
      .replaceAll(_inlineHashPattern, '')
      .replaceAll(_prReferencePattern, '')
      .replaceAll(_authorMetadataPattern, '')
      .replaceFirst(_leadingAuthorPattern, '')
      .replaceFirst(_trailingPrPattern, '')
      .replaceFirst(_trailingAuthorPattern, '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  if (text.isEmpty) return null;

  final category =
      conventionalCategory ??
      headingCategory ??
      _categoryFromKeywords(text) ??
      AppUpdateChangeCategory.other;
  return AppUpdateChangeItem(category: category, text: text);
}

String _stripInlineMarkdown(String raw) {
  var text = raw.replaceAllMapped(
    RegExp(r'\[([^\]]+)\]\((?:https?:|mailto:)[^)]+\)'),
    (match) => match.group(1)!,
  );
  text = text
      .replaceAll('`', '')
      .replaceAll('**', '')
      .replaceAll('__', '')
      .replaceAll('~~', '');
  return text.replaceAll(RegExp(r'\s+'), ' ').trim();
}

AppUpdateChangeCategory? _categoryFromHeading(String text) {
  final normalized = text.replaceAll(RegExp(r'[\s:：（）()#*_`~]'), '');
  for (final category in kAppUpdateCategoryOrder) {
    if (normalized == category.label || normalized.contains(category.label)) {
      return category;
    }
  }
  return _categoryFromKeywords(text);
}

AppUpdateChangeCategory? _categoryFromConventional(String type) {
  switch (type) {
    case 'fix':
    case 'bugfix':
    case 'hotfix':
    case 'bug':
      return AppUpdateChangeCategory.fix;
    case 'feat':
    case 'feature':
    case 'add':
      return AppUpdateChangeCategory.feature;
    case 'remove':
    case 'rm':
    case 'delete':
    case 'drop':
      return AppUpdateChangeCategory.remove;
    case 'style':
    case 'ui':
    case 'ux':
    case 'design':
    case 'polish':
    case 'theme':
      return AppUpdateChangeCategory.polish;
    case 'perf':
    case 'refactor':
    case 'optimize':
    case 'improve':
    case 'update':
    case 'chore':
    case 'ci':
    case 'docs':
    case 'doc':
    case 'test':
    case 'build':
    case 'deps':
    case 'revert':
      return AppUpdateChangeCategory.optimize;
    default:
      return null;
  }
}

AppUpdateChangeCategory? _categoryFromKeywords(String text) {
  final lower = text.toLowerCase();
  if (_containsAny(lower, const [
    '修复',
    '修好',
    '修正',
    '修掉',
    '解决',
    '报错',
    '崩溃',
    '闪退',
    '异常',
    '失败',
    'bug',
    'crash',
    'fix',
  ])) {
    return AppUpdateChangeCategory.fix;
  }
  if (_containsAny(lower, const [
    '移除',
    '删除',
    '删掉',
    '去掉',
    '去除',
    '下线',
    '废弃',
    '不再',
    'remove',
    'delete',
    'drop',
  ])) {
    return AppUpdateChangeCategory.remove;
  }
  if (_containsAny(lower, const [
    '新增',
    '添加',
    '增加',
    '支持',
    '加入',
    '实现',
    '引入',
    '新功能',
    'feat',
    'add',
    'new',
  ])) {
    return AppUpdateChangeCategory.feature;
  }
  if (_containsAny(lower, const [
    '优化',
    '性能',
    '提速',
    '重构',
    '精简',
    '整理',
    '调整',
    '改进',
    '提升',
    '适配',
    '升级',
    '更新',
    '修改',
    'perf',
    'optimi',
    'refactor',
    'improve',
  ])) {
    return AppUpdateChangeCategory.optimize;
  }
  if (_containsAny(lower, const [
    '美化',
    '样式',
    '界面',
    '外观',
    '视觉',
    '配色',
    '主题',
    '排版',
    '动效',
    '动画',
    '图标',
    'ui',
    'ux',
    'style',
    'design',
    'polish',
  ])) {
    return AppUpdateChangeCategory.polish;
  }
  return null;
}

bool _containsAny(String text, List<String> keywords) {
  for (final keyword in keywords) {
    if (RegExp(r'^[a-z]+$').hasMatch(keyword)) {
      if (RegExp('(^|[^a-z])$keyword([^a-z]|\$)').hasMatch(text)) return true;
    } else if (text.contains(keyword)) {
      return true;
    }
  }
  return false;
}
