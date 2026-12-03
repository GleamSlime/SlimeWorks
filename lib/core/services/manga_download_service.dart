library;

/// Manga 漫画下载服务
///
/// 负责管理下载队列，协调 Dart 侧下载逻辑：
///  1. 从 API 获取章节图片列表
///  2. 依次下载每张图片并保存到本地文件系统
///  3. 通过 RxMap / RxBool 触发 UI 响应
///  4. 下载进度元数据使用 SharedPreferences 持久化

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/src/rust/api/extract.dart' as extract_api;

import 'package:slime_works/pages/manga/models/manga_download_model.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
const Loggers _logger = Loggers(name: 'Manga下载');

const String _kDownloadMetaKey = 'manga_downloads_meta_v1';

/// Manga 下载服务（全局单例，通过 GetIt 注入）
class MangaDownloadService {
  MangaDownloadService._();

  static final MangaDownloadService _instance = MangaDownloadService._();

  factory MangaDownloadService() => _instance;

  final MangaService _api = MangaService();

  /// 所有下载条目（comicId → entry）
  final RxMap<String, MangaDownloadEntry> entries = <String, MangaDownloadEntry>{}.obs;

  /// 当前正在下载的 comicId:epsOrder 键（格式 "$comicId:$epsOrder"）
  final RxSet<String> _activeKeys = <String>{}.obs;

  /// 是否有任何下载正在进行
  bool get hasActiveDownloads => _activeKeys.isNotEmpty;

  /// 节点推送是否进行中（下载→打包→上传→节点导入）
  final RxBool nodePushRunning = false.obs;

  /// 节点推送当前阶段提示（如「下载 2/10：第3话」）
  final RxString nodePushStage = ''.obs;

  /// 节点推送已完成章节数 / 总章节数
  final RxInt nodePushDone = 0.obs;
  final RxInt nodePushTotal = 0.obs;

