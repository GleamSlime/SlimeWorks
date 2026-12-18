import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/system_proxy.dart';

const String _repo = 'GleamSlime/SlimeWorks';
const String _apiBase = 'https://api.github.com';
const String _githubBase = 'https://github.com';

/// GitHub Release 获取与解析：REST API（ETag/限流）优先，失败或限流时回退公开网页。
class AppUpdateReleaseClient {
  AppUpdateReleaseClient({
    Dio? dio,
    bool useSystemProxy = true,
    DateTime Function()? nowProvider,
    Loggers? logger,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 20),
               headers: {
                 'User-Agent': 'SlimeWorks-Updater',
                 'Accept': 'application/vnd.github+json',
               },
             ),
           ),
       _useSystemProxy = useSystemProxy,
       _now = nowProvider ?? DateTime.now,
       _logger = logger ?? Loggers(name: '应用更新');

  final Dio _dio;
  final bool _useSystemProxy;
  final DateTime Function() _now;
  final Loggers _logger;

  /// 上次成功响应的 ETag。GitHub 对条件请求返回 304 时不计主 API 额度。
  String? _releaseEtag;

  /// 304 没有响应体，复用最近一次 Release 继续比较版本与手动检查结果。
  AppUpdateInfo? _cachedRelease;

  /// 主 API 限流截止时间；此前直接走网页备用通道，避免继续碰撞限流。
  DateTime? _apiBlockedUntil;

  /// 一次拉取足够覆盖「当前版本 → 最新版本」区间的 Release 列表。
  Future<List<AppUpdateInfo>> fetchReleases() async {
    final blockedUntil = _apiBlockedUntil;
    if (blockedUntil == null || !_now().toUtc().isBefore(blockedUntil)) {
      final apiReleases = await _fetchReleasesFromApi();
      if (apiReleases.isNotEmpty) return apiReleases;
    }
    // API 不可用或限流时只能退回最近一次拿到的 Release，至少保证弹窗有最新版本。
    final cached = _cachedRelease;
    return cached == null ? const <AppUpdateInfo>[] : <AppUpdateInfo>[cached];
  }

  Future<List<AppUpdateInfo>> _fetchReleasesFromApi() async {
    try {
      final resp = await _dio.get<dynamic>(
        '$_apiBase/repos/$_repo/releases?per_page=100',
        options: Options(
          responseType: ResponseType.plain,
          validateStatus: (status) =>
              status != null && status >= 200 && status < 500,
        ),
      );
      if (resp.statusCode != 200 || resp.data == null) {
        _recordApiRateLimit(resp.statusCode, resp.headers);
        _logger.info('[应用更新] 获取 Release 列表失败：HTTP ${resp.statusCode}');
        return const <AppUpdateInfo>[];
      }
      final decoded = jsonDecode(resp.data as String);
      if (decoded is! List) return const <AppUpdateInfo>[];
      final releases = <AppUpdateInfo>[];
      for (final raw in decoded) {
        if (raw is! Map) continue;
        final json = Map<String, dynamic>.from(raw);
        if (json['draft'] == true || json['prerelease'] == true) continue;
        final info = parseAppUpdateRelease(json);
        if (info != null) releases.add(info);
      }
      return releases;
    } catch (e) {
      _logger.error('[应用更新] 获取 Release 列表异常: $e');
      return const <AppUpdateInfo>[];
    }
  }

  /// 通过 GitHub REST API 获取最新 Release；限流或 API 不可用时回退网页。
  Future<LatestReleaseFetchResult> fetch() async {
    if (_useSystemProxy) {
      // GitHub 在部分网络环境需走代理：每次检查前自适应探测系统代理
      // （env 变量 → macOS scutil → Windows 注册表），带 TTL 缓存，
      // 用户中途开关代理也能在下一次缓存过期后跟上。
      final proxy = SystemProxy.applyToDio(_dio);
      _logger.info('[应用更新] 检查更新，代理: ${proxy ?? '直连'}');
    }

    final blockedUntil = _apiBlockedUntil;
    if (blockedUntil == null || !_now().toUtc().isBefore(blockedUntil)) {
      final apiResult = await _fetchLatestReleaseFromApi();
      if (apiResult.status != LatestReleaseFetchStatus.failed) {
        return apiResult;
      }
    } else {
      _logger.info('[应用更新] API 限流等待中，改用 Release 网页检查');
    }
    return _fetchLatestReleaseFromHtml();
  }

  Future<LatestReleaseFetchResult> _fetchLatestReleaseFromApi() async {
    try {
      final etag = _releaseEtag;
      final resp = await _dio.get<dynamic>(
        '$_apiBase/repos/$_repo/releases/latest',
        options: Options(
          responseType: ResponseType.plain,
          // 304 是条件请求的正常结果，不能交给 Dio 当异常抛出。
          validateStatus: (status) =>
              status != null && status >= 200 && status < 500,
          headers: {'If-None-Match': ?etag},
        ),
      );
      if (resp.statusCode == 304) {
        final current = _cachedRelease;
        if (current != null) {
          return LatestReleaseFetchResult.notModified(current);
        }
      }
      if (resp.statusCode != 200 || resp.data == null) {
        _recordApiRateLimit(resp.statusCode, resp.headers);
        return const LatestReleaseFetchResult.failed();
      }
      final info = parseAppUpdateRelease(
        jsonDecode(resp.data as String) as Map<String, dynamic>,
      );
      if (info == null) return const LatestReleaseFetchResult.failed();
      _cachedRelease = info;
      final responseEtag = resp.headers.value('etag');
      if (responseEtag != null && responseEtag.isNotEmpty) {
        _releaseEtag = responseEtag;
      }
      return LatestReleaseFetchResult.success(info);
    } catch (e) {
      _logger.error('[应用更新] 获取 Release API 失败: $e');
      return const LatestReleaseFetchResult.failed();
    }
  }

  /// 记录主/次限流的最早重试时间。只对 403/429 生效，普通 5xx 不封锁 API。
  void _recordApiRateLimit(int? statusCode, Headers headers) {
    if (statusCode != 403 && statusCode != 429) return;
    final now = _now().toUtc();
    final remaining = int.tryParse(
      headers.value('x-ratelimit-remaining') ?? '',
    );
    Duration delay = const Duration(minutes: 1);

    final retryAfter = int.tryParse(headers.value('retry-after') ?? '');
    if (retryAfter != null && retryAfter > 0) {
      delay = Duration(seconds: retryAfter);
    } else if (remaining == 0) {
      final resetSeconds = int.tryParse(
        headers.value('x-ratelimit-reset') ?? '',
      );
      if (resetSeconds != null) {
        final reset = DateTime.fromMillisecondsSinceEpoch(
          resetSeconds * 1000,
          isUtc: true,
        );
        final untilReset = reset.difference(now);
        if (untilReset > Duration.zero) delay = untilReset;
      }
    }
    _apiBlockedUntil = now.add(delay);
    _logger.info(
      '[应用更新] GitHub API 限流（HTTP $statusCode），'
      '${delay.inSeconds} 秒内改用网页通道',
    );
  }

  /// API 限流时的公开网页备用通道。
  ///
  /// `/releases/latest` 会 302 到具体 tag；资产片段包含 GitHub 生成的
  /// `sha256:<hex>`，因此仍可沿用原有下载后的摘要校验，不要求用户手选旧包。
  Future<LatestReleaseFetchResult> _fetchLatestReleaseFromHtml() async {
    try {
      final latestResp = await _dio.get<String>(
        '$_githubBase/$_repo/releases/latest',
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Accept': 'text/html'},
        ),
      );
      final releaseHtml = latestResp.data ?? '';
      final tag =
          _releaseTagFromPage(releaseHtml) ??
          Uri.decodeComponent(
            latestResp.realUri.pathSegments.isEmpty
                ? ''
                : latestResp.realUri.pathSegments.last,
          );
      if (!RegExp(r'^v[\w.\-+]+$').hasMatch(tag)) {
        _logger.info('[应用更新] Release 网页未解析出有效 tag: $tag');
        return const LatestReleaseFetchResult.failed();
      }

      final assetsResp = await _dio.get<String>(
        '$_githubBase/$_repo/releases/expanded_assets/$tag',
        options: Options(
          responseType: ResponseType.plain,
          headers: {'Accept': 'text/html'},
        ),
      );
      final info = parseReleaseHtml(
        releaseHtml: releaseHtml,
        assetsHtml: assetsResp.data ?? '',
        tag: tag,
        releaseUrl: latestResp.realUri.toString(),
      );
      if (info == null) return const LatestReleaseFetchResult.failed();
      _cachedRelease = info;
      return LatestReleaseFetchResult.success(info);
    } catch (e) {
      _logger.error('[应用更新] 获取 Release 网页失败: $e');
      return const LatestReleaseFetchResult.failed();
    }
  }

  /// 从 Release 页面的 OpenGraph 地址提取 tag，兼容未跟随重定向的测试/代理。
  static String? _releaseTagFromPage(String html) {
    final match = RegExp(
      r'<meta[^>]+property="og:url"[^>]+content="([^"]+)"',
    ).firstMatch(html);
    if (match == null) return null;
    final path = Uri.decodeComponent(match.group(1)!);
    final segments = Uri.parse(path).pathSegments;
    final tagIndex = segments.lastIndexOf('tag');
    if (tagIndex < 0 || tagIndex + 1 >= segments.length) return null;
    final tag = segments[tagIndex + 1];
    return RegExp(r'^v[\w.\-+]+$').hasMatch(tag) ? tag : null;
  }

  /// 将网页资产片段转换成与 REST API 等价的 JSON，再复用 [parseRelease]。
  /// 只接受本仓库 Release 下载链接和带合法 sha256 的资产，避免把页面上的
  /// 任意链接或未校验文件送进自动安装流程。
  static AppUpdateInfo? parseReleaseHtml({
    required String releaseHtml,
    required String assetsHtml,
    required String tag,
    required String releaseUrl,
  }) {
    if (!RegExp(r'^v[\w.\-+]+$').hasMatch(tag)) return null;
    final releaseDoc = html_parser.parse(releaseHtml);
    final body = releaseDoc
        .querySelector('[data-test-selector="body-content"]')
        ?.text
        .trim();
    final title = releaseDoc
        .querySelector('meta[property="og:title"]')
        ?.attributes['content']
        ?.trim();
    final assetsDoc = html_parser.parse(assetsHtml);
    final assets = <Map<String, dynamic>>[];
    for (final item in assetsDoc.querySelectorAll('li')) {
      final link = item.querySelector('a[href*="/releases/download/"]');
      final href = link?.attributes['href'];
      if (link == null || href == null) continue;
      final uri = Uri.tryParse(href);
      if (uri == null) continue;
      final absolute = uri.hasScheme
          ? uri
          : Uri.parse(_githubBase).resolve(href);
      if (absolute.scheme != 'https' ||
          absolute.host != 'github.com' ||
          absolute.pathSegments.contains('..')) {
        continue;
      }
      // 以下载 URL 的最后一段为真实资产名；Windows 页面显示名可能被改成中文，
      // 与实际上传文件名不同，不能用可见文本拼路径或参与平台识别。
      final segments = absolute.pathSegments;
      if (segments.length != 6 ||
          segments[0] != 'GleamSlime' ||
          segments[1] != 'SlimeWorks' ||
          segments[2] != 'releases' ||
          segments[3] != 'download' ||
          segments[4] != tag) {
        continue;
      }
      final name = segments[5];
      if (name.isEmpty ||
          name == '.' ||
          name == '..' ||
          name.contains('/') ||
          name.contains('\\')) {
        continue;
      }
      final digest = RegExp(
        r'sha256:([a-fA-F0-9]{64})',
      ).firstMatch(item.text)?.group(1);
      final lowerName = name.toLowerCase();
      final isStoreOnly =
          lowerName.endsWith('.ipa') || lowerName.endsWith('.apk');
      // 桌面安装包没有摘要时不进入网页备用通道的自动安装；IPA/APK 只用于
      // 判断对应平台是否已发布，实际更新仍跳蒲公英或系统安装器。
      if (digest == null && !isStoreOnly) continue;
      assets.add(<String, dynamic>{
        'name': name,
        'browser_download_url': absolute.toString(),
        if (digest != null) 'digest': 'sha256:$digest',
      });
    }
    if (assets.isEmpty) return null;
    final publishedAt =
        releaseDoc
            .querySelector('relative-time[datetime]')
            ?.attributes['datetime'] ??
        releaseDoc.querySelector('time[datetime]')?.attributes['datetime'];
    return parseAppUpdateRelease(<String, dynamic>{
      'tag_name': tag,
      'name': title,
      'body': body ?? '',
      'html_url': releaseUrl,
      'published_at': ?publishedAt,
      'assets': assets,
    });
  }

}

