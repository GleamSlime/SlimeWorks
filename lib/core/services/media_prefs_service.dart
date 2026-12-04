import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart' show debugPrint, visibleForTesting;
import 'package:flutter/widgets.dart' show AppLifecycleState, WidgetsBinding, WidgetsBindingObserver;
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/utils/logger.dart';

const Loggers _logger = Loggers(name: '媒体偏好');

/// 视频预览质量等级 → ffmpeg 参数映射。
class ThumbQualityLevel {
  const ThumbQualityLevel({
    required this.label,
    required this.scaleWidth,
    required this.qv,
    required this.frameCount,
    required this.frameCountFallback,
  });

  final String label;

  /// ffmpeg `-vf scale=scaleWidth:-2`
  final int scaleWidth;

  /// ffmpeg `-q:v qv`  (值越小质量越高)
  final int qv;

  /// ffprobe 成功时提取的帧数
  final int frameCount;

  /// ffprobe 失败时提取的帧数（保守）
  final int frameCountFallback;
}

enum FileCheckDepth {
  coverOnly,
  deep;

  String get label => switch (this) {
    coverOnly => '仅检测封面',
    deep => '深度检测',
  };

  String get description => switch (this) {
    coverOnly => '仅检测渲染的封面文件是否存在，不进行树根式深度检测',
    deep => '封面丢失时递归检测所有子资源文件，自动标记丢失的集合和文件夹',
  };
}

/// 为什么实现 [WidgetsBindingObserver]：续播进度是节流落盘的（见
/// [flushVideoResumePositions]），用户直接关窗口/切后台退出时最后那 10 秒的
/// 进度还在内存里。这里自己订阅生命周期，在离开前台时强制补一次写盘——
/// 不用等调用方（预览页）记得调 flush，退出路径本来就不一定走到 dispose。
class MediaPrefsService with WidgetsBindingObserver {
  static const _keyQuality = 'media_thumb_quality';
  static const _keyConcurrency = 'media_thumb_concurrency';
  static const _keyRemoteCoverWidth = 'media_remote_cover_width';
  static const _keyRemoteImageWidth = 'media_remote_image_width';
  static const _keyLocalPreviewWidth = 'media_local_preview_width';
  static const _keyCacheLimitBytes = 'media_cache_limit_bytes';
  static const _keyPrivacyMode = 'media_privacy_mode';
  static const _keyPrivacyBlurSigma = 'media_privacy_blur_sigma';
  static const _keyVideoScrubPreload = 'media_video_scrub_preload';

  /// 质量等级 1-5 (默认 3)。
  final quality = 3.obs;

  /// 封面生成并发量 1-20 (默认 8)。位图/视频/音频封面与 scrub 帧共享此 ffmpeg 信号量。
  final concurrency = 8.obs;

  /// 视频 scrub 帧预生成（默认开）。开启时 tile 挂载即后台抽全套帧；
  /// 关闭后仅在悬停时抽取，未悬停的视频用默认封面帧代替。
  final videoScrubPreload = true.obs;

  /// 「节点可用图片清晰度」的特殊档位：跟随「本地缩略图质量」，含原图(0)时也用原图。
  static const followLocalWidth = -1;

  /// 节点可用图片宽度(px)：从节点拉取集合封面缩略图时用的目标宽度，0 表示原图，默认 240px。
  /// 取值为 [followLocalWidth](-1) 时严格跟随 [localPreviewWidth]。
  final remoteCoverWidth = 240.obs;

  /// 实际生效的节点可用图片宽度：「随本地」档取本地缩略图质量（含原图）。
  int get effectiveRemoteCoverWidth =>
      remoteCoverWidth.value == followLocalWidth
          ? localPreviewWidth.value
          : remoteCoverWidth.value;

  /// 拉取远程图片宽度(px)，0 表示原图，默认 0（原图）。
  final remoteImageWidth = 0.obs;

  /// 本地缩略图质量(px)：为本地媒体资源生成缓存缩略图（资源旁 .SlimeWorks/tmp）
  /// 的目标宽度，同时用作列表图片解码的 cacheWidth；0 表示原图，默认 480px。
  final localPreviewWidth = 480.obs;

