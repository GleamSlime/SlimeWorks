import 'dart:io';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/routes/app_routes.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_common.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_directory_dialog.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

/// 工具页「自适应压缩」卡片（仅桌面端）。
///
/// 点击先开目录配置弹窗，符合 PRD §3.1/§3.2；iOS 不显示本卡片，
/// 只通过悬浮入口进入只读任务页。
class AdaptiveCompressionCard extends StatefulWidget {
  const AdaptiveCompressionCard({super.key});

  @override
  State<AdaptiveCompressionCard> createState() =>
      _AdaptiveCompressionCardState();
}

class _AdaptiveCompressionCardState extends State<AdaptiveCompressionCard> {
  late final CompressionStatusController _status;
  bool _hovered = false;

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
    // 工具页本身在移动端不可达；这里再挡一层，避免以后放开入口时误显示本机管理。
    if (Platform.isIOS || Platform.isAndroid) return const SizedBox.shrink();

    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        onTap: _openDialog,
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          transform: Matrix4.translationValues(0, _hovered ? -2.0 : 0, 0),
          width: scaleW(220),
          padding: EdgeInsets.all(m.kSpace20),
          decoration: AppCard.glassDecoration(
            context,
            borderRadius: m.radiusCard,
            borderColor: _hovered ? s.borderStrong : null,
            lifted: _hovered,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: scaleW(48),
                height: scaleW(48),
                decoration: BoxDecoration(
                  color: s.accent.withValues(alpha: s.isDark ? 0.18 : 0.12),
                  borderRadius: m.radiusControl,
                ),
                child: Center(
                  child: DrawIcon(
                    StrokeIcons.videoSettings,
                    color: s.accent,
                    size: scaleW(24),
                  ),
                ),
              ),
              SizedBox(height: m.kSpace14),
              Text('自适应压缩', style: AppTextStyles.cardTitle(context)),
              SizedBox(height: m.kSpace4),
              Text(
                '批量压缩音视频，支持后台续传',
                textAlign: TextAlign.center,
                style: AppTextStyles.caption(context),
              ),
              SizedBox(height: m.kSpace10),
              Obx(() => _buildStatusLine(context)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusLine(BuildContext context) {
    final s = AppSemantic.of(context);
    if (_status.unsupported.value) {
      return CompressionTag(
        label: _status.service.isRemoteMode
            ? '当前节点不支持，请升级节点'
            : '本机压缩接口待接入，请使用节点',
        color: s.warning.color,
        icon: StrokeIcons.warningAmber,
      );
    }
    final status = _status.status.value;
    if (status == null || !status.hasTasks) {
      return Text(
        _status.service.isRemoteMode ? '节点：${_status.scopeName.value}' : '本机任务',
        style: AppTextStyles.caption(context),
      );
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            '${status.countLabel} · ${compressionOverallLabel(status)}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
        ),
        SizedBox(width: AppTheme.metrics.kSpace6),
        Container(
          width: AppTheme.metrics.kSpace8,
          height: AppTheme.metrics.kSpace8,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: compressionOverallColor(context, status),
          ),
        ),
      ],
    );
  }

  Future<void> _openDialog() async {
    final result = await showDialog<Object?>(
      context: context,
      builder: (_) => const AdaptiveCompressionDirectoryDialog(),
    );
    if (!mounted || result is! Map) return;
    goRouter.go(const AdaptiveCompressionRoute().location);
  }
}
