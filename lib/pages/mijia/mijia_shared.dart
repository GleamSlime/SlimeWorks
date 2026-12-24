import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_viz.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/pages/mijia/components/mijia_charts.dart';
import 'package:slime_works/pages/power_stats/components/power_stats_widgets.dart';
import 'package:slime_works/pages/power_stats/power_stats_theme.dart';
import 'package:slime_works/view_models/mijia_viewmodel.dart';

/// -1 是 Rust 侧「设备没有该属性」的哨兵值，一律渲染成破折号
String mjValueOrDash(double v, {String suffix = '', int maxFix = 2}) {
  if (v < 0) return '—';
  return '${mjFormatNum(v, maxFix: maxFix)}$suffix';
}

/// 状态条上的最近采样时间：跨天时补日期，避免把旧数据误读成今天。
String mjSampleTime(DateTime time, {DateTime? now}) {
  final local = time.toLocal();
  if (local.millisecondsSinceEpoch <= 0) return '暂无';
  final current = now ?? DateTime.now();
  final hm = '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
  final today = DateTime(current.year, current.month, current.day);
  final yesterday = DateTime(current.year, current.month, current.day - 1);
  final day = DateTime(local.year, local.month, local.day);
  if (day == today) return hm;
  if (day == yesterday) return '昨日 $hm';
  return '${local.month.toString().padLeft(2, '0')}-'
      '${local.day.toString().padLeft(2, '0')} $hm';
}

/// 列表页/详情页共用的设备卡行：名称、型号、采样摘要与开关。
class MijiaDeviceTile extends StatelessWidget {
  const MijiaDeviceTile({
    super.key,
    required this.card,
    required this.viewModel,
    required this.onTap,
    this.showChevron = true,
  });

  final MijiaDeviceCard card;

  /// 由页面显式传入，避免路由销毁期间再从 GetX 注册表查找。
  final MijiaViewModel viewModel;
  final VoidCallback onTap;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final p = PowerStatsPalette.of(context);
    final viz = AppVizSet.of(context);
    final latest = card.latest;

    return PsGlassCard(
      // 摄像机、音箱等没有已支持的采集属性，进入功率详情只会看到空指标。
      onTap: card.supported ? onTap : null,
      padding: EdgeInsets.symmetric(horizontal: m.kSpace14, vertical: m.kSpace12),
      child: Row(
        children: [
          Container(
            width: m.kSpace32,
            height: m.kSpace32,
            decoration: BoxDecoration(
              color: (card.supported ? viz.amber.base : p.ink).withAlpha(26),
              borderRadius: m.radius8,
            ),
            child: DrawIcon(
              card.supported ? StrokeIcons.bolt : StrokeIcons.devices,
              size: m.iconSize16,
              color: card.supported ? viz.amber.base : p.ink.withAlpha(100),
            ),
          ),
          SizedBox(width: m.kSpace10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  card.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: m.fontSize14,
                    fontWeight: FontWeight.w600,
                    color: p.ink,
                  ),
                ),
                SizedBox(height: m.kSpace4),
                Text(
                  card.supported && latest != null
                      ? '${latest.powerDisplay()} · '
                            '今日 ${mjValueOrDash(latest.todayKwh, suffix: ' kWh', maxFix: 3)} · '
                            '${mjSampleTime(latest.time)}'
                      : card.model,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(130)),
                ),
              ],
            ),
          ),
          SizedBox(width: m.kSpace8),
          if (card.supported && latest != null)
            _TileSwitch(card: card, viewModel: viewModel)
          else
            Text(
              '未适配',
              style: TextStyle(fontSize: m.fontSize11, color: p.ink.withAlpha(90)),
            ),
          if (showChevron && card.supported) ...[
            SizedBox(width: m.kSpace6),
            Icon(Icons.chevron_right, size: m.iconSize16, color: p.ink.withAlpha(90)),
          ],
        ],
      ),
    );
  }
}

/// 卡片内嵌开关：操作走 ViewModel，成功后回读概览而不是乐观翻转。
class _TileSwitch extends StatefulWidget {
  const _TileSwitch({required this.card, required this.viewModel});

  final MijiaDeviceCard card;
  final MijiaViewModel viewModel;

  @override
  State<_TileSwitch> createState() => _TileSwitchState();
}

class _TileSwitchState extends State<_TileSwitch> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    final vm = widget.viewModel;
    final on = widget.card.latest?.switchOn ?? false;
    return SizedBox(
      height: AppTheme.metrics.kSpace32,
      child: _busy
          ? Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace6,
              ),
              child: Center(
                child: SizedBox(
                  width: AppTheme.metrics.kSpace16,
                  height: AppTheme.metrics.kSpace16,
                  child: CircularProgressIndicator(strokeWidth: AppTheme.metrics.strokeRegular),
                ),
              ),
            )
          : AppSwitch(
              value: on,
              onChanged: (v) async {
                setState(() => _busy = true);
                try {
                  await vm.setSwitch(widget.card.did, v);
                } catch (_) {
                  // 失败由 ErrorBanner 报
                } finally {
                  if (mounted) setState(() => _busy = false);
                }
              },
            ),
    );
  }
}

/// 退出登录前确认：会话与已存口令都会被清掉，不能一点就走。
Future<void> confirmAndLogout(BuildContext context, MijiaViewModel vm) async {
  final m = AppTheme.metrics;
  final ok = await showDialog<bool>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: const Text('退出小米云登录'),
      content: Text(
        '会清除会话与本机保存的口令（已积累的用电数据保留）。确定退出吗？',
        style: TextStyle(fontSize: m.fontSize13),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: const Text('取消'),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: const Text('退出'),
        ),
      ],
    ),
  );
  if (ok == true) await vm.logout();
}