  /// ---- 初始化 ----

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kDownloadMetaKey);
      if (raw != null && raw.isNotEmpty) {
        entries.value = MangaDownloadEntry.decodeAll(raw);
      }
    } catch (e) {
      _logger.error('Manga 下载服务初始化失败: $e');
    }
    _logger.info('Manga 下载服务已初始化，共 ${entries.length} 条记录');
  }

  /// ---- 外部 API ----

  /// 添加章节到下载队列并开始下载
  Future<void> downloadEps(MangaComic comic, MangaEps eps) async {
    final entry = entries.putIfAbsent(
      comic.id,
      () => MangaDownloadEntry(comicId: comic.id, comicTitle: comic.title, thumb: comic.thumb),
    );
    // 已完成则跳过
    if (entry.episodes[eps.order]?.isCompleted == true) return;

    // 正在下载时重复请求（用户手点 + 推送节点同章并发）必须直接返回：
    // 重建 info 会让运行中的 impl 继续更新旧对象，而 map 里换成新的 waiting 对象，
    // _waitEpsDone 盯着新对象等到超时判失败（推送流程卡 30 分钟）
    if (_activeKeys.contains('${comic.id}:${eps.order}')) return;

    entry.episodes[eps.order] = MangaDownloadEpsInfo(
      epsOrder: eps.order,
      epsTitle: eps.title,
      status: MangaDownloadStatus.waiting,
    );
    entries.refresh();
    await _persistMeta();

    _startDownloadEps(comic.id, eps.order);
  }

  /// 批量添加章节（一次选多章）
  Future<void> downloadEpsMultiple(MangaComic comic, List<MangaEps> epsList) async {
    for (final eps in epsList) {
      await downloadEps(comic, eps);
    }
  }

  /// 下载章节并推送到远程节点媒体库（每章一个 zip，逐章增量）。
  ///
  /// 流程：本地下载 → zip 打包 → 上传节点解压 → 节点导入媒体库 → 删除本地章节。
  /// 返回（成功数, 失败数）；推送失败保留本地文件，不打断其它章节。
  Future<({int success, int fail})> downloadEpsToNode(
    MangaComic comic,
    List<MangaEps> epsList, {
    required String nodeId,
    required String targetDir,
    String? baseFolderId,
  }) async {
    if (epsList.isEmpty) return (success: 0, fail: 0);
    nodePushTotal.value = epsList.length;
    nodePushDone.value = 0;
    nodePushRunning.value = true;
    int success = 0;
    int fail = 0;
    try {
      for (int i = 0; i < epsList.length; i++) {
        final eps = epsList[i];
        final index = i + 1;
        nodePushStage.value = '下载 $index/${epsList.length}：${eps.title}';
        await downloadEps(comic, eps);
        final downloaded = await _waitEpsDone(comic.id, eps.order);
        if (!downloaded) {
          fail++;
          nodePushDone.value++;
          continue;
        }
        final pushed = await _pushEpsToNode(
          comicId: comic.id,
          epsOrder: eps.order,
          epsTitle: eps.title,
          comicTitle: comic.title,
          nodeId: nodeId,
          targetDir: targetDir,
          baseFolderId: baseFolderId,
        );
        if (pushed) {
          success++;
        } else {
          fail++;
        }
        nodePushDone.value++;
      }
    } finally {
      nodePushRunning.value = false;
      nodePushStage.value = '';
    }
    return (success: success, fail: fail);
  }

  /// 重试出错的章节（直接用 comicId + epsOrder）
  Future<void> retryEps(String comicId, int epsOrder) async {
    final entry = entries[comicId];
    if (entry == null) return;
    final info = entry.episodes[epsOrder];
    if (info == null) return;
    info.status = MangaDownloadStatus.waiting;
    info.errorMsg = null;
    entries.refresh();
    _startDownloadEps(comicId, epsOrder);
  }

  /// 删除本地已下载的漫画（整本或单章）
  Future<void> deleteDownload(String comicId, {int? epsOrder}) async {
    final entry = entries[comicId];
    if (entry == null) return;

    final baseDir = await _comicDir(comicId);
    if (epsOrder != null) {
      final epsDir = Directory('${baseDir.path}/$epsOrder');
      if (await epsDir.exists()) await epsDir.delete(recursive: true);
      entry.episodes.remove(epsOrder);
      if (entry.episodes.isEmpty) {
        entries.remove(comicId);
        if (await baseDir.exists()) await baseDir.delete(recursive: true);
      } else {
        entries.refresh();
      }
    } else {
      if (await baseDir.exists()) await baseDir.delete(recursive: true);
      entries.remove(comicId);
    }
    await _persistMeta();
  }

  /// 检查章节是否已完全下载
  bool isEpsDownloaded(String comicId, int epsOrder) {
    return entries[comicId]?.episodes[epsOrder]?.isCompleted == true;
  }

  /// 获取某章节某页的本地文件路径（用于离线阅读）
  Future<String?> getLocalPagePath(String comicId, int epsOrder, int pageIndex) async {
    if (!isEpsDownloaded(comicId, epsOrder)) return null;
    final dir = await _epsDir(comicId, epsOrder);
    final file = File('${dir.path}/${_pageFileName(pageIndex)}');
    return (await file.exists()) ? file.path : null;
  }

  /// 获取某章节所有本地图片路径（按页序排列）
  Future<List<String>> getLocalPages(String comicId, int epsOrder) async {
    final dir = await _epsDir(comicId, epsOrder);
    if (!await dir.exists()) return [];
    final files = await dir
        .list()
        .where((f) => f is File && f.path.endsWith('.jpg'))
        .cast<File>()
        .toList();
    files.sort((a, b) => a.path.compareTo(b.path));
    return files.map((f) => f.path).toList();
  }

  /// ---- 内部实现 ----

  void _startDownloadEps(String comicId, int epsOrder) {
    final key = '$comicId:$epsOrder';
    if (_activeKeys.contains(key)) return;
    _activeKeys.add(key);
    _downloadEpsImpl(comicId, epsOrder).whenComplete(() {
      _activeKeys.remove(key);
    });
  }

  Future<void> _downloadEpsImpl(String comicId, int epsOrder) async {
    final entry = entries[comicId];
    if (entry == null) return;

    final info = entry.episodes[epsOrder]!;
    info.status = MangaDownloadStatus.downloading;
    entries.refresh();

    try {
      // 1. 获取所有图片页（支持多服务器分页）
      final allPages = <MangaPage>[];
      int page = 1;
      int totalPages = 1;
      do {
        final result = await _api.getEpsPages(comicId, epsOrder, page: page);
        allPages.addAll(result.pages);
        totalPages = result.pagination.pages;
        page++;
      } while (page <= totalPages);

      info.totalPages = allPages.length;
      info.downloadedPages = 0;
      entries.refresh();
      await _persistMeta();

      // 2. 逐张下载保存
      final dir = await _epsDir(comicId, epsOrder);
      await dir.create(recursive: true);

      for (int i = 0; i < allPages.length; i++) {
        final imgFile = File('${dir.path}/${_pageFileName(i + 1)}');
        if (await imgFile.exists()) {
          info.downloadedPages++;
          entries.refresh();
          continue;
        }

        try {
          final Uint8List bytes = await _api.fetchImageBytes(allPages[i].media);
          await imgFile.writeAsBytes(bytes, flush: true);
          info.downloadedPages++;
          entries.refresh();
        } catch (e) {
          _logger.error('Manga 图片下载失败 $comicId/$epsOrder/p${i + 1}: $e');
          // 单张失败不中断整体，继续下载剩余
        }
      }

      if (info.downloadedPages >= info.totalPages) {
        info.status = MangaDownloadStatus.completed;
      } else {
        info.status = MangaDownloadStatus.error;
        info.errorMsg = '部分图片下载失败（${info.downloadedPages}/${info.totalPages}）';
      }
    } catch (e) {
      info.status = MangaDownloadStatus.error;
      info.errorMsg = e.toString();
      _logger.error('Manga 章节下载失败 $comicId/$epsOrder: $e');
    }

    entries.refresh();
    await _persistMeta();
  }

  /// comicId 白名单：接口返回的是 24 位 hex oid，留一点余量兼容其它站点
  static bool isSafeComicId(String raw) =>
      RegExp(r'^[A-Za-z0-9_-]{1,64}$').hasMatch(raw.trim());

  /// comicId → 落盘目录的唯一出口，非法 ID 在这里挡掉。
  ///
  /// ID 来自漫画接口的 JSON，`../../..` 会让图片写到 manga_downloads 之外，
  /// 更糟的是「删除下载」会带着 recursive 一起把外部目录连根删掉。
  Future<Directory> _comicDir(String comicId) async {
    if (!isSafeComicId(comicId)) {
      throw ArgumentError.value(comicId, 'comicId', '漫画 ID 只允许字母/数字/-/_');
    }
    final docs = await getApplicationDocumentsDirectory();
    return Directory('${docs.path}/manga_downloads/${comicId.trim()}');
  }

  /// 等待单章下载结束（completed/error），返回是否成功；带 30 分钟超时兜底。
  Future<bool> _waitEpsDone(String comicId, int epsOrder) async {
    final info = entries[comicId]?.episodes[epsOrder];
    if (info == null) return false;
    if (info.isCompleted) return true;
    if (info.status == MangaDownloadStatus.error) return false;

    final completer = Completer<bool>();
    final sub = entries.listen((_) {
      final cur = entries[comicId]?.episodes[epsOrder];
      if (cur == null) return;
      if (cur.isCompleted) {
        completer.complete(true);
      } else if (cur.status == MangaDownloadStatus.error) {
        completer.complete(false);
      }
    });
    final timer = Timer(const Duration(minutes: 30), () {
      if (!completer.isCompleted) completer.complete(false);
    });
    final ok = await completer.future;
    timer.cancel();
    sub.cancel();
    return ok;
  }

  /// 把已下载的单章 zip 打包上传到节点并导入媒体库；成功后删除本地章节。
  ///
  /// zip 内路径为 `{漫画名}/{章节名}/图`，解压到目标目录后自然形成层级，
  /// 导入媒体库即呈现为「选择的文件夹 / 漫画名 / 章节名」。
  Future<bool> _pushEpsToNode({
    required String comicId,
    required int epsOrder,
    required String epsTitle,
    required String comicTitle,
    required String nodeId,
    required String targetDir,
    String? baseFolderId,
  }) async {
    String? zipPath;
    try {
      final dir = await _epsDir(comicId, epsOrder);
      if (!await dir.exists()) return false;
      final entryName = _sanitizeDirName(epsTitle, fallback: '第$epsOrder话');
      final comicName = _sanitizeDirName(comicTitle, fallback: '未命名漫画');
      final entryRoot = '$comicName/$entryName';

      nodePushStage.value = '打包：$entryRoot';
      zipPath = await extract_api.zipDirectoryToTmp(srcDir: dir.path, entryRoot: entryRoot);

      final nodes = getIt<NodeSettingsService>();
      nodePushStage.value = '上传：$entryRoot';
      await nodes.uploadArchiveToNode(nodeId: nodeId, zipPath: zipPath, destDir: targetDir);

      nodePushStage.value = '节点导入：$entryRoot';
      await nodes.importNodeMediaFolder(
        nodeId: nodeId,
        folderPath: _joinNodePath(targetDir, entryRoot),
        generateThumbnails: true,
        baseFolderId: baseFolderId,
      );

      // 推送成功 → 删除本地章节（含下载记录）
      await deleteDownload(comicId, epsOrder: epsOrder);
      return true;
    } catch (e) {
      _logger.error('漫画章节推送节点失败 $comicId/$epsOrder: $e');
      return false;
    } finally {
      if (zipPath != null) {
        try {
          File(zipPath).deleteSync();
        } catch (_) {
          // 临时 zip 删不掉交给系统清理，不打断推送流程
        }
      }
    }
  }

  /// 清洗章节名作为节点目录名（去掉 Windows 非法字符）
  String _sanitizeDirName(String title, {required String fallback}) {
    final cleaned = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    return cleaned.isEmpty ? fallback : cleaned;
  }

  /// 拼接节点侧路径：节点可能是 Windows，'/' 在 Win32 同样有效，统一用 '/' 拼接。
  String _joinNodePath(String dir, String name) {
    final base = dir.replaceAll(RegExp(r'[/\\]+$'), '');
    return '$base/$name';
  }

  Future<Directory> _epsDir(String comicId, int epsOrder) async {
    final base = await _comicDir(comicId);
    return Directory('${base.path}/$epsOrder');
  }

  String _pageFileName(int index) => 'p${index.toString().padLeft(4, '0')}.jpg';

  Future<void> _persistMeta() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_kDownloadMetaKey, MangaDownloadEntry.encodeAll(entries));
    } catch (e) {
      _logger.error('Manga 下载元数据持久化失败: $e');
    }
  }
}