  /// 缓存大小上限（字节），0 表示不限制，默认 1 GB。
  final cacheLimitBytes = (1 * 1024 * 1024 * 1024).obs;

  /// 隐私模式（默认关闭）。开启后所有封面图高斯模糊。
  final privacyMode = false.obs;

  /// 隐私模糊强度（sigma值），默认 15.0，范围 5.0-40.0。
  final privacyBlurSigma = 15.0.obs;

  /// 伪封面（默认关闭）。开启后真实封面整张换成 [fakeCoverPath] 指定的那张无害图片，
  /// 不模糊也不加锁角标，旁人看不出这里藏着内容。开启时优先于 [privacyMode] 的高斯模糊。
  final fakeCover = false.obs;

  /// 伪封面使用的本地图片路径，可在媒体设置里换成任意图片。
  final fakeCoverPath = defaultFakeCoverPath.obs;

  static const _keyFileCheckDepth = 'media_file_check_depth';
  static const _keyFakeCover = 'media_fake_cover';
  static const _keyFakeCoverPath = 'media_fake_cover_path';
  static const _keyVideoVolume = 'media_video_volume';
  static const _keyVideoWaveformSeek = 'media_video_waveform_seek';
  static const _keyVideoAudioOnly = 'media_video_audio_only';
  static const _keyDetailColumnCount = 'media_detail_column_count';
  static const _keyVideoResumePosition = 'media_video_resume_positions';

  /// 预览页视频/音频的播放音量（0~100，默认 100）。
  /// 每换一个 Player 实例都要重新套用，否则调过的音量在切页后就丢了。
  final videoVolume = 100.0.obs;

  /// 视频预览「振幅进度条」开关（默认关闭）。
  /// 开启后进度条从普通横条换成按音频振幅显示的波形条，高声段一眼可见、点击即跳；
  /// 跨会话沿用，每个预览页初始化时读取。仅桌面端本地文件有波形可显示。
  final videoWaveformSeek = false.obs;

  /// 「只听」模式：开启后隐藏画面只保留声音。跨视频、跨会话沿用，
  /// 否则翻到下一条又突然出画，不符合「只听」的连续使用预期。
  final videoAudioOnly = false.obs;

  /// 集合详情页网格列数（默认 3，范围 1~10）。
  /// 原先只存在页面 State 里，切页即丢；持久化后跨会话沿用。
  final detailColumnCount = 3.obs;

  /// 视频断点续播位置：filePath/URL → 毫秒。
  ///
  /// 远程节点视频也用同一份（key 就是它的 http 直链），
  /// 本地与远程续播体验一致。片头/片尾附近的进度不恢复，由调用方判断。
  /// 表本身按 LRU 截断到 [resumeMaxEntries] 条（Map 是插入序，队首即最久未碰）。
  final videoResumePositions = <String, int>{}.obs;

  /// 续播表最多记多少条：一部片一条，500 条足够覆盖真实观看史，
  /// 无上限时这个 map 会跟着看过的每一集一路长下去、每次落盘也整体 jsonEncode。
  static const int resumeMaxEntries = 500;

  /// 伪封面的出厂默认图：只是开发机上的一张壁纸，换台机器读不到时封面退成实色底，
  /// 在媒体设置里换成任意本地图片即可。
  static const String defaultFakeCoverPath =
      r'C:\Users\47888\OneDrive\图片\ROG-OLED-Monitor-Wallpaper_16x9.jpg';

  final fileCheckDepth = FileCheckDepth.coverOnly.obs;

  /// 缓存大小上限预设列表。
  static const cacheLimitPresets = [
    (label: '512 MB', value: 512 * 1024 * 1024),
    (label: '1 GB', value: 1 * 1024 * 1024 * 1024),
    (label: '2 GB', value: 2 * 1024 * 1024 * 1024),
    (label: '5 GB', value: 5 * 1024 * 1024 * 1024),
    (label: '10 GB', value: 10 * 1024 * 1024 * 1024),
    (label: '无限制', value: 0),
  ];

