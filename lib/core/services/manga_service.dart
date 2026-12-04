// Manga 服务层
//
// 封装 Rust FFI 调用，提供高层业务 API
// 使用 GetIt 注入，全局单例

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/mock/mock_mode.dart';
import 'package:slime_works/mock/seams/manga_api_seam.dart' as rust;
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/secure_store.dart';
const Loggers _logger = Loggers(name: 'Manga');


/// Manga Token 持久化 Key
const String _kMangaTokenKey = 'manga_token';
const String _kMangaProxyKey = 'manga_proxy';
const String _kMangaChannelKey = 'manga_channel';
const String _kMangaChannelCustomKey = 'manga_channel_custom';
const String _kMangaImageServerKey = 'manga_image_server';
const String _kMangaLoginEmailKey = 'manga_login_email';
const String _kMangaLoginPasswordKey = 'manga_login_password';
const String _kMangaDefaultCdnIp = '104.18.227.172';

/// 分流模式（与原项目 radioButton 对应）
///
/// 原项目分流编号：1=直连, 2=分流2, 3=分流3, 4=CDN分流(自定义IP), 5=JP反代, 6=US反代
enum MangaChannelMode {
  /// 0/1 — 标准直连（分流1）
  direct(0, '分流1（直连）'),

  /// 2 — 分流2 (IP: 104.21.91.145)
  channel2(2, '分流2'),

  /// 3 — 分流3 (IP: 188.114.98.153)
  channel3(3, '分流3'),

  /// 4 — CDN分流（用户自定义IP）
  cdnIp(4, 'CDN分流'),

  /// 5 — JP 反代（bika-api.jpacg.cc）
  jpProxy(5, 'JP反代分流'),

  /// 6 — US 反代（bika2-api.jpacg.cc）
  usProxy(6, 'US反代分流'),

  /// 7 — PC 中转（经由局域网 PC端节点服务器中转）
  lanRelay(7, 'PC中转');

  const MangaChannelMode(this.value, this.label);
  final int value;
  final String label;

  static MangaChannelMode fromValue(int v) => MangaChannelMode.values.firstWhere(
    (e) => e.value == v,
    orElse: () => MangaChannelMode.direct,
  );
}

/// 预取并发闸门（信号量语义）：同时在飞的任务数不超过 [maxConcurrent]，
/// 超出的任务排队等待空位；前一个任务结束后把空位直接移交给队首等待者。
/// 独立成类便于单测验证「同时在飞不超上限」。
class PrefetchLimiter {
  PrefetchLimiter(this.maxConcurrent) : assert(maxConcurrent > 0);

  /// 并发上限
  final int maxConcurrent;

  /// 当前在飞任务数
  int _active = 0;

  /// 排队等待空位的任务
  final Queue<Completer<void>> _waiters = Queue<Completer<void>>();

  int get activeCount => _active;

  int get queuedCount => _waiters.length;

  /// 在闸门内执行 [task]，超过并发上限时排队
  Future<T> run<T>(Future<T> Function() task) async {
    if (_active >= maxConcurrent) {
      final waiter = Completer<void>();
      _waiters.add(waiter);
      await waiter.future;
      // 空位由上一个任务直接移交，_active 不变
    } else {
      _active++;
    }
    try {
      return await task();
    } finally {
      if (_waiters.isNotEmpty) {
        // 把空位移交给队首等待者，避免先减后加造成的瞬时超限/空转
        _waiters.removeFirst().complete();
      } else {
        _active--;
      }
    }
  }
}

/// Manga 服务
class MangaService {
  MangaService._();

  /// 令牌与口令进钥匙串，不进 SharedPreferences 明文（见 SecureStore）
  static const SecureStore _secure = SecureStore();

  static final MangaService _instance = MangaService._();

  factory MangaService() => _instance;

  /// 是否已登录
  bool _isLoggedIn = false;

  bool get isLoggedIn => _isLoggedIn;

  /// 当前用户信息（登录后缓存）
  MangaUser? _currentUser;

  MangaUser? get currentUser => _currentUser;

