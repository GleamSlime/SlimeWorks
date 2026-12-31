import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:smart_context_menu/smart_context_menu.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/asr/asr_models.dart';
import 'package:slime_works/core/services/asr/asr_settings_service.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/pages/collection/picture/components/lost_badge.dart';
import 'package:slime_works/pages/collection/picture/components/media_card_context_menu.dart';
import 'package:slime_works/pages/collection/picture/components/media_cutout_card.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/components/icons/stroke_icons.g.dart';

class MediaItemTile extends StatefulWidget {
  const MediaItemTile({
    super.key,
    required this.item,
    required this.source,
    required this.onTap,
    this.onRequestScrubFrames,
    this.onRequestAudioCover,
    this.onOpenFolder,
    this.onDeleteFile,
    this.onDeleteNodeLocalFile,
    this.deleteNodeLocalFileLabel,
    this.onSaveToGallery,
    this.onRecognizeSubtitle,
    this.onTranslateSubtitle,
    this.fixedHeight,
    this.showOverlay = true,
    this.isLost = false,
    this.coverLoading = false,
    this.coverFallbackSource,
    this.coverHandoffSource,
    this.tags = const <String>[],
    this.onEditTags,
    this.resumeSource,
  });

  final media_api.MediaItem item;
  final String? source;
  final VoidCallback onTap;

  /// 仅本地视频提供：异步返回均匀分布的帧文件路径列表。
  final Future<List<String>> Function()? onRequestScrubFrames;

  /// 仅本地音频提供：异步返回提取出的嵌入专辑封面缩略图路径。
  final Future<String?> Function()? onRequestAudioCover;

  /// 在文件管理器中显示该文件（本地）。
  final VoidCallback? onOpenFolder;

  /// 删除该文件（本地）。
  final VoidCallback? onDeleteFile;

  /// 删除节点本地文件（远程资源）。
  final VoidCallback? onDeleteNodeLocalFile;

  /// 节点本地文件删除按钮的文案，默认为「删除节点本地文件」。
  final String? deleteNodeLocalFileLabel;

  /// 保存图片到相册（移动端）。
  final VoidCallback? onSaveToGallery;

  /// 识别该媒体文件的字幕并输出 SRT（仅本地音视频且扩展名受支持时由父级传入）。
  /// 参数为识别语言代码（auto/ko/ja/zh/yue/en），由右键子菜单选定。
  final void Function(String language)? onRecognizeSubtitle;

  /// 把同名 .srt 翻译成中文（仅本地音视频由父级传入；有无字幕由动作内部校验）。
  final VoidCallback? onTranslateSubtitle;

  /// 瀑布流模式下由外部指定的固定高度（null = 填满格子）。
  final double? fixedHeight;

  /// 远程图片兜底原图 URL：缩略图 2s 未返回时临时改用原图充当封面。
  final String? coverFallbackSource;

  /// 降级交接源：来源卡片刚展示过、已解码的封面（集合详情首格传集合卡封面）。
  /// 仅本地路径有意义；与主源相同时组件内部自动跳过。
  final String? coverHandoffSource;

  /// 资源标签：显示在封面左上角，右键/长按菜单可编辑
  final List<String> tags;

  /// 打开标签编辑弹窗
  final VoidCallback? onEditTags;

  /// 已看进度的键（与预览器读写的 resume 键一致），为空不显示进度角标
  final String? resumeSource;

  /// 是否显示叠加层（类型标签 + 标题栏）。
  final bool showOverlay;

  final bool isLost;

  /// 本地图片缩略图仍在生成：由 VM 统一给出，`source` 为空时据此显示加载态。
  final bool coverLoading;

  @override
  State<MediaItemTile> createState() => _MediaItemTileState();
}

class _MediaItemTileState extends State<MediaItemTile> {
  bool _hovering = false;
  double _hoverRatio = 0.0;
  List<String>? _scrubFrames;
  bool _loadingFrames = false;
  String? _audioCoverPath;
  bool _loadingAudioCover = false;