  /// 节点可用图片宽度预设列表。
  static const remoteCoverWidthPresets = [
    (label: '随本地', value: followLocalWidth),
    (label: '原图', value: 0),
    (label: '960px', value: 960),
    (label: '720px', value: 720),
    (label: '480px', value: 480),
    (label: '360px', value: 360),
    (label: '240px', value: 240),
    (label: '180px', value: 180),
    (label: '120px', value: 120),
    (label: '100px', value: 100),
    (label: '50px', value: 50),
  ];

  /// 拉取远程图片宽度预设列表（比封面更高分辨率）。
  static const remoteImageWidthPresets = [
    (label: '原图', value: 0),
    (label: '1920px', value: 1920),
    (label: '1080px', value: 1080),
    (label: '720px', value: 720),
    (label: '480px', value: 480),
    (label: '360px', value: 360),
  ];

  /// 本地缩略图质量预设列表。
  static const localPreviewWidthPresets = [
    (label: '原图', value: 0),
    (label: '1080px', value: 1080),
    (label: '720px', value: 720),
    (label: '480px', value: 480),
    (label: '360px', value: 360),
    (label: '240px', value: 240),
  ];

  static const levels = [
    ThumbQualityLevel(label: '极低', scaleWidth: 120, qv: 10, frameCount: 3, frameCountFallback: 2),
    ThumbQualityLevel(label: '低', scaleWidth: 180, qv: 8, frameCount: 4, frameCountFallback: 2),
    ThumbQualityLevel(label: '中', scaleWidth: 240, qv: 6, frameCount: 6, frameCountFallback: 3),
    ThumbQualityLevel(label: '高', scaleWidth: 360, qv: 4, frameCount: 6, frameCountFallback: 3),
    ThumbQualityLevel(label: '超高', scaleWidth: 480, qv: 3, frameCount: 8, frameCountFallback: 4),
  ];

  ThumbQualityLevel get currentLevel => levels[(quality.value - 1).clamp(0, levels.length - 1)];

  bool _lifecycleHooked = false;

  Future<void> init() async {
    _hookLifecycle();
    final prefs = await SharedPreferences.getInstance();
    quality.value = (prefs.getInt(_keyQuality) ?? 3).clamp(1, 5);
    concurrency.value = (prefs.getInt(_keyConcurrency) ?? 8).clamp(1, 20);
    remoteCoverWidth.value = prefs.getInt(_keyRemoteCoverWidth) ?? 240;
    remoteImageWidth.value = prefs.getInt(_keyRemoteImageWidth) ?? 0;
    localPreviewWidth.value = prefs.getInt(_keyLocalPreviewWidth) ?? 480;
    cacheLimitBytes.value = prefs.getInt(_keyCacheLimitBytes) ?? (1 * 1024 * 1024 * 1024);
    privacyMode.value = prefs.getBool(_keyPrivacyMode) ?? false;
    videoScrubPreload.value = prefs.getBool(_keyVideoScrubPreload) ?? true;
    privacyBlurSigma.value = (prefs.getDouble(_keyPrivacyBlurSigma) ?? 15.0).clamp(5.0, 40.0);
    fakeCover.value = prefs.getBool(_keyFakeCover) ?? false;
    fakeCoverPath.value = prefs.getString(_keyFakeCoverPath) ?? defaultFakeCoverPath;
    videoVolume.value = (prefs.getDouble(_keyVideoVolume) ?? 100.0).clamp(0.0, 100.0);
    videoWaveformSeek.value = prefs.getBool(_keyVideoWaveformSeek) ?? false;
    videoAudioOnly.value = prefs.getBool(_keyVideoAudioOnly) ?? false;
    detailColumnCount.value = (prefs.getInt(_keyDetailColumnCount) ?? 3).clamp(1, 10);
    // 续播表以 JSON 字符串存：路径当 key 可能含任意字符，单独建索引键太脏
    final resumeRaw = prefs.getString(_keyVideoResumePosition);
    if (resumeRaw != null && resumeRaw.isNotEmpty) {
      try {
        final decoded = jsonDecode(resumeRaw);
        if (decoded is Map) {
          final restored = <String, int>{};
          decoded.forEach((key, value) {
            if (key is String && value is num && value > 0) {
              restored[key] = value.toInt();
            }
          });
          videoResumePositions.assignAll(restored);
          // 旧版本无上限，存量表可能远超上限：载入后立刻按 LRU 截断
          _trimResumePositions();
        }
      } catch (e) {
        debugPrint('[MediaPrefs] 续播位置解析失败: $e');
      }
    }
    final depthStr = prefs.getString(_keyFileCheckDepth) ?? 'coverOnly';
    fileCheckDepth.value = FileCheckDepth.values.firstWhere(
      (e) => e.name == depthStr,
      orElse: () => FileCheckDepth.coverOnly,
    );
  }

