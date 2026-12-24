import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/services/ota_update_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';

/// 启动/手动检查发现补丁后的确认弹窗。用户确认前不会下载 payload。
Future<void> showOtaUpdateDialog(
  BuildContext context,
  OtaUpdateService service,
) async {
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => _OtaUpdateDialog(service: service),
  );
}

class _OtaUpdateDialog extends StatelessWidget {
  const _OtaUpdateDialog({required this.service});

  final OtaUpdateService service;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return ValueListenableBuilder<OtaPatchState>(
      valueListenable: service.state,
      builder: (context, state, _) {
        final downloading = state == OtaPatchState.downloading;
        final ready = state == OtaPatchState.readyForRestart;
        final failed = state == OtaPatchState.error;
        return AlertDialog(
          backgroundColor: s.surfaceRaised,
          shape: RoundedRectangleBorder(borderRadius: m.radius16),
          title: Text(
            ready
                ? '补丁已安装'
                : failed
                ? '补丁安装未完成'
                : '发现可热修复补丁',
            style: AppTextStyles.rowTitle(context),
          ),
          content: SizedBox(
            width: scaleW(400),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (ready)
                  Text(
                    '补丁将在下次完全关闭并重新打开应用后生效。当前使用不受影响，无需立即重启。',
                    style: AppTextStyles.body(context),
                  )
                else ...[
                  Text(
                    '本次更新只包含 Dart 界面与业务修复，不涉及 Rust 或原生组件。',
                    style: AppTextStyles.body(context),
                  ),
                  if (failed) ...[
                    SizedBox(height: m.kSpace12),
                    ValueListenableBuilder<String?>(
                      valueListenable: service.errorMessage,
                      builder: (context, message, _) => Text(
                        message ?? '补丁安装失败，请稍后重试',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize13,
                          color: s.danger.color,
                        ),
                      ),
                    ),
                  ],
                  if (downloading) ...[
                    SizedBox(height: m.kSpace16),
                    ValueListenableBuilder<double?>(
                      valueListenable: service.downloadFraction,
                      builder: (context, fraction, _) => Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          LinearProgressIndicator(value: fraction),
                          SizedBox(height: m.kSpace8),
                          Text(
                            '正在下载并校验补丁…',
                            style: AppTextStyles.caption(context),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
          actions: [
            if (ready)
              AnimatedButton(
                onTap: () => Navigator.of(context).pop(),
                label: '知道了',
              )
            else ...[
              TextButton(
                onPressed: downloading
                    ? null
                    : () async {
                        await service.dismissUpdate();
                        if (context.mounted) Navigator.of(context).pop();
                      },
                child: const Text('稍后'),
              ),
              AnimatedButton(
                onTap: downloading
                    ? null
                    : () async {
                        await service.downloadAndInstall();
                      },
                label: failed ? '重试' : '下载并安装',
              ),
            ],
          ],
        );
      },
    );
  }
}
