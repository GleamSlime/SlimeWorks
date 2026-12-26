import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:gal/gal.dart';
import 'package:get/get.dart' show Obx;
import 'package:http/http.dart' as http;
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:media_kit_video/media_kit_video_controls/media_kit_video_controls.dart' as media_controls;
import 'package:better_player_platform_interface/better_player_platform_interface.dart';
import 'package:path_provider/path_provider.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/asr/subtitle_mount.dart';
import 'package:slime_works/core/services/asr/subtitle_parser.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/services/video_waveform_service.dart';
import 'package:slime_works/core/utils/format.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/widgets/privacy_media_gate.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_ui.dart';
import 'package:slime_works/pages/collection/picture/components/video_playback_session.dart';
import 'package:slime_works/pages/collection/picture/components/video_subtitle_overlay.dart';
import 'package:slime_works/components/dialogs/confirm_dialog.dart';
import 'package:window_manager/window_manager.dart';

import 'package:slime_works/pages/collection/picture/components/cover_decode_cache.dart';
import 'package:slime_works/pages/music_player/components/waveform_seek_bar.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/view_models/media_library_viewmodel.dart';

part 'media_viewer_glass.dart';
part 'media_viewer_image.dart';
part 'media_viewer_video.dart';
part 'media_viewer_mini.dart';
part 'media_viewer_loading_speed.dart';

class MediaViewerPage extends StatefulWidget {
  const MediaViewerPage({
    super.key,
    required this.items,
    required this.initialIndex,
    required this.collectionId,
    required this.viewModel,
  });

  final List<media_api.MediaItem> items;
  final int initialIndex;
  final String collectionId;
  final MediaLibraryViewModel viewModel;

  @override
  State<MediaViewerPage> createState() => _MediaViewerPageState();
}

class _MediaViewerPageState extends State<MediaViewerPage> with TickerProviderStateMixin {
  int _currentIndex = 0;

  /// 当前视频页的截图能力；仅当前页的 _VideoPreview 绑定它。
  final MediaViewerVideoController _videoController = MediaViewerVideoController();

  /// 截图进行中：顶栏更多显示转圈并禁用，避免重复执行 ffmpeg。
  bool _capturingCover = false;

  /// 本地/远程删除进行中，防止确认后重复执行。
  bool _deletingItem = false;
  String? _currentItemId;

  // ── 跟手拖动状态 ─────────────────────────────────────────────────────────
  // 当前正在拖动时的像素偏移（horizontal drag → dx≠0，vertical drag → dy≠0）
  double _dragOffset = 0.0;
  bool _isDraggingH = false; // true = 水平拖动，false = 垂直拖动
  bool _isDragging = false;

  // 松手后的弹性动画
  late AnimationController _snapCtrl;
  late Animation<double> _snapAnim;
  double _snapFrom = 0.0;
  double _snapTo = 0.0;

  // 松手提交时的目标页（null = 弹回原页）
  int? _pendingIndex;

  // 上一页和下一页 widget 缓存，避免切换时重建
  // 不变式：_currPageWidget 始终对应 _currentIndex，邻页 null 时在 build() 懒建
  Widget? _prevPageWidget;
  Widget? _currPageWidget;
  Widget? _nextPageWidget;

  // 鼠标滚轮/触摸板累积
  double _scrollAccum = 0.0;
  static const double _kScrollThreshold = 60.0;
  static const double _kDragCommitFraction = 0.3;
  int _lastJumpTimeMs = 0;
  static const int _kJumpCooldownMs = 400;

  // ── 沉浸模式 ──────────────────────────────────────────────────────────────
  bool _uiVisible = true;
  Timer? _immersiveTimer;

  /// 仅本次查看器会话内临时揭开；切项或重新开启全局隐私后自动复位。
  bool _temporarilyVisible = false;
  int _privacyRevealIndex = -1;
  String? _privacyRevealItemId;
  StreamSubscription<bool>? _privacySubscription;

  /// 进入预览前桌面沉浸模式的原值；null = 本次没改过（非桌面端）。
  /// 退出时按它还原，避免把别处（音乐播放器）开的沉浸状态一起关掉。
  bool? _restoreDesktopImmersiveTo;

  // ── 图片缩放状态（缩放时禁用外层翻页手势）────────────────────────────────
  bool _imageIsZoomed = false;
  bool _currentIsVideo = false;

  /// 视频子组件进入移动端沉浸全屏：本页的返回栏与边缘手势让位
  bool _videoFullscreen = false;

  /// 鼠标中键是否处于按下状态（中键按住 + 滚轮 = 缩放模式）。
  bool _middleButtonHeld = false;
  static const Duration _kImmersiveDelay = Duration(seconds: 10);

  // ── 滚轮缩放通信 ───────────────────────────────────────────────────────
  // 外层 Listener 独占指针信号（框架规则：先注册者胜，命中遍历从根到叶），
  // 内层 Listener 永远收不到事件，因此缩放由外层判定后经此 Notifier 定向通知。
  // 元组含义：(序号, 目标页 index, 鼠标位置, 滚轮 dy)
  int _wheelZoomSeq = 0;
  final _wheelZoomNotifier = ValueNotifier<(int, int, Offset, double)>((0, -1, Offset.zero, 0));

