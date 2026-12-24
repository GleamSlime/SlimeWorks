import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/pages/manga/components/manga_login_dialog.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/settings/components/manga_settings_layout.dart';
import 'package:slime_works/pages/settings/components/manga_settings_skeleton.dart';

/// Manga 设置 Tab
///
/// 包含：
/// - 账号状态 / 登录 / 登出
/// - API 分流选择（直连 / 分流2 / 分流3 / US反代1 / US反代2 / 自定义IP）
/// - 代理设置（无代理 / HTTP / SOCKS5）
/// - 图片服务器选择
class MangaSettingsTab extends StatefulWidget {
  const MangaSettingsTab({super.key});

  @override
  State<MangaSettingsTab> createState() => _MangaSettingsTabState();
}

class _MangaSettingsTabState extends State<MangaSettingsTab> {
  late final MangaService _service = getIt<MangaService>();

  MangaChannelMode _channel = MangaChannelMode.direct;
  final TextEditingController _customIpCtrl = TextEditingController();
  final TextEditingController _relayAddrCtrl = TextEditingController();
  final TextEditingController _proxyCtrl = TextEditingController();

  String _imageServer = 'storage1.picacomic.com';
  bool _loading = true;

  /// 每个节点的测速结果：null=未测，-1=测速中，-2=不可达，>=0=延迟ms
  final Map<MangaChannelMode, int?> _latencyMap = {};
  bool _testingAll = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final channel = await _service.getSavedChannel();
    final customIp = await _service.getSavedCustomIp();
    final proxy = await _service.getSavedProxy();
    final imageServer = await _service.getSavedImageServer();
    if (!mounted) return;
    // lanRelay 模式的中转地址存储在 customIp 字段
    final relayAddr = (channel == MangaChannelMode.lanRelay) ? customIp : '';
    setState(() {
      _channel = channel;
      _customIpCtrl.text = (channel == MangaChannelMode.cdnIp && customIp.isNotEmpty)
          ? customIp
          : kMangaDefaultCdnIp;
      _relayAddrCtrl.text = relayAddr;
      _proxyCtrl.text = proxy;
      _imageServer = imageServer.isEmpty ? 'storage1.picacomic.com' : imageServer;
      _loading = false;
    });
  }

  @override
  void dispose() {
    _customIpCtrl.dispose();
    _relayAddrCtrl.dispose();
    _proxyCtrl.dispose();
    super.dispose();
  }

  Future<void> _applyChannel(MangaChannelMode mode) async {
    if (mode == MangaChannelMode.cdnIp && _customIpCtrl.text.trim().isEmpty) {
      _customIpCtrl.text = kMangaDefaultCdnIp;
    }
    setState(() => _channel = mode);
    final customIp = mode == MangaChannelMode.lanRelay
        ? _relayAddrCtrl.text.trim()
        : _customIpCtrl.text.trim();
    await _service.setChannel(mode, customIp: customIp);
  }

  /// 测速全部节点（并行）
  Future<void> _testAll() async {
    if (_testingAll) return;
    setState(() {
      _testingAll = true;
      for (final m in MangaChannelMode.values) {
        _latencyMap[m] = -1; // 测速中
      }
    });

    for (final mode in MangaChannelMode.values) {
      final customIp = mode == MangaChannelMode.lanRelay
          ? _relayAddrCtrl.text.trim()
          : _customIpCtrl.text.trim();
      try {
        final ms = await _service.testChannel(mode, customIp: customIp);
        if (mounted) setState(() => _latencyMap[mode] = ms);
      } catch (_) {
        if (mounted) setState(() => _latencyMap[mode] = -2); // 不可达
      }
      // 避免并发打满风控，节点间微小间隔
      await Future<void>.delayed(const Duration(milliseconds: 180));
      if (!mounted) return;
    }
    if (mounted) setState(() => _testingAll = false);
  }

  Future<void> _applyProxy() async {
    await _service.setProxy(_proxyCtrl.text.trim());
    if (!mounted) return;
    // 驻留取 dwell 档：原来手写的 1s 短到来不及读完一行提示
    AppFeedback.success('代理已保存', duration: AppMotion.dwell);
  }

  Future<void> _applyImageServer(String server) async {
    setState(() => _imageServer = server);
    await _service.setImageServer(server);
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    return SkeletonSwitcher(
      child: _loading
          ? const KeyedSubtree(
              key: ValueKey('manga-settings-loading'),
              child: MangaSettingsSkeleton(),
            )
          : KeyedSubtree(
              key: const ValueKey('manga-settings-content'),
              child: ListView(
                padding: mangaSettingsListPadding(context),
                children: [
        // ─── 账号 ─────────────────────────────────────────────
        const MangaSettingsSectionTitle(
          '账号',
          icon: StrokeIcons.personOutline,
        ),
        _AccountCard(
          key: const ValueKey('manga-settings-account-card'),
          service: _service,
          onChanged: () => setState(() {}),
        ),

        SizedBox(height: m.kSpace20),

        // ─── API 分流 ──────────────────────────────────────────
        const MangaSettingsSectionTitle(
          'API 分流',
          icon: StrokeIcons.altRoute,
        ),
        MangaSettingsCardShell(
            key: const ValueKey('manga-settings-api-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // 标题行：说明 + 全部测速按钮
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '分流通过 IP 直连或反向代理绕过 DNS 封锁，使用分流时通常无需设置代理。',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize12,
                          color: s.textSecondary,
                          height: 1.6,
                        ),
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    OutlinedButton.icon(
                      icon: _testingAll
                          ? SizedBox(
                              width: m.iconSize14,
                              height: m.iconSize14,
                              child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
                            )
                          : DrawIcon(StrokeIcons.speed, size: m.iconSize16),
                      label: const Text('全部测速'),
                      onPressed: _testingAll ? null : _testAll,
                      style: OutlinedButton.styleFrom(
                        padding: EdgeInsets.symmetric(
                          horizontal: AppTheme.metrics.kSpace10,
                          vertical: AppTheme.metrics.kSpace6,
                        ),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        visualDensity: VisualDensity.compact,
                      ),
                    ),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                // 每个节点 radio + 测速结果
                RadioGroup<MangaChannelMode>(
                  groupValue: _channel,
                  onChanged: (v) => v != null ? _applyChannel(v) : null,
                  child: Column(
                    children: [
                      for (final mode in MangaChannelMode.values)
                        _ChannelRadioTile(mode: mode, latency: _latencyMap[mode]),
                    ],
                  ),
                ),
                // CDN分流 自定义 IP 输入框
                AnimatedSize(
                  duration: AppMotion.base,
                  child: _channel == MangaChannelMode.cdnIp
                      ? Padding(
                          padding: EdgeInsets.only(top: m.kSpace8, left: m.kSpace32),
                          child: Row(
                            children: [
                              Expanded(
                                child: AppTextField(
                                  controller: _customIpCtrl,
                                  decoration: const InputDecoration(
                                    labelText: 'CDN IP 地址',
                                    hintText: kMangaDefaultCdnIp,
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              SizedBox(width: m.kSpace8),
                              AnimatedButton(
                                onTap: () => _applyChannel(MangaChannelMode.cdnIp),
                                label: '应用',
                                variant: AnimatedButtonVariant.secondary,
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
                // PC 中转 地址输入框
                AnimatedSize(
                  duration: AppMotion.base,
                  child: _channel == MangaChannelMode.lanRelay
                      ? Padding(
                          padding: EdgeInsets.only(top: m.kSpace8, left: m.kSpace32),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: AppTextField(
                                      controller: _relayAddrCtrl,
                                      decoration: const InputDecoration(
                                        labelText: 'PC 节点地址',
                                        hintText: '192.168.1.x:17888',
                                        isDense: true,
                                        border: OutlineInputBorder(),
                                      ),
                                    ),
                                  ),
                                  SizedBox(width: m.kSpace8),
                                  AnimatedButton(
                                    onTap: () => _applyChannel(MangaChannelMode.lanRelay),
                                    label: '应用',
                                    variant: AnimatedButtonVariant.secondary,
                                  ),
                                ],
                              ),
                              SizedBox(height: m.kSpace8),
                              Text(
                                '需先在 PC 端《设置 → 节点服务》中启动节点，'
                                '端口默认 17888。移动端所有请求将经由 PC 分流代为获取。',
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: m.fontSize12,
                                  color: s.textSecondary,
                                  height: 1.6,
                                ),
                              ),
                            ],
                          ),
                        )
                      : const SizedBox.shrink(),
                ),
              ],
            ),
          ),

        SizedBox(height: m.kSpace20),

        // ─── 代理 ──────────────────────────────────────────────
        const MangaSettingsSectionTitle(
          '代理（使用分流时通常无需设置）',
          icon: StrokeIcons.vpnLock,
        ),
        MangaSettingsCardShell(
            key: const ValueKey('manga-settings-proxy-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kMangaProxySectionDescription,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace12),
                Row(
                  children: [
                    Expanded(
                      child: AppTextField(
                        controller: _proxyCtrl,
                        decoration: const InputDecoration(
                          labelText: '代理地址',
                          hintText: 'http://127.0.0.1:7890',
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    AnimatedButton(
                      onTap: _applyProxy,
                      label: '保存',
                      variant: AnimatedButtonVariant.secondary,
                    ),
                  ],
                ),
              ],
            ),
          ),

        SizedBox(height: m.kSpace20),

        // ─── 图片服务器 ─────────────────────────────────────────
        const MangaSettingsSectionTitle(
          '图片服务器',
          icon: StrokeIcons.image,
        ),
        MangaSettingsCardShell(
            key: const ValueKey('manga-settings-image-server-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  kMangaImageServerSectionDescription,
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textSecondary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: m.kSpace8),
                RadioGroup<String>(
                  groupValue: _imageServer,
                  onChanged: (v) => v != null ? _applyImageServer(v) : null,
                  child: Column(
                    children: [
                      for (final server in kMangaImageServers)
                        RadioListTile<String>(title: Text(server), value: server, dense: true),
                    ],
                  ),
                ),
              ],
            ),
          ),

        SizedBox(height: m.kSpace20),
                ],
              ),
            ),
    );
  }
}

