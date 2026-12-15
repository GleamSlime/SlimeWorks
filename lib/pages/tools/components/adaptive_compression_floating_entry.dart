import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/glass_surface.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

/// 任务页位置只从路由声明取，避免 UI 里再抄一份路径。
String get _compressionTaskLocation =>
    const AdaptiveCompressionRoute().location;

/// 缩小态图标：扫描、等待删除、环境缺失和失败各用不同图标，不能只靠颜色区分。
StrokeIcon _compactIcon(CompressionStatus? status) {
  if (status == null) return StrokeIcons.videoSettings;
  if (!status.ffmpegAvailable || status.diskWaiting) {
    return StrokeIcons.warningAmber;
  }
  if (status.hasPendingDelete) return StrokeIcons.deleteSweep;
  if (status.scanning && status.running == 0) return StrokeIcons.refresh;
  if (status.failed > 0 && status.running == 0) return StrokeIcons.errorOutline;
  if (status.running > 0) return StrokeIcons.videoSettings;
  return StrokeIcons.checkCircle;
}

/// 右下角压缩任务悬浮入口（桌面端，PRD §3.4）。
///
/// 缩小态显示 `已处理/有效总数`；hover 展开详情，可点击固定；键盘 focus 同样展开，
/// Esc 收起。与语音识别悬浮卡由 [FloatingTaskHost] 统一纵向排列，不会重叠。
class CompressionFloatingEntry extends StatefulWidget {
  const CompressionFloatingEntry({super.key});

  @override
  State<CompressionFloatingEntry> createState() =>
      _CompressionFloatingEntryState();
}

class _CompressionFloatingEntryState extends State<CompressionFloatingEntry> {
  late final CompressionStatusController _status;
  final FocusNode _focusNode = FocusNode(debugLabel: 'compression-float');
  Timer? _collapseTimer;
  bool _hovered = false;
  bool _focused = false;
  bool _pinned = false;
  bool _busy = false;

  bool get _expanded => _hovered || _focused || _pinned;

  @override
  void initState() {
    super.initState();
    _status = CompressionStatusController.ensure();
    _status.acquire();
  }

  @override
  void dispose() {
    _collapseTimer?.cancel();
    _focusNode.dispose();
    _status.release();
    super.dispose();
  }

  void _handleEnter() {
    _collapseTimer?.cancel();
    if (_hovered) return;
    setState(() => _hovered = true);
  }

  void _handleExit() {
    // 移出后延迟收起：鼠标从卡片移到展开面板的间隙不能让面板闪掉。
    _collapseTimer?.cancel();
    _collapseTimer = Timer(const Duration(milliseconds: 320), () {
      if (!mounted) return;
      setState(() => _hovered = false);
    });
  }

  void _openTaskPage() {
    goRouter.go(_compressionTaskLocation);
  }

