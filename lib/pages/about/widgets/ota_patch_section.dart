import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/app_info_service.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 关于页中的 iOS 补丁状态区。只在真实 OTA 宿主初始化完成后挂载。
class OtaPatchSection extends StatelessWidget {
  const OtaPatchSection({super.key, required this.service});

  final OtaUpdateService service;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<OtaPatchState>(
      valueListenable: service.state,
      builder: (context, state, _) {
        if (state == OtaPatchState.unavailable ||
            state == OtaPatchState.unsupported) {
          return const SizedBox.shrink();
        }
        final s = AppSemantic.of(context);
        final m = AppTheme.metrics;
        return Padding(
          padding: EdgeInsets.only(top: m.kSpace24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.only(bottom: m.kSpace12),
                child: Text(
                  '热修复补丁',
                  style: AppTextStyles.sectionTitle(context),
                ),
              ),
              AppCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '当前宿主构建号：${AppInfoService.buildCode}',
                      style: AppTextStyles.caption(context),
                    ),
                    SizedBox(height: m.kSpace8),
                    Text(
                      '仅包含 Dart 界面与业务修复；Rust、原生组件或 Flutter 升级仍需安装完整版本。',
                      style: AppTextStyles.caption(context),
                    ),
                    SizedBox(height: m.kSpace12),
                    _buildStatus(context, state),
                    ValueListenableBuilder<OtaBootDiagnostic?>(
                      valueListenable: service.bootDiagnostic,
                      builder: (context, diagnostic, _) {
                        if (diagnostic == null) return const SizedBox.shrink();
                        return Padding(
                          padding: EdgeInsets.only(top: m.kSpace8),
                          child: Text(
                            service.diagnosticLabel(
                              diagnostic.status,
                              patchVersion: diagnostic.patchVersion,
                            ),
                            style: AppTextStyles.caption(context),
                          ),
                        );
                      },
                    ),
                    if (state == OtaPatchState.downloading) ...[
                      SizedBox(height: m.kSpace12),
                      ValueListenableBuilder<double?>(
                        valueListenable: service.downloadFraction,
                        builder: (context, fraction, _) =>
                            LinearProgressIndicator(value: fraction),
                      ),
                    ],
                    if (state == OtaPatchState.error) ...[
                      SizedBox(height: m.kSpace8),
                      ValueListenableBuilder<String?>(
                        valueListenable: service.errorMessage,
                        builder: (context, message, _) => Text(
                          message ?? '补丁操作失败',
                          style: AppTextStyles.role(
                            context,
                            fontSize: m.fontSize12,
                            color: s.danger.color,
                          ),
                        ),
                      ),
                    ],
                    SizedBox(height: m.kSpace12),
                    Wrap(
                      alignment: WrapAlignment.end,
                      spacing: m.kSpace8,
                      runSpacing: m.kSpace8,
                      children: [
                        if (state == OtaPatchState.readyForRestart ||
                            service.bootDiagnostic.value?.status ==
                                OtaBootStatus.patched ||
                            service.bootDiagnostic.value?.status ==
                                OtaBootStatus.bootFailed ||
                            service.bootDiagnostic.value?.status ==
                                OtaBootStatus.circuitBreaker)
                          TextButton(
                            onPressed: () => _confirmRollback(context),
                            child: const Text('恢复完整应用'),
                          ),
                        AnimatedButton(
                          onTap:
                              state == OtaPatchState.checking ||
                                  state == OtaPatchState.downloading
                              ? null
                              : () => service.checkForUpdate(),
                          icon: StrokeIcons.refresh,
                          iconSize: 18,
                          label: state == OtaPatchState.checking ? '检查中…' : '检查补丁',
                          variant: AnimatedButtonVariant.secondary,
                        ),
                        if (state == OtaPatchState.available ||
                            (state == OtaPatchState.error &&
                                service.hasPendingPatch))
                          AnimatedButton(
                            onTap: () => service.downloadAndInstall(),
                            label: '下载并安装',
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStatus(BuildContext context, OtaPatchState state) {
    final version = service.patchVersion.value;
    final text = switch (state) {
      OtaPatchState.checking => '正在查询当前整包可用的补丁…',
      OtaPatchState.upToDate => '当前没有可用的新补丁',
      OtaPatchState.available =>
        '发现补丁${version == null ? '' : ' $version'}，确认后下载',
      OtaPatchState.downloading => '正在下载、校验并安装补丁…',
      OtaPatchState.readyForRestart => '补丁已安装，下次完全冷启动后生效',
      OtaPatchState.error => '补丁操作未完成，可重试',
      OtaPatchState.idle => '尚未检查补丁',
      OtaPatchState.unavailable || OtaPatchState.unsupported => '当前安装包不支持热修复',
    };
    return Text(text, style: AppTextStyles.body(context));
  }

  Future<void> _confirmRollback(BuildContext context) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: const Text('恢复完整应用？'),
        content: const Text('将删除本机已下载的补丁，下次冷启动使用当前整包内置版本。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('取消'),
          ),
          AnimatedButton(
            onTap: () => Navigator.of(dialogContext).pop(true),
            label: '确认恢复',
          ),
        ],
      ),
    );
    if (confirmed == true) await service.rollback();
  }
}
