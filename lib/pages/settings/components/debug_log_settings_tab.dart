import 'dart:io';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/debug_log/debug_log_queue.dart';
import 'package:slime_works/core/services/debug_log/debug_log_service.dart';
import 'package:slime_works/core/services/node/node_alert_policy.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:url_launcher/url_launcher.dart';

class DebugLogSettingsTab extends StatefulWidget {
  const DebugLogSettingsTab({super.key});

  @override
  State<DebugLogSettingsTab> createState() => _DebugLogSettingsTabState();
}

class _DebugLogSettingsTabState extends State<DebugLogSettingsTab> {
  late final DebugLogService _debugLog;
  late final NodeSettingsService _nodes;
  bool _loadingAccess = false;
  bool _sendingLogs = false;
  bool _preparingWebUrl = false;
  bool? _httpEnabled;
  String? _accessError;
  Worker? _nodeWorker;

  bool get _isMobile => Platform.isAndroid || Platform.isIOS;

  /// 节点日志网页访问配置只有本机节点服务运行或远程模式下才可读取。
  bool get _accessAvailable =>
      _nodes.isRemoteMode ||
      (_nodes.localNodeEnabled.value && _nodes.isLocalServerRunning);

  @override
  void initState() {
    super.initState();
    _debugLog = getIt<DebugLogService>();
    _nodes = getIt<NodeSettingsService>();
    if (!_isMobile) {
      _nodeWorker = ever<String>(_nodes.activeNodeId, (_) => _loadAccess());
      WidgetsBinding.instance.addPostFrameCallback((_) => _loadAccess());
    }
  }

  @override
  void dispose() {
    _nodeWorker?.dispose();
    super.dispose();
  }

  Future<void> _loadAccess() async {
    if (_loadingAccess || !mounted) return;
    if (!_accessAvailable) {
      setState(() {
        _httpEnabled = null;
        _accessError = null;
      });
      return;
    }
    setState(() {
      _loadingAccess = true;
      _accessError = null;
    });
    try {
      final nodeId = _nodes.activeNodeId.value;
      final data = await _debugLog.getSettings(nodeId: nodeId);
      if (!mounted || nodeId != _nodes.activeNodeId.value) return;
      setState(() => _httpEnabled = data['http_enabled'] == true);
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyError(e);
      setState(() => _accessError = message.isEmpty ? null : message);
    } finally {
      if (mounted) setState(() => _loadingAccess = false);
    }
  }

  Future<void> _setAccess(bool value) async {
    if (!_accessAvailable) return;
    setState(() {
      _loadingAccess = true;
      _accessError = null;
    });
    try {
      final nodeId = _nodes.activeNodeId.value;
      final data = await _debugLog.setAccess(nodeId: nodeId, enabled: value);
      if (!mounted || nodeId != _nodes.activeNodeId.value) return;
      setState(() => _httpEnabled = data['http_enabled'] == true);
    } catch (e) {
      if (!mounted) return;
      final message = _friendlyError(e);
      setState(() => _accessError = message.isEmpty ? null : message);
    } finally {
      if (mounted) setState(() => _loadingAccess = false);
    }
  }

  void _openDeviceLogs() {
    SentryLogRoute(
      deviceOnly: true,
      deviceId: _debugLog.deviceId,
    ).push(context);
  }

  Future<void> _sendNow() async {
    if (_sendingLogs) return;
    setState(() => _sendingLogs = true);
    final before = _debugLog.queue.sentEvents;
    try {
      final result = await _debugLog.queue.flush(force: true);
      if (!mounted) return;
      switch (result) {
        case DebugLogFlushResult.sent:
          final count = _debugLog.queue.sentEvents - before;
          AppFeedback.success(
            '已发送 $count 条日志到 ${_debugLog.targetName.value}',
          );
          break;
        case DebugLogFlushResult.empty:
          AppFeedback.info(
            '暂无待发送日志，操作后会自动生成新日志',
          );
          break;
        case DebugLogFlushResult.failed:
          final reason = _debugLog.queue.lastError;
          AppFeedback.error(
            reason.isEmpty ? '发送失败，日志仍保留在本机队列中' : '发送失败：$reason',
            duration: const Duration(seconds: 6),
          );
          break;
        case DebugLogFlushResult.skipped:
          AppFeedback.info(
            '日志正在发送，请稍候',
          );
          break;
      }
    } finally {
      if (mounted) setState(() => _sendingLogs = false);
    }
  }

