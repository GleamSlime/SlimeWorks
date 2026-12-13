import 'package:material_ui/material_ui.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_refresh.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/async_state_view.dart';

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
      return const ListSkeleton(compact: true);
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