  Future<void> _cancelJob(CompressionJob job) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _status.service.cancelJob(job.id);
      await _status.refresh(showLoading: false);
    } catch (_) {
      // 失败由任务页展示错误；悬浮窗不弹窗打断当前操作。
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _cancelDirectory(CompressionDirectorySummary directory) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await _status.service.cancelDirectory(directory.id);
      await _status.refresh(showLoading: false);
    } catch (_) {
      // 同上：悬浮窗只做快捷操作，错误详情进任务页。
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      final status = _status.status.value;
      if (_status.unsupported.value || !_status.hasTasks) {
        return const SizedBox.shrink();
      }
      return Padding(
        // 只在自身可见时留出与语音卡片的间距；隐藏时整块缩成 0，不留空档。
        padding: EdgeInsets.only(bottom: AppTheme.metrics.kSpace8),
        child: Focus(
          focusNode: _focusNode,
          onFocusChange: (focused) => setState(() => _focused = focused),
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent) return KeyEventResult.ignored;
            if (event.logicalKey == LogicalKeyboardKey.escape) {
              setState(() {
                _pinned = false;
                _hovered = false;
              });
              _focusNode.unfocus();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.space) {
              _openTaskPage();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: MouseRegion(
            onEnter: (_) => _handleEnter(),
            onExit: (_) => _handleExit(),
            child: AnimatedSize(
              duration: AppMotion.fast,
              curve: AppMotion.standard,
              alignment: Alignment.bottomRight,
              child: _expanded
                  ? _buildExpanded(context, status)
                  : _buildCompact(context, status),
            ),
          ),
        ),
      );
    });
  }

  Widget _buildCompact(BuildContext context, CompressionStatus? status) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = compressionOverallColor(context, status);
    return GestureDetector(
      onTap: _openTaskPage,
      behavior: HitTestBehavior.opaque,
      child: GlassFloat(
        borderRadius: m.radiusPill,
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace12,
          vertical: m.kSpace8,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(_compactIcon(status), size: m.iconSize16, color: tone),
            SizedBox(width: m.kSpace8),
            Text(
              status?.countLabel ?? '—',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                weight: FontWeight.w600,
                color: s.textPrimary,
                height: 1.4,
              ),
            ),
            SizedBox(width: m.kSpace6),
            Text(
              compressionOverallLabel(status),
              style: AppTextStyles.caption(context),
            ),
            SizedBox(width: m.kSpace8),
            SizedBox(
              width: scaleW(36),
              child: ClipRRect(
                borderRadius: m.radius2,
                child: LinearProgressIndicator(
                  value: status?.isActive == true ? status!.progress : 1.0,
                  minHeight: m.kSpace4,
                  backgroundColor: s.surfaceSunken,
                  valueColor: AlwaysStoppedAnimation<Color>(tone),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildExpanded(BuildContext context, CompressionStatus? status) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = compressionOverallColor(context, status);
    // 窄窗口下面板不能超出屏幕：按可用高度收口，内容内部滚动。
    final viewport = MediaQuery.sizeOf(context).height - 200;
    final maxPanelHeight = viewport < scaleH(420)
        ? (viewport < 160 ? 160.0 : viewport)
        : scaleH(420);
    final activeJobs = status?.activeJobs ?? const <CompressionJob>[];
    final activeDirectories =
        (status?.directories ?? const <CompressionDirectorySummary>[])
            .where((directory) => directory.running > 0 || directory.isScanning)
            .toList(growable: false);
    final current = activeDirectories.isEmpty
        ? (status?.directories.isNotEmpty == true
              ? status!.directories.first
              : null)
        : activeDirectories.first;

    return FocusTraversalGroup(
      child: SizedBox(
        width: scaleW(320),
        child: GlassFloat(
          borderRadius: m.radiusOverlay,
          padding: EdgeInsets.all(m.kSpace12),
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxPanelHeight),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      DrawIcon(
                        StrokeIcons.videoSettings,
                        size: m.iconSize16,
                        color: tone,
                      ),
                      SizedBox(width: m.kSpace6),
                      Expanded(
                        child: Text(
                          '自适应压缩',
                          style: AppTextStyles.cardTitle(context),
                        ),
                      ),
                      IconButton(
                        tooltip: _pinned ? '取消固定' : '固定展开',
                        onPressed: () => setState(() => _pinned = !_pinned),
                        icon: DrawIcon(
                          _pinned
                              ? StrokeIcons.expandLess
                              : StrokeIcons.expandMore,
                          size: m.iconSize16,
                          color: _pinned ? s.accent : s.textTertiary,
                        ),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace4),
                  Row(
                    children: [
                      Text(
                        compressionOverallLabel(status),
                        style: AppTextStyles.caption(context),
                      ),
                      const Spacer(),
                      Text(
                        status?.countLabel ?? '—',
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace6),
                  ClipRRect(
                    borderRadius: m.radius2,
                    child: LinearProgressIndicator(
                      value: status?.isActive == true ? status!.progress : 1.0,
                      minHeight: m.kSpace4,
                      backgroundColor: s.surfaceSunken,
                      valueColor: AlwaysStoppedAnimation<Color>(tone),
                    ),
                  ),
                  SizedBox(height: m.kSpace8),
                  Wrap(
                    spacing: m.kSpace10,
                    runSpacing: m.kSpace4,
                    children: [
                      Text(
                        '成功 ${status?.succeeded ?? 0}',
                        style: AppTextStyles.caption(context),
                      ),
                      Text(
                        '跳过 ${status?.skipped ?? 0}',
                        style: AppTextStyles.caption(context),
                      ),
                      Text(
                        '失败 ${status?.failed ?? 0}',
                        style: AppTextStyles.caption(context).copyWith(
                          color: (status?.failed ?? 0) > 0
                              ? s.danger.color
                              : null,
                        ),
                      ),
                      Text(
                        '取消 ${status?.cancelled ?? 0}',
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                  SizedBox(height: m.kSpace8),
                  Wrap(
                    spacing: m.kSpace12,
                    runSpacing: m.kSpace4,
                    children: [
                      Text(
                        '累计耗时 ${CompressionFormat.duration(status?.elapsedSeconds)}',
                        style: AppTextStyles.caption(context),
                      ),
                      Text(
                        '剩余 ${CompressionFormat.eta(status?.etaSeconds)}',
                        style: AppTextStyles.caption(context),
                      ),
                      Text(
                        '预计完成 ${CompressionFormat.clock(status?.etaAt)}',
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                  ),
                  if (activeJobs.isNotEmpty) ...[
                    Divider(height: m.kSpace16, color: s.hairline),
                    for (final job in activeJobs) ...[
                      _ActiveJobLine(
                        job: job,
                        busy: _busy,
                        onCancel: () => _cancelJob(job),
                      ),
                      SizedBox(height: m.kSpace8),
                    ],
                  ],
                  if (current != null) ...[
                    Divider(height: m.kSpace12, color: s.hairline),
                    Text(
                      '${current.displayName}：待处理 ${current.queued} 个 · '
                      '${CompressionFormat.bytes(current.totalBytes)}',
                      style: AppTextStyles.caption(context),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (current.isScanning || current.scanFailed)
                      Text(
                        current.isScanning
                            ? '扫描中，数量可能增加'
                            : '扫描失败：${current.error}',
                        style: AppTextStyles.caption(context).copyWith(
                          color: current.scanFailed
                              ? s.danger.color
                              : s.textTertiary,
                        ),
                      ),
                    SizedBox(height: m.kSpace4),
                    if (current.cancellable > 0 || current.isScanning)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: TextButton(
                          onPressed: _busy
                              ? null
                              : () => _cancelDirectory(current),
                          child: const Text('取消该目录全部任务'),
                        ),
                      ),
                  ],
                  if (status != null && status.diskWaiting)
                    Text(
                      '等待磁盘可用，暂不启动新文件',
                      style: AppTextStyles.caption(context),
                    ),
                  if (status != null && !status.ffmpegAvailable)
                    Text(
                      'FFmpeg 缺失，已排队任务会进入环境失败',
                      style: AppTextStyles.caption(
                        context,
                      ).copyWith(color: s.danger.color),
                    ),
                  if (_status.lastError.value.isNotEmpty)
                    Text(
                      '连接异常：${_status.lastError.value}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption(
                        context,
                      ).copyWith(color: s.warning.color),
                    ),
                  SizedBox(height: m.kSpace4),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      onPressed: _openTaskPage,
                      child: Text(
                        status != null && status.hasPendingDelete
                            ? '查看待删除清单'
                            : '查看全部详情',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActiveJobLine extends StatelessWidget {
  const _ActiveJobLine({
    required this.job,
    required this.busy,
    required this.onCancel,
  });

  final CompressionJob job;
  final bool busy;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final tone = compressionStateColor(context, job.state);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                job.directoryName.isEmpty
                    ? job.displayName
                    : '${job.directoryName} · ${job.displayName}',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: s.textSecondary),
              ),
            ),
            Text(
              job.indeterminate
                  ? '估算中'
                  : CompressionFormat.percent(job.progress),
              style: AppTextStyles.caption(context).copyWith(color: tone),
            ),
            SizedBox(width: m.kSpace4),
            IconButton(
              tooltip: '取消该文件',
              onPressed: busy ? null : onCancel,
              icon: DrawIcon(StrokeIcons.close, size: m.iconSize12),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(),
            ),
          ],
        ),
        ClipRRect(
          borderRadius: m.radius2,
          child: LinearProgressIndicator(
            value: job.indeterminate ? null : job.progress,
            minHeight: m.kSpace2,
            backgroundColor: s.surfaceSunken,
            valueColor: AlwaysStoppedAnimation<Color>(tone),
          ),
        ),
        Text(
          '${CompressionFormat.duration(job.elapsedSeconds)} · '
          '剩余 ${CompressionFormat.eta(job.etaSeconds)} · '
          '速度 ${CompressionFormat.speed(job.speed)}',
          style: AppTextStyles.caption(context),
        ),
      ],
    );
  }
}

/// iOS 远程只读入口（PRD §3.4 iOS 只读态）。
///
/// 只在节点存在压缩任务时出现；显示节点名、总进度、`已完成/有效总数`、
/// 当前文件名和百分比。不提供任何管理控件。
class CompressionMobileEntry extends StatefulWidget {
  const CompressionMobileEntry({super.key});

  @override
  State<CompressionMobileEntry> createState() => _CompressionMobileEntryState();
}

class _CompressionMobileEntryState extends State<CompressionMobileEntry> {
  late final CompressionStatusController _status;

  @override
  void initState() {
    super.initState();
    _status = CompressionStatusController.ensure();
    _status.acquire();
  }

  @override
  void dispose() {
    _status.release();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (_status.unsupported.value || !_status.hasTasks) {
        return const SizedBox.shrink();
      }
      final s = AppSemantic.of(context);
      final m = AppTheme.metrics;
      final status = _status.status.value;
      final tone = compressionOverallColor(context, status);
      final current = status?.activeJobs.isNotEmpty == true
          ? status!.activeJobs.first
          : null;
      final pausedOrLost =
          _status.paused.value || _status.lastError.value.isNotEmpty;

      return GestureDetector(
        onTap: () => goRouter.go(_compressionTaskLocation),
        behavior: HitTestBehavior.opaque,
        child: GlassFloat(
          borderRadius: m.radiusOverlay,
          padding: EdgeInsets.all(m.kSpace10),
          child: SizedBox(
            width: scaleW(224),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    DrawIcon(
                      StrokeIcons.videoSettings,
                      size: m.iconSize14,
                      color: tone,
                    ),
                    SizedBox(width: m.kSpace6),
                    Expanded(
                      child: Text(
                        pausedOrLost ? '暂停刷新/连接已断开' : _status.scopeName.value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption(context),
                      ),
                    ),
                    Text(
                      status?.countLabel ?? '—',
                      style: AppTextStyles.caption(context),
                    ),
                  ],
                ),
                SizedBox(height: m.kSpace4),
                ClipRRect(
                  borderRadius: m.radius2,
                  child: LinearProgressIndicator(
                    value: status?.isActive == true ? status!.progress : 1.0,
                    minHeight: m.kSpace2,
                    backgroundColor: s.surfaceSunken,
                    valueColor: AlwaysStoppedAnimation<Color>(tone),
                  ),
                ),
                if (current != null) ...[
                  SizedBox(height: m.kSpace4),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          current.displayName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyles.caption(context),
                        ),
                      ),
                      Text(
                        current.indeterminate
                            ? '估算中'
                            : CompressionFormat.percent(current.progress),
                        style: AppTextStyles.caption(
                          context,
                        ).copyWith(color: tone),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      );
    });
  }
}