// ─── 账号卡片 ─────────────────────────────────────────────────────────────────

class _AccountCard extends StatelessWidget {
  final MangaService service;
  final VoidCallback onChanged;

  const _AccountCard({
    super.key,
    required this.service,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    if (service.isLoggedIn) {
      return AppCard(
        hoverable: false,
        padding: EdgeInsets.zero,
        child: ListTile(
          leading: CircleAvatar(
            backgroundColor: s.accentContainer,
            child: DrawIcon(StrokeIcons.person, color: s.accent),
          ),
          title: Text(service.currentUser?.name ?? '已登录'),
          subtitle: Text(
            'Lv.${service.currentUser?.level ?? 0}  ·  ${service.currentUser?.email ?? ''}',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.6,
            ),
          ),
          trailing: TextButton.icon(
            icon: DrawIcon(StrokeIcons.logout, size: AppTheme.metrics.iconSize16),
            label: const Text('退出'),
            onPressed: () async {
              await service.logout();
              onChanged();
            },
          ),
          contentPadding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace4),
        ),
      );
    }

    return AppCard(
      hoverable: false,
      padding: EdgeInsets.all(m.kSpace12),
      child: Row(
          children: [
            Container(
              width: m.iconSize40,
              height: m.iconSize40,
              decoration: BoxDecoration(
                color: s.accentContainer,
                borderRadius: m.radius10,
              ),
              child: DrawIcon(StrokeIcons.accountCircle,
                size: m.iconSize24,
                color: s.accent,
              ),
            ),
            SizedBox(width: m.kSpace12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '尚未登录',
                    style: AppTextStyles.cardTitle(context),
                  ),
                  SizedBox(height: m.kSpace2),
                  Text(
                    '登录后可收藏、下载漫画',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize12,
                      color: s.textTertiary,
                      height: 1.6,
                    ),
                  ),
                ],
              ),
            ),
            AnimatedButton(
              icon: StrokeIcons.login,
              iconSize: AppTheme.metrics.iconSize16,
              label: '登录',
              onTap: () async {
                final ok = await showMangaLoginDialog(context);
                if (ok) onChanged();
              },
            ),
          ],
        ),
      );
  }
}