  void _hookLifecycle() {
    if (_lifecycleHooked) return;
    try {
      WidgetsBinding.instance.addObserver(this);
      _lifecycleHooked = true;
    } catch (e) {
      // 没有 binding（纯 Dart 环境/单测未初始化）时只是少了退出兜底，不影响功能
      debugPrint('[MediaPrefs] 生命周期钩子注册失败: $e');
    }
  }

  /// 离开前台（含退出、切后台、窗口被关到托盘）时把续播表补写一次。
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    if (state != AppLifecycleState.resumed) {
      unawaited(flushVideoResumePositions());
    }
  }

  /// 服务销毁时摘掉观察者，避免重复注册。
  void dispose() {
    if (_lifecycleHooked) {
      try {
        WidgetsBinding.instance.removeObserver(this);
      } catch (_) {}
      _lifecycleHooked = false;
    }
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
  }

  Future<void> setQuality(int v) async {
    quality.value = v.clamp(1, 5);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyQuality, quality.value);
  }

  Future<void> setConcurrency(int v) async {
    concurrency.value = v.clamp(1, 20);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyConcurrency, concurrency.value);
  }

  /// 设置节点可用图片宽度，0 表示原图，-1（[followLocalWidth]）表示随本地缩略图质量。
  Future<void> setRemoteCoverWidth(int v) async {
    remoteCoverWidth.value = v == followLocalWidth ? v : (v < 0 ? 0 : v);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyRemoteCoverWidth, remoteCoverWidth.value);
  }

  /// 设置远程图片预览拉取宽度，0 表示原图。
  Future<void> setRemoteImageWidth(int v) async {
    remoteImageWidth.value = v < 0 ? 0 : v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyRemoteImageWidth, remoteImageWidth.value);
  }

  /// 设置本地图片列表预览宽度（cacheWidth），0 表示原图。
  Future<void> setLocalPreviewWidth(int v) async {
    localPreviewWidth.value = v < 0 ? 0 : v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyLocalPreviewWidth, localPreviewWidth.value);
  }

  /// 设置缓存大小上限（字节），0 表示不限制。
  Future<void> setCacheLimitBytes(int v) async {
    cacheLimitBytes.value = v < 0 ? 0 : v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyCacheLimitBytes, cacheLimitBytes.value);
  }

  Future<void> setPrivacyMode(bool v) async {
    privacyMode.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyPrivacyMode, v);
  }

  /// 设置视频 scrub 帧预生成开关。
  Future<void> setVideoScrubPreload(bool v) async {
    videoScrubPreload.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyVideoScrubPreload, v);
  }

  Future<void> setPrivacyBlurSigma(double v) async {
    privacyBlurSigma.value = v.clamp(5.0, 40.0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyPrivacyBlurSigma, privacyBlurSigma.value);
  }

  /// 设置伪封面开关。
  Future<void> setFakeCover(bool v) async {
    fakeCover.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyFakeCover, v);
  }

  /// 设置伪封面使用的本地图片路径。
  Future<void> setFakeCoverPath(String v) async {
    fakeCoverPath.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFakeCoverPath, v);
  }

  Future<void> setFileCheckDepth(FileCheckDepth v) async {
    fileCheckDepth.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyFileCheckDepth, v.name);
  }

  /// 设置预览页播放音量（0~100），写入后下次打开预览直接沿用。
  Future<void> setVideoVolume(double v) async {
    videoVolume.value = v.clamp(0.0, 100.0);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble(_keyVideoVolume, videoVolume.value);
  }

  /// 设置视频预览「振幅进度条」开关，写入后下次打开预览直接沿用。
  Future<void> setVideoWaveformSeek(bool v) async {
    videoWaveformSeek.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyVideoWaveformSeek, v);
  }

  /// 设置视频预览「只听」开关，写入后切换视频/下次打开继续沿用。
  Future<void> setVideoAudioOnly(bool v) async {
    videoAudioOnly.value = v;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool(_keyVideoAudioOnly, v);
  }

  /// 保存集合详情页网格列数（1~10，跨会话沿用）。
  Future<void> setDetailColumnCount(int v) async {
    detailColumnCount.value = v.clamp(1, 10);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt(_keyDetailColumnCount, detailColumnCount.value);
  }

  /// 记录/覆盖某个视频的续播位置（毫秒）。
  ///
  /// 片头 5 秒内不记录（等于没看），这样用户从头看完再打开仍是开头。
  ///
  /// 落盘策略：播放器每秒 tick 一次，每次都整体 jsonEncode + 写盘纯属浪费
  /// （表越大越贵）。**结构变化**（新增/删除条目）立刻写，**值更新**（同一条
  /// 路径的进度前进）按 ≥[resumePersistInterval] 节流，最坏丢 10 秒进度；
  /// 暂停/退出/页面销毁时调 [flushVideoResumePositions] 立刻补齐。
  Future<void> setVideoResumePosition(String source, int positionMs) async {
    if (source.isEmpty) return;
    const headGuard = 5000;
    if (positionMs <= headGuard) {
      // 回到片头就把记录清掉，别留一个"续播到第 1 秒"的假记忆
      if (videoResumePositions.remove(source) == null) return;
      await _persistResumePositions();
      return;
    }
    final isNewEntry = !videoResumePositions.containsKey(source);
    // 先删后插：Map 保持插入序，重插一次才把这条挪到队尾，LRU 淘汰的
    // 就永远是真正最久没碰过的那条，而不是当前正在播的这一条
    videoResumePositions.remove(source);
    videoResumePositions[source] = positionMs;
    _trimResumePositions();
    if (isNewEntry) {
      await _persistResumePositions();
    } else {
      _scheduleResumePersist();
    }
  }

  /// 视频的续播位置（毫秒）；没有记录返回 null。
  int? videoResumePosition(String source) => videoResumePositions[source];

  /// 续播表节流落盘间隔。
  static const Duration resumePersistInterval = Duration(seconds: 10);

  DateTime? _lastResumePersistAt;
  bool _resumeDirty = false;
  Timer? _resumeFlushTimer;

  /// 实际写盘次数，仅供单测断言节流是否真的生效。
  @visibleForTesting
  int resumePersistCount = 0;

  /// LRU 截断：超出上限时从队首（最久未碰）逐条丢弃。
  void _trimResumePositions() {
    while (videoResumePositions.length > resumeMaxEntries) {
      videoResumePositions.remove(videoResumePositions.keys.first);
    }
  }

  void _scheduleResumePersist() {
    _resumeDirty = true;
    final last = _lastResumePersistAt;
    final elapsed = last == null ? resumePersistInterval : DateTime.now().difference(last);
    if (elapsed >= resumePersistInterval) {
      unawaited(flushVideoResumePositions());
      return;
    }
    // 尾部补一次：只靠"下一次 tick 跨过 10s 边界"的话，用户暂停在中间时段
    // 就可能永远等不到那次落盘，最后一段进度白丢
    _resumeFlushTimer ??= Timer(resumePersistInterval - elapsed, () {
      _resumeFlushTimer = null;
      unawaited(flushVideoResumePositions());
    });
  }

  /// 立刻把续播表写盘（视频暂停/关闭、页面销毁、应用退出时调用）。
  Future<void> flushVideoResumePositions() async {
    _resumeFlushTimer?.cancel();
    _resumeFlushTimer = null;
    if (!_resumeDirty) return;
    _resumeDirty = false;
    await _persistResumePositions();
  }

  Future<void> _persistResumePositions() async {
    _lastResumePersistAt = DateTime.now();
    resumePersistCount++;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_keyVideoResumePosition, jsonEncode(videoResumePositions));
  }

  /// 返回所有媒体缓存目录（视频帧缩略图 + 封面图缩略图 + 视频预览波形）。
  /// 路径结构：`AppSupport/SlimeWorks/library/media/{thumbnails,covers,waveforms}`
  Future<List<Directory>> getCacheDirs() async {
    final appDir = await getApplicationSupportDirectory();
    // 兼容旧路径（直接在 appDir 下）和新路径（library/media 子目录）
    final base = '${appDir.path}${Platform.pathSeparator}';
    return [
      Directory('${base}library${Platform.pathSeparator}media${Platform.pathSeparator}thumbnails'),
      Directory('${base}library${Platform.pathSeparator}media${Platform.pathSeparator}covers'),
      // 视频预览振幅进度条的波形缓存（峰值 JSON，几 KB 一条）
      Directory('${base}library${Platform.pathSeparator}media${Platform.pathSeparator}waveforms'),
      // 旧路径保留用于计算（不再写入，但可能存在旧缓存文件）
      Directory('${base}thumbnails'),
      Directory('${base}cover_thumb_cache'),
    ];
  }

  /// 返回对用户展示的权威缓存根目录（新结构）。
  Future<Directory> getMediaCacheBaseDir() async {
    final appDir = await getApplicationSupportDirectory();
    return Directory(
      '${appDir.path}${Platform.pathSeparator}library${Platform.pathSeparator}media',
    );
  }

  /// 计算所有缩略图缓存目录大小（字节），包含旧路径兼容计算。
  Future<int> calcCacheSizeBytes() async {
    try {
      int total = 0;
      for (final dir in await getCacheDirs()) {
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is File) {
            try {
              total += entity.lengthSync();
            } catch (_) {}
          }
        }
      }
      return total;
    } catch (e) {
      _logger.error('[MediaPrefs] calcCacheSizeBytes error: $e');
      return 0;
    }
  }

  /// 清空所有缓存目录（含旧路径）。
  Future<void> clearCache() async {
    try {
      for (final dir in await getCacheDirs()) {
        if (dir.existsSync()) {
          await dir.delete(recursive: true);
        }
      }
      _logger.info('[MediaPrefs] 缓存已清除');
    } catch (e) {
      _logger.error('[MediaPrefs] clearCache error: $e');
    }
  }

  /// 检查缓存大小，若超过 [cacheLimitBytes] 则删除最旧的文件，删到上限的 50%。
  /// [cacheLimitBytes] 为 0 时跳过检查。
  Future<void> trimCacheToLimit() async {
    final limitBytes = cacheLimitBytes.value;
    if (limitBytes <= 0) return; // 0 = 无限制

    try {
      // 收集所有缓存文件及其修改时间
      final files = <({File file, DateTime modified, int size})>[];
      int totalBytes = 0;

      for (final dir in await getCacheDirs()) {
        if (!dir.existsSync()) continue;
        await for (final entity in dir.list(recursive: true, followLinks: false)) {
          if (entity is! File) continue;
          try {
            final stat = entity.statSync();
            files.add((file: entity, modified: stat.modified, size: stat.size));
            totalBytes += stat.size;
          } catch (_) {}
        }
      }

      if (totalBytes <= limitBytes) return; // 未超限，无需清理

      // 按修改时间升序（最旧的在前）
      files.sort((a, b) => a.modified.compareTo(b.modified));

      final targetBytes = limitBytes ~/ 2; // 删到 50%
      int deletedBytes = 0;

      for (final entry in files) {
        if (totalBytes - deletedBytes <= targetBytes) break;
        try {
          entry.file.deleteSync();
          deletedBytes += entry.size;
        } catch (_) {}
      }

      _logger.info(
        '[MediaPrefs] trimCacheToLimit: 删除 ${(deletedBytes / 1024 / 1024).toStringAsFixed(1)} MB'
        '  (剩余 ${((totalBytes - deletedBytes) / 1024 / 1024).toStringAsFixed(1)} MB)',
      );
    } catch (e) {
      _logger.error('[MediaPrefs] trimCacheToLimit error: $e');
    }
  }
}
