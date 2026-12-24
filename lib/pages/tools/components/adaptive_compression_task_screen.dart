import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_directory_dialog.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_job_list.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_readonly_screen.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_summary_panel.dart';
import 'package:slime_works/view_models/compression/compression_format.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';
import 'package:slime_works/view_models/compression/compression_task_viewmodel.dart';

/// 路由入口：移动端只看远程节点进度，桌面端进入完整管理页。
class AdaptiveCompressionScreen extends StatelessWidget {
  const AdaptiveCompressionScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (Platform.isIOS || Platform.isAndroid) {
      return const AdaptiveCompressionReadonlyScreen();
    }
    return const AdaptiveCompressionTaskScreen();
  }
}

/// 自适应压缩任务页（桌面端，PRD §3.5）。
///
/// 顶部总览 + 目录卡片 + 文件列表；所有管理操作都走 `CompressionService`，
/// 页面不直接读写文件、不调用 FFmpeg。
class AdaptiveCompressionTaskScreen extends StatefulWidget {
  const AdaptiveCompressionTaskScreen({super.key});

  @override
  State<AdaptiveCompressionTaskScreen> createState() =>
      _AdaptiveCompressionTaskScreenState();
}

class _AdaptiveCompressionTaskScreenState
    extends State<AdaptiveCompressionTaskScreen> {
  static const String _vmTag = 'adaptive-compression-task';

  late final CompressionStatusController _status;
  late final CompressionTaskViewModel _vm;
  String _scopeSnapshot = '';
  String _expandedDirectoryId = '';
  String _actionFeedback = '';
  bool _actionFeedbackError = false;

  @override
  void initState() {
    super.initState();
    _status = CompressionStatusController.ensure();
    _vm = Get.put(
      CompressionTaskViewModel(
        service: _status.service,
        statusController: _status,
      ),
      tag: _vmTag,
    );
    _vm.onInitAsync();
  }

  /// 节点切换后重新拉取文件列表。放在帧后执行，避免在 build 里改 Rx 触发重入。
  void _ensureScopeAfterFrame() {
    final scope = _status.service.scopeKey;
    if (scope == _scopeSnapshot) return;
    _scopeSnapshot = scope;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _vm.ensureScope();
    });
  }

  @override
  void dispose() {
    Get.delete<CompressionTaskViewModel>(tag: _vmTag, force: true);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;

    return ScreenChrome(
      data: ScreenChromeData(
        title: '自适应压缩',
        mobileBodyHandlesInsets: true,
        actions: [
          OutlinedButton.icon(
            key: const ValueKey('compression-add-directory'),
            onPressed: _openDirectoryDialog,
            icon: DrawIcon(StrokeIcons.add, size: m.iconSize16),
            label: const Text('添加目录'),
          ),
          TextButton(
            key: const ValueKey('compression-clear-finished'),
            onPressed: _clearFinished,
            child: const Text('清除已完成记录'),
          ),
        ],
      ),
      child: Builder(builder: (bodyContext) => ListView(
        padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace24)),
        children: [
          // 只有状态区跟随 1 秒轮询重建；文件列表由自身 VM 状态驱动，
          // 避免每秒把上百行文件任务整页重刷。
          Obx(() {
            _ensureScopeAfterFrame();
            final status = _status.status.value;
            if (_status.unsupported.value) {
              return _buildUnsupportedNotice(context);
            }
            if (_status.lastError.value.isNotEmpty && status == null) {
              return _buildErrorNotice(context);
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AdaptiveCompressionSummaryPanel(
                  status: status,
                  actions: [_buildConcurrency(context, status)],
                  pendingDeleteAction: TextButton(
                    onPressed: () {
                      final pending = (status?.directories ?? [])
                          .where((dir) => dir.pendingDelete > 0)
                          .toList(growable: false);
                      if (pending.length == 1) {
                        _openDeleteCandidates(pending.single.id);
                      }
                    },
                    child: const Text('在下方目录中选择确认'),
                  ),
                ),
                SizedBox(height: m.kSpace16),
                if (status != null && status.activeJobs.isNotEmpty) ...[
                  Text('当前处理', style: AppTextStyles.sectionTitle(context)),
                  SizedBox(height: m.kSpace8),
                  for (final job in status.activeJobs) ...[
                    CompressionActiveJobCard(job: job),
                    SizedBox(height: m.kSpace8),
                  ],
                  SizedBox(height: m.kSpace8),
                ],
                if (_actionFeedback.isNotEmpty)
                  Padding(
                    padding: EdgeInsets.only(bottom: m.kSpace12),
                    child: Text(
                      _actionFeedback,
                      key: const ValueKey('compression-action-feedback'),
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: _actionFeedbackError
                            ? AppSemantic.of(context).danger.color
                            : AppSemantic.of(context).success.color,
                        height: 1.6,
                      ),
                    ),
                  ),
                _buildDirectories(context, status),
              ],
            );
          }),
        ],
      )),
    );
  }

  Widget _buildUnsupportedNotice(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppCard(
      fullWidth: true,
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('当前节点不支持自适应压缩', style: AppTextStyles.sectionTitle(context)),
          SizedBox(height: m.kSpace6),
          Text(
            '压缩接口返回 unsupported。请升级节点到包含 compression_module 的版本；'
            '不会回退到本机扫描或本机 FFmpeg。',
            style: AppTextStyles.body(context),
          ),
          SizedBox(height: m.kSpace8),
          Text(
            _status.lastError.value,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize11,
              color: s.textTertiary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorNotice(BuildContext context) {
    final m = AppTheme.metrics;
    return AppCard(
      fullWidth: true,
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('无法读取压缩任务状态', style: AppTextStyles.sectionTitle(context)),
          SizedBox(height: m.kSpace6),
          Text(_status.lastError.value, style: AppTextStyles.body(context)),
          SizedBox(height: m.kSpace8),
          Align(
            alignment: Alignment.centerLeft,
            child: AnimatedButton(
              onTap: () => _status.refresh(),
              label: '重试',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConcurrency(BuildContext context, CompressionStatus? status) {
    final m = AppTheme.metrics;
    final current = (status?.concurrency ?? 1).clamp(1, 4);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text('并发', style: AppTextStyles.caption(context)),
        SizedBox(width: m.kSpace4),
        AppDropdownButton<int>(
          value: current,
          underline: const SizedBox.shrink(),
          items: [
            for (var i = 1; i <= 4; i++)
              DropdownMenuItem<int>(value: i, child: Text('$i')),
          ],
          onChanged: _vm.actionBusy.value
              ? null
              : (value) {
                  if (value != null) _vm.setConcurrency(value);
                },
        ),
      ],
    );
  }

  Widget _buildDirectories(BuildContext context, CompressionStatus? status) {
    final m = AppTheme.metrics;
    final directories =
        status?.directories ?? const <CompressionDirectorySummary>[];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('目录', style: AppTextStyles.sectionTitle(context)),
        SizedBox(height: m.kSpace8),
        if (directories.isEmpty)
          Text('还没有压缩目录，点击右上角“添加目录”开始。', style: AppTextStyles.caption(context))
        else
          for (final directory in directories) ...[
            _DirectoryCard(
              directory: directory,
              busy: _vm.actionBusy.value,
              expanded: _expandedDirectoryId == directory.id,
              onToggleFiles: () => _toggleDirectoryFiles(directory),
              onCancel: () => _cancelDirectory(directory),
              onRetry: () => _retryDirectory(directory),
              onRemove: () => _removeDirectory(directory),
              onConfirmDelete: () => _openDeleteCandidates(directory.id),
            ),
            if (_expandedDirectoryId == directory.id)
              Padding(
                padding: EdgeInsets.only(top: m.kSpace8),
                child: AdaptiveCompressionJobList(
                  key: ValueKey('compression-jobs-${directory.id}'),
                  viewModel: _vm,
                  title: '目录文件',
                ),
              ),
            SizedBox(height: m.kSpace8),
          ],
        Padding(
          padding: EdgeInsets.only(top: m.kSpace2),
          child: Text(
            '已结束目录可调整设置后重试；运行中的文件继续使用入队时快照。',
            style: AppTextStyles.caption(context),
          ),
        ),
      ],
    );
  }

  void _setActionFeedback(String message, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _actionFeedback = message;
      _actionFeedbackError = error;
    });
  }

  Future<void> _openDirectoryDialog() async {
    final result = await showDialog<Object?>(
      context: context,
      builder: (_) => const AdaptiveCompressionDirectoryDialog(),
    );
    if (!mounted || result is! Map) return;
    await _status.refresh(showLoading: false);
    await _vm.refreshJobs();
    final retried = result['retried'] as int? ?? 0;
    final added = result['added'] as int? ?? 0;
    _setActionFeedback(
      retried > 0
          ? '已按确认的设置重新排队 $retried 个文件。'
          : added > 0
          ? '已添加 $added 个目录，扫描与压缩已开始。'
          : '目录设置已保存；没有可重新排队的终态文件。',
    );
  }

  Future<void> _toggleDirectoryFiles(
    CompressionDirectorySummary directory,
  ) async {
    final next = _expandedDirectoryId == directory.id ? '' : directory.id;
    setState(() => _expandedDirectoryId = next);
    await _vm.setDirectoryFilter(next);
  }

  Future<void> _retryDirectory(CompressionDirectorySummary directory) async {
    final result = await showDialog<Object?>(
      context: context,
      builder: (_) => AdaptiveCompressionDirectoryDialog(
        initialDirectory: directory,
        retryDirectoryId: directory.id,
      ),
    );
    if (!mounted || result is! Map) return;
    final retried = result['retried'] as int? ?? 0;
    if (retried == 0) {
      _setActionFeedback('没有可重试的文件：源文件可能已删除，或仍有待确认删除项。', error: true);
    } else {
      setState(() => _expandedDirectoryId = directory.id);
      _setActionFeedback('已按新设置重新排队 $retried 个文件。');
    }
    await _status.refresh(showLoading: false);
    await _vm.refreshJobs();
  }

  Future<void> _cancelDirectory(CompressionDirectorySummary directory) async {
    await AppDialog.confirm(
      context,
      title: '取消该目录全部任务？',
      message:
          '将结束“${directory.displayName}”正在运行的文件并取消全部排队任务，'
          '其他目录不受影响；已完成记录不会回滚。',
      confirmLabel: '取消任务',
      onConfirm: () => _vm.cancelDirectory(directory.id),
    );
  }

  Future<void> _removeDirectory(CompressionDirectorySummary directory) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '移除目录记录？',
      message: '只移除“${directory.displayName}”的任务记录，不会删除任何媒体文件。',
      confirmLabel: '移除',
      onConfirm: () => _vm.removeDirectory(directory.id),
    );
    if (!confirmed || !mounted) return;
    if (_vm.lastActionError.value.isEmpty) {
      if (_expandedDirectoryId == directory.id) {
        setState(() => _expandedDirectoryId = '');
        await _vm.setDirectoryFilter('');
      }
      _setActionFeedback('已移除“${directory.displayName}”的目录记录。');
    } else {
      _setActionFeedback(_vm.lastActionError.value, error: true);
    }
  }

  Future<void> _clearFinished() async {
    var removed = 0;
    final confirmed = await AppDialog.confirm(
      context,
      title: '清除已完成记录？',
      message: '只清理已进入终态的历史记录，不会删除任何媒体文件，也不影响待确认删除清单。',
      confirmLabel: '清除',
      onConfirm: () async {
        removed = await _vm.clearFinished();
      },
    );
    if (!confirmed || !mounted) return;
    if (_vm.lastActionError.value.isEmpty) {
      _setActionFeedback('已清空 $removed 条终态任务记录，媒体文件未删除。');
    } else {
      _setActionFeedback(_vm.lastActionError.value, error: true);
    }
  }

  Future<void> _openDeleteCandidates(String directoryId) async {
    await _vm.loadDeleteCandidates(directoryId);
    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (_) => _DeleteCandidatesDialog(viewModel: _vm),
    );
    if (mounted) await _status.refresh(showLoading: false);
  }
}