  String _friendlyError(Object error) {
    final text = error.toString();
    String message;
    if (text.contains('401') || text.contains('Unauthorized')) {
      message = '授权失败，请检查当前节点授权码';
    } else if (text.contains('Socket') || text.contains('timeout')) {
      message = '无法连接当前节点';
    } else if (text.contains('没有可用的节点') || text.contains('未选择远程节点')) {
      message = '当前没有可用的节点';
    } else {
      message = text.replaceFirst('Exception: ', '');
    }
    // 本机模式不向设置页展示节点连接/授权类错误。
    return NodeAlertPolicy.filterStatusMessage(_nodes, message);
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Scaffold(
      // 保留外层 Shell 的全局导航 inset，供下方滚动 padding 使用。
      extendBody: true,
      body: SingleChildScrollView(
        padding: mobileContentPadding(
          context,
          EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace24),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sectionTitle(context, '客户端调试日志', StrokeIcons.terminal),
            SizedBox(height: m.kSpace12),
            _card(
              context,
              child: Obx(
                () => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _iconBox(context, StrokeIcons.bugReport),
                        SizedBox(width: m.kSpace10),
                        Expanded(
                          child: Text(
                            '调试日志模式',
                            style: AppTextStyles.cardTitle(context),
                          ),
                        ),
                        AppSwitch(
                          value: _debugLog.settings.enabled,
                          onChanged: _debugLog.setEnabled,
                        ),
                      ],
                    ),
                    SizedBox(height: m.kSpace4),
                    Text(
                      '记录页面导航、点击、输入、节点请求耗时和异常，并批量发送到当前节点。'
                      '密码、授权码、Token 等敏感值会打码，普通搜索词和表单内容会保留。',
                      style: _hintStyle(context),
                    ),
                    SizedBox(height: m.kSpace12),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: AnimatedButton(
                        onTap: _openDeviceLogs,
                        icon: StrokeIcons.receipt,
                        iconSize: m.iconSize18,
                        label: '查看本设备日志',
                      ),
                    ),
                    SizedBox(height: m.kSpace8),
                    _infoRow(context, '上报目标', _debugLog.targetName.value),
                    _infoRow(context, '设备 ID', _debugLog.deviceId),
                    _infoRow(
                      context,
                      '运行状态',
                      _debugLog.lastStatus.value,
                      trailing: _debugLog.settings.enabled
                          ? TextButton.icon(
                              onPressed: _sendingLogs ? null : _sendNow,
                              icon: _sendingLogs
                                  ? SizedBox(
                                      width: m.iconSize16,
                                      height: m.iconSize16,
                                      child: CircularProgressIndicator(
                                        strokeWidth: m.strokeRegular,
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                              label: Text(_sendingLogs ? '发送中…' : '立即发送'),
                            )
                          : null,
                    ),
                    if (_debugLog.queue.droppedEvents > 0)
                      Padding(
                        padding: EdgeInsets.only(top: m.kSpace4),
                        child: Text(
                          '队列已满，已丢弃 ${_debugLog.queue.droppedEvents} 条最旧事件',
                          style: _hintStyle(
                            context,
                          ).copyWith(color: s.warning.color),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            if (!_isMobile) ...[
              SizedBox(height: m.kSpace20),
              _sectionTitle(context, '节点日志访问', StrokeIcons.dns),
              SizedBox(height: m.kSpace12),
              _card(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _iconBox(context, StrokeIcons.lock),
                        SizedBox(width: m.kSpace10),
                        Expanded(
                          child: Text(
                            '允许通过节点端口查看日志',
                            style: AppTextStyles.cardTitle(context),
                          ),
                        ),
                        if (_loadingAccess)
                          SizedBox(
                            width: m.kSpace16,
                            height: m.kSpace16,
                            child: CircularProgressIndicator(
                              strokeWidth: m.strokeRegular,
                            ),
                          )
                        else
                          AppSwitch(
                            value: _httpEnabled ?? false,
                            onChanged: _accessAvailable ? _setAccess : null,
                          ),
                      ],
                    ),
                    SizedBox(height: m.kSpace4),
                    Text(
                      '默认关闭。开启后，普通网页地址仍需节点授权码；复制或打开地址时会生成 30 分钟有效的临时只读 token，节点重启后失效。客户端日志上报不受此开关影响。',
                      style: _hintStyle(context),
                    ),
                    if (!_accessAvailable) ...[
                      SizedBox(height: m.kSpace8),
                      Text(
                        '本机节点服务未运行，启用本机节点后可配置网页访问。',
                        style: _hintStyle(context),
                      ),
                    ],
                    if (_accessError != null) ...[
                      SizedBox(height: m.kSpace8),
                      Text(
                        _accessError!,
                        style: _hintStyle(
                          context,
                        ).copyWith(color: s.danger.color),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: _loadAccess,
                          child: const Text('重试'),
                        ),
                      ),
                    ],
                    SizedBox(height: m.kSpace8),
                    Wrap(
                      spacing: m.kSpace8,
                      runSpacing: m.kSpace4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        ConstrainedBox(
                          // 日志 URL 是一整行不可断文本；420 是内容区里的阅读宽度，
                          // 不是页面级容器档位，保留局部约束（PRD §5.1-8 的例外登记）
                          constraints: const BoxConstraints(maxWidth: 420),
                          child: SelectableText(
                            _debugLog.webLogBaseUrl(
                              nodeId: _nodes.activeNodeId.value,
                            ),
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize12,
                              color: s.textSecondary,
                            ),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _preparingWebUrl ? null : _copyWebUrl,
                          icon: _preparingWebUrl
                              ? SizedBox(
                                  width: m.iconSize16,
                                  height: m.iconSize16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: m.strokeRegular,
                                  ),
                                )
                              : DrawIcon(
                                  StrokeIcons.copy,
                                  size: m.iconSize16,
                                  color: s.textSecondary,
                                ),
                          label: Text(_preparingWebUrl ? '生成链接中' : '复制临时地址'),
                        ),
                        TextButton.icon(
                          onPressed: _preparingWebUrl ? null : _openWebPanel,
                          icon: DrawIcon(
                            StrokeIcons.openInNew,
                            size: m.iconSize16,
                            color: s.accent,
                          ),
                          label: const Text('打开网页'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String title, StrokeIcon icon) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      children: [
        Container(
          width: m.kSpace24,
          height: m.kSpace24,
          decoration: BoxDecoration(
            color: s.accentContainer,
            borderRadius: m.radius6,
          ),
          child: DrawIcon(icon, size: m.iconSize12, color: s.accent),
        ),
        SizedBox(width: m.kSpace8),
        Text(title, style: AppTextStyles.sectionTitle(context)),
      ],
    );
  }

  Widget _iconBox(BuildContext context, StrokeIcon icon) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      width: m.kSpace32,
      height: m.kSpace32,
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: m.radius8,
      ),
      child: DrawIcon(icon, size: m.iconSize16, color: s.accent),
    );
  }

  Widget _card(BuildContext context, {required Widget child}) {
    final m = AppTheme.metrics;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(m.kSpace16),
      decoration: AppCard.glassDecoration(context, borderRadius: m.radius12),
      child: child,
    );
  }

