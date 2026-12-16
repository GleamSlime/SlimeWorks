import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

/// 漫画阅读器首屏骨架：保留阅读器顶部返回/更多外壳与黑色媒体舞台，
/// 在舞台中央显示加载指示，替代 BasePage 默认的白色列表骨架。
class MangaReaderSkeleton extends StatelessWidget {
  const MangaReaderSkeleton({super.key, required this.epsTitle});

  final String epsTitle;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return ScreenChrome(
      data: ScreenChromeData(
        title: epsTitle,
        leading: Padding(
          padding: EdgeInsets.all(m.kSpace12),
          child: SkeletonLine(
            width: m.kSpace24,
            height: m.kSpace24,
            radius: m.radius4,
          ),
        ),
        actions: <Widget>[
          Padding(
            padding: EdgeInsets.all(m.kSpace12),
            child: SkeletonLine(
              width: m.kSpace24,
              height: m.kSpace24,
              radius: m.radius4,
            ),
          ),
        ],
        enableMobileImmersiveMode: true,
      ),
      child: ColoredBox(
        key: const ValueKey('manga-reader-skeleton'),
        color: s.mediaStage,
        child: Center(
          child: SizedBox(
            width: m.kSpace24,
            height: m.kSpace24,
            child: CircularProgressIndicator(
              strokeWidth: m.strokeRegular,
              color: s.onMedia,
            ),
          ),
        ),
      ),
    );
  }
}
