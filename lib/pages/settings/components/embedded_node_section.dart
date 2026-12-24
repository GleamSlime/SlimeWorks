import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/services/node/embedded_node_manager.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_chips.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

/// 内嵌版节点运行模式与状态区块（仅内嵌版显示）。
class EmbeddedNodeSection extends StatefulWidget {
  const EmbeddedNodeSection({super.key, required this.service});

  final NodeSettingsService service;

  @override
  State<EmbeddedNodeSection> createState() => _EmbeddedNodeSectionState();
}

class _EmbeddedNodeSectionState extends State<EmbeddedNodeSection> {
  final TextEditingController _externalPathCtrl = TextEditingController();
  bool _busy = false;

  EmbeddedNodeManager get _manager => widget.service.embeddedNode;

  @override
  void initState() {
    super.initState();
    _loadBinaryPaths();
  }

  @override
  void dispose() {
    _externalPathCtrl.dispose();
    super.dispose();
  }

  /// 刷新包内/外部节点路径，不启动进程。
  Future<void> _loadBinaryPaths() async {
    await _manager.prepareForUi();
    if (!mounted) return;
    final path = _manager.externalBinaryPath.value;
    if (path.isNotEmpty) _externalPathCtrl.text = path;
  }

  /// 手动切换内置节点与外部无头节点，切换后自动重连。
  Future<void> _onSelectMode(int index) async {
    if (_busy) return;
    final target = index == 0
        ? LocalNodeRuntimeMode.embedded
        : LocalNodeRuntimeMode.externalHeadless;
    if (target == _manager.runtimeMode.value) return;
    final targetLabel = target == LocalNodeRuntimeMode.embedded ? '内置节点' : '外部无头节点';
    final confirmed = await AppDialog.confirm(
      context,
      title: '切换节点运行模式',
      message:
          '将停止当前节点进程并启动$targetLabel，随后自动重连本机节点。\n\n'
          '每次启动都会回到内置节点，不记忆本次手动切换。',
      confirmLabel: '切换并重连',
    );
    if (!confirmed || !mounted) return;
    setState(() => _busy = true);
    final result = await _manager.switchRuntimeMode(
      target,
      externalBinaryPath: _externalPathCtrl.text.trim(),
    );
    if (!mounted) return;
    setState(() => _busy = false);
    if (result.ok) {
      AppFeedback.success(result.message);
    } else {
      AppFeedback.error(result.message);
    }
  }