/// 解析 Release JSON：tag 形如 `v1.0.0+20261107.ae4a4a2`；
/// macOS 取 `*-macos.dmg` 资产（带 sha256 digest），其余平台只需页面链接。
/// 公开为 static 供单元测试直接校验解析规则。
AppUpdateInfo? parseAppUpdateRelease(Map<String, dynamic> json) {
  final tag = json['tag_name'] as String? ?? '';
  if (tag.isEmpty) return null;
  final versionMatch = RegExp(r'^v(\d[\w.\-]*)\+(.+)$').firstMatch(tag);
  final version = versionMatch?.group(1) ?? tag;
  final ciBuildNumber = versionMatch?.group(2) ?? '';

  // 提交清单正文（Release body 由 CI 用同一份"本次推送提交记录"写入）
  final body = (json['body'] as String? ?? '').trim();

  String? dmgUrl;
  String? dmgSha256;
  int? assetBuildCode;
  String? exeUrl;
  String? exeSha256;
  var hasIpa = false;
  var hasApk = false;
  for (final asset in (json['assets'] as List? ?? const [])) {
    final name = (asset['name'] as String? ?? '');
    final lower = name.toLowerCase();
    final digest = asset['digest'] as String?;
    final sha = digest != null && digest.startsWith('sha256:')
        ? digest.substring(7)
        : null;
    // 资产名形如 slime_works-1.0.0+155-macos.dmg：+ 后的纯数字即 CI run_number
    final codeMatch = RegExp(r'\+(\d+)[^/]*-macos\.dmg$').firstMatch(name);
    if (lower.endsWith('.dmg') && (dmgUrl == null || codeMatch != null)) {
      dmgUrl = asset['browser_download_url'] as String?;
      dmgSha256 = sha;
      if (codeMatch != null) {
        assetBuildCode = int.tryParse(codeMatch.group(1)!);
      }
    }
    // Windows 安装包名形如 _1.0.0+155_windows_x64.exe（fastforge 产物）
    if (lower.endsWith('.exe') && lower.contains('windows')) {
      exeUrl = asset['browser_download_url'] as String?;
      exeSha256 = sha;
      final windowsCode = RegExp(r'\+(\d+)[_-]windows').firstMatch(name);
      if (windowsCode != null) {
        assetBuildCode ??= int.tryParse(windowsCode.group(1)!);
      }
    }
    // iOS/Android 的包由各自平台的打包 job 产出；缺失说明该平台这一轮没打成，
    // 不能把它当成可更新版本（否则用户会被引导到不存在的安装包）。
    if (lower.endsWith('.ipa')) hasIpa = true;
    if (lower.endsWith('.apk')) hasApk = true;
  }

  final releaseUrl = json['html_url'] as String? ??
      'https://github.com/$_repo/releases/latest';

  // 构建时间优先取 Release 的 published_at，缺失时退回 created_at，
  // 再缺失则由构建号里的 YYYYMMDD 兜底到日期。
  final publishedAt =
      _parseReleaseDateTime(json['published_at']) ??
      _parseReleaseDateTime(json['created_at']);
  final formattedBuildTime = _formatBuildTime(publishedAt);
  final buildTime = formattedBuildTime.isNotEmpty
      ? formattedBuildTime
      : _fallbackBuildTime(ciBuildNumber);

  return AppUpdateInfo(
    version: version,
    buildNumber: ciBuildNumber,
    title: json['name'] as String? ?? 'SlimeWorks v$version',
    description: body,
    downloadUrl: dmgUrl ?? releaseUrl,
    releaseUrl: releaseUrl,
    windowsDownloadUrl: exeUrl,
    windowsSha256: exeSha256,
    remoteBuildCode: assetBuildCode,
    sha256: dmgSha256,
    hasDmg: dmgUrl != null,
    hasWindowsInstaller: exeUrl != null,
    hasIpa: hasIpa,
    hasApk: hasApk,
    publishedAt: publishedAt,
    buildTime: buildTime,
  );
}