class _DirectoryCard extends StatelessWidget {
  const _DirectoryCard({
    required this.directory,
    required this.busy,
    required this.expanded,
    required this.onToggleFiles,
    required this.onCancel,
    required this.onRetry,
    required this.onRemove,
    required this.onConfirmDelete,
  });

  final CompressionDirectorySummary directory;
  final bool busy;
  final bool expanded;
  final VoidCallback onToggleFiles;
  final VoidCallback onCancel;
  final VoidCallback onRetry;
  final VoidCallback onRemove;
  final VoidCallback onConfirmDelete;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final hasError = compressionDirectoryHasError(directory);
    // 扫描中也允许取消：取消扫描必须同时取消该目录尚未开始的任务（PRD §3.6）。
    final canCancel = directory.cancellable > 0 || directory.isScanning;
    final canRemove = !directory.isScanning && directory.cancellable == 0;

    return AppCard(
      fullWidth: true,
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      directory.displayName,
                      style: AppTextStyles.cardTitle(context),
                    ),
                    SizedBox(height: m.kSpace2),
                    Text(
                      directory.path,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.mono(
                        context,
                        size: m.fontSize11,
                      ).copyWith(color: s.textTertiary),
                    ),
                  ],
                ),
              ),
              Flexible(
                child: Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (directory.isScanning)
                      const CompressionTag(label: '扫描中', color: null)
                    else if (hasError)
                      CompressionTag(label: '异常', color: s.danger.color)
                    else if (directory.cancellable == 0 &&
                        directory.totalJobs > 0)
                      CompressionTag(
                        key: ValueKey('compression-ended-${directory.id}'),
                        label: '已结束',
                        color: s.success.color,
                      ),
                    if (directory.totalJobs > 0) ...[
                      Text(
                        '成功 ${directory.succeeded}',
                        key: ValueKey('compression-success-${directory.id}'),
                        style: AppTextStyles.caption(
                          context,
                        ).copyWith(color: s.success.color),
                      ),
                      Text(
                        '失败 ${directory.failed + directory.needsAttention}',
                        key: ValueKey('compression-failed-${directory.id}'),
                        style: AppTextStyles.caption(
                          context,
                        ).copyWith(color: s.danger.color),
                      ),
                      Text(
                        '跳过 ${directory.skipped}',
                        key: ValueKey('compression-skipped-${directory.id}'),
                        style: AppTextStyles.caption(context),
                      ),
                    ],
                    if (canRemove)
                      IconButton(
                        key: ValueKey('compression-remove-${directory.id}'),
                        tooltip: '移除目录记录',
                        onPressed: busy ? null : onRemove,
                        icon: DrawIcon(StrokeIcons.close, size: m.iconSize14),
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(),
                      ),
                  ],
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerRight,
            child: Wrap(
              spacing: m.kSpace4,
              runSpacing: m.kSpace2,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (canCancel)
                  TextButton(
                    onPressed: busy ? null : onCancel,
                    child: const Text('取消该目录任务'),
                  ),
                if (directory.pendingDelete > 0)
                  TextButton(
                    onPressed: busy ? null : onConfirmDelete,
                    child: Text('确认删除 ${directory.pendingDelete} 项'),
                  ),
                if (directory.totalJobs > 0)
                  TextButton(
                    key: ValueKey('compression-toggle-files-${directory.id}'),
                    onPressed: onToggleFiles,
                    child: Text(expanded ? '收起文件' : '查看文件'),
                  ),
                if (!canCancel && directory.totalJobs > 0)
                  TextButton(
                    key: ValueKey('compression-retry-${directory.id}'),
                    onPressed: busy ? null : onRetry,
                    child: const Text('调整设置重试'),
                  ),
              ],
            ),
          ),
          SizedBox(height: m.kSpace6),
          Text(
            CompressionFormat.directorySummary(directory),
            style: AppTextStyles.caption(context),
          ),
          if (directory.scanState == 'scanned' && directory.totalJobs == 0) ...[
            SizedBox(height: m.kSpace2),
            Text('未发现可处理的音频/视频', style: AppTextStyles.caption(context)),
          ],
          SizedBox(height: m.kSpace8),
          ClipRRect(
            borderRadius: m.radius2,
            child: LinearProgressIndicator(
              value: directory.progress,
              minHeight: m.kSpace4,
              backgroundColor: s.surfaceSunken,
              valueColor: AlwaysStoppedAnimation<Color>(
                hasError ? s.danger.color : s.accent,
              ),
            ),
          ),
          SizedBox(height: m.kSpace6),
          Wrap(
            spacing: m.kSpace16,
            runSpacing: m.kSpace2,
            children: [
              Text(
                '已处理 ${directory.processed}/${directory.totalJobs}',
                style: AppTextStyles.caption(context),
              ),
              if (directory.cancelled > 0)
                Text(
                  '取消 ${directory.cancelled}',
                  style: AppTextStyles.caption(context),
                ),
              Text(
                '共 ${CompressionFormat.bytes(directory.totalBytes)}',
                style: AppTextStyles.caption(context),
              ),
              Text(
                '已节省 ${CompressionFormat.bytes(directory.savedBytes)}',
                style: AppTextStyles.caption(context),
              ),
              if (directory.running > 0)
                Text(
                  '运行 ${directory.running}',
                  style: AppTextStyles.caption(context),
                ),
              if (directory.queued > 0)
                Text(
                  '排队 ${directory.queued}',
                  style: AppTextStyles.caption(context),
                ),
            ],
          ),
          if (directory.error.isNotEmpty) ...[
            SizedBox(height: m.kSpace4),
            Text(
              directory.error,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize11,
                color: s.danger.color,
                height: 1.5,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 全量二次确认批次：默认全选，允许逐项取消勾选。
class _DeleteCandidatesDialog extends StatelessWidget {
  const _DeleteCandidatesDialog({required this.viewModel});

  final CompressionTaskViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AlertDialog(
      title: const Text('待删除源文件确认'),
      content: SizedBox(
        width: scaleW(560),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxHeight: scaleH(420)),
          child: Obx(() {
            if (viewModel.deleteCandidates.isEmpty) {
              return Text('当前没有待确认删除的源文件。', style: AppTextStyles.body(context));
            }
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '仅删除勾选且成品已验证的源文件，删除后成品改回原文件名；取消勾选的项保持现状。',
                  style: AppTextStyles.caption(context),
                ),
                SizedBox(height: m.kSpace8),
                Flexible(
                  child: SingleChildScrollView(
                    child: Column(
                      children: [
                        for (final item in viewModel.deleteCandidates)
                          CheckboxListTile(
                            value: viewModel.selectedDeleteJobIds.contains(
                              item.jobId,
                            ),
                            onChanged: (_) =>
                                viewModel.toggleDeleteCandidate(item.jobId),
                            dense: true,
                            title: Text(
                              item.sourcePath,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            subtitle: Text(
                              '${CompressionFormat.bytes(item.sourceBytes)} → '
                              '${CompressionFormat.bytes(item.outputBytes)} · '
                              '节省 ${CompressionFormat.savedRatio(item.savedRatio)}',
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (viewModel.lastActionError.value.isNotEmpty) ...[
                  SizedBox(height: m.kSpace8),
                  Text(
                    viewModel.lastActionError.value,
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize11,
                      color: AppSemantic.of(context).danger.color,
                      height: 1.5,
                    ),
                  ),
                ],
              ],
            );
          }),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('关闭'),
        ),
        Obx(
          () => AnimatedButton(
            onTap:
                viewModel.actionBusy.value || viewModel.deleteCandidates.isEmpty
                ? null
                : () async {
                    await viewModel.confirmSelectedDeletes();
                    if (context.mounted &&
                        viewModel.lastActionError.value.isEmpty) {
                      Navigator.pop(context);
                    }
                  },
            label: '确认删除选中项',
          ),
        ),
      ],
    );
  }
}