  /// 左边缘右滑返回的横向累积位移（松手时按它判定是否提交）。
  double _edgeBackAccum = 0.0;

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  void _resetImmersiveTimer() {
    if (!_isMobile) return; // PC 端 UI 永久可见
    _immersiveTimer?.cancel();
    if (!_uiVisible) {
      setState(() => _uiVisible = true);
    }
    // 只有视频页需要同步控制条；图片页调用时控制器没有绑定，空操作。
    _videoController.setControlsHidden(false);
    // 顶栏可见时保留白色状态栏；进入沉浸后连同系统状态栏一起隐藏。
    unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
    _immersiveTimer = Timer(_kImmersiveDelay, () {
      if (!mounted) return;
      setState(() => _uiVisible = false);
      _videoController.setControlsHidden(true);
      unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
    });
  }

  void _toggleUi() {
    if (!_isMobile) return; // PC 端点击不隐藏 UI
    _immersiveTimer?.cancel();
    setState(() => _uiVisible = !_uiVisible);
    _videoController.setControlsHidden(!_uiVisible);
    unawaited(SystemChrome.setEnabledSystemUIMode(
      _uiVisible ? SystemUiMode.edgeToEdge : SystemUiMode.immersiveSticky,
    ));
    if (_uiVisible) {
      _immersiveTimer = Timer(_kImmersiveDelay, () {
        if (!mounted) return;
        setState(() => _uiVisible = false);
        _videoController.setControlsHidden(true);
        unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
      });
    }
  }

