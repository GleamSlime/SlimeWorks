import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/components/dialogs/node_directory_picker.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/compression/compression_models.dart';
import 'package:slime_works/core/services/compression/compression_status.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/pages/tools/components/compression_directory_submission.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

/// 自适应压缩目录配置弹窗（PRD §3.2）。
///
/// 每一行独立配置目录、预设、音视频、尺寸/码率和源文件策略；确认后按行调用
/// `compression_add_directory`，再设置全局并发。路径在客户端先做重复/嵌套/根目录
/// 预检，最终仍以 Rust 校验为准。
class AdaptiveCompressionDirectoryDialog extends StatefulWidget {
  const AdaptiveCompressionDirectoryDialog({
    super.key,
    this.initialDirectory,
    this.retryDirectoryId,
  });

  /// 传入已有目录时，弹窗用于“调整设置后重试”，而不是新增路径。
  final CompressionDirectorySummary? initialDirectory;

  /// 确认后需要重新排队的目录 ID；为空表示普通添加。
  final String? retryDirectoryId;

  @override
  State<AdaptiveCompressionDirectoryDialog> createState() =>
      _AdaptiveCompressionDirectoryDialogState();
}

class _DirectoryDraft {
  _DirectoryDraft({CompressionDirectoryConfig? config})
    : controller = TextEditingController(text: config?.path ?? ''),
      preset = config?.preset ?? CompressionPreset.quality,
      includeAudio = config?.includeAudio ?? true,
      includeVideo = config?.includeVideo ?? true,
      adjustTargets = config?.adjustTargets ?? false,
      resolution = config?.targetResolution ?? CompressionResolution.original,
      videoBitrate =
          config?.targetVideoBitrate ?? CompressionVideoBitrate.followPreset,
      policy = config?.sourcePolicy ?? CompressionSourcePolicy.keep;

  final TextEditingController controller;
  CompressionPreset preset = CompressionPreset.quality;
  bool includeAudio = true;
  bool includeVideo = true;
  bool adjustTargets = false;
  CompressionResolution resolution = CompressionResolution.original;
  CompressionVideoBitrate videoBitrate = CompressionVideoBitrate.followPreset;
  CompressionSourcePolicy policy = CompressionSourcePolicy.keep;
  String? error;

  String get path => controller.text.trim();

  CompressionDirectoryConfig toConfig() => CompressionDirectoryConfig(
    path: path,
    preset: preset,
    includeAudio: includeAudio,
    includeVideo: includeVideo,
    adjustTargets: adjustTargets,
    targetResolution: resolution,
    targetVideoBitrate: videoBitrate,
    sourcePolicy: policy,
  );

  void dispose() => controller.dispose();
}

