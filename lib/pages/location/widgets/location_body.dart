import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/services/location/location_models.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';
import 'package:slime_works/pages/location/widgets/location_skeleton.dart';

/// 定位页正文：首屏加载/失败态，以及已有能力数据后的地图工作区。
class LocationBody extends StatelessWidget {
  const LocationBody({
    super.key,
    required this.loading,
    required this.hasContent,
    required this.loadErrorText,
    required this.retryEnabled,
    required this.onRefresh,
    required this.mapBuilder,
    required this.controlsBuilder,
    required this.historyBuilder,
  });

  final bool loading;
  final bool hasContent;
  final String? loadErrorText;
  final bool retryEnabled;
  final Future<void> Function() onRefresh;
  final WidgetBuilder mapBuilder;
  final WidgetBuilder controlsBuilder;
  final WidgetBuilder historyBuilder;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    if (loading && !hasContent) {
      return const LocationSkeleton();
    }
    final errorText = loadErrorText;
    if (errorText != null && !hasContent) {
      return RefreshableEmptyView(
        onRefresh: onRefresh,
        child: AsyncErrorView(error: errorText, onRetry: onRefresh),
      );
    }

    final layout = LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 1080;
        final map = mapBuilder(context);
        final controls = controlsBuilder(context);
        final history = historyBuilder(context);
        if (wide) {
          return Padding(
            padding: EdgeInsets.all(m.kSpace16),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: scaleW(310),
                  child: SingleChildScrollView(child: controls),
                ),
                SizedBox(width: m.kSpace16),
                Expanded(flex: 3, child: map),
                SizedBox(width: m.kSpace16),
                SizedBox(
                  width: scaleW(280),
                  child: SingleChildScrollView(child: history),
                ),
              ],
            ),
          );
        }
        return SingleChildScrollView(
          physics: const AlwaysScrollableScrollPhysics(),
          padding: EdgeInsets.all(m.kSpace12),
          child: Column(
            children: [
              SizedBox(height: 360, child: map),
              SizedBox(height: m.kSpace12),
              controls,
              SizedBox(height: m.kSpace12),
              history,
            ],
          ),
        );
      },
    );

    return Column(
      children: [
        if (errorText != null)
          Padding(
            padding: EdgeInsets.fromLTRB(m.kSpace16, m.kSpace12, m.kSpace16, 0),
            child: AsyncInlineError(
              error: errorText,
              onRetry: retryEnabled ? onRefresh : null,
              margin: EdgeInsets.zero,
            ),
          ),
        Expanded(
          child: AppPullRefresh(onRefresh: onRefresh, child: layout),
        ),
      ],
    );
  }
}

/// 无线定位依赖节点管理员自行安装的外部 CLI；空设备列表时也展示安装条件。
class LocationWirelessGuidance extends StatelessWidget {
  const LocationWirelessGuidance({
    super.key,
    required this.capabilities,
    required this.highlightMissing,
  });

  final LocationCapabilities? capabilities;
  final bool highlightMissing;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final installed = capabilities?.wirelessToolInstalled == true;
    final minVersion = capabilities?.wirelessMinVersion ?? '';
    return Padding(
      padding: EdgeInsets.only(top: m.kSpace8),
      child: Text(
        installed
            ? '无线后端已就绪：pymobiledevice3 ${capabilities!.wirelessToolVersion}（由节点管理员自行安装，应用不分发该组件）。请保持手机解锁并与节点处于同一 Wi-Fi。'
            : '无线模式需要节点管理员自行安装 pymobiledevice3 ${minVersion.isNotEmpty ? '>= $minVersion' : '>= 11.76.0'}。安装后重新检测；若仍无法识别，可在节点设置 SLIME_PYMOBILEDEVICE3 为 CLI 的绝对路径。应用不会自动下载或安装该组件。',
        style: AppTextStyles.caption(context).copyWith(
          color: highlightMissing && !installed ? s.warning.color : null,
        ),
      ),
    );
  }
}