  @override
  void initState() {
    super.initState();
    if (widget.items.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop();
      });
      return;
    }
    _currentIndex = widget.initialIndex.clamp(0, widget.items.length - 1);
    _currentItemId = widget.items[_currentIndex].id;
    _currentIsVideo =
        widget.items[_currentIndex].kind == media_api.MediaKind.video ||
        widget.items[_currentIndex].kind == media_api.MediaKind.audio;
    _snapCtrl = AnimationController(vsync: this, duration: AppMotion.base);
    _snapCtrl.addListener(_onSnapTick);
    _snapCtrl.addStatusListener(_onSnapStatus);
    if (Platform.isAndroid || Platform.isIOS) {
      // 初始顶栏可见，状态栏也保持可见；自动隐藏由 _resetImmersiveTimer 切换。
      _resetImmersiveTimer();
    } else {
      _enterDesktopImmersive();
    }
    if (getIt.isRegistered<MediaPrefsService>()) {
      _privacySubscription = getIt<MediaPrefsService>().privacyMode.listen(
            _onPrivacyChanged,
          );
    }
  }

  void _onPrivacyChanged(bool enabled) {
    if (!mounted) return;
    if (enabled) unawaited(_videoController.pause());
    // 开关双向变化都作废旧页缓存：开启时立即遮蔽，关闭时正常重载当前项。
    _temporarilyVisible = false;
    _privacyRevealIndex = -1;
    _privacyRevealItemId = null;
    _clearPageCache();
    setState(() {});
  }

  /// 桌面端打开预览即进入沉浸模式：侧栏与顶部 appbar 一起让位给画面。
  ///
  /// 预览是 rootNavigator 压栈的全屏页，但 DesktopTopBar 由外层 shell 渲染，
  /// 不置这个标志的话顶栏会一直压在画面上方（用户反馈的"沉浸模式下 appbar
  /// 没隐藏"）。记下原值，退出时只还原自己改过的那一份，别动音乐播放器
  /// 等其它来源的沉浸状态。
  void _enterDesktopImmersive() {
    if (!PlatformUtil.isDesktop) return;
    final immersive = getIt<DesktopScreenProvider>().desktopImmersiveMode;
    _restoreDesktopImmersiveTo = immersive.value;
    if (!immersive.value) immersive.value = true;
  }

  @override
  void didUpdateWidget(MediaViewerPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) {
      // 来源列表已删空：下一帧关闭查看器，避免继续访问 items[_currentIndex]。
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).maybePop();
      });
      return;
    }
    if (widget.items != oldWidget.items && _currentItemId != null) {
      final newIndex = widget.items.indexWhere((item) => item.id == _currentItemId);
      if (newIndex == -1 && _currentIndex >= widget.items.length) {
        // 当前项被删除且已是末项：回到新的末项（上一项）。
        _currentIndex = widget.items.length - 1;
        _currentItemId = widget.items[_currentIndex].id;
        _prevPageWidget = null;
        _currPageWidget = null;
        _nextPageWidget = null;
      } else if (newIndex != -1 && newIndex != _currentIndex) {
        _currentIndex = newIndex;
        _prevPageWidget = null;
        _currPageWidget = null;
        _nextPageWidget = null;
      }
    }
  }

  @override
  void dispose() {
    _privacySubscription?.cancel();
    _immersiveTimer?.cancel();
    // 还原桌面沉浸模式：预览退出后顶栏与侧栏要回来
    final restoreTo = _restoreDesktopImmersiveTo;
    if (restoreTo != null) {
      getIt<DesktopScreenProvider>().desktopImmersiveMode.value = restoreTo;
    }
    _snapCtrl.dispose();
    _wheelZoomNotifier.dispose();
    if (Platform.isAndroid || Platform.isIOS) {
      SystemChrome.setEnabledSystemUIMode(
        SystemUiMode.edgeToEdge,
        overlays: SystemUiOverlay.values,
      );
    }
    super.dispose();
  }

  // ── 弹性动画回调 ─────────────────────────────────────────────────────────

  void _onSnapTick() {
    if (_snapCtrl.isAnimating) {
      setState(() {
        _dragOffset = _snapFrom + (_snapTo - _snapFrom) * _snapAnim.value;
      });
    }
  }

  void _onSnapStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed) {
      final pending = _pendingIndex;
      _imageIsZoomed = false;
      setState(() {
        if (pending != null) {
          _prevPageWidget = null;
          _currPageWidget = null;
          _nextPageWidget = null;
          _currentIndex = pending;
          _currentItemId = widget.items.isNotEmpty ? widget.items[_currentIndex].id : null;
          unawaited(_videoController.pause());
          _temporarilyVisible = false;
          _privacyRevealIndex = -1;
          _privacyRevealItemId = null;
          _videoFullscreen = false;
          final kind = widget.items[_currentIndex].kind;
          _currentIsVideo = kind == media_api.MediaKind.video || kind == media_api.MediaKind.audio;
        }
        _dragOffset = 0.0;
        _isDragging = false;
        _pendingIndex = null;
      });
      // 翻到新的一页后立刻预热它的下一项，继续滑不会卡在空白画面上
      _preloadNeighborMedia();
    }
  }

  /// 预加载下一项的媒体数据（图片解码 / 视频封面图）。
  ///
  /// 由当前项的「首帧就绪」回调触发：当前图还没出来就去抢下一张的解码与带宽，
  /// 首屏只会更慢。视频不预建播放器（libmpv 实例很重），只把封面图先塞进图片缓存，
  /// 真正切过去时画面已有底图。
  ///
  /// 预热用的 provider 必须与**真正显示时逐字同 key**，否则解了半天列表用不上：
  /// 原先这里直接用 `FileImage(原图)`，与网格卡片的 `ResizeImage(FileImage(缩略图), 480)`
  /// 是两个条目，还额外把原图按满分辨率解码撑爆 ImageCache。现在统一走
  /// [CoverDecodeCache]，一次预热两条：列表封面条目 + 预览封顶解码条目。
  void _preloadNeighborMedia() {
    if (!mounted) return;
    final nextIndex = _currentIndex + 1;
    if (nextIndex >= widget.items.length) return;
    final item = widget.items[nextIndex];
    final coverSource = widget.viewModel.buildMediaSource(
      item,
      collectionId: widget.collectionId,
      isCover: true,
    );
    final isVideoLike =
        item.kind == media_api.MediaKind.video || item.kind == media_api.MediaKind.audio;
    // 本地视频/音频的「封面」就是原始文件本身，当图片预解码必然失败；
    // 真正的封帧要在切页后由播放器出画面，这里直接跳过。
    if (isVideoLike && !(coverSource?.startsWith('http') ?? false)) return;
    // 视频/音频项没有「预览图片条目」可预热：本地封面路径就是视频文件本身，
    // 当图片解码必然失败；远程封面 URL 与卡片用的是同一个 provider（http 不
    // 再套 Resize），预热封面条目即可。图片项则两条都热。
    final fullSource = isVideoLike
        ? null
        : widget.viewModel.buildMediaSource(item, collectionId: widget.collectionId);
    CoverDecodeCache.warmupItem(
      context: context,
      fullSrc: fullSource,
      coverSrc: coverSource,
      coverCacheWidth: CoverDecodeCache.gridCacheWidth(
        widget.viewModel.mediaPrefs.localPreviewWidth.value,
      ),
      viewerMaxSide: _viewerDecodeSide(),
    );
  }

  /// 预览页统一的解码上限（物理像素边长）。
  ///
  /// 用 MediaQuery 而不是各页自己的 LayoutBuilder 约束：当前页与预热的邻居页
  /// 必须算出同一个数，ResizeImageKey 才相等，预热才换得来命中。
  int _viewerDecodeSide() {
    final mq = MediaQuery.of(context);
    return CoverDecodeCache.viewerDecodeSide(mq.size, mq.devicePixelRatio);
  }

  // ── 即时跳转（键盘 / 滚轮，不需要跟手） ──────────────────────────────────

  void _jumpInstant(int delta, {bool horizontal = false}) {
    if (_snapCtrl.isAnimating) _snapCtrl.stop();
    final next = (_currentIndex + delta).clamp(0, widget.items.length - 1);
    if (next == _currentIndex) return;
    // 临时揭开只对正在看的那一项有效；切项后重新显示隐私门。
    unawaited(_videoController.pause());
    _temporarilyVisible = false;
    _privacyRevealIndex = -1;
    _privacyRevealItemId = null;
    final size = MediaQuery.sizeOf(context);
    final screenExtent = horizontal ? size.width : size.height;
    _isDraggingH = horizontal;
    _isDragging = true;
    _snapFrom = 0.0;
    _snapTo = delta < 0 ? screenExtent : -screenExtent;
    _pendingIndex = next;
    _snapAnim = CurvedAnimation(parent: _snapCtrl, curve: AppMotion.decelerate);
    // 非相邻跳转时清空邻页缓存，确保 build() 重建正确的邻页
    if (delta.abs() > 1) {
      _prevPageWidget = null;
      _nextPageWidget = null;
    }
    _snapCtrl.forward(from: 0.0);
    setState(() {});
  }

  // ── 拖动手势 ─────────────────────────────────────────────────────────────

  void _onDragStart({required bool horizontal}) {
    debugPrint(
      '[MVP] _onDragStart horizontal=$horizontal, _snapAnimating=${_snapCtrl.isAnimating}, _currentIndex=$_currentIndex',
    );
    if (_snapCtrl.isAnimating) _snapCtrl.stop();
    _isDraggingH = horizontal;
    _isDragging = true;
    _dragOffset = 0.0;
    _pendingIndex = null;
    setState(() {});
  }

  void _onDragUpdate(double delta) {
    if (!_isDragging) return;
    setState(() => _dragOffset += delta);
  }

  void _onDragEnd(double velocity, double screenExtent) {
    if (!_isDragging) return;
    final frac = _dragOffset / screenExtent;
    int? next;
    // 正 offset = 当前页右移/下移 = "往回翻"（看上一项）
    if (_dragOffset > 0 && (frac > _kDragCommitFraction || velocity > 400) && _currentIndex > 0) {
      next = _currentIndex - 1;
    } else if (_dragOffset < 0 &&
        (-frac > _kDragCommitFraction || velocity < -400) &&
        _currentIndex < widget.items.length - 1) {
      next = _currentIndex + 1;
    }

    debugPrint(
      '[MVP] _onDragEnd velocity=$velocity, dragOffset=$_dragOffset, frac=$frac, next=$next, screenExtent=$screenExtent',
    );

    _snapFrom = _dragOffset;
    if (next != null) {
      // 提交：动画到屏幕边缘
      _snapTo = _dragOffset > 0 ? screenExtent : -screenExtent;
      _pendingIndex = next;
    } else {
      // 弹回原位
      _snapTo = 0.0;
      _pendingIndex = null;
    }
    _snapAnim = CurvedAnimation(
      parent: _snapCtrl,
      curve: next != null ? AppMotion.decelerate : AppMotion.springCurve,
    );
    _snapCtrl.forward(from: 0.0);
  }

  // ── 鼠标滚轮 ─────────────────────────────────────────────────────────────

  void _handlePointerScroll(PointerScrollEvent event) {
    if (_isDragging) return;
    final ctrlPressed = HardwareKeyboard.instance.isControlPressed;
    // 中键按下（以事件自身 buttons 兜底，防止 down/up 监听遗漏）
    final middleHeld = _middleButtonHeld || (event.buttons & kMiddleMouseButton) != 0;
    // 按住 Ctrl 或鼠标中键：禁用翻页；图片页时滚轮作为缩放（视频页无缩放，忽略）
    if (ctrlPressed || middleHeld) {
      if (!_currentIsVideo) _requestZoom(event);
      return;
    }
    // 图片已缩放：滚轮继续缩放，禁用翻页（直到重置缩放恢复 100%）
    if (!_currentIsVideo && _imageIsZoomed) {
      _requestZoom(event);
      return;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastJumpTimeMs < _kJumpCooldownMs) return;
    _resetImmersiveTimer();
    final dy = event.scrollDelta.dy;
    if (dy.abs() >= 100) {
      _scrollAccum = 0;
      _lastJumpTimeMs = now;
      _jumpInstant(dy > 0 ? 1 : -1);
      return;
    }
    _scrollAccum += dy;
    if (_scrollAccum.abs() >= _kScrollThreshold) {
      _lastJumpTimeMs = now;
      _jumpInstant(_scrollAccum > 0 ? 1 : -1);
      _scrollAccum = 0;
    }
  }

  /// 将滚轮事件转发给当前页的 _ImageViewer 执行锚点缩放。
  void _requestZoom(PointerScrollEvent event) {
    _resetImmersiveTimer();
    _wheelZoomSeq++;
    _wheelZoomNotifier.value = (
      _wheelZoomSeq,
      _currentIndex,
      event.localPosition,
      event.scrollDelta.dy,
    );
  }

  // ── 子页面垂直滑动回调（图片缩放后用 onSwipeDelta 代替 drag）────────────

  void _handleSwipeDelta(double dy) {
    _scrollAccum -= dy;
    if (_scrollAccum.abs() >= _kScrollThreshold) {
      final now = DateTime.now().millisecondsSinceEpoch;
      if (now - _lastJumpTimeMs < _kJumpCooldownMs) return;
      _lastJumpTimeMs = now;
      _jumpInstant(_scrollAccum > 0 ? 1 : -1);
      _scrollAccum = 0;
    }
  }

  // ── 当前项操作（更多菜单）──────────────────────────────────────────────

  bool get _currentItemIsRemote => widget.viewModel.isRemoteCollection(widget.collectionId);

  Future<void> _captureCurrentCoverFromTopBar() async {
    if (!_videoController.canCaptureCover || _capturingCover) return;
    setState(() => _capturingCover = true);
    try {
      await _videoController.captureCover();
    } finally {
      if (mounted) setState(() => _capturingCover = false);
    }
  }

  /// 删除当前物理文件；成功后查看器切到下一项（末项则上一项，全删完则退出）。
  /// 文案与列表右键菜单保持一致：远程节点强调「节点本地文件、集合记录保留」。
  Future<void> _deleteCurrentItemFile() async {
    if (_deletingItem || widget.items.isEmpty) return;
    final item = widget.items[_currentIndex];
    final remote = _currentItemIsRemote;
    final displayTitle = privacyModeEnabled() ? kPrivacyHiddenText : item.title;
    final confirmed = await showConfirmDialog(
      context,
      title: remote ? '删除远程本地文件' : '删除文件',
      message: remote
          ? '确定要删除节点上「$displayTitle」的本地文件吗？\n'
                '此操作将从节点磁盘永久删除该文件，集合记录保留。'
          : '确定要删除「$displayTitle」吗？\n此操作不可恢复，文件将从磁盘永久删除。',
      confirmLabel: '删除',
      confirmColor: AppSemantic.of(context).danger.color,
    );
    if (!confirmed || !mounted) return;
    setState(() => _deletingItem = true);
    final oldIndex = _currentIndex;
    try {
      final ok = remote
          ? await widget.viewModel.deleteRemoteItemLocalFile(item)
          : await widget.viewModel.deleteItemFile(item);
      if (!mounted || !ok) return;
      // 列表刷新会异步替换 items；这里先本地移除，保证播放器立刻切走，
      // 不会继续停在一个已经删掉的文件上。
      widget.items.remove(item);
      if (widget.items.isEmpty) {
        Navigator.of(context).maybePop();
        return;
      }
      final next = oldIndex.clamp(0, widget.items.length - 1);
      setState(() {
        _currentIndex = next;
        _currentItemId = widget.items[next].id;
        _currPageWidget = null;
        _prevPageWidget = null;
        _nextPageWidget = null;
        _currentIsVideo =
            widget.items[next].kind == media_api.MediaKind.video ||
            widget.items[next].kind == media_api.MediaKind.audio;
      });
    } finally {
      if (mounted) setState(() => _deletingItem = false);
    }
  }

  // ── 页面构建 ─────────────────────────────────────────────────────────────

  bool get _privacyLocked =>
      privacyModeEnabled() &&
      (!_temporarilyVisible || _privacyRevealIndex != _currentIndex || _privacyRevealItemId != _currentItemId);

  void _clearPageCache() {
    _prevPageWidget = null;
    _currPageWidget = null;
    _nextPageWidget = null;
  }

  void _revealCurrentItem() {
    setState(() {
      _temporarilyVisible = true;
      _privacyRevealIndex = _currentIndex;
      _privacyRevealItemId = _currentItemId;
      _clearPageCache();
    });
  }

  void _hideCurrentItem() {
    setState(() {
      _temporarilyVisible = false;
      _privacyRevealIndex = -1;
      _privacyRevealItemId = null;
      _clearPageCache();
    });
  }

  Widget _buildPrivacyGate(BuildContext context) {
    return PrivacyMediaGate(
      locked: true,
      onReveal: _revealCurrentItem,
      child: const SizedBox.shrink(),
    );
  }

  Widget _buildPageContent(
    BuildContext context,
    int index, {
    bool isActive = true,
  }) {
    if (index < 0 || index >= widget.items.length) {
      return const SizedBox.expand();
    }
    // 必须在 buildMediaSource / 图片 / 播放器初始化之前返回：邻页预加载也不能
    // 绕过这道门。揭开状态只对当前 index 和 item id 有效。
    if (privacyModeEnabled() &&
        (!_temporarilyVisible ||
            index != _currentIndex ||
            index != _privacyRevealIndex ||
            widget.items[index].id != _privacyRevealItemId)) {
      return _buildPrivacyGate(context);
    }
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final item = widget.items[index];
    final source = widget.viewModel.buildMediaSource(
      item,
      collectionId: widget.collectionId,
    );
    // 临时调试：打印预览实际请求的图片地址，判断是否带 width 缩略参数
    if (item.kind == media_api.MediaKind.image) {
      debugPrint(
        '[ViewerDebug] index=$index kind=${item.kind.name} source=$source remoteImageWidth=${widget.viewModel.mediaPrefs.remoteImageWidth.value}',
      );
    }
    if (item.kind == media_api.MediaKind.video || item.kind == media_api.MediaKind.audio) {
      // 构建封面 URL：本地视频用文件路径，远程视频用节点封面 URL（mode=cover）
      final coverSource = widget.viewModel.buildMediaSource(
        item,
        collectionId: widget.collectionId,
        isCover: true,
      );
      return _VideoPreview(
        source: source,
        title: item.title,
        coverSource: coverSource,
        subtitleMediaPath: item.filePath,
        subtitleNodeId: widget.viewModel.getRemoteNodeId(widget.collectionId),
        isActive: isActive,
        onReady: index == _currentIndex ? _preloadNeighborMedia : null,
        onDragStart: () => _onDragStart(horizontal: false),
        onDragUpdate: (dy) => _onDragUpdate(dy),
        onDragEnd: (velocity, screenExtent) => _onDragEnd(velocity, screenExtent),
        isAudio: item.kind == media_api.MediaKind.audio,
        onFullscreenChanged: (fullscreen) {
          if (!mounted || index != _currentIndex) return;
          if (fullscreen) {
            _immersiveTimer?.cancel();
            setState(() {
              _videoFullscreen = true;
              _uiVisible = false;
            });
            _videoController.setControlsHidden(true);
            unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky));
          } else {
            setState(() => _videoFullscreen = false);
            _resetImmersiveTimer();
          }
        },
        onCaptureCover: item.kind == media_api.MediaKind.video
            ? (positionMs) async {
                final ok = await widget.viewModel.captureVideoFrameAsCover(
                  item,
                  positionMs: positionMs,
                );
                if (ok) {
                  widget.viewModel.showSnack('成功', '已将当前画面设为封面');
                }
              }
            : null,
        controller: index == _currentIndex ? _videoController : null,
        onPrev: _currentIndex > 0 ? () => _jumpInstant(-1) : null,
        onNext: _currentIndex < widget.items.length - 1 ? () => _jumpInstant(1) : null,
        canPrev: _currentIndex > 0,
        canNext: _currentIndex < widget.items.length - 1,
        controlsHidden: !_uiVisible,
      );
    }
    if (source == null || source.isEmpty) {
      // 查看器画布固定深色，错误提示白字不随明暗翻转
      return Center(
        child: Text('无法加载图片', style: AppTextStyles.role(
          context,
          color: AppSemantic.of(context).onMedia,
          fontSize: AppTheme.metrics.fontSize13,
        )),
      );
    }
    return _ImageViewer(
      source: source,
      // 解码封顶：与 _preloadNeighborMedia 用同一个数，预热才换得来命中
      decodeMaxSide: _viewerDecodeSide(),
      pageIndex: index,
      wheelZoomNotifier: _wheelZoomNotifier,
      onSwipeDelta: _handleSwipeDelta,
      onSwipeEnd: () => _scrollAccum = 0,
      // 当前图首帧就绪后再预热下一项，避免抢首屏的解码与带宽
      onLoaded: index == _currentIndex ? _preloadNeighborMedia : null,
      onSave: isMobile ? () => _saveCurrentItem(context) : null,
      onZoomChanged: (zoomed) {
        if (_imageIsZoomed != zoomed) setState(() => _imageIsZoomed = zoomed);
      },
    );
  }

  // ── 将当前图片保存到系统相册 ──────────────────────────────────────────────

  Future<void> _saveCurrentItem(BuildContext context) async {
    final item = widget.items[_currentIndex];
    if (item.kind != media_api.MediaKind.image) return;
    final source = widget.viewModel.buildMediaSource(item, collectionId: widget.collectionId);
    if (source == null || source.isEmpty) return;

    const maxAttempts = 3;
    bool hasAccess = await Gal.hasAccess(toAlbum: true);
    for (int attempt = 0; !hasAccess && attempt < maxAttempts; attempt++) {
      hasAccess = await Gal.requestAccess(toAlbum: true);
      if (!hasAccess && attempt < maxAttempts - 1) {
        await Future<void>.delayed(const Duration(milliseconds: 400));
      }
    }
    if (!hasAccess) {
      if (context.mounted) {
        AppFeedback.warning('没有相册写入权限，请在系统设置中手动授权');
      }
      return;
    }

    try {
      String localPath;
      File? tmpFile;
      if (source.startsWith('http')) {
        final resp = await http.get(Uri.parse(source)).timeout(const Duration(seconds: 30));
        if (resp.statusCode != 200) {
          throw Exception('HTTP ${resp.statusCode}');
        }
        final tmpDir = await getTemporaryDirectory();
        final ext = source.split('?').first.split('.').last.toLowerCase();
        final validExt = ['jpg', 'jpeg', 'png', 'webp', 'gif'].contains(ext) ? ext : 'jpg';
        tmpFile = File(
          '${tmpDir.path}/slimeworks_img_${DateTime.now().millisecondsSinceEpoch}.$validExt',
        );
        await tmpFile.writeAsBytes(resp.bodyBytes);
        localPath = tmpFile.path;
      } else {
        localPath = source;
      }
      await Gal.putImage(localPath);
      tmpFile?.delete().ignore();
      if (context.mounted) {
        AppFeedback.success('已保存到相册');
      }
    } catch (e) {
      if (context.mounted) {
        AppFeedback.error('保存失败: $e');
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final size = MediaQuery.sizeOf(context);
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final item = widget.items[_currentIndex];
    final isImage = item.kind == media_api.MediaKind.image;

    // 懒填充：只建还没构建的槽，已有的直接复用
    _currPageWidget ??= _buildPageContent(context, _currentIndex, isActive: true);
    if (_currentIndex > 0) {
      if (_prevPageWidget == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            _prevPageWidget = _buildPageContent(context, _currentIndex - 1, isActive: false);
          });
        });
      }
    } else {
      _prevPageWidget = null;
    }
    if (_currentIndex < widget.items.length - 1) {
      if (_nextPageWidget == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            _nextPageWidget = _buildPageContent(context, _currentIndex + 1, isActive: false);
          });
        });
      }
    } else {
      _nextPageWidget = null;
    }

    debugPrint(
      '[MVP] build() index=$_currentIndex, isDragging=$_isDragging, dragOffset=$_dragOffset, currType=${_currPageWidget?.runtimeType}, prevType=${_prevPageWidget?.runtimeType}, nextType=${_nextPageWidget?.runtimeType}',
    );

    // 判断当前拖动轴和方向，决定邻页应放在哪里
    final offset = _isDragging ? _dragOffset : 0.0;
    final screenExtent = _isDraggingH ? size.width : size.height;

    // 邻页相对于当前页的基准偏移（单位：像素）
    // 上一页在左/上（-screenExtent），下一页在右/下（+screenExtent）
    // 手指右划 offset>0 → current 右移，prev 从左进：-screenExtent + offset → 趋近 0 ✓
    // 手指左划 offset<0 → current 左移，next 从右进：+screenExtent + offset → 趋近 0 ✓
    final prevBase = -screenExtent;
    final nextBase = screenExtent;

    Widget buildPositioned(Widget? page, double base) {
      if (page == null) return const SizedBox.shrink();
      final dx = _isDraggingH ? (base + offset) : 0.0;
      final dy = _isDraggingH ? 0.0 : (base + offset);
      return Positioned.fill(
        child: Transform.translate(offset: Offset(dx, dy), child: page),
      );
    }

    final currDx = _isDraggingH ? offset : 0.0;
    final currDy = _isDraggingH ? 0.0 : offset;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      // 深色播放器上的状态栏图标固定为白色；沉浸时 SystemChrome 再隐藏状态栏。
      value: SystemUiOverlayStyle.light.copyWith(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.black,
      ),
      child: Scaffold(
      // 查看器是沉浸式深色画布：黑底固定，不跟随明暗主题
      backgroundColor: s.mediaStage,
      body: Focus(
        autofocus: true,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.escape) {
            Navigator.of(context).maybePop();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            _jumpInstant(-1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            _jumpInstant(1);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            _jumpInstant(-1, horizontal: true);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _jumpInstant(1, horizontal: true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Stack(
          children: [
            // ── 跟手拖动层 ──────────────────────────────────────────────────
            Positioned.fill(
              child: Listener(
                // 跟踪鼠标中键按下状态：中键按住 + 滚轮 = 缩放模式
                onPointerDown: (event) {
                  if ((event.buttons & kMiddleMouseButton) != 0) {
                    _middleButtonHeld = true;
                  }
                },
                onPointerUp: (event) {
                  // 抬起后剩余按下按钮不再包含中键时清除标记
                  if ((event.buttons & kMiddleMouseButton) == 0) {
                    _middleButtonHeld = false;
                  }
                },
                onPointerCancel: (_) => _middleButtonHeld = false,
                onPointerSignal: (event) {
                  if (event is PointerScrollEvent) _handlePointerScroll(event);
                },
                child: GestureDetector(
                  // 移动端：水平拖动（图片翻项；视频页改为内部水平拖动快进/快退）
                  onHorizontalDragStart: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (_) => _onDragStart(horizontal: true)
                      : null,
                  onHorizontalDragUpdate: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (d) => _onDragUpdate(d.delta.dx)
                      : null,
                  onHorizontalDragEnd: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (d) => _onDragEnd(d.velocity.pixelsPerSecond.dx, size.width)
                      : null,
                  // 移动端：垂直拖动（图片缩放时禁用）
                  onVerticalDragStart: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (_) => _onDragStart(horizontal: false)
                      : null,
                  onVerticalDragUpdate: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (d) => _onDragUpdate(d.delta.dy)
                      : null,
                  onVerticalDragEnd: (isMobile && !_imageIsZoomed && !_currentIsVideo)
                      ? (d) => _onDragEnd(d.velocity.pixelsPerSecond.dy, size.height)
                      : null,
                  // 单击空白区域切换 UI 可见性
                  onTap: _toggleUi,
                  child: ClipRect(
                    child: Stack(
                      children: [
                        // 邻页（在当前页下方，被 offset 带出）
                        buildPositioned(_prevPageWidget, prevBase),
                        buildPositioned(_nextPageWidget, nextBase),
                        // 当前页
                        Positioned.fill(
                          child: Transform.translate(
                            offset: Offset(currDx, currDy),
                            child: _currPageWidget ?? const SizedBox.shrink(),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // ── 左边缘右滑返回（关闭预览回到列表）──────────────────────────
            // 压在翻页手势层之上，窄条独占指针；图片已缩放时让位给平移手势。
            // 仅移动端启用：桌面端鼠标从左侧拖拽是平移/框选习惯，不该关页面。
            if (_isMobile && !_imageIsZoomed && !_videoFullscreen)
              Positioned(
                left: 0,
                top: 0,
                bottom: 0,
                width: AppTheme.metrics.kSpace24,
                child: GestureDetector(
                  behavior: HitTestBehavior.translucent,
                  onHorizontalDragStart: (_) => _edgeBackAccum = 0.0,
                  onHorizontalDragUpdate: (d) =>
                      _edgeBackAccum += d.delta.dx,
                  onHorizontalDragEnd: (d) {
                    final velocity = d.velocity.pixelsPerSecond.dx;
                    // 拖过屏宽 1/4 或快速右甩都算提交，其余视为误触
                    final committed =
                        _edgeBackAccum > size.width * 0.25 || velocity > 400;
                    _edgeBackAccum = 0.0;
                    if (committed) Navigator.of(context).maybePop();
                  },
                  onHorizontalDragCancel: () => _edgeBackAccum = 0.0,
                  child: const SizedBox.expand(),
                ),
              ),

            // ── 右下角：浮动操作菜单（视频/音频页自带控制栏，隐藏以免遮挡）────
            if (!_currentIsVideo)
              Positioned(
                bottom: MediaQuery.paddingOf(context).bottom + AppTheme.metrics.kSpace24,
                left: AppTheme.metrics.kSpace16,
                right: AppTheme.metrics.kSpace16,
              child: AnimatedOpacity(
                opacity: _uiVisible ? 1.0 : 0.0,
                duration: AppMotion.base,
                child: IgnorePointer(
                  ignoring: !_uiVisible,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                          _GlassChip(
                            current: _currentIndex,
                            total: widget.items.length,
                          ),
                      _FloatingActionMenu(
                        canGoPrev: _currentIndex > 0,
                        canGoNext: _currentIndex < widget.items.length - 1,
                            onSave: isImage && !_privacyLocked ? () => _saveCurrentItem(context) : null,
                        onPrev: () => _jumpInstant(-1),
                        onNext: () => _jumpInstant(1),
                      ),
                    ],
                  ),
                ),
              ),
            ),

            // ── 左上角：返回按钮 + 文件名 ────────────────────────────────────
            // 视频自己进入全屏时由它画返回栏，这里让位
            if (!_videoFullscreen)
              Positioned(
                top: MediaQuery.viewPaddingOf(context).top + scaleW(4),
                left: appMetrics.kSpace4,
                right: appMetrics.kSpace4,
                child: AnimatedOpacity(
                  opacity: _uiVisible ? 1.0 : 0.0,
                  duration: AppMotion.base,
                  child: IgnorePointer(
                    ignoring: !_uiVisible,
                    child: Row(
                      children: [
                        _GlassIconButton(
                          icon: Icons.arrow_back_rounded,
                          tooltip: '返回',
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                          if (privacyModeEnabled() && !_privacyLocked) ...[
                            KeyedSubtree(
                              key: const ValueKey('privacy-hide-media'),
                              child: _GlassIconButton(
                                icon: Icons.visibility_off_outlined,
                                tooltip: '重新隐藏',
                                onTap: _hideCurrentItem,
                              ),
                            ),
                        SizedBox(width: AppTheme.metrics.kSpace10),
                          ],
                        Expanded(
                          child: ClipRRect(
                            borderRadius: AppTheme.metrics.radius10,
                            child: BackdropFilter(
                                filter: ImageFilter.blur(
                                  sigmaX: AppGlass.blurSoft,
                                  sigmaY: AppGlass.blurSoft,
                                ),
                              child: Container(
                                padding: EdgeInsets.symmetric(
                                  horizontal: appMetrics.kSpace10,
                                  vertical: appMetrics.kSpace10,
                                ),
                                // 深色玻璃标题条上的白字不随明暗翻转
                                color: s.immersivePanel,
                                  child: PrivateText(
                                  widget.items[_currentIndex].title,
                                    visible: !_privacyLocked,
                                  style: AppTextStyles.role(
                                    context,
                                    color: s.onMedia,
                                    fontSize: AppTheme.metrics.fontSize13,
                                    weight: FontWeight.w500,
                                  ),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                        ),
                        // 更多位于 title 右侧；图片没有截图项，但仍可删除文件。
                        // 始终保留入口，避免首帧控制器尚未绑定时图标闪没。
                        _VideoMoreMenu(
                          busy: _capturingCover || _deletingItem,
                            onCaptureCover: _currentIsVideo && !_privacyLocked ? _captureCurrentCoverFromTopBar : null,
                            onDelete: _privacyLocked ? null : _deleteCurrentItemFile,
                          deleteLabel: _currentItemIsRemote ? '删除远程本地文件' : '删除文件',
                          playback: _currentIsVideo ? _videoController : null,
                          isAudio: widget.items[_currentIndex].kind == media_api.MediaKind.audio,
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
      ),
    );
  }
}