  Worker? _privacyWorker;

  // ── 远程缩略图 2s 超时兜底状态 ─────────────────────────────────────────
  // 缩略图请求后台继续生成；超时后临时切原图，生成完成再切回缩略图。
  bool _coverFallbackActive = false;
  bool _coverThumbReady = false;

  /// 预取缩略图失败（节点忙回 503、原图已丢等）：与「成功但还没解码完」区分开。
  bool _coverPrecacheFailed = false;

  /// 远程视频封面确认不存在（节点抽不出帧、404）：进程级记住，滚动重建后不再反复请求。
  /// 截取新封面会换 URL（带版本号），自然绕开这里的否定缓存。
  static final Set<String> _videoCoverMisses = <String>{};
  Timer? _coverFallbackTimer;

  /// 兜底原图的退避策略（进程级共享）。
  ///
  /// 慢节点上同一屏会反复超时，而兜底打的是原图（解码最吃内存）。
  /// 记连续超时就能把重复兜底逐次推远，直到彻底放弃兜底只剩占位；
  /// 缩略图后台预取一直没停，真生成好了照样切回缩略图。
  static final CoverFallbackBackoff _fallbackBackoff = CoverFallbackBackoff();

  @override
  void initState() {
    super.initState();
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt.get<MediaPrefsService>()
        : null;
    if (prefs != null) {
      _privacyWorker = ever(prefs.privacyMode, (_) {
        if (mounted) setState(() {});
      });
    }
    // 音频 tile：立即后台提取嵌入封面
    if (_isAudio && widget.onRequestAudioCover != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadAudioCover());
    }
    // 远程图片：预取缩略图并启动 2s 兜底计时
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _prepareCoverFallback());
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 视频 scrub 预生成受「预生成视频悬停帧」开关控制（默认开）。
    // 不放 initState：MediaPrefsService 为异步 init，首帧构建时可能仍是字段默认值，
    // 且依赖建立后的重建会重新走这里，用户切开关后 tile 能实际生效。
    _maybePreloadScrub();
  }

  void _maybePreloadScrub() {
    if (!_isVideo || widget.onRequestScrubFrames == null) return;
    final prefs = getIt.isRegistered<MediaPrefsService>()
        ? getIt.get<MediaPrefsService>()
        : null;
    if (prefs != null && !prefs.videoScrubPreload.value) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _loadScrubFrames());
  }

  @override
  void didUpdateWidget(MediaItemTile oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.coverFallbackSource != widget.coverFallbackSource) {
      _coverFallbackActive = false;
      _coverThumbReady = false;
      _coverPrecacheFailed = false;
      _coverFallbackTimer?.cancel();
      _coverFallbackTimer = null;
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _prepareCoverFallback());
    }
  }

  @override
  void dispose() {
    _coverFallbackTimer?.cancel();
    _privacyWorker?.dispose();
    super.dispose();
  }

  /// 远程缩略图可用兜底时：预取缩略图 + 启动超时计时。
  void _prepareCoverFallback() {
    if (!mounted) return;
    final src = widget.source;
    final fallback = widget.coverFallbackSource;
    // 仅远程缩略图 URL 且提供了不同于缩略图的原图 URL 时启用
    if (src == null ||
        !src.startsWith('http') ||
        fallback == null ||
        fallback == src) {
      return;
    }
    // 已确认这个资源没有封面：连预取都不发，直接留占位
    if (_isVideo && _videoCoverMisses.contains(src)) return;
    _coverThumbReady = false;
    _coverPrecacheFailed = false;
    // 后台预取缩略图（不阻塞 UI），完成后切回缩略图。
    // onError 必须显式给：不传时 precacheImage 会把加载失败上报给 FlutterError，
    // 节点并发打满回 503 时整屏卡片各报一条，日志全是这类噪声；而它一旦给了，
    // 失败的 Future 也会正常完成，所以成功分支要靠 _coverPrecacheFailed 挡掉。
    precacheImage(
      NetworkImage(src),
      context,
      onError: (_, _) {
        // tile 回收后旧 precache 的失败仍会回调：src 已变就丢弃，免得取消新 item 计时器、对旧 URL 记退避
        if (widget.source != src) return;
        // 缩略图生成失败（节点忙回 503 等）：与超时走同一条退避闸门。
        // 旧实现在这里直接切原图，于是每次重建/滚动都立刻再打一次原图，
        // 慢节点下同一屏能连着打十几张 4K。
        _coverPrecacheFailed = true;
        if (!mounted) return;
        _scheduleFallback(src);
      },
    ).then((_) {
      // 回收后旧 precache 的完成回调同样会触发（失败也正常完成）：src 已变就丢弃，免得替新 item 取消计时器/置就绪
      if (widget.source != src) return;
      if (_coverPrecacheFailed) return;
      _coverFallbackTimer?.cancel();
      if (!mounted) return;
      setState(() {
        _coverThumbReady = true;
        _coverFallbackActive = false;
      });
    });
    // 2s 未就绪则临时采用原图；同一 URL 反复超时按 2s/4s/8s 退避，
    // 超过上限干脆不兜底——否则每次重建都会再打一次原图，慢节点下内存越滚越大
    _scheduleFallback(src);
  }

  /// 起兜底计时器；退避到上限后不再起（保持占位，等缩略图预取回来）。
  void _scheduleFallback(String src) {
    _coverFallbackTimer?.cancel();
    final delay = _fallbackBackoff.delayFor(src);
    if (delay == null) return;
    _coverFallbackTimer = Timer(delay, () {
      if (!mounted || _coverThumbReady) return;
      _fallbackBackoff.recordAttempt(src);
      setState(() => _coverFallbackActive = true);
    });
  }

  /// 计算实际展示的图片源：远程缩略图超时未返回时临时使用原图。
  String? _coverEffectiveSrc(String? src) {
    if (src == null || !src.startsWith('http')) return src;
    if (_coverThumbReady) return src;
    if (_coverFallbackActive) return widget.coverFallbackSource ?? src;
    return src;
  }

  bool get _isVideo => widget.item.kind == media_api.MediaKind.video;
  bool get _isAudio => widget.item.kind == media_api.MediaKind.audio;
  bool get _isImage => widget.item.kind == media_api.MediaKind.image;
  bool get _isBook => widget.item.kind == media_api.MediaKind.book;

  /// 封面是否正在生成（视频抽帧 / 音频提取 / 本地图片缩略图）：此时 source 为空应显示加载态。
  /// 图片这一档优先用宿主传入的 [MediaItemTile.coverLoading]（与 VM 的缩略图判定同源）。
  bool get _coverLoading =>
      (_isVideo && widget.onRequestScrubFrames != null && _loadingFrames) ||
      (_isAudio && widget.onRequestAudioCover != null && _loadingAudioCover) ||
      (_isImage && widget.coverLoading);

  /// 左下镂空标签用的类型名
  String get _kindLabel => _isBook
      ? '书籍'
      : _isAudio
          ? '音频'
          : _isVideo
              ? '视频'
              : '图片';

  String? get _displaySource {
    if (_isBook) {
      // 原始 TXT/EPUB/PDF 不是图片；媒体源构建也不会为书籍返回可解码封面。
      return null;
    }
    if (_isVideo) {
      // 未提供 scrub 帧处理器时，仅远程（节点 URL）的 source 可能是服务端生成的封面缩略图；
      // 本地视频的 source 是原始文件（如 .mp4），Image 无法解码，必须返回空占位而非原文件，
      // 否则会把视频当图片解码而抛「Invalid image data」。
      if (widget.onRequestScrubFrames == null) {
        final s = widget.source;
        if (s == null || s.isEmpty || !s.startsWith('http')) return null;
        // 字段/服务端确认没有封面后不再反复触发加载
        if (_videoCoverMisses.contains(s)) return null;
        return s;
      }
      final frames = _scrubFrames;
      if (frames != null && frames.isNotEmpty) {
        if (_hovering) {
          final idx = (_hoverRatio * (frames.length - 1))
              .round()
              .clamp(0, frames.length - 1);
          return frames[idx];
        }
        return frames[frames.length > 1 ? 1 : 0];
      }
      return null;
    }
    if (_isAudio) {
      if (widget.onRequestAudioCover == null) return widget.source;
      return _audioCoverPath;
    }
    return widget.source;
  }

  Future<void> _loadScrubFrames() async {
    if (_loadingFrames || _scrubFrames != null) return;
    if (widget.onRequestScrubFrames == null) return;
    setState(() => _loadingFrames = true);
    try {
      final frames = await widget.onRequestScrubFrames!();
      if (mounted) {
        setState(() {
          _scrubFrames = frames;
          _loadingFrames = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingFrames = false);
    }
  }

  Future<void> _loadAudioCover() async {
    if (_loadingAudioCover || _audioCoverPath != null) return;
    if (widget.onRequestAudioCover == null) return;
    setState(() => _loadingAudioCover = true);
    try {
      final path = await widget.onRequestAudioCover!();
      if (mounted) {
        setState(() {
          _audioCoverPath = path;
          _loadingAudioCover = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingAudioCover = false);
    }
  }

  List<SmartContextMenuItem> _menuItems(BuildContext context) {
    final hasDestructive =
        widget.onDeleteFile != null || widget.onDeleteNodeLocalFile != null;
    final hasPlainActions = widget.onOpenFolder != null ||
        widget.onSaveToGallery != null ||
        widget.onRecognizeSubtitle != null ||
        widget.onTranslateSubtitle != null ||
        widget.onEditTags != null;
    return [
      if (widget.onOpenFolder != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'open_folder',
            label: '打开所在文件夹',
            icon: StrokeIcons.folderOpen,
            onTap: widget.onOpenFolder!,
          ),
        ),
      if (widget.onSaveToGallery != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'save',
            label: '保存到相册',
            icon: StrokeIcons.photoLibrary,
            onTap: widget.onSaveToGallery!,
          ),
        ),
      if (widget.onRecognizeSubtitle != null)
        SmartContextMenuItem.submenu(
          id: 'recognize_subtitle',
          title: '识别字幕',
          leading: buildMediaCardMenuLeading(
            StrokeIcons.recordVoiceOver,
            color: AppSemantic.of(context).textPrimary,
          ),
          titleStyle: buildMediaCardMenuTitleStyle(
            context,
            color: AppSemantic.of(context).textPrimary,
          ),
          padding: kMediaCardMenuItemPadding,
          childrenGap: kMediaCardMenuItemChildrenGap,
          children: _subtitleLanguageItems(),
        ),
      if (widget.onTranslateSubtitle != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'translate_subtitle',
            label: '翻译字幕为中文',
            icon: StrokeIcons.translate,
            onTap: widget.onTranslateSubtitle!,
          ),
        ),
      if (widget.onEditTags != null)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
              id: 'edit_tags',
              label: '标签',
              icon: StrokeIcons.label,
              onTap: widget.onEditTags!),
        ),
      // 不可逆动作和普通动作之间断一行，避免鼠标停在原处时误删文件。
      if (hasDestructive) ...[
        if (hasPlainActions) mediaCardMenuDivider('destructive_group'),
        if (widget.onDeleteFile != null)
          buildMediaCardMenuAction(
            context,
            MediaCardMenuAction(
              id: 'delete',
              label: '删除本地文件',
              icon: StrokeIcons.deleteOutline,
              destructive: true,
              onTap: widget.onDeleteFile!,
            ),
          ),
        if (widget.onDeleteNodeLocalFile != null)
          buildMediaCardMenuAction(
            context,
            MediaCardMenuAction(
              id: 'delete_node_local',
              label: widget.deleteNodeLocalFileLabel ?? '删除节点本地文件',
              icon: StrokeIcons.cloudOff,
              destructive: true,
              onTap: widget.onDeleteNodeLocalFile!,
            ),
          ),
      ],
    ];
  }

  /// 识别字幕的语言子菜单：SenseVoice 的自动检测对日韩语音频经常判错，
  /// 所以这里让使用方按素材显式指定，并把本次选择记住作为下次默认。
  List<SmartContextMenuItem> _subtitleLanguageItems() {
    final asr = getIt.isRegistered<AsrSettingsService>()
        ? getIt<AsrSettingsService>()
        : null;
    final preferred = asr?.defaultLanguage.value;
    return [
      for (final option in kAsrLanguages)
        buildMediaCardMenuAction(
          context,
          MediaCardMenuAction(
            id: 'language_${option.code}',
            label: option.label,
            icon: StrokeIcons.translate,
            selected: option.code == preferred,
            onTap: () => widget.onRecognizeSubtitle?.call(option.code),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final item = widget.item;
    final src = _coverEffectiveSrc(_displaySource);
    final showTimeline =
        _hovering && _isVideo && (_scrubFrames?.isNotEmpty ?? false);

    // 正文这行是"这一格是什么"：分辨率 + 扩展名 + 体积，缺哪项就少哪项
    final dot = item.filePath.lastIndexOf('.');
    final ext = (dot > 0 && dot < item.filePath.length - 1)
        ? item.filePath.substring(dot + 1).toUpperCase()
        : '';
    final meta = <String>[
      if (item.width != null && item.height != null && item.height! > 0)
        '${item.width}×${item.height}',
      if (ext.isNotEmpty) ext,
      formatFileSize(item.fileSize),
    ];
    final durationMs = item.durationMs;
    // 时长是这一格唯一算得上"读数"的东西，放右上深色标签；图片没有就不挖这一块
    final duration =
        (!_isImage && durationMs != null && durationMs > BigInt.zero)
            ? _formatDuration(durationMs)
            : null;
    // 左上标签：最多列两个，其余折叠成 +N，避免窄卡片被标签撑爆
    final tagText = widget.tags.isEmpty
        ? null
        : widget.tags.take(2).join(' · ') +
            (widget.tags.length > 2 ? ' +${widget.tags.length - 2}' : '');
    final watchDurationMs =
        (_isVideo && durationMs != null && durationMs > BigInt.zero)
            ? durationMs.toInt()
            : 0;
    final showWatchBadge = watchDurationMs > 0 && widget.resumeSource != null;

    final hasMenuActions = widget.onOpenFolder != null ||
        widget.onDeleteFile != null ||
        widget.onDeleteNodeLocalFile != null ||
        widget.onSaveToGallery != null ||
        widget.onRecognizeSubtitle != null ||
        widget.onTranslateSubtitle != null ||
        widget.onEditTags != null;
    final menuItems =
        hasMenuActions ? _menuItems(context) : const <SmartContextMenuItem>[];
    final tile = MediaCardContextMenu(
      items: menuItems,
      // 翻译字幕需要明确文字入口，不放进纯图标快捷栏。
      quickActionIds: const {
        'open_folder',
        'save',
        'edit_tags',
      },
      onPreviewTap: widget.onTap,
      // 点击识别位于菜单手势内层，避免移动端普通点击被菜单抢走。
      child: GestureDetector(
        onTap: widget.onTap,
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) {
            setState(() => _hovering = true);
            if (_isVideo && widget.onRequestScrubFrames != null) {
              _loadScrubFrames();
            }
          },
          onHover: (event) {
            if (!_isVideo || _scrubFrames == null || _scrubFrames!.isEmpty) {
              return;
            }
            final box = context.findRenderObject() as RenderBox?;
            if (box == null) return;
            final ratio =
                (event.localPosition.dx / box.size.width).clamp(0.0, 1.0);
            final newIdx = (ratio * (_scrubFrames!.length - 1)).round();
            final curIdx = (_hoverRatio * (_scrubFrames!.length - 1)).round();
            if (newIdx != curIdx) setState(() => _hoverRatio = ratio);
          },
          onExit: (_) => setState(() {
            _hovering = false;
            _hoverRatio = 0.0;
          }),
          child: MediaCutoutCard(
            hovered: _hovering,
            withFoot: false,
            // 「隐藏叠加信息」只管图上这两块（类型标签、时长）。标题和元信息现在排在
            // 实色文字区里、不糊在图上，而且关掉它卡片高度也要跟着变，所以留着不动。
            label: widget.showOverlay ? _kindLabel : '',
            tagLabel: widget.showOverlay ? duration : null,
            tagIcon: duration != null ? StrokeIcons.schedule : null,
            topLeftTag: widget.showOverlay ? tagText : null,
            titleMaxLines: 2,
            title: item.title,
            body: meta.join(' · '),
            media: MediaCardCover(
              source: src,
              // 集合详情首格：集合卡封面（点击来源、已解码）垫底秒出，
              // 条目缩略图首帧到达后移除，避免首次打开白屏。
              handoffSource: widget.coverHandoffSource,
              placeholderIcon: _isBook
                  ? StrokeIcons.book
                  : _isAudio
                      ? StrokeIcons.musicNote
                      : StrokeIcons.smartDisplay,
              lostIcon: StrokeIcons.brokenImage,
              isLost: widget.isLost,
              loading: _coverLoading,
              // 远程视频封面确认生成不出来：记住这次失败，滚动重建后不再反复触发
              onDefinitiveFailure:
                  (_isVideo && src != null && src.startsWith('http'))
                      ? () {
                          _videoCoverMisses.add(src);
                          if (mounted) setState(() {});
                        }
                      : null,
            ),
            mediaOverlay: (widget.isLost || showTimeline || showWatchBadge)
                ? Stack(
                    fit: StackFit.expand,
                    children: [
                      if (widget.isLost)
                        Positioned(
                            left: appMetrics.kSpace8,
                            top: appMetrics.kSpace8,
                            child: const LostBadge()),
                      if (showWatchBadge)
                        Positioned(
                          right: appMetrics.kSpace8,
                          bottom: appMetrics.kSpace8,
                          child: _WatchProgressBadge(
                              source: widget.resumeSource!,
                              durationMs: watchDurationMs),
                        ),
                      if (showTimeline)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: LinearProgressIndicator(
                            value: _hoverRatio,
                            minHeight: scaleW(3),
                            backgroundColor: s.surface,
                            valueColor: AlwaysStoppedAnimation<Color>(s.accent),
                          ),
                        ),
                    ],
                  )
                : null,
          ),
        ),
      ),
    );
    if (widget.fixedHeight != null) {
      return SizedBox(height: widget.fixedHeight, child: tile);
    }
    return tile;
  }

  /// 将毫秒格式化为 M:SS 或 H:MM:SS 字符串。
  static String _formatDuration(BigInt ms) {
    final total = (ms.toInt() ~/ 1000).clamp(0, 359999); // max 99:59:59
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '$m:${s.toString().padLeft(2, '0')}';
  }
}