  /// 图片字节 LRU 缓存，最多保留 [_kImageCacheMaxSize] 条
  /// 使用 LinkedHashMap 保留访问顺序，容量超限时淘汰最久未用的条目
  /// 显示大量漫画图片时内存占用较高，缩小缓存上限防止 OOM
  /// 上限 200：与「首页首屏卡片 + 阅读器预取 20 张」匹配，
  /// 原 60 条会在预取完成后把前面的封面驱逐掉，导致显示时二次下载；
  /// 200 × 约 300KB ≈ 60MB，内存可接受
  static const int _kImageCacheMaxSize = 200;
  final LinkedHashMap<String, Uint8List> _imageCache = LinkedHashMap<String, Uint8List>();

  /// 预取并发上限：防止首页上百张封面同时起飞抢占带宽/连接池，
  /// 把正文 API 请求也挤慢（审计 #8）
  static const int _kPrefetchConcurrency = 4;
  final PrefetchLimiter _prefetchLimiter = PrefetchLimiter(_kPrefetchConcurrency);

  /// 已入队/在飞的预取 key，避免同一张图重复排队
  final Set<String> _prefetchPendingKeys = <String>{};

  /// 初始化服务（从持久化存储恢复 Token、代理和分流配置）
  Future<void> init() async {
    _logger.info('Manga Service 初始化');
    rust.mangaInit();

    // 初始化历史记录本地数据库（Rust redb）
    try {
      final appDocDir = await getApplicationDocumentsDirectory();
      final dbPath = '${appDocDir.path}/slime_manga.redb';
      rust.mangaInitHistory(dbPath: dbPath);
      _logger.info('Manga 历史记录数据库初始化: $dbPath');
    } catch (e) {
      _logger.error('Manga 历史记录数据库初始化失败: $e');
    }

    // 演示模式直接进入已登录状态，免账号密码
    if (MockMode.enabled) {
      try {
        _currentUser = await getUserProfile();
        _isLoggedIn = true;
        _logger.info('Manga 演示模式已登录');
      } catch (e) {
        _logger.error('Manga 演示登录失败: $e');
      }
      return;
    }

    try {
      final prefs = await SharedPreferences.getInstance();

      // 恢复代理配置
      final savedProxy = prefs.getString(_kMangaProxyKey) ?? '';
      if (savedProxy.isNotEmpty) {
        rust.mangaSetProxy(proxyUrl: savedProxy);
        _logger.info('Manga 恢复代理配置: $savedProxy');
      }

      // 恢复分流配置
      final channelVal = prefs.getInt(_kMangaChannelKey) ?? 0;
      final channelMode = MangaChannelMode.fromValue(channelVal);
      final channelCustomRaw = prefs.getString(_kMangaChannelCustomKey) ?? '';
      final channelCustom = _effectiveCustomIp(channelMode, channelCustomRaw);
      rust.mangaSetChannel(mode: channelVal, custom: channelCustom);
      _logger.info('Manga 恢复分流模式: $channelVal custom=$channelCustom');

      // 恢复图片服务器
      final imageServer = prefs.getString(_kMangaImageServerKey) ?? '';
      rust.mangaSetImageServer(server: imageServer);

      // 恢复 Token（旧版本写在外面的明文值顺手搬进钥匙串）
      final savedToken =
          await _secure.migrateFromPrefs(key: _kMangaTokenKey, prefs: prefs) ?? '';
      if (savedToken.isNotEmpty) {
        rust.mangaSetToken(token: savedToken);
        try {
          _currentUser = await getUserProfile();
          _isLoggedIn = true;
          _logger.info('Manga 恢复登录 Token 并加载用户信息成功');
        } catch (e) {
          _logger.error('Manga 恢复登录失败，已清除失效 Token: $e');
          rust.mangaLogout();
          _isLoggedIn = false;
          _currentUser = null;
          await _secure.delete(_kMangaTokenKey);
        }
      }
    } catch (e) {
      _logger.error('Manga 初始化失败: $e');
    }
  }

  // ==================== 认证 ====================