  TextStyle _hintStyle(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textTertiary,
      height: 1.6,
    );
  }

  Widget _infoRow(
    BuildContext context,
    String label,
    String value, {
    Widget? trailing,
  }) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.only(top: m.kSpace6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: m.kSpace64,
            child: Text(label, style: _hintStyle(context)),
          ),
          Expanded(
            child: SelectableText(
              value.isEmpty ? '-' : value,
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textSecondary,
              ),
            ),
          ),
          ?trailing,
        ],
      ),
    );
  }

  Future<String?> _temporaryWebUrl() async {
    if (_preparingWebUrl) return null;
    setState(() => _preparingWebUrl = true);
    try {
      final uri = await _debugLog.createWebLogUri(
        nodeId: _nodes.activeNodeId.value,
      );
      return uri.toString();
    } catch (e) {
      if (!mounted) return null;
      final message = _friendlyError(e);
      if (message.isEmpty) {
        AppFeedback.info('本机节点服务未运行，暂时无法生成节点网页地址');
      } else {
        AppFeedback.error('生成临时链接失败：$message');
      }
      return null;
    } finally {
      if (mounted) setState(() => _preparingWebUrl = false);
    }
  }

  Future<void> _copyWebUrl() async {
    final url = await _temporaryWebUrl();
    if (url == null) return;
    await Clipboard.setData(ClipboardData(text: url));
    if (!mounted) return;
    AppFeedback.success(
      '临时只读地址已复制，30 分钟内有效；打开后会自动清除地址栏中的 token',
    );
  }

  Future<void> _openWebPanel() async {
    final url = await _temporaryWebUrl();
    if (url == null) return;
    final uri = Uri.tryParse(url);
    if (uri == null || !uri.hasScheme) return;
    await launchUrl(uri, mode: LaunchMode.externalApplication);
  }
}