/// 兜底原图的退避策略：同一 URL 连续超时/失败就把下一次兜底推远，到上限后放弃。
///
/// 抽成独立类是为了可测：Widget 里的退避要靠 FakeAsync 数秒，
/// 而策略本身（等多久、几时放弃）是纯逻辑，值得单独钉住。
class CoverFallbackBackoff {
  CoverFallbackBackoff(
      {this.window = const Duration(minutes: 5), this.maxAttempts = 3});

  /// 窗口内继续失败视为「同一批慢请求」，次数才累计；
  /// 超过窗口就当作新一轮，从最保守的首档重新数。
  final Duration window;

  /// 连续失败到这一次就不再兜底原图（只留加载占位）。
  final int maxAttempts;

  /// 首档等待：也是旧实现的固定值，保证第一轮行为不变。
  static const Duration firstDelay = Duration(seconds: 2);

  final Map<String, _CoverFallbackStat> _stats = <String, _CoverFallbackStat>{};

  /// 本次兜底前要等多久；null = 已连续失败太多次，本次直接放弃兜底。
  Duration? delayFor(String url, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final _CoverFallbackStat? stat = _stats[url];
    if (stat == null) return firstDelay;
    if (at.difference(stat.lastAt) > window) {
      _stats.remove(url);
      return firstDelay;
    }
    if (stat.count >= maxAttempts) return null;
    return Duration(seconds: firstDelay.inSeconds * (1 << stat.count));
  }