/// 解析 GitHub 返回的 ISO8601 时间，解析失败返回 null。
DateTime? _parseReleaseDateTime(Object? raw) {
  if (raw is! String) return null;
  final text = raw.trim();
  if (text.isEmpty) return null;
  return DateTime.tryParse(text);
}

/// 统一按北京时间（UTC+8）格式化构建时间，与关于页口径一致。
String _formatBuildTime(DateTime? time) {
  if (time == null) return '';
  final beijing = time.toUtc().add(const Duration(hours: 8));
  final month = beijing.month.toString().padLeft(2, '0');
  final day = beijing.day.toString().padLeft(2, '0');
  final hour = beijing.hour.toString().padLeft(2, '0');
  final minute = beijing.minute.toString().padLeft(2, '0');
  return '${beijing.year}-$month-$day $hour:$minute UTC+8';
}

/// 构建时间字段完全缺失时，从构建号 `YYYYMMDD.commit` 里提取日期兜底。
String _fallbackBuildTime(String buildNumber) {
  final match = RegExp(r'^(\d{4})(\d{2})(\d{2})').firstMatch(buildNumber);
  if (match == null) return '';
  return '${match.group(1)}-${match.group(2)}-${match.group(3)}';
}


enum LatestReleaseFetchStatus { success, notModified, failed }

