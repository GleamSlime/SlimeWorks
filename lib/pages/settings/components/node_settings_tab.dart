import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:window_manager/window_manager.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/headless_node_launcher.dart';
import 'package:slime_works/core/services/node/node_models.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/services/system_tray_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/section_header.dart';

class NodeSettingsTab extends StatefulWidget {
  const NodeSettingsTab({super.key});

  @override
  State<NodeSettingsTab> createState() => _NodeSettingsTabState();
}

class _NodeSettingsTabState extends State<NodeSettingsTab> {
  NodeSettingsService? _service;
  bool _loading = true;
  Object? _initError;

  final TextEditingController _localNameCtrl = TextEditingController();
  final TextEditingController _localPortCtrl = TextEditingController();
  final TextEditingController _headlessPathCtrl = TextEditingController();

  /// 无头模式启动器；仅在桌面端创建，设置页在移动端不展示该区块
  HeadlessNodeLauncher? _launcher;
  bool _headlessBusy = false;
  String? _headlessHint;

  /// 提示是否为警告（找不到可执行文件 / 启动失败）：决定文字颜色
  bool _headlessWarning = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    setState(() {
      _loading = true;
      _initError = null;
    });
    late final NodeSettingsService service;
    try {
      service = getIt.get<NodeSettingsService>();
      await service.init();
      await service.refreshNodeConnectivity();
      if (!mounted) {
        return;
      }

      setState(() {
        _service = service;
        _loading = false;
      });

      _localNameCtrl.text = service.localNodeName.value;
      _localPortCtrl.text = service.localNodePort.value.toString();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _initError = error;
        _loading = false;
      });
      return;
    }
    try {
      await _initHeadless(service);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _headlessWarning = true;
        _headlessHint = '无头节点探测失败，可手动指定 slime_node 路径';
      });
    }
  }

  /// 初始化无头模式区块：优先用上次保存的路径，其次自动探测。
  Future<void> _initHeadless(NodeSettingsService service) async {
    if (Platform.isAndroid || Platform.isIOS) {
      return;
    }
    final launcher = HeadlessNodeLauncher(service);
    final saved = await launcher.loadSavedBinary();
    final binary = saved ?? await launcher.detectBinary();
    if (!mounted) {
      return;
    }
    setState(() {
      _launcher = launcher;
      _headlessPathCtrl.text = binary ?? '';
      _headlessWarning = binary == null;
      _headlessHint = binary == null
          ? '未找到 ${HeadlessNodeLauncher.executableName}，请指定路径，'
              '或把无头节点包解压后放到 /usr/local/bin（Windows 可放到程序目录）'
          : saved != null
          ? '使用上次保存的路径'
          : '已自动找到可执行文件';
    });
  }

  @override
  void dispose() {
    _localNameCtrl.dispose();
    _localPortCtrl.dispose();
    _headlessPathCtrl.dispose();
    super.dispose();
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(text), behavior: SnackBarBehavior.floating));
  }

  Future<void> _saveLocalSettings(bool enabled) async {
    final service = _service;
    if (service == null) {
      return;
    }

    final port = int.tryParse(_localPortCtrl.text.trim());
    if (port == null || port <= 0 || port > 65535) {
      _showSnack('端口范围应为 1-65535');
      return;
    }

    try {
      await service.updateLocalSettings(
        enabled: enabled,
        nodeName: _localNameCtrl.text.trim(),
        port: port,
      );
      _showSnack(enabled ? '节点服务已开启' : '节点服务已关闭');
    } catch (e) {
      _showSnack('保存节点设置失败: $e');
    }
  }

  /// 复制本机授权码到剪切板，供在另一台设备的「远程节点」里粘贴。
  Future<void> _copyLocalAuthCode() async {
    final code = _service?.localNodeAuthCode.value ?? '';
    if (code.isEmpty) {
      _showSnack('授权码为空，请先保存本机节点设置');
      return;
    }
    await Clipboard.setData(ClipboardData(text: code));
    _showSnack('授权码已复制到剪切板');
  }

  Future<void> _regenerateLocalAuthCode() async {
    final service = _service;
    if (service == null) {
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置授权码'),
        content: const Text('重置后旧授权码立即失效，所有已配置该节点的客户端都需要重新填写。'),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('重置')),
        ],
      ),
    );
    if (confirmed != true) {
      return;
    }
    try {
      await service.regenerateLocalAuthCode();
      _showSnack('已生成新授权码');
    } catch (e) {
      _showSnack('重置授权码失败: $e');
    }
  }

  /// 手动指定 slime_node 可执行文件。
  Future<void> _pickHeadlessBinary() async {
    final result = await FilePicker.platform.pickFiles(
      dialogTitle: '选择 slime_node 可执行文件',
      allowMultiple: false,
    );
    final path = result?.files.singleOrNull?.path;
    if (path == null || path.isEmpty || !mounted) {
      return;
    }
    setState(() {
      _headlessPathCtrl.text = path;
      _headlessHint = '已选择可执行文件';
      _headlessWarning = false;
    });
  }

  /// 重新按常见位置探测一次（换了安装位置后不用重启应用）。
  Future<void> _detectHeadlessBinary() async {
    final launcher = _launcher;
    if (launcher == null) {
      return;
    }
    final binary = await launcher.detectBinary();
    if (!mounted) {
      return;
    }
    setState(() {
      if (binary != null) {
        _headlessPathCtrl.text = binary;
        _headlessHint = '已自动找到可执行文件';
        _headlessWarning = false;
      } else {
        _headlessHint = '仍未找到 ${HeadlessNodeLauncher.executableName}，请手动指定路径';
        _headlessWarning = true;
      }
    });
  }

  /// 一键切换：停内置服务 → 拉起独立 slime_node → 确认端口就绪 → 退出界面。
  Future<void> _switchToHeadless() async {
    final launcher = _launcher;
    final service = _service;
    if (launcher == null || service == null) {
      return;
    }
    final path = _headlessPathCtrl.text.trim();
    if (path.isEmpty) {
      _showSnack('请先指定 slime_node 可执行文件路径');
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('切换为无头模式'),
        content: Text(
          '应用界面会退出，节点服务改由 slime_node 独立进程常驻，'
          '端口仍为 ${service.localNodePort.value}，数据目录与现在完全一致，'
          '已配置该节点的设备无需改动。\n\n'
          '如需开机自启，请把这条命令加入系统服务（systemd / launchd / 计划任务）。',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(false), child: const Text('取消')),
          FilledButton(onPressed: () => Navigator.of(ctx).pop(true), child: const Text('切换并退出')),
        ],
      ),
    );
    if (confirmed != true || !mounted) {
      return;
    }

    setState(() => _headlessBusy = true);
    final result = await launcher.switchToHeadless(binaryPath: path);
    if (!mounted) {
      return;
    }
    setState(() => _headlessBusy = false);

    if (!result.ok) {
      _showSnack(result.message);
      setState(() {
        _headlessHint = result.message;
        _headlessWarning = true;
      });
      return;
    }

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: const Text('已切换为无头模式'),
        content: Text('${result.message}\n\n点击下方按钮结束界面进程，节点会继续在后台运行。'),
        actions: [
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('退出界面'),
          ),
        ],
      ),
    );
    await SystemTrayService.prepareForExitIfRegistered();
    try {
      await windowManager.destroy();
    } catch (_) {
      // 窗口管理器未初始化（如无桌面环境）时直接退出进程即可
    }
    exit(0);
  }

  Future<void> _showNodeEditor({NodeEndpoint? initial}) async {
    // 表单 controller 交给弹窗自己的 State 管理：showDialog 返回时退场动画还在跑，
    // 这时在外面 dispose 会让仍在重建的 TextField 撞上「used after being disposed」。
    final result = await showDialog<_NodeEditorValue>(
      context: context,
      builder: (_) => _NodeEditorDialog(initial: initial),
    );
    if (result == null || _service == null) {
      return;
    }

    if (result.apiBaseUrl.isEmpty) {
      _showSnack('外网API 不能为空');
      return;
    }

    try {
      if (initial == null) {
        await _service!.addRemoteNode(
          name: result.name,
          apiBaseUrl: result.apiBaseUrl,
          lanApiBaseUrl: result.lanApiBaseUrl.isEmpty ? null : result.lanApiBaseUrl,
          authCode: result.authCode,
        );
      } else {
        await _service!.updateRemoteNode(
          initial.copyWith(
            name: result.name.isEmpty ? initial.name : result.name,
            apiBaseUrl: result.apiBaseUrl,
            lanApiBaseUrl: result.lanApiBaseUrl.isEmpty ? null : result.lanApiBaseUrl,
            authCode: result.authCode,
            clearLanApiBaseUrl: result.lanApiBaseUrl.isEmpty,
          ),
        );
      }
      await _service!.refreshNodeConnectivity();
      _showSnack('保存成功');
    } catch (e) {
      _showSnack('保存节点失败: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final service = _service;
    if (_loading && service == null) {
      return const ListSkeleton(compact: true);
    }
    if (_initError != null && service == null) {
      return RefreshableEmptyView(
        onRefresh: _init,
        child: AsyncErrorView(error: _initError!, onRetry: _init),
      );
    }
    if (service == null) {
      return RefreshableEmptyView(
        onRefresh: _init,
        child: AsyncErrorView(
          error: StateError('节点服务尚未就绪'),
          onRetry: _init,
        ),
      );
    }

    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    final content = SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: mobileContentPadding(context, EdgeInsets.all(m.kSpace16)),
      child: Obx(
        () => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SectionBadgeTitle('本机节点', icon: StrokeIcons.dns),
            SizedBox(height: m.kSpace12),
            Container(
              width: double.infinity,
              padding: EdgeInsets.all(m.kSpace16),
              decoration: AppCard.glassDecoration(
                context,
                borderRadius: m.radius12,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: m.kSpace32,
                        height: m.kSpace32,
                        decoration: BoxDecoration(
                          color: s.accentContainer,
                          borderRadius: m.radius8,
                        ),
                        child: DrawIcon(
                          StrokeIcons.computer,
                          size: m.iconSize16,
                          color: s.accent,
                        ),
                      ),
                      SizedBox(width: m.kSpace10),
                      Expanded(
                        child: Text(
                          '本机节点服务',
                          style: AppTextStyles.cardTitle(context),
                        ),
                      ),
                      AppSwitch(value: service.localNodeEnabled.value, onChanged: _saveLocalSettings),
                    ],
                  ),
                  SizedBox(height: m.kSpace12),
                  AppTextField(
                    controller: _localNameCtrl,
                    decoration: const InputDecoration(labelText: 'API节点名'),
                    onSubmitted: (_) => _saveLocalSettings(service.localNodeEnabled.value),
                  ),
                  SizedBox(height: m.kSpace8),
                  AppTextField(
                    controller: _localPortCtrl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: '节点端口'),
                    onSubmitted: (_) => _saveLocalSettings(service.localNodeEnabled.value),
                  ),
                  // 开启节点后展示本机授权码：其他设备添加节点时需要它
                  if (service.localNodeEnabled.value) ...[
                    SizedBox(height: m.kSpace12),
                    Row(
                      children: [
                        Text('本机授权码', style: AppTextStyles.cardTitle(context)),
                        SizedBox(width: m.kSpace8),
                        Expanded(
                          child: SelectableText(
                            service.localNodeAuthCode.value.isEmpty
                                ? '未设置'
                                : service.localNodeAuthCode.value,
                            style: AppTextStyles.mono(context, size: m.fontSize13).copyWith(
                              fontWeight: FontWeight.w600,
                              color: s.textPrimary,
                            ),
                          ),
                        ),
                        IconButton(
                          onPressed: _copyLocalAuthCode,
                          icon: DrawIcon(StrokeIcons.copy),
                          iconSize: m.iconSize16,
                          tooltip: '复制授权码到剪切板',
                          visualDensity: VisualDensity.compact,
                        ),
                        IconButton(
                          onPressed: _regenerateLocalAuthCode,
                          icon: DrawIcon(StrokeIcons.autorenew),
                          iconSize: m.iconSize16,
                          tooltip: '重置授权码（旧码立即失效）',
                          visualDensity: VisualDensity.compact,
                        ),
                      ],
                    ),
                    Text(
                      '其他设备添加本节点时填写它；请求头 X-SW-Auth 携带其 sha256 摘要',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                  ],
                  SizedBox(height: m.kSpace12),
                  Align(
                    alignment: Alignment.centerRight,
                    child: FilledButton(
                      onPressed: () => _saveLocalSettings(service.localNodeEnabled.value),
                      child: const Text('保存本机节点设置'),
                    ),
                  ),
                  SizedBox(height: m.kSpace12),
                  Text('本机API地址', style: AppTextStyles.cardTitle(context)),
                  SizedBox(height: m.kSpace6),
                  if (service.localNodeApiList.isEmpty)
                    Text(
                      '暂无可用地址',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    )
                  else
                    ...service.localNodeApiList.map(
                      (api) => Padding(
                        padding: EdgeInsets.only(bottom: m.kSpace4),
                        child: Row(
                          children: [
                            DrawIcon(StrokeIcons.link, size: m.iconSize12, color: s.accent),
                            SizedBox(width: m.kSpace6),
                            SelectableText(
                              api,
                              style: AppTextStyles.role(
                                context,
                                fontSize: m.fontSize12,
                                color: s.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  // 无头模式：NAS / 常驻机器上省掉 Flutter 运行时的内存占用
                  if (!Platform.isAndroid && !Platform.isIOS) ...[
                    SizedBox(height: m.kSpace16),
                    Divider(height: m.kSpace8),
                    SizedBox(height: m.kSpace8),
                    Row(
                      children: [
                        Text('无头模式', style: AppTextStyles.cardTitle(context)),
                        SizedBox(width: m.kSpace8),
                        Text(
                          '退出界面后由独立进程常驻',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.textTertiary,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: m.kSpace8),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(
                          child: AppTextField(
                            controller: _headlessPathCtrl,
                            decoration: const InputDecoration(
                              labelText: 'slime_node 可执行文件',
                              hintText: '/usr/local/bin/slime_node',
                            ),
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        IconButton(
                          onPressed: _headlessBusy ? null : _pickHeadlessBinary,
                          icon: DrawIcon(StrokeIcons.folderOpen),
                          iconSize: m.iconSize18,
                          tooltip: '选择可执行文件',
                        ),
                      ],
                    ),
                    if (_headlessHint != null)
                      Padding(
                        padding: EdgeInsets.only(top: m.kSpace6),
                        child: Text(
                          _headlessHint!,
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: _headlessWarning ? s.danger.color : s.textTertiary,
                          ),
                        ),
                      ),
                    SizedBox(height: m.kSpace8),
                    Row(
                      children: [
                        TextButton(
                          onPressed: _headlessBusy ? null : _detectHeadlessBinary,
                          child: const Text('自动查找'),
                        ),
                        const Spacer(),
                        FilledButton(
                          onPressed: _headlessBusy ? null : _switchToHeadless,
                          child: _headlessBusy
                              ? const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(strokeWidth: 2),
                                )
                              : const Text('切换为无头模式并退出'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
            SizedBox(height: m.kSpace24),
            Row(
              children: [
                SectionBadgeTitle('远程节点', icon: StrokeIcons.cloud),
                Spacer(),
                IconButton(
                  onPressed: service.refreshNodeConnectivity,
                  icon: DrawIcon(StrokeIcons.sync),
                  tooltip: '刷新连通状态',
                  iconSize: m.iconSize18,
                ),
                IconButton(
                  onPressed: () => _showNodeEditor(),
                  icon: DrawIcon(StrokeIcons.add),
                  tooltip: '添加节点',
                  iconSize: m.iconSize18,
                ),
              ],
            ),
            SizedBox(height: m.kSpace12),
            if (service.remoteNodes.isEmpty)
              Container(
                width: double.infinity,
                padding: EdgeInsets.symmetric(horizontal: m.kSpace24, vertical: m.kSpace32),
                decoration: BoxDecoration(
                  color: s.surfaceSunken,
                  borderRadius: m.radius12,
                  border: Border.all(
                    color: s.hairline,
                  ),
                ),
                child: Column(
                  children: [
                    Container(
                      width: m.kSpace40,
                      height: m.kSpace40,
                      decoration: BoxDecoration(
                        color: s.accentContainer,
                        borderRadius: m.radius10,
                      ),
                      child: DrawIcon(StrokeIcons.cloudOff, size: m.iconSize20, color: s.accent),
                    ),
                    SizedBox(height: m.kSpace12),
                    Text(
                      '暂无远程节点',
                      style: AppTextStyles.cardTitle(context),
                    ),
                    SizedBox(height: m.kSpace4),
                    Text(
                      '点击右上角 + 添加远程节点',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize12,
                        color: s.textTertiary,
                      ),
                    ),
                  ],
                ),
              )
            else
              ...service.remoteNodes.map((node) {
                final ok = service.nodeConnectivity[node.id];
                final statusRole = ok == null
                    ? s.neutral
                    : ok
                    ? s.success
                    : s.danger;
                final statusLabel = ok == null
                    ? '检测中'
                    : ok
                    ? '已连接'
                    : '不可达';
                return Container(
                  margin: EdgeInsets.only(bottom: m.kSpace8),
                  decoration: AppCard.glassDecoration(
                    context,
                    borderRadius: m.radius12,
                  ),
                  child: ClipRRect(
                    borderRadius: m.radius12,
                    child: Row(
                      children: [
                        Container(width: m.kSpace4, height: scaleH(72), color: statusRole.color),
                        Expanded(
                          child: ListTile(
                            title: Row(
                              children: [
                                Expanded(child: Text(node.name)),
                                Container(
                                  padding: EdgeInsets.symmetric(
                                    horizontal: m.kSpace8,
                                    vertical: m.kSpace2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: statusRole.container,
                                    borderRadius: m.radius999,
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(
                                        width: m.kSpace6,
                                        height: m.kSpace6,
                                        decoration: BoxDecoration(
                                          color: statusRole.color,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                      SizedBox(width: m.kSpace4),
                                      Text(
                                        statusLabel,
                                        style: AppTextStyles.role(
                                          context,
                                          fontSize: m.fontSize12,
                                          weight: FontWeight.w600,
                                          color: statusRole.onContainer,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            subtitle: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  node.apiBaseUrl,
                                  style: AppTextStyles.role(
                                    context,
                                    fontSize: m.fontSize12,
                                    color: s.textSecondary,
                                  ),
                                ),
                                if (node.lanApiBaseUrl != null && node.lanApiBaseUrl!.isNotEmpty)
                                  Text(
                                    '内网: ${node.lanApiBaseUrl}',
                                    style: AppTextStyles.role(
                                      context,
                                      fontSize: m.fontSize12,
                                      color: s.info.color,
                                    ),
                                  ),
                                // 连通失败时给出原因（授权码错误 / 不可达 / 已禁用）
                                if (ok == false)
                                  Text(
                                    service.nodeConnectivityError[node.id] ?? '',
                                    style: AppTextStyles.role(
                                      context,
                                      fontSize: m.fontSize12,
                                      color: s.danger.color,
                                    ),
                                  ),
                              ],
                            ),
                            // 内容行数会随错误提示变化，交由 ListTile 自适应高度
                            isThreeLine: false,
                            leading: AppSwitch(
                              value: node.enabled,
                              onChanged: (v) => service.setRemoteNodeEnabled(node.id, v),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: DrawIcon(StrokeIcons.edit),
                                  onPressed: () => _showNodeEditor(initial: node),
                                  iconSize: m.iconSize18,
                                ),
                                IconButton(
                                  icon: DrawIcon(StrokeIcons.deleteOutline),
                                  onPressed: () => service.removeRemoteNode(node.id),
                                  iconSize: m.iconSize18,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              }),
          ],
        ),
      ),
    );
    return AppPullRefresh(
      onRefresh: service.refreshNodeConnectivity,
      child: content,
    );
  }
}

/// 节点编辑弹窗回传的表单值（已去首尾空白）。
class _NodeEditorValue {
  const _NodeEditorValue({
    required this.name,
    required this.apiBaseUrl,
    required this.lanApiBaseUrl,
    required this.authCode,
  });

  final String name;
  final String apiBaseUrl;
  final String lanApiBaseUrl;
  final String authCode;
}

/// 添加/编辑远程节点弹窗：表单 controller 由本 State 持有并释放。
///
/// 外层 await 在 pop 当帧就返回，而退场动画期间 TextField 仍在重建，
/// 在外层 dispose 会触发「A TextEditingController was used after being disposed」。
class _NodeEditorDialog extends StatefulWidget {
  const _NodeEditorDialog({this.initial});

  final NodeEndpoint? initial;

  @override
  State<_NodeEditorDialog> createState() => _NodeEditorDialogState();
}

class _NodeEditorDialogState extends State<_NodeEditorDialog> {
  late final TextEditingController _nameCtrl;
  late final TextEditingController _apiCtrl;
  late final TextEditingController _lanApiCtrl;
  late final TextEditingController _authCodeCtrl;

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _nameCtrl = TextEditingController(text: initial?.name ?? '');
    _apiCtrl = TextEditingController(text: initial?.apiBaseUrl ?? 'http://127.0.0.1:17888');
    _lanApiCtrl = TextEditingController(text: initial?.lanApiBaseUrl ?? '');
    _authCodeCtrl = TextEditingController(text: initial?.authCode ?? '');
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _apiCtrl.dispose();
    _lanApiCtrl.dispose();
    _authCodeCtrl.dispose();
    super.dispose();
  }

  void _submit() {
    Navigator.of(context).pop(
      _NodeEditorValue(
        name: _nameCtrl.text.trim(),
        apiBaseUrl: _apiCtrl.text.trim(),
        lanApiBaseUrl: _lanApiCtrl.text.trim(),
        authCode: _authCodeCtrl.text.trim(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return AlertDialog(
      title: Text(widget.initial == null ? '添加节点' : '编辑节点'),
      content: SizedBox(
        width: scaleW(420),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppTextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '节点名'),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              controller: _apiCtrl,
              decoration: const InputDecoration(labelText: '外网API', hintText: 'http://公网IP:17888'),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              controller: _lanApiCtrl,
              decoration: const InputDecoration(
                labelText: '内网API（可选，优先使用）',
                hintText: 'http://192.168.x.x:17888',
              ),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              controller: _authCodeCtrl,
              obscureText: true,
              style: const TextStyle(fontFamily: 'monospace'),
              decoration: const InputDecoration(labelText: '授权码（节点侧提供）', hintText: '与对端「本机授权码」一致'),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        FilledButton(onPressed: _submit, child: const Text('保存')),
      ],
    );
  }
}