  /// 记一次真正发生的兜底（只有计时器到点才该调）。
  void recordAttempt(String url, {DateTime? now}) {
    final DateTime at = now ?? DateTime.now();
    final _CoverFallbackStat? stat = _stats[url];
    if (stat == null || at.difference(stat.lastAt) > window) {
      _stats[url] = _CoverFallbackStat(count: 1, lastAt: at);
    } else {
      _stats[url] = _CoverFallbackStat(count: stat.count + 1, lastAt: at);
    }
    // 条目会随浏览过的图片持续累积：先按窗口清过期，兜底再整体清空
    if (_stats.length > 256) {
      final stale = _stats.keys
          .where((String k) => at.difference(_stats[k]!.lastAt) > window)
          .toList();
      for (final String k in stale) {
        _stats.remove(k);
      }
      if (_stats.length > 512) _stats.clear();
    }
  }

  /// 测试用：当前记录的失败次数
  int attemptsOf(String url) => _stats[url]?.count ?? 0;
}

/// 右下角已看进度角标：环形角度 + 百分比，数据来自视频续播表
class _WatchProgressBadge extends StatelessWidget {
  const _WatchProgressBadge({required this.source, required this.durationMs});

  final String source;
  final int durationMs;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return Obx(() {
      final prefs = getIt.isRegistered<MediaPrefsService>()
          ? getIt.get<MediaPrefsService>()
          : null;
      final position = prefs?.videoResumePositions[source] ?? 0;
      final fraction =
          durationMs <= 0 ? 0.0 : (position / durationMs).clamp(0.0, 1.0);
      // 片头/片尾附近不显示：继续播和看完都没有进度意义
      if (fraction <= 0.02 || fraction >= 0.98) {
        return const SizedBox.shrink();
      }
      final size = scaleW(30);
      return SizedBox(
        width: size,
        height: size,
        child: CustomPaint(
          painter: _WatchRingPainter(
              progress: fraction,
              track: Colors.black.withAlpha(96),
              arc: s.accentSolid),
          child: Center(
            child: Text(
              '${(fraction * 100).round()}%',
              style: AppTextStyles.overline(context).copyWith(
                  color: Colors.white, fontSize: scaleW(8), height: 1),
            ),
          ),
        ),
      );
    });
  }
}

class _WatchRingPainter extends CustomPainter {
  const _WatchRingPainter(
      {required this.progress, required this.track, required this.arc});

  final double progress;
  final Color track;
  final Color arc;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide / 2 - scaleW(1);
    final base = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = scaleW(2.4);
    final ring = Paint()
      ..color = arc
      ..style = PaintingStyle.stroke
      ..strokeWidth = scaleW(2.4)
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, base);
    canvas.drawArc(Rect.fromCircle(center: center, radius: radius),
        -math.pi / 2, math.pi * 2 * progress, false, ring);
  }

  @override
  bool shouldRepaint(covariant _WatchRingPainter oldDelegate) =>
      oldDelegate.progress != progress ||
      oldDelegate.track != track ||
      oldDelegate.arc != arc;
}

/// 兜底原图的退避状态：连续失败次数与最近一次时间。
class _CoverFallbackStat {
  const _CoverFallbackStat({required this.count, required this.lastAt});

  final int count;
  final DateTime lastAt;
}