  /// 登录
  Future<MangaUser> login(String email, String password) async {
    _logger.info('Manga 登录: $email');

    await saveLoginCredentials(email: email, password: password);

    try {
      // 登录前强制同步一次网络配置，避免 init 未触发时 Rust 侧仍是默认直连。
      await _syncNetworkConfigToRust();
      await rust.mangaLogin(email: email, password: password);
      return await _finalizeLoginSuccess();
    } catch (e) {
      _logger.error('Manga 登录失败: $e');
      rethrow;
    }
  }

  /// 登出
  Future<void> logout() async {
    _logger.info('Manga 登出');
    rust.mangaLogout();
    _isLoggedIn = false;
    _currentUser = null;
    await _secure.delete(_kMangaTokenKey);
    final prefs = await SharedPreferences.getInstance();
    // 老版本可能还没搬走，明文残留必须一起清
    await prefs.remove(_kMangaTokenKey);
  }

  /// 获取用户信息
  Future<MangaUser> getUserProfile() async {
    final json = await rust.mangaGetUserProfile();
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaUser.fromJson(data);
  }

  /// 每日签到
  Future<void> punchIn() async {
    _logger.info('Manga 签到');
    await rust.mangaPunchIn();
  }

  // ==================== 配置 ====================

  /// 设置代理
  Future<void> setProxy(String proxyUrl) async {
    rust.mangaSetProxy(proxyUrl: proxyUrl);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMangaProxyKey, proxyUrl);
    _logger.info('Manga 代理已更新: $proxyUrl');
  }

  /// 保存登录账号密码（无论是否登录成功）
  Future<void> saveLoginCredentials({required String email, required String password}) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMangaLoginEmailKey, email.trim());
    // 口令只进钥匙串；写失败就只留在内存里，不退回明文存储
    await _secure.write(key: _kMangaLoginPasswordKey, value: password);
    _logger.info('Manga 已保存登录凭据: email=${email.trim()}');
  }

  /// 获取上次输入的账号密码
  Future<Map<String, String>> getSavedLoginCredentials() async {
    final prefs = await SharedPreferences.getInstance();
    return {
      'email': prefs.getString(_kMangaLoginEmailKey) ?? '',
      'password':
          await _secure.migrateFromPrefs(
            key: _kMangaLoginPasswordKey,
            prefs: prefs,
          ) ??
          '',
    };
  }

  /// 获取已保存的代理配置
  Future<String> getSavedProxy() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kMangaProxyKey) ?? '';
  }

  /// 设置分流模式并持久化
  Future<void> setChannel(MangaChannelMode mode, {String customIp = ''}) async {
    final effectiveCustomIp = _effectiveCustomIp(mode, customIp);
    rust.mangaSetChannel(mode: mode.value, custom: effectiveCustomIp);
    _imageCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_kMangaChannelKey, mode.value);
    await prefs.setString(_kMangaChannelCustomKey, effectiveCustomIp);
    _logger.info('Manga 分流模式已更新: ${mode.label}, custom=$effectiveCustomIp');
  }

  /// 获取已保存的分流模式
  Future<MangaChannelMode> getSavedChannel() async {
    final prefs = await SharedPreferences.getInstance();
    final val = prefs.getInt(_kMangaChannelKey) ?? 0;
    return MangaChannelMode.fromValue(val);
  }

  /// 获取已保存的自定义 IP
  Future<String> getSavedCustomIp() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kMangaChannelCustomKey) ?? '';
  }

  /// 设置图片服务器并持久化
  Future<void> setImageServer(String server) async {
    rust.mangaSetImageServer(server: server);
    _imageCache.clear();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kMangaImageServerKey, server);
    _logger.info('Manga 图片服务器已更新: $server');
  }

  String buildImageUrl(MangaImage image) {
    return rust.mangaBuildImageUrl(fileServer: image.fileServer, path: image.path);
  }

  Future<Uint8List> fetchImageBytes(MangaImage image) async {
    final key = buildImageUrl(image);
    // LRU: remove-then-re-insert marks as most recently used
    final cached = _imageCache.remove(key);
    if (cached != null) {
      _imageCache[key] = cached;
      return cached;
    }
    final bytes = await rust.mangaFetchImage(fileServer: image.fileServer, path: image.path);
    // Evict oldest entry when cache is full
    if (_imageCache.length >= _kImageCacheMaxSize) {
      _imageCache.remove(_imageCache.keys.first);
    }
    _imageCache[key] = bytes;
    return bytes;
  }

  /// 后台静默预取图片列表（不抛异常，不重复拉取已缓存图片）
  /// 通过 [PrefetchLimiter] 限制并发（同时最多 [_kPrefetchConcurrency] 张在飞），
  /// 防止一次性把整页上百张封面全部同时起飞造成连接风暴（审计 #8）
  void prefetchImages(List<MangaImage> images) {
    for (final image in images) {
      final key = buildImageUrl(image);
      // 已缓存或已入队/在飞的跳过，避免重复排队
      if (_imageCache.containsKey(key) || !_prefetchPendingKeys.add(key)) continue;
      // 后台任务失败静默忽略（预取本来就是尽力而为）
      unawaited(
        _prefetchLimiter.run(() async {
          try {
            await fetchImageBytes(image);
          } catch (_) {
            // 预取失败不影响显示链路，卡片显示时会自行重试
          } finally {
            _prefetchPendingKeys.remove(key);
          }
        }),
      );
    }
  }

  /// 获取已保存的图片服务器
  Future<String> getSavedImageServer() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_kMangaImageServerKey) ?? 'storage1.picacomic.com';
  }

  /// 测试指定分流节点的连通性，返回延迟（毫秒）
  Future<int> testChannel(MangaChannelMode mode, {String customIp = ''}) async {
    final effectiveCustomIp = _effectiveCustomIp(mode, customIp);
    _logger.info('Manga 测速开始: ${mode.label} customIp=$effectiveCustomIp');
    try {
      final ms = await rust.mangaTestChannel(mode: mode.value, custom: effectiveCustomIp);
      _logger.info('Manga 测速结果: ${mode.label} = ${ms}ms');
      return ms.toInt();
    } catch (e) {
      _logger.info('Manga 测速失败: ${mode.label} err=$e');
      rethrow;
    }
  }

  /// 并行测试所有节点，返回 {mode: latencyMs} Map（失败节点值为 -1）
  Future<Map<MangaChannelMode, int>> testAllChannels({String customIp = ''}) async {
    _logger.info('Manga 开始并行测速所有节点...');
    final futures = MangaChannelMode.values.map((mode) async {
      try {
        final ms = await testChannel(mode, customIp: customIp);
        return MapEntry(mode, ms);
      } catch (_) {
        return MapEntry(mode, -1);
      }
    });
    final entries = await Future.wait(futures);
    final result = Map.fromEntries(entries);
    _logger.info('Manga 测速完成: $result');
    return result;
  }

  String _effectiveCustomIp(MangaChannelMode mode, String customIp) {
    final value = customIp.trim();
    if (mode == MangaChannelMode.cdnIp) {
      return value.isEmpty ? _kMangaDefaultCdnIp : value;
    }
    if (mode == MangaChannelMode.lanRelay) {
      // 中转地址直接作为 custom 传入 Rust
      return value;
    }
    return value;
  }

  Future<void> _syncNetworkConfigToRust() async {
    final prefs = await SharedPreferences.getInstance();
    final channelVal = prefs.getInt(_kMangaChannelKey) ?? 0;
    final mode = MangaChannelMode.fromValue(channelVal);
    final rawCustom = prefs.getString(_kMangaChannelCustomKey) ?? '';
    final custom = _effectiveCustomIp(mode, rawCustom);
    final proxy = prefs.getString(_kMangaProxyKey) ?? '';
    final imageServer = prefs.getString(_kMangaImageServerKey) ?? '';

    rust.mangaSetProxy(proxyUrl: proxy);
    rust.mangaSetChannel(mode: mode.value, custom: custom);
    rust.mangaSetImageServer(server: imageServer);
    _imageCache.clear();
    _logger.info('Manga 登录前同步网络配置: mode=${mode.label}, custom=$custom, proxy=$proxy');
  }

  Future<MangaUser> _finalizeLoginSuccess() async {
    _isLoggedIn = true;

    final token = rust.mangaGetToken();
    await _secure.write(key: _kMangaTokenKey, value: token);

    final user = await getUserProfile();
    _currentUser = user;
    _logger.info('Manga 登录成功: ${user.name}');
    return user;
  }

  // ==================== 首页 ====================

  /// 获取首页推荐集合（神魔精选）
  Future<List<MangaCollection>> getCollections() async {
    _logger.info('Manga 获取首页推荐');
    final json = await rust.mangaGetCollections();
    final data = jsonDecode(json) as Map<String, dynamic>;
    final collections = data['collections'] as List? ?? [];
    return collections.map((e) => MangaCollection.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 获取随机漫画
  Future<List<MangaComic>> getRandomComics() async {
    final json = await rust.mangaGetRandomComics();
    final data = jsonDecode(json) as List? ?? [];
    return data.map((e) => MangaComic.fromJson(e as Map<String, dynamic>)).toList();
  }

  // ==================== 分类 ====================

  /// 获取所有分类
  Future<List<MangaCategory>> getCategories() async {
    _logger.info('Manga 获取分类列表');
    final json = await rust.mangaGetCategories();
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = data['categories'] as List? ?? [];
    return list.map((e) => MangaCategory.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 按分类浏览漫画
  Future<MangaComicList> getComicsByCategory({
    required String category,
    int page = 1,
    MangaSortOrder sort = MangaSortOrder.dateDescending,
  }) async {
    _logger.info('Manga 按分类: $category, 第$page页');
    final json = await rust.mangaGetComicsByCategory(
      category: category,
      page: page,
      sort: sort.value,
    );
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaComicList.fromJson(data);
  }

  // ==================== 搜索 ====================

  /// 高级搜索
  Future<MangaComicList> searchComics({
    required String keyword,
    List<String> categories = const [],
    int page = 1,
    MangaSortOrder sort = MangaSortOrder.dateDescending,
  }) async {
    _logger.info('Manga 搜索: "$keyword", 第$page页');
    final json = await rust.mangaSearchComics(
      keyword: keyword,
      categories: categories,
      page: page,
      sort: sort.value,
    );
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaComicList.fromJson(data);
  }

  /// 获取热门搜索关键词
  Future<List<String>> getKeywords() async {
    final json = await rust.mangaGetKeywords();
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = data['keywords'] as List? ?? [];
    return list.map((e) => e.toString()).toList();
  }

  // ==================== 排行榜 ====================

  /// 获取排行榜
  ///
  /// - `timeType`: "H24" / "D7" / "D30"
  Future<List<MangaComic>> getRankings(String timeType) async {
    _logger.info('Manga 排行榜: $timeType');
    final json = await rust.mangaGetRankings(timeType: timeType);
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = data['comics'] as List? ?? [];
    return list.map((e) => MangaComic.fromJson(e as Map<String, dynamic>)).toList();
  }

  // ==================== 漫画详情 ====================

  /// 漫画元数据内存缓存（title + thumbUrl），供历史记录保存使用
  final Map<String, ({String title, String thumbUrl})> _comicMetaCache = {};

  /// 缓存漫画元数据（由调用方主动写入，例如详情页加载后）
  void cacheComicMeta(String comicId, String title, String thumbUrl) {
    _comicMetaCache[comicId] = (title: title, thumbUrl: thumbUrl);
  }

  /// 读取漫画元数据缓存（读取此前缓存的信息）
  ({String title, String thumbUrl})? getComicMeta(String comicId) {
    return _comicMetaCache[comicId];
  }

  /// 获取漫画详情（结果自动写入元数据缓存）
  Future<MangaComic> getComicDetail(String comicId) async {
    _logger.info('Manga 漫画详情: $comicId');
    final json = await rust.mangaGetComicDetail(comicId: comicId);
    final data = jsonDecode(json) as Map<String, dynamic>;
    final comic = data['comic'] as Map<String, dynamic>? ?? data;
    final result = MangaComic.fromJson(comic);

    /// 缓存漫画元数据，方便阅读器保存历史时读取
    _comicMetaCache[comicId] = (title: result.title, thumbUrl: result.thumb.fullUrl);
    return result;
  }

  /// 获取漫画推荐
  Future<List<MangaComic>> getComicRecommendations(String comicId) async {
    final json = await rust.mangaGetComicRecommendations(comicId: comicId);
    final data = jsonDecode(json) as Map<String, dynamic>;
    final list = data['comics'] as List? ?? [];
    return list.map((e) => MangaComic.fromJson(e as Map<String, dynamic>)).toList();
  }

  /// 获取章节列表
  Future<MangaEpsList> getComicEps(String comicId, {int page = 1}) async {
    _logger.info('Manga 章节列表: $comicId, 第$page页');
    final json = await rust.mangaGetComicEps(comicId: comicId, page: page);
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaEpsList.fromJson(data);
  }

  /// 把章节分页拉平成完整列表（规范序：order 升序）
  ///
  /// 上游每页只给 `pagination.limit`（一般 20）章，把"第 1 页"当全量会漏掉绝大部分章节。
  /// 阅读器要一次拿全（翻下一章得知道后面几页还有没有），详情页改成按页增量加载，
  /// 两边都以这里的升序为规范序、展示时各自反转，避免加载中途整表翻面。
  ///
  /// 后续页失败就退回已经拿到的部分：章节少几章只是看不全，整页报错则是完全读不了。
  Future<List<MangaEps>> getComicEpsAll(
    String comicId,
    MangaEpsList first,
  ) async {
    final all = <MangaEps>[...first.eps];
    final totalPages = first.pagination.pages;
    for (int page = 2; page <= totalPages; page++) {
      try {
        final more = await getComicEps(comicId, page: page);
        all.addAll(more.eps);
      } catch (e) {
        _logger.error('Manga 章节后续页拉取失败: $comicId 第$page页, $e');
        break;
      }
    }
    // 上游不保证顺序（常见倒序返回），而阅读器翻下一章、下载排队都按 order 推进
    all.sort((a, b) => a.order.compareTo(b.order));
    return all;
  }

  /// 获取章节图片
  Future<MangaPageList> getEpsPages(String comicId, int epsOrder, {int page = 1}) async {
    _logger.info('Manga 章节图片: $comicId, 第$epsOrder集, 第$page页');
    final json = await rust.mangaGetEpsPages(comicId: comicId, epsOrder: epsOrder, page: page);
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaPageList.fromJson(data);
  }

  // ==================== 收藏 ====================

  /// 获取收藏列表
  Future<MangaComicList> getFavourites({
    int page = 1,
    MangaSortOrder sort = MangaSortOrder.dateDescending,
  }) async {
    _logger.info('Manga 收藏列表: 第$page页');
    final json = await rust.mangaGetFavourites(page: page, sort: sort.value);
    final data = jsonDecode(json) as Map<String, dynamic>;
    return MangaComicList.fromJson(data);
  }

  /// 切换收藏状态
  Future<String> toggleFavourite(String comicId) async {
    final json = await rust.mangaToggleFavourite(comicId: comicId);
    final data = jsonDecode(json) as Map<String, dynamic>;
    return data['action'] as String? ?? '';
  }

  /// 切换点赞状态
  Future<String> toggleLike(String comicId) async {
    final json = await rust.mangaToggleLike(comicId: comicId);
    final data = jsonDecode(json) as Map<String, dynamic>;
    return data['action'] as String? ?? '';
  }

  // ==================== 评论 ====================

  /// 获取评论列表（同时返回总页数）
  Future<(List<MangaComment>, int)> getComments(String comicId, {int page = 1}) async {
    final json = await rust.mangaGetComments(comicId: comicId, page: page);
    final data = jsonDecode(json) as Map<String, dynamic>;
    final commentData = data['comments'] as Map<String, dynamic>? ?? {};
    final docs = commentData['docs'] as List? ?? [];
    final totalPages = commentData['pages'] as int? ?? 1;
    final list = docs.map((e) => MangaComment.fromJson(e as Map<String, dynamic>)).toList();
    return (list, totalPages);
  }

  /// 发送评论
  Future<void> sendComment(String comicId, String content) async {
    await rust.mangaSendComment(comicId: comicId, content: content);
  }
}