// ─── 分流单选项 ───────────────────────────────────────────────────────────────

class _ChannelRadioTile extends StatelessWidget {
  final MangaChannelMode mode;
  final int? latency; // null=未测, -1=测速中, -2=不可达, >=0=ms

  const _ChannelRadioTile({required this.mode, this.latency});

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;

    Widget? trailing;
    if (latency == -1) {
      trailing = SizedBox(
        width: m.iconSize14,
        height: m.iconSize14,
        child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
      );
    } else if (latency == -2) {
      // 行尾徽章只有一段文字，字号族会随用户界面字号变长，先封顶再谈颜色
      trailing = Text(
        '不可达',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize11,
          color: s.danger.color,
        ),
      );
    } else if (latency != null && latency! >= 0) {
      final color = latency! < 300
          ? s.success.color
          : latency! < 800
          ? s.warning.color
          : s.danger.color;
      trailing = Text(
        '${latency}ms',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: AppTextStyles.role(
          context,
          fontSize: m.fontSize11,
          color: color,
          weight: FontWeight.w600,
        ),
      );
    }

    return RadioListTile<MangaChannelMode>(
      title: Text(mode.label),
      subtitle: Text(kMangaChannelSubtitles[mode] ?? ''),
      value: mode,
      dense: true,
      secondary: trailing,
    );
  }
}


// ─── 测速按钮 ──────────────────────────────────────────────────────────────────

/// 右上角测速按钮 + 结果徽章（已废弃，保留为空避免编译错误）
// ignore_for_file: unused_element