class _AdaptiveCompressionDirectoryDialogState
    extends State<AdaptiveCompressionDirectoryDialog> {
  final List<_DirectoryDraft> _drafts = <_DirectoryDraft>[];
  late final CompressionStatusController _status;
  bool _submitting = false;
  String? _submitError;
  int _concurrency = 1;

  CompressionService get _service => _status.service;

  @override
  void initState() {
    super.initState();
    _status = CompressionStatusController.ensure();
    _status.acquire();
    final initial = widget.initialDirectory;
    _drafts.add(
      initial == null
          ? _DirectoryDraft()
          : _DirectoryDraft(config: initial.config),
    );
    for (final draft in _drafts) {
      draft.controller.addListener(_onDraftChanged);
    }
    final status = _status.status.value;
    _concurrency = (status?.concurrency ?? 1).clamp(1, 4);
    // 打开弹窗时补一次能力探测：环境缺失要在开始前就提示，而不是任务失败后才发现。
    if (_status.capabilities.value == null) {
      _status.refresh(showLoading: false);
    }
  }

  void _onDraftChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    for (final draft in _drafts) {
      draft.controller.removeListener(_onDraftChanged);
      draft.dispose();
    }
    _status.release();
    super.dispose();
  }

  CompressionCapabilities? get _capabilities => _status.capabilities.value;

  bool get _hasExistingTasks => _status.status.value?.hasTasks ?? false;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    // 能力/环境探测是异步到货的，必须用 Obx 包住整个弹窗，
    // 否则“环境检测中”会一直停着、开始按钮永远不可用。
    return Obx(() {
      final caps = _capabilities;
      return AlertDialog(
        title: Row(
          children: [
            DrawIcon(
              StrokeIcons.videoSettings,
              size: m.iconSize20,
              color: s.accent,
            ),
            SizedBox(width: m.kSpace8),
            Expanded(
              child: Text(
                widget.retryDirectoryId == null ? '自适应压缩' : '调整设置后重试',
              ),
            ),
            if (_status.service.isRemoteMode)
              CompressionTag(
                label: '节点：${_status.scopeName.value}',
                color: s.accent,
              ),
          ],
        ),
        content: SizedBox(
          width: scaleW(720),
          child: ConstrainedBox(
            // 窄窗口下弹窗本身会被屏幕压缩，这里再按视口收口，保证内容可滚动。
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.7,
            ),
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < _drafts.length; i++) ...[
                    _buildDirectoryRow(context, i),
                    SizedBox(height: m.kSpace12),
                  ],
                  if (widget.retryDirectoryId == null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: TextButton.icon(
                        onPressed: _submitting ? null : _addDraft,
                        icon: DrawIcon(StrokeIcons.add, size: m.iconSize16),
                        label: const Text('添加更多目录'),
                      ),
                    ),
                  Divider(height: m.kSpace24, color: s.hairline),
                  _buildConcurrency(context),
                  SizedBox(height: m.kSpace12),
                  _buildEnvironment(context, caps),
                  if (_submitError != null) ...[
                    SizedBox(height: m.kSpace12),
                    Text(
                      _submitError!,
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.danger.color,
                        height: 1.6,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: _submitting ? null : () => Navigator.pop(context, false),
            child: const Text('取消'),
          ),
          TextButton(
            onPressed: _submitting
                ? null
                : () {
                    Navigator.pop(context, false);
                    goRouter.go(const AdaptiveCompressionRoute().location);
                  },
            child: const Text('查看当前任务'),
          ),
          AnimatedButton(
            key: const ValueKey('compression-directory-submit'),
            onTap: _canSubmit(caps) ? () => _submit() : null,
            label: widget.retryDirectoryId != null
                ? '按新设置重试'
                : _hasExistingTasks
                ? '添加到队列'
                : '添加并开始压缩',
          ),
        ],
      );
    });
  }

  Widget _buildDirectoryRow(BuildContext context, int index) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final draft = _drafts[index];
    final caps = _capabilities;

    return Container(
      padding: EdgeInsets.all(m.kSpace12),
      decoration: BoxDecoration(
        color: s.surfaceSunken,
        borderRadius: m.radiusCard,
        border: Border.all(
          color: draft.error == null ? s.hairline : s.danger.color,
          width: scaleW(1),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text('目录 ${index + 1}', style: AppTextStyles.cardTitle(context)),
              const Spacer(),
              if (widget.retryDirectoryId == null)
                IconButton(
                  tooltip: '移除该目录',
                  onPressed: _submitting ? null : () => _removeDraft(index),
                  icon: DrawIcon(StrokeIcons.close, size: m.iconSize16),
                  padding: EdgeInsets.zero,
                  constraints: const BoxConstraints(),
                ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          Row(
            children: [
              Expanded(
                child: AppTextField(
                  key: ValueKey(
                    'compression-directory-path-${index == 0 ? 'first' : index}',
                  ),
                  controller: draft.controller,
                  enabled: !_submitting && widget.initialDirectory == null,
                  decoration: InputDecoration(
                    hintText: _pathHint(),
                    isDense: true,
                    errorText: draft.error,
                  ),
                  onChanged: (value) {
                    if (draft.error != null) setState(() => draft.error = null);
                  },
                ),
              ),
              SizedBox(width: m.kSpace8),
              if (widget.initialDirectory == null)
                OutlinedButton(
                  onPressed: _submitting ? null : () => _pickDirectory(index),
                  child: const Text('选择目录'),
                ),
            ],
          ),
          SizedBox(height: m.kSpace10),
          Wrap(
            spacing: m.kSpace16,
            runSpacing: m.kSpace8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: scaleW(180),
                child: AppDropdownButton<CompressionPreset>(
                  value: draft.preset,
                  isExpanded: true,
                  items: CompressionPreset.values
                      .map(
                        (preset) => DropdownMenuItem<CompressionPreset>(
                          value: preset,
                          child: Text(preset.label),
                        ),
                      )
                      .toList(growable: false),
                  onChanged: _submitting
                      ? null
                      : (value) => setState(
                          () => draft.preset = value ?? draft.preset,
                        ),
                ),
              ),
              _mediaCheckbox(
                context,
                label: '音频',
                value: draft.includeAudio,
                onChanged: (value) => setState(() {
                  draft.includeAudio = value;
                  if (!draft.includeVideo) draft.adjustTargets = false;
                }),
              ),
              _mediaCheckbox(
                context,
                label: '视频',
                value: draft.includeVideo,
                onChanged: (value) => setState(() {
                  draft.includeVideo = value;
                  if (!value) draft.adjustTargets = false;
                }),
              ),
              _mediaCheckbox(
                context,
                label: '调整尺寸/视频码率',
                value: draft.adjustTargets,
                enabled: draft.includeVideo,
                onChanged: (value) =>
                    setState(() => draft.adjustTargets = value),
              ),
            ],
          ),
          if (draft.adjustTargets && draft.includeVideo) ...[
            SizedBox(height: m.kSpace8),
            Wrap(
              spacing: m.kSpace16,
              runSpacing: m.kSpace8,
              children: [
                SizedBox(
                  width: scaleW(150),
                  child: AppDropdownButton<CompressionResolution>(
                    value: draft.resolution,
                    isExpanded: true,
                    items: CompressionResolution.values
                        .map(
                          (item) => DropdownMenuItem<CompressionResolution>(
                            value: item,
                            child: Text('尺寸：${item.label}'),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: _submitting
                        ? null
                        : (value) => setState(
                            () => draft.resolution = value ?? draft.resolution,
                          ),
                  ),
                ),
                SizedBox(
                  width: scaleW(190),
                  child: AppDropdownButton<CompressionVideoBitrate>(
                    value: draft.videoBitrate,
                    isExpanded: true,
                    items: CompressionVideoBitrate.values
                        .map(
                          (item) => DropdownMenuItem<CompressionVideoBitrate>(
                            value: item,
                            child: Text('码率：${item.label}'),
                          ),
                        )
                        .toList(growable: false),
                    onChanged: _submitting
                        ? null
                        : (value) => setState(
                            () => draft.videoBitrate =
                                value ?? draft.videoBitrate,
                          ),
                  ),
                ),
              ],
            ),
          ],
          SizedBox(height: m.kSpace8),
          SizedBox(
            width: scaleW(300),
            child: AppDropdownButton<CompressionSourcePolicy>(
              value: draft.policy,
              isExpanded: true,
              items: CompressionSourcePolicy.values
                  .map(
                    (policy) => DropdownMenuItem<CompressionSourcePolicy>(
                      value: policy,
                      enabled: caps == null || caps.supportsPolicy(policy),
                      child: Text(
                        caps != null && !caps.supportsPolicy(policy)
                            ? '${policy.label}（不支持）'
                            : policy.label,
                      ),
                    ),
                  )
                  .toList(growable: false),
              onChanged: _submitting
                  ? null
                  : (value) =>
                        setState(() => draft.policy = value ?? draft.policy),
            ),
          ),
          if (draft.policy.mutatesSource) ...[
            SizedBox(height: m.kSpace6),
            Text(
              _policyHint(draft.policy),
              style: AppTextStyles.caption(context),
            ),
          ],
          SizedBox(height: m.kSpace6),
          Text(
            '添加后由服务端递归扫描，媒体数量与扫描进度在任务页查看。',
            style: AppTextStyles.caption(context),
          ),
        ],
      ),
    );
  }

  Widget _mediaCheckbox(
    BuildContext context, {
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
    bool enabled = true,
  }) {
    final m = AppTheme.metrics;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Checkbox(
          value: value,
          visualDensity: VisualDensity.compact,
          onChanged: !enabled || _submitting
              ? null
              : (next) => onChanged(next ?? false),
        ),
        Text(
          label,
          style: AppTextStyles.role(
            context,
            fontSize: m.fontSize12,
            color: enabled
                ? AppSemantic.of(context).textSecondary
                : AppSemantic.of(context).textDisabled,
            height: 1.5,
          ),
        ),
      ],
    );
  }

  Widget _buildConcurrency(BuildContext context) {
    final m = AppTheme.metrics;
    final caps = _capabilities;
    final min = caps?.minConcurrency ?? 1;
    final max = caps?.maxConcurrency ?? 4;
    return Row(
      children: [
        Text('全局并发', style: AppTextStyles.cardTitle(context)),
        SizedBox(width: m.kSpace12),
        IconButton(
          onPressed: _submitting || _concurrency <= min
              ? null
              : () => setState(() => _concurrency--),
          icon: DrawIcon(StrokeIcons.remove, size: m.iconSize16),
          constraints: const BoxConstraints(),
          padding: EdgeInsets.zero,
        ),
        Padding(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace8),
          child: Text(
            '$_concurrency',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize14,
              weight: FontWeight.w600,
              color: AppSemantic.of(context).textPrimary,
              height: 1.4,
            ),
          ),
        ),
        IconButton(
          onPressed: _submitting || _concurrency >= max
              ? null
              : () => setState(() => _concurrency++),
          icon: DrawIcon(StrokeIcons.add, size: m.iconSize16),
          constraints: const BoxConstraints(),
          padding: EdgeInsets.zero,
        ),
        SizedBox(width: m.kSpace8),
        Text('范围 $min–$max，修改后立即影响后续调度', style: AppTextStyles.caption(context)),
      ],
    );
  }

  Widget _buildEnvironment(
    BuildContext context,
    CompressionCapabilities? caps,
  ) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final error = _status.lastError.value;

    final Widget body;
    if (_status.unsupported.value) {
      body = Text(
        '当前${_status.service.isRemoteMode ? "节点" : "本机"}不支持自适应压缩，请升级节点或改用节点模式。',
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize12,
          color: s.warning.color,
          height: 1.6,
        ),
      );
    } else if (error.isNotEmpty && caps == null) {
      body = Text(
        '环境检测失败：$error',
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize12,
          color: s.danger.color,
          height: 1.6,
        ),
      );
    } else if (caps == null) {
      body = Text('正在检测 FFmpeg 环境…', style: AppTextStyles.caption(context));
    } else {
      final missing = <String>[
        if (!caps.ffmpegAvailable) 'ffmpeg',
        if (!caps.ffprobeAvailable) 'ffprobe',
      ];
      body = Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CompressionInfoRow(
            label: 'FFmpeg',
            value: caps.ffmpegAvailable
                ? (caps.ffmpegVersion.isEmpty ? '可用' : caps.ffmpegVersion)
                : '缺失',
            tone: caps.ffmpegAvailable ? null : s.danger.color,
          ),
          CompressionInfoRow(
            label: 'FFprobe',
            value: caps.ffprobeAvailable
                ? (caps.ffprobeVersion.isEmpty ? '可用' : caps.ffprobeVersion)
                : '缺失',
            tone: caps.ffprobeAvailable ? null : s.danger.color,
          ),
          CompressionInfoRow(
            label: '编码器',
            value: caps.encoders.isEmpty
                ? '未上报'
                : caps.encoders.take(4).join('、'),
          ),
          CompressionInfoRow(
            label: '回收站',
            value: caps.trashSupported ? '支持' : '当前平台不支持（回收站策略已禁用）',
            tone: caps.trashSupported ? null : s.textTertiary,
          ),
          if (missing.isNotEmpty || caps.missingEncoders.isNotEmpty)
            Text(
              [
                if (missing.isNotEmpty) '缺少 ${missing.join("、")}',
                if (caps.missingEncoders.isNotEmpty)
                  '缺少必需编码器 ${caps.missingEncoders.join("、")}',
                '无法开始压缩。',
              ].join('，'),
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.danger.color,
                height: 1.6,
              ),
            ),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('环境状态', style: AppTextStyles.cardTitle(context)),
        SizedBox(height: m.kSpace6),
        body,
      ],
    );
  }

  String _pathHint() => _status.service.isRemoteMode
      ? '节点上的绝对路径（如 /volume1/media）'
      : '本机绝对路径（可粘贴）';

  String _policyHint(CompressionSourcePolicy policy) => switch (policy) {
    CompressionSourcePolicy.delete => '每个成品校验通过且严格更小后立即永久删除源文件，成品改回原名。',
    CompressionSourcePolicy.confirmAfterBatch => '任务期间不删除源文件，批次结束后集中确认再删除。',
    CompressionSourcePolicy.deleteIfSavedAbove5Percent =>
      '节省率严格大于 5% 时删除源文件，否则保留两者。',
    CompressionSourcePolicy.trash => '成品校验通过后把源文件移入回收站；失败时保留源文件，不会改为永久删除。',
    CompressionSourcePolicy.keep => '永久保留源文件，成品以 .compressed 名称留在同目录。',
  };

  void _addDraft() {
    final draft = _DirectoryDraft();
    draft.controller.addListener(_onDraftChanged);
    setState(() => _drafts.add(draft));
  }

  void _removeDraft(int index) {
    if (_drafts.length <= 1) return;
    setState(() {
      final removed = _drafts.removeAt(index);
      removed.controller.removeListener(_onDraftChanged);
      removed.dispose();
    });
  }

  Future<void> _pickDirectory(int index) async {
    final draft = _drafts[index];
    if (_status.service.isRemoteMode) {
      final nodes = getIt<NodeSettingsService>();
      final nodeId = nodes.activeNodeId.value;
      if (nodeId.isEmpty) {
        setState(() => draft.error = '未选择远程节点');
        return;
      }
      final picked = await showDialog<String>(
        context: context,
        builder: (_) => NodeDirectoryPicker(
          nodeId: nodeId,
          nodeSettingsService: nodes,
          initialPath: draft.path.isEmpty ? '/' : draft.path,
        ),
      );
      if (!mounted || picked == null || picked.isEmpty) return;
      setState(() {
        draft.controller.text = picked;
        draft.error = null;
      });
      return;
    }

    if (!compressionUsesLocalDirectoryPicker()) return;
    final picked = await FilePicker.platform.getDirectoryPath(
      dialogTitle: '选择压缩目录',
    );
    if (!mounted || picked == null || picked.isEmpty) return;
    setState(() {
      draft.controller.text = picked;
      draft.error = null;
    });
  }

  bool _canSubmit(CompressionCapabilities? caps) {
    if (_submitting) return false;
    if (_drafts.any((draft) => draft.path.isEmpty)) return false;
    if (_status.unsupported.value) return false;
    if (caps == null) return false;
    return caps.ready;
  }

  bool _validateAll() {
    var ok = true;
    final paths = <String>[];
    for (final draft in _drafts) {
      String? error = CompressionPathRules.validate(
        draft.path,
        existingPaths: paths,
      );
      if (error == null && !draft.includeAudio && !draft.includeVideo) {
        error = '至少选择音频或视频';
      }
      final caps = _capabilities;
      if (error == null && caps != null && !caps.supportsPolicy(draft.policy)) {
        error = '当前节点/平台不支持“${draft.policy.label}”';
      }
      draft.error = error;
      if (error != null) {
        ok = false;
      } else {
        paths.add(draft.path);
      }
    }
    setState(() {});
    return ok;
  }

  Future<void> _submit() async {
    if (!_validateAll()) return;
    final risky = _drafts.any(
      (draft) => draft.policy == CompressionSourcePolicy.delete,
    );
    if (risky) {
      final confirmed = await _confirmPermanentDelete();
      if (confirmed != true) return;
    }

    setState(() {
      _submitting = true;
      _submitError = null;
    });
    final outcome = await submitCompressionDirectories(
      service: _service,
      configs: _drafts.map((draft) => draft.toConfig()).toList(),
      retryDirectoryId: widget.retryDirectoryId,
    );
    if (!mounted) return;

    if (outcome.failures.isEmpty) {
      try {
        await _service.setConcurrency(_concurrency);
      } catch (_) {
        // 并发设置失败不回滚已添加目录：任务已在队列里，用户可在任务页重设。
      }
      await _status.refresh(showLoading: false);
      if (!mounted) return;
      Navigator.pop(context, <String, dynamic>{
        'retried': outcome.retried,
        'added': outcome.added,
      });
      return;
    }

    setState(() {
      _submitting = false;
      _submitError = '部分目录添加失败：\n${outcome.failures.join('\n')}';
    });
  }

  Future<bool?> _confirmPermanentDelete() {
    return showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('确认永久删除源文件？'),
        content: const Text(
          '选择“直接永久删除”的目录会在每个成品校验通过且体积严格更小后，立即永久删除对应源文件。'
          '该操作不可撤销，请确认目录内容。',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          AnimatedButton(
            onTap: () => Navigator.pop(ctx, true),
            label: '我确认',
          ),
        ],
      ),
    );
  }
}