class LatestReleaseFetchResult {
  final LatestReleaseFetchStatus status;
  final AppUpdateInfo? info;

  const LatestReleaseFetchResult.success(this.info)
    : status = LatestReleaseFetchStatus.success;

  const LatestReleaseFetchResult.notModified(this.info)
    : status = LatestReleaseFetchStatus.notModified;

  const LatestReleaseFetchResult.failed()
    : status = LatestReleaseFetchStatus.failed,
      info = null;
}

class AppUpdateInfo {
  final String version;
  final String buildNumber;
  final String title;
  final String description;

  /// macOS 为 DMG 下载地址；其余平台回退为 Release 页面
  final String downloadUrl;

  /// GitHub Release 页面（Windows/Android"立即更新"跳转目标）
  final String releaseUrl;

  /// Windows Inno 安装包直链（*_windows_x64.exe），拿不到为 null；
  /// 仅 Windows 自动安装使用（其余平台仍走 downloadUrl/页面跳转）
  final String? windowsDownloadUrl;

  /// Windows 安装包的 sha256（GitHub API digest），拿不到为 null
  final String? windowsSha256;

  /// CI 数字构建号（从 DMG/Windows 资产名的 +N 解出），拿不到为 null
  final int? remoteBuildCode;

  /// DMG 的 sha256（GitHub API digest），拿不到为 null
  final String? sha256;