  /// 重试启动当前模式的节点；内置节点缺失时由服务回退本机 FFI。
  Future<void> _retryStart() async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.service.startLocalNodeServer();
    if (!mounted) return;
    setState(() => _busy = false);
    final manager = _manager;
    if (manager.status.value == EmbeddedNodeStatus.running) {
      AppFeedback.success('节点已启动（端口 ${manager.activePort.value}）');
    } else if (manager.fallbackToFfi.value) {
      AppFeedback.warning('内置节点不可用，已回退本机 FFI');
    } else {
      AppFeedback.error(manager.lastError.value.isEmpty ? '节点启动失败' : manager.lastError.value);
    }
  }

  /// 重启当前运行模式的节点进程。
  Future<void> _restart() async {
    if (_busy) return;
    setState(() => _busy = true);
    await widget.service.stopLocalNodeServer();
    await widget.service.startLocalNodeServer();
    if (!mounted) return;
    setState(() => _busy = false);
    final manager = _manager;
    if (manager.status.value == EmbeddedNodeStatus.running) {
      AppFeedback.success('节点已重启（端口 ${manager.activePort.value}）');
    } else if (manager.fallbackToFfi.value) {
      AppFeedback.warning('内置节点不可用，已回退本机 FFI');
    } else {
      AppFeedback.error(manager.lastError.value.isEmpty ? '节点重启失败' : manager.lastError.value);
    }
  }

  /// 手动选择外部无头节点可执行文件并保存路径。
  Future<void> _pickExternalBinary() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择外部 slime_node 可执行文件',
      allowMultiple: false,
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null || path.isEmpty || !mounted) return;
    _externalPathCtrl.text = path;
    await _manager.saveExternalBinary(path);
    if (!mounted) return;
    AppFeedback.success('已保存外部节点路径');
  }

  /// 按常见位置探测外部无头节点。
  Future<void> _detectExternalBinary() async {
    final path = await _manager.detectExternalBinary();
    if (!mounted) return;
    if (path == null) {
      AppFeedback.warning('仍未找到外部 ${_manager.binaryName}');
      return;
    }
    _externalPathCtrl.text = path;
    await _manager.saveExternalBinary(path);
    if (!mounted) return;
    AppFeedback.success('已找到外部节点');
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final smallStyle = AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textTertiary,
    );
    return Obx(() {
      final manager = _manager;
      final mode = manager.runtimeMode.value;
      final status = manager.status.value;
      final (label, tone) = switch (status) {
        EmbeddedNodeStatus.running => ('运行中', Tone.success),
        EmbeddedNodeStatus.starting => ('启动中', Tone.info),
        EmbeddedNodeStatus.failed => ('失败', Tone.danger),
        EmbeddedNodeStatus.stopped => ('已停止', Tone.neutral),
      };
      final modeLabel = mode == LocalNodeRuntimeMode.embedded ? '内置节点' : '外部无头节点';
      final statusDetail = switch (status) {
        EmbeddedNodeStatus.running => '$modeLabel运行中，端口 ${manager.activePort.value}',
        EmbeddedNodeStatus.starting => '正在启动$modeLabel…',
        EmbeddedNodeStatus.failed => manager.lastError.value.isEmpty
            ? '$modeLabel启动失败'
            : manager.lastError.value,
        EmbeddedNodeStatus.stopped => '$modeLabel未运行',
      };
      final missingBundled =
          mode == LocalNodeRuntimeMode.embedded &&
          manager.bundledBinaryPath.value.isEmpty &&
          status != EmbeddedNodeStatus.starting;
      final missingExternal =
          mode == LocalNodeRuntimeMode.externalHeadless &&
          manager.externalBinaryPath.value.isEmpty &&
          _externalPathCtrl.text.trim().isEmpty;

      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(height: m.kSpace16),
          Divider(height: m.kSpace8),
          SizedBox(height: m.kSpace8),
          Row(
            children: [
              Text('内嵌节点', style: AppTextStyles.cardTitle(context)),
              SizedBox(width: m.kSpace8),
              StatusChip(label: label, tone: tone, showDot: true, dense: true),
              const Spacer(),
              if (status == EmbeddedNodeStatus.running)
                TextButton.icon(
                  onPressed: _busy ? null : _restart,
                  icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize12),
                  label: const Text('重启'),
                )
              else
                TextButton.icon(
                  onPressed: _busy ? null : _retryStart,
                  icon: DrawIcon(StrokeIcons.playArrow, size: m.iconSize12),
                  label: const Text('启动'),
                ),
            ],
          ),
          SizedBox(height: m.kSpace4),
          Text(
            '内嵌版默认使用包内 slime_node（本机模式）；每次启动都会回到内置节点，不记忆上次手动切换。',
            style: smallStyle,
          ),
          SizedBox(height: m.kSpace10),
          AppPillTabBar(
            items: const [
              AppTabItem(label: '内置节点'),
              AppTabItem(label: '外部无头节点'),
            ],
            selectedIndex: mode == LocalNodeRuntimeMode.embedded ? 0 : 1,
            onSelected: _busy ? (_) {} : _onSelectMode,
          ),
          SizedBox(height: m.kSpace10),
          Row(
            children: [
              DrawIcon(
                status == EmbeddedNodeStatus.failed
                    ? StrokeIcons.errorOutline
                    : StrokeIcons.dns,
                size: m.iconSize14,
                color: status == EmbeddedNodeStatus.failed ? s.danger.color : s.accent,
              ),
              SizedBox(width: m.kSpace6),
              Expanded(
                child: Text(
                  statusDetail,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: status == EmbeddedNodeStatus.failed ? s.danger.color : s.textSecondary,
                  ),
                ),
              ),
              if (_busy)
                SizedBox(
                  width: m.iconSize14,
                  height: m.iconSize14,
                  child: CircularProgressIndicator(
                    strokeWidth: m.strokeRegular,
                  ),
                ),
            ],
          ),
          if (missingBundled) ...[
            SizedBox(height: m.kSpace6),
            Text(
              '未找到包内 ${_manager.binaryName}，启动时将回退本机 FFI 或外部节点'
              '（开发环境可设置 SLIME_EMBEDDED_NODE_BINARY）。',
              style: smallStyle,
            ),
          ],
          if (manager.fallbackToFfi.value) ...[
            SizedBox(height: m.kSpace6),
            Text('已回退本机 FFI，内置节点相关诊断见下方日志。', style: smallStyle),
          ],
          if (mode == LocalNodeRuntimeMode.externalHeadless) ...[
            SizedBox(height: m.kSpace10),
            Row(
              children: [
                Expanded(
                  child: AppTextField(
                    controller: _externalPathCtrl,
                    decoration: const InputDecoration(labelText: '外部 slime_node 路径'),
                    onSubmitted: (value) => _manager.saveExternalBinary(value),
                  ),
                ),
                IconButton(
                  onPressed: _busy ? null : _pickExternalBinary,
                  icon: DrawIcon(StrokeIcons.folderOpen),
                  tooltip: '选择外部节点可执行文件',
                ),
                IconButton(
                  onPressed: _busy ? null : _detectExternalBinary,
                  icon: DrawIcon(StrokeIcons.refresh),
                  tooltip: '自动探测外部节点',
                ),
              ],
            ),
            if (missingExternal) ...[
              SizedBox(height: m.kSpace6),
              Text('未找到外部 ${_manager.binaryName}，请手动选择可执行文件后再切换。', style: smallStyle),
            ],
          ],
          if (Platform.isWindows && mode == LocalNodeRuntimeMode.embedded) ...[
            SizedBox(height: m.kSpace6),
            Text(
              '首次启动内置节点时 Windows 可能弹出防火墙提示：仅本机使用可拒绝，'
              '允许后局域网设备可通过本机节点连接。',
              style: smallStyle,
            ),
          ],
          if (manager.diagnosticText.isNotEmpty) ...[
            SizedBox(height: m.kSpace8),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(m.kSpace8),
              decoration: BoxDecoration(
                color: s.surfaceSunken,
                borderRadius: m.radius8,
                border: Border.all(color: s.hairline, width: m.strokeHairline),
              ),
              child: SelectableText(
                manager.diagnosticText,
                style: AppTextStyles.mono(context, size: m.fontSize11).copyWith(
                  color: status == EmbeddedNodeStatus.failed ? s.danger.color : s.textSecondary,
                ),
              ),
            ),
          ],
          if (manager.logPath.value.isNotEmpty) ...[
            SizedBox(height: m.kSpace6),
            SelectableText('日志目录：${manager.logPath.value}', style: smallStyle),
          ],
        ],
      );
    });
  }
}
