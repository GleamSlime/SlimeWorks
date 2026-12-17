import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:slime_works/components/common/error_banner.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/node/node_switcher_button.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/mijia/mijia_shared.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

/// 米家设备列表页
///
/// 版式沿用电力统计的「柔彩底 + 玻璃卡」。设备顺序就是米家 App 里的顺序
/// （position 来自云端家庭列表），不做二次排序。
/// 未登录时整页收成一张登录卡；口令只进系统安全存储或节点内存。
class MijiaScreen extends StatefulWidget {
  const MijiaScreen({super.key});

  @override
  State<MijiaScreen> createState() => _MijiaScreenState();
}

class _MijiaScreenState extends State<MijiaScreen>
    with SingleTickerProviderStateMixin {
  late MijiaViewModel _viewModel;
  late AnimationController _entranceController;
  late Animation<double> _entranceAnimation;
  NodeSettingsService? _nodeService;

  final TextEditingController _usernameController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _submitting = false;

  /// 登录方式：false=账密，true=扫码
  bool _qrMode = false;

  /// 扫码状态轮询定时器（2 秒一次，终态即停）
  Timer? _qrTimer;
  bool? _pageVisible;

  StreamSubscription? _nodeListSub;
  StreamSubscription? _nodeConnectivitySub;
  StreamSubscription? _currentNodeSub;

  @override
  void initState() {
    super.initState();
    _viewModel = MijiaViewModel.acquireForPage();
    _nodeService = GetIt.instance.get<NodeSettingsService>();

    _entranceController = AnimationController(
      vsync: this,
      duration: AppMotion.entrance,
    );
    _entranceAnimation = CurvedAnimation(
      parent: _entranceController,
      curve: AppMotion.decelerate,
    );

    _nodeListSub = _nodeService!.remoteNodes.listen((_) {
      if (mounted) setState(() {});
    });
    _nodeConnectivitySub = _nodeService!.nodeConnectivity.listen((_) {
      if (mounted) setState(() {});
    });
    _currentNodeSub = _viewModel.currentNodeId.listen((_) {
      if (mounted) setState(() {});
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _viewModel.refreshAll();
      _entranceController.forward();
      _usernameController.text = _viewModel.username.value;
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = TickerMode.valuesOf(context).enabled;
    if (_pageVisible == visible) return;
    _pageVisible = visible;
    _viewModel.pageVisibilityChanged(visible);
  }

  @override
  void dispose() {
    if (_pageVisible == true) {
      _pageVisible = false;
      _viewModel.pageVisibilityChanged(false);
    }
    _nodeListSub?.cancel();
    _nodeConnectivitySub?.cancel();
    _currentNodeSub?.cancel();
    _qrTimer?.cancel();
    // 离开页面时在途扫码作废，避免 Rust 后台任务白轮询
    final qrInFlight = _qrMode &&
        (_viewModel.qrStatus.value == 'pending' || _viewModel.qrStatus.value == 'scanned');
    if (qrInFlight) {
      unawaited(_viewModel.qrCancel());
    }
    _entranceController.dispose();
    _usernameController.dispose();
    _passwordController.dispose();
    _viewModel.releaseFromPage();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final isNarrow =
        PlatformUtil.isMobile || MediaQuery.of(context).size.width < 720;

    return ScreenChrome(
      data: ScreenChromeData(title: '米家', mobileBodyHandlesInsets: true, actions: [
          _buildNodeSwitcher(context),
          SizedBox(width: m.kSpace8),
          _buildFetchButton(context),
          SizedBox(width: m.kSpace8),
        ],
      ),
      // 氛围底由外壳统一铺，页面不再自铺（同电力统计）
      child: Builder(builder: (bodyContext) => FadeTransition(
        opacity: _entranceAnimation,
        child: Obx(() {
          if (!_viewModel.isLoaded.value) {
            return const Center(child: CircularProgressIndicator());
          }
          return SingleChildScrollView(
            padding: mobileContentPadding(bodyContext, EdgeInsets.all(m.kSpace16)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                ErrorBanner(
                  message: _viewModel.errorMessage.value,
                  onRetry: () => _viewModel.refreshAll(),
                ),
                if (_viewModel.needsRelogin)
                  PsStagger(index: 0, child: _buildLoginCard(context, m))
                else ...[
                  PsStagger(index: 0, child: _buildStatusStrip(m, isNarrow)),
                  SizedBox(height: m.kSpace12),
                  PsStagger(index: 1, child: _buildDeviceList(m)),
                  SizedBox(height: m.kSpace12),
                  PsStagger(index: 2, child: _buildConfigCard(context, m, isNarrow)),
                  SizedBox(height: m.kSpace12),
                  PsStagger(index: 3, child: _buildLogCard(context, m)),
                ],
                SizedBox(height: m.kSpace8),
              ],
            ),
          );
        }),
      ),
      ),
    );
  }

  // ── 顶栏动作 ─────────────────────────────────────────────────────────────

  Widget _buildNodeSwitcher(BuildContext context) {
    if (_nodeService == null) return const SizedBox.shrink();
    // 全局远程节点模式下本页节点由侧栏统一控制
    return Obx(() {
      if (_nodeService!.isRemoteMode) return const SizedBox.shrink();
      return NodeSwitcherButton(
        nodeService: _nodeService!,
        currentNodeId: _viewModel.displayNodeId,
        availabilityChecker: _viewModel.checkNodeMijiaAvailable,
        onNodeSelected: (nodeId) => _viewModel.switchNode(nodeId),
      );
    });
  }

  Widget _buildFetchButton(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Obx(
      () => Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: m.radius20,
          onTap: _viewModel.needsRelogin || _viewModel.isFetching.value
              ? null
              : () => _viewModel.fetchOnce(),
          child: Container(
            height: m.kSpace32,
            padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
            decoration: BoxDecoration(
              color: s.warning.color.withAlpha(30),
              borderRadius: m.radius20,
              border: Border.all(
                color: s.warning.color.withAlpha(80),
                width: AppTheme.metrics.strokeHairline,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _viewModel.isFetching.value
                    ? SizedBox(
                        width: m.iconSize14,
                        height: m.iconSize14,
                        child: CircularProgressIndicator(
                          strokeWidth: AppTheme.metrics.strokeRegular,
                        ),
                      )
                    : DrawIcon(StrokeIcons.bolt, size: m.iconSize14, color: s.warning.color),
                SizedBox(width: m.kSpace6),
                Text(
                  '抓取',
                  style: TextStyle(
                    fontSize: m.fontSize12,
                    fontWeight: FontWeight.w600,
                    color: s.warning.onContainer,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ── 登录卡 ───────────────────────────────────────────────────────────────

  Widget _buildLoginCard(BuildContext context, ThemeMetrics m) {
    final s = AppSemantic.of(context);
    final p = PowerStatsPalette.of(context);
    return PsGlassCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              DrawIcon(StrokeIcons.home, size: m.iconSize16, color: p.accentDeep),
              SizedBox(width: m.kSpace8),
              Text(
                _viewModel.hasSessionExpired ? '重新登录小米云' : '登录小米云',
                style: TextStyle(
                  fontSize: m.fontSize15,
                  fontWeight: FontWeight.w600,
                  color: p.ink,
                ),
              ),
              const Spacer(),
              _buildLoginModeToggle(m, p),
            ],
          ),
          SizedBox(height: m.kSpace12),
          if (_qrMode)
            _buildQrPanel(m, p, s)
          else ...[
            Text(
              '用手机账号登录后可定时采集插座电量；口令仅用于登录，不写入日志。',
              style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
            ),
            SizedBox(height: m.kSpace12),
            AppTextField(
              controller: _usernameController,
              decoration: InputDecoration(
                labelText: '小米账号',
                hintText: '手机号 / 邮箱 / User ID',
                isDense: true,
                prefixIcon: DrawIcon(StrokeIcons.devices, size: m.iconSize16),
              ),
              style: TextStyle(fontSize: m.fontSize13),
            ),
            SizedBox(height: m.kSpace10),
            AppTextField(
              controller: _passwordController,
              obscureText: _obscurePassword,
              decoration: InputDecoration(
                labelText: '密码',
                isDense: true,
                prefixIcon: DrawIcon(StrokeIcons.timer, size: m.iconSize16),
                suffixIcon: IconButton(
                  icon: Icon(
                    _obscurePassword ? Icons.visibility_off : Icons.visibility,
                    size: m.iconSize16,
                  ),
                  onPressed: () => setState(() => _obscurePassword = !_obscurePassword),
                ),
              ),
              style: TextStyle(fontSize: m.fontSize13),
            ),
            SizedBox(height: m.kSpace12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    onPressed: _submitting ? null : () => _doLogin(),
                    icon: _submitting
                        ? SizedBox(
                            width: m.iconSize14,
                            height: m.iconSize14,
                            child: CircularProgressIndicator(
                              strokeWidth: AppTheme.metrics.strokeRegular,
                            ),
                          )
                        : DrawIcon(StrokeIcons.electricBolt, size: m.iconSize14),
                    label: Text(_submitting ? '登录中…' : '登录'),
                  ),
                ),
                if (_viewModel.isLocal && _viewModel.username.value.isNotEmpty && !_viewModel.loggedIn.value) ...[
                  SizedBox(width: m.kSpace8),
                  OutlinedButton(
                    onPressed: _submitting ? null : () => _viewModel.reloginWithSavedPassword(),
                    child: const Text('用已存口令重登'),
                  ),
                ],
              ],
            ),
            // 会话过期是常态（小米侧会踢），给一句人话解释而不是静默空列表
            if (_viewModel.hasSessionExpired)
              Padding(
                padding: EdgeInsets.only(top: m.kSpace8),
                child: Text(
                  '小米登录状态已过期，请重新登录后再采集。',
                  style: TextStyle(fontSize: m.fontSize11, color: s.danger.color),
                ),
              ),
          ],
        ],
      ),
    );
  }

  /// 密码 / 扫码两种登录方式的切换胶囊
  Widget _buildLoginModeToggle(ThemeMetrics m, PowerStatsPalette p) {
    Widget chip(String label, bool active, VoidCallback onTap) {
      return InkWell(
        borderRadius: m.radius20,
        onTap: onTap,
        child: Container(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace10, vertical: m.kSpace4),
          decoration: BoxDecoration(
            color: active ? p.accentDeep.withAlpha(30) : Colors.transparent,
            borderRadius: m.radius20,
            border: Border.all(
              color: active ? p.accentDeep.withAlpha(90) : p.ink.withAlpha(40),
              width: AppTheme.metrics.strokeHairline,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: m.fontSize12,
              fontWeight: FontWeight.w600,
              color: active ? p.accentDeep : p.ink.withAlpha(140),
            ),
          ),
        ),
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        chip('密码', !_qrMode, () => _switchLoginMode(false)),
        SizedBox(width: m.kSpace6),
        chip('扫码', _qrMode, () => _switchLoginMode(true)),
      ],
    );
  }

  /// 扫码面板：二维码本地渲染（qr_flutter），状态由服务层 2 秒轮询驱动
  Widget _buildQrPanel(ThemeMetrics m, PowerStatsPalette p, AppSemantic s) {
    return Obx(() {
      final status = _viewModel.qrStatus.value;
      final url = _viewModel.qrLoginUrl.value;
      final message = _viewModel.qrMessage.value;
      final qrSize = scaleW(200);
      final failed = status == 'expired' || status == 'error';
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '用米家 App 扫一扫授权登录，全程不用输出口令；二维码约 5 分钟内有效。',
            style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
          ),
          SizedBox(height: m.kSpace12),
          Center(
            child: Container(
              width: qrSize,
              height: qrSize,
              padding: EdgeInsets.all(m.kSpace10),
              decoration: BoxDecoration(
                // 二维码必须深底浅码对比不足才扫得出，白底是功能要求不是装饰
                color: Colors.white,
                borderRadius: m.radius12,
                border: Border.all(
                  color: p.accentDeep.withAlpha(50),
                  width: AppTheme.metrics.strokeHairline,
                ),
              ),
              child: status == 'success'
                  ? Center(
                      child: DrawIcon(
                        StrokeIcons.checkCircle,
                        size: m.iconSize32,
                        color: p.accentDeep,
                      ),
                    )
                  : url.isEmpty
                      ? Center(child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular))
                      : Center(
                          child: QrImageView(
                            data: url,
                            version: QrVersions.auto,
                            size: qrSize - m.kSpace10 * 2,
                            backgroundColor: Colors.white,
                            errorStateBuilder: (ctx, err) => Center(
                              child: Text(
                                '二维码渲染失败',
                                style: TextStyle(fontSize: m.fontSize12, color: s.danger.color),
                              ),
                            ),
                          ),
                        ),
            ),
          ),
          SizedBox(height: m.kSpace10),
          Center(
            child: Text(
              _qrStatusText(status, message),
              style: TextStyle(
                fontSize: m.fontSize12,
                color: failed ? s.danger.color : p.ink.withAlpha(150),
              ),
            ),
          ),
          if (failed)
            Padding(
              padding: EdgeInsets.only(top: m.kSpace8),
              child: Center(
                child: OutlinedButton.icon(
                  onPressed: _startQrLogin,
                  icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize14),
                  label: const Text('重新获取二维码'),
                ),
              ),
            ),
        ],
      );
    });
  }

  String _qrStatusText(String status, String message) {
    if (message.isNotEmpty) return message;
    return switch (status) {
      'pending' => '等待扫码…',
      'scanned' => '已扫码，请在手机上确认',
      'success' => '登录成功',
      'expired' => '二维码已超时，请重新发起扫码',
      'error' => '扫码登录失败',
      _ => '正在获取二维码…',
    };
  }

  void _switchLoginMode(bool qr) {
    if (qr == _qrMode) return;
    _qrTimer?.cancel();
    _qrTimer = null;
    setState(() => _qrMode = qr);
    if (qr) {
      _startQrLogin();
    } else {
      // 切回密码登录要把在途扫码停掉，别让后台任务继续挂轮询
      _viewModel.qrCancel();
    }
  }

  Future<void> _startQrLogin() async {
    _qrTimer?.cancel();
    await _viewModel.qrStart();
    if (!mounted) return;
    _qrTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      await _viewModel.qrPollStatus();
      if (!mounted) return;
      final status = _viewModel.qrStatus.value;
      if (status == 'success' || status == 'expired' || status == 'error') {
        _qrTimer?.cancel();
        _qrTimer = null;
      }
      setState(() {});
    });
  }

  Future<void> _doLogin() async {
    final user = _usernameController.text.trim();
    final pass = _passwordController.text;
    if (user.isEmpty || pass.isEmpty) {
      setState(() => _viewModel.errorMessage.value = '请输入账号和密码');
      return;
    }
    setState(() => _submitting = true);
    try {
      await _viewModel.login(user, pass);
      _passwordController.clear();
    } catch (_) {
      // 失败原因已进 errorMessage，由 ErrorBanner 呈现
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  // ── 状态条 ───────────────────────────────────────────────────────────────

  Widget _buildStatusStrip(ThemeMetrics m, bool isNarrow) {
    final viz = AppVizSet.of(context);
    final p = PowerStatsPalette.of(context);
    return Obx(() {
      final desc = _viewModel.enabled.value
          ? '定时采集 · 每${_viewModel.intervalSecs.value}秒抓一轮'
          : '采集开关未开，可手动抓取';
      var latestSampleAt = 0;
      for (final card in _viewModel.cards) {
        final timestamp = card.latest?.timestamp ?? 0;
        if (timestamp > latestSampleAt) latestSampleAt = timestamp;
      }
      // 只认真正落库的设备样本；失败的抓取时间不能冒充采样时间。
      final lastSample = latestSampleAt > 0
          ? mjSampleTime(
              DateTime.fromMillisecondsSinceEpoch(latestSampleAt * 1000),
            )
          : '暂无';
      final items = <Widget>[
        _miniStat(m, StrokeIcons.devices, '设备', _viewModel.deviceCount.toDouble(), '台', viz.sky.base),
        _miniStat(m, StrokeIcons.bolt, '可采电量', _viewModel.supportedCount.toDouble(), '台', viz.amber.base),
        _miniStat(
          m,
          StrokeIcons.timer,
          '最近采样',
          0,
          lastSample,
          viz.mint.base,
          textValue: true,
        ),
      ];
      return PsGlassCard(
        padding: EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace12),
        child: isNarrow
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    desc,
                    style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
                  ),
                  SizedBox(height: m.kSpace10),
                  Wrap(spacing: m.kSpace14, runSpacing: m.kSpace8, children: items),
                ],
              )
            : Row(
                children: [
                  Expanded(
                    child: Text(
                      desc,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
                    ),
                  ),
                  SizedBox(width: m.kSpace14),
                  ...items,
                ],
              ),
      );
    });
  }

  Widget _miniStat(
    ThemeMetrics m,
    StrokeIcon icon,
    String label,
    double value,
    String unitOrText,
    Color color, {
    bool textValue = false,
  }) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        DrawIcon(icon, size: m.iconSize12, color: color),
        SizedBox(width: m.kSpace6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PsSectionLabel(label, color: color.withAlpha(200)),
            SizedBox(height: m.kSpace2),
            Text(
              textValue ? unitOrText : '${value.toStringAsFixed(0)} $unitOrText',
              style: TextStyle(
                fontSize: m.fontSize16,
                fontWeight: FontWeight.w700,
                color: color,
                height: 1.1,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }

  // ── 设备列表 ─────────────────────────────────────────────────────────────

  Widget _buildDeviceList(ThemeMetrics m) {
    return Obx(() {
      final cards = _viewModel.cards;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.only(left: m.kSpace4, bottom: m.kSpace8),
            child: PsSectionLabel('设备（按米家排序）', color: PowerStatsPalette.of(context).ink.withAlpha(180)),
          ),
          if (cards.isEmpty)
            PsGlassCard(
              child: Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: m.kSpace24),
                  child: Text(
                    '还没有拉到设备，可点右上角「抓取」旁刷新或下拉重试',
                    style: TextStyle(
                      fontSize: m.fontSize12,
                      color: PowerStatsPalette.of(context).ink.withAlpha(110),
                    ),
                  ),
                ),
              ),
            )
          else
            for (final card in cards) ...[
              MijiaDeviceTile(
                key: ValueKey(card.did),
                card: card,
                viewModel: _viewModel,
                onTap: () => MijiaDeviceRoute(did: card.did).push<void>(context),
              ),
              SizedBox(height: m.kSpace10),
            ],
        ],
      );
    });
  }

  // ── 采集配置 ─────────────────────────────────────────────────────────────

  Widget _buildConfigCard(BuildContext context, ThemeMetrics m, bool isNarrow) {
    final s = AppSemantic.of(context);
    final p = PowerStatsPalette.of(context);
    return Obx(() {
      final enabled = _viewModel.enabled.value;
      return PsGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  width: m.kSpace24,
                  height: m.kSpace24,
                  decoration: BoxDecoration(
                    color: enabled ? s.warning.color.withAlpha(30) : p.ink.withAlpha(10),
                    borderRadius: m.radius6,
                  ),
                  child: DrawIcon(
                    StrokeIcons.electricBolt,
                    size: m.iconSize12,
                    color: enabled ? s.warning.color : p.ink.withAlpha(80),
                  ),
                ),
                SizedBox(width: m.kSpace8),
                Text(
                  '采集配置',
                  style: TextStyle(
                    fontSize: m.fontSize15,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                const Spacer(),
                AppSwitch(
                  value: enabled,
                  onChanged: (v) => _viewModel.toggleEnabled(v),
                ),
              ],
            ),
            SizedBox(height: m.kSpace6),
            Text(
              '间隔越短曲线越细，也更费云侧配额；一般 5 分钟够用。',
              style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(120)),
            ),
            ...[
              SizedBox(height: m.kSpace8),
              Row(
                children: [
                  Text(
                    '轮询间隔',
                    style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(150)),
                  ),
                  SizedBox(width: m.kSpace12),
                  Expanded(
                    child: Slider(
                      value: _viewModel.intervalSecs.value.toDouble().clamp(60, 1800),
                      min: 60,
                      max: 1800,
                      divisions: 29,
                      label: '${_viewModel.intervalSecs.value}s',
                      onChanged: (v) => _viewModel.intervalSecs.value = v.round(),
                      onChangeEnd: (v) => _viewModel.saveIntervalSecs(v.round()),
                    ),
                  ),
                  SizedBox(
                    width: m.kSpace48,
                    child: Text(
                      '${_viewModel.intervalSecs.value}s',
                      style: TextStyle(
                        fontSize: m.fontSize12,
                        fontWeight: FontWeight.w600,
                        color: p.accent,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                      textAlign: TextAlign.right,
                    ),
                  ),
                ],
              ),
            ],
            SizedBox(height: m.kSpace8),
            LayoutBuilder(
              builder: (context, constraints) {
                // 三个带图标的按钮在 390pt 窄屏硬挤一行会截断文字；
                // 宽屏仍三等分，窄屏按内容换成两行。
                final expanded = constraints.maxWidth >= scaleW(520);
                final buttons = <Widget>[
                  OutlinedButton.icon(
                    onPressed: () => _viewModel.isPolling.value
                        ? _viewModel.stopPolling()
                        : _viewModel.startPolling(),
                    icon: DrawIcon(
                      _viewModel.isPolling.value
                          ? StrokeIcons.stopCircle
                          : StrokeIcons.playCircleOutline,
                      size: m.iconSize14,
                    ),
                    label: Text(_viewModel.isPolling.value ? '停止轮询' : '启动轮询'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      try {
                        await _viewModel.refreshDevices();
                      } catch (_) {
                        // 失败原因已写入 errorMessage，由顶部 ErrorBanner 展示。
                      }
                    },
                    icon: DrawIcon(StrokeIcons.history, size: m.iconSize14),
                    label: const Text('重拉设备'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => confirmAndLogout(context, _viewModel),
                    icon: DrawIcon(StrokeIcons.deleteOutline, size: m.iconSize14),
                    label: const Text('退出登录'),
                  ),
                ];
                if (expanded) {
                  return Row(
                    children: [
                      for (var i = 0; i < buttons.length; i++) ...[
                        if (i > 0) SizedBox(width: m.kSpace8),
                        Expanded(child: buttons[i]),
                      ],
                    ],
                  );
                }
                return Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: [
                    for (final button in buttons)
                      SizedBox(
                        width: (constraints.maxWidth - m.kSpace8) / 2,
                        child: button,
                      ),
                  ],
                );
              },
            ),
          ],
        ),
      );
    });
  }

  // ── 日志 ─────────────────────────────────────────────────────────────────

  Widget _buildLogCard(BuildContext context, ThemeMetrics m) {
    final s = AppSemantic.of(context);
    final p = PowerStatsPalette.of(context);
    return Obx(() {
      final logs = _viewModel.logs;
      return PsGlassCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                DrawIcon(StrokeIcons.history, size: m.iconSize14, color: p.accentDeep),
                SizedBox(width: m.kSpace8),
                Text(
                  '抓取日志',
                  style: TextStyle(
                    fontSize: m.fontSize15,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: logs.isEmpty ? null : () => _viewModel.clearLogs(),
                  child: const Text('清空'),
                ),
              ],
            ),
            if (logs.isEmpty)
              Center(
                child: Padding(
                  padding: EdgeInsets.symmetric(vertical: m.kSpace24),
                  child: Text(
                    '暂无日志',
                    style: TextStyle(fontSize: m.fontSize12, color: p.ink.withAlpha(100)),
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(context).size.height * 0.30,
                ),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: logs.length,
                  separatorBuilder: (context, index) =>
                      Divider(height: 1, color: p.ink.withAlpha(20)),
                  itemBuilder: (context, i) {
                    final log = logs[i];
                    final success = log['success'] as bool? ?? false;
                    final ts = (log['timestamp'] as String? ?? '').split(' ').lastOrNull ?? '';
                    final msg = log['message'] as String? ?? '';
                    final isLatest = i == logs.length - 1;
                    return Padding(
                      padding: EdgeInsets.symmetric(vertical: m.kSpace6),
                      child: Row(
                        children: [
                          Container(
                            width: m.kSpace6,
                            height: m.kSpace6,
                            decoration: BoxDecoration(
                              color: success ? s.success.color : s.danger.color,
                              shape: BoxShape.circle,
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          SizedBox(
                            width: m.kSpace80,
                            child: Text(
                              ts,
                              style: TextStyle(
                                fontSize: m.fontSize11,
                                color: p.ink.withAlpha(isLatest ? 190 : 110),
                                fontFeatures: const [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: Text(
                              msg,
                              style: TextStyle(
                                fontSize: m.fontSize12,
                                color: success
                                    ? p.ink.withAlpha(isLatest ? 230 : 170)
                                    : s.danger.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      );
    });
  }
}