  /// 该 Release 是否带 macOS DMG
  final bool hasDmg;

  /// 该 Release 是否带 Windows 安装包
  final bool hasWindowsInstaller;

  /// 该 Release 是否带 iOS ipa（由 build-ios 产出，缺失说明这一轮 iOS 没打成）
  final bool hasIpa;

  /// 该 Release 是否带 Android apk（Android 打包暂停期间恒为 false）
  final bool hasApk;

  /// Release 发布时间（UTC）；接口缺失或解析失败时为 null
  final DateTime? publishedAt;

  /// 展示用构建时间（北京时间 UTC+8，或由构建号日期兜底，缺失为空串）
  final String buildTime;

  /// 版本唯一标识，用于多版本聚合时去重
  String get identity => '$version+$buildNumber';

  const AppUpdateInfo({
    required this.version,
    required this.buildNumber,
    required this.title,
    required this.description,
    required this.downloadUrl,
    required this.releaseUrl,
    this.windowsDownloadUrl,
    this.windowsSha256,
    this.remoteBuildCode,
    this.sha256,
    required this.hasDmg,
    required this.hasWindowsInstaller,
    required this.hasIpa,
    required this.hasApk,
    this.publishedAt,
    this.buildTime = '',
  });
}

/// 应用内更新支持的平台；每个平台只认自己那份安装包资产。
enum UpdatePlatform { macos, windows, ios, android }
