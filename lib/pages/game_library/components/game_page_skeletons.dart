import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';

class _GameChromeSkeleton extends StatelessWidget {
  const _GameChromeSkeleton({
    required this.title,
    required this.child,
    this.showBack = false,
    this.showSearch = false,
  });

  final String title;
  final Widget child;
  final bool showBack;
  final bool showSearch;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: ScreenChromeData(
        title: title,
        leading: showBack
            ? Padding(
                padding: EdgeInsets.all(m.kSpace12),
                child: SkeletonLine(
                  width: m.kSpace24,
                  height: m.kSpace24,
                  radius: m.radius4,
                ),
              )
            : null,
        toolbar: showSearch
            ? SizedBox(
                width: scaleW(280),
                child: SkeletonLine(
                  width: double.infinity,
                  height: m.kSpace40,
                  radius: m.radiusControl,
                ),
              )
            : null,
        toolbarHeight: showSearch ? m.kSpace48 : null,
        actions: <Widget>[
          Padding(
            padding: EdgeInsets.only(right: m.kSpace12),
            child: SkeletonLine(
              width: scaleW(72),
              height: m.kSpace32,
              radius: m.radiusControl,
            ),
          ),
        ],
      ),
      child: AppSkeleton(child: child),
    );
  }
}

class _GameCardListSkeleton extends StatelessWidget {
  const _GameCardListSkeleton();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.all(m.kSpace16),
      itemCount: 6,
      separatorBuilder: (_, _) => SizedBox(height: m.kSpace8),
      itemBuilder: (context, index) {
        return Card(
          margin: EdgeInsets.zero,
          child: ListTile(
            leading: SkeletonLine(
              width: m.kSpace32,
              height: m.kSpace32,
              radius: m.radius8,
            ),
            title: SkeletonLine(width: scaleW(112), height: m.fontSize14),
            subtitle: SkeletonLine(
              width: scaleW(168),
              height: m.fontSize12,
            ),
            trailing: SkeletonCircle(size: m.kSpace24),
          ),
        );
      },
    );
  }
}

/// 分类管理：顶部搜索/新增按钮 + 分类 Card ListTile 列表。
class GameCategoriesSkeleton extends StatelessWidget {
  const GameCategoriesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const _GameChromeSkeleton(
      title: '分类管理',
      showSearch: true,
      child: _GameCardListSkeleton(),
    );
  }
}

/// 分类详情：返回入口 + 分类下游戏 Card ListTile 列表。
class GameCategoryDetailSkeleton extends StatelessWidget {
  const GameCategoryDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    return const _GameChromeSkeleton(
      title: '分类详情',
      showBack: true,
      child: _GameCardListSkeleton(),
    );
  }
}

/// 游玩统计：统计摘要卡 + 日维度趋势 Card 列表。
class GameStatsSkeleton extends StatelessWidget {
  const GameStatsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _GameChromeSkeleton(
      title: '游玩统计',
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.all(m.kSpace16),
        children: [
          Card(
            margin: EdgeInsets.zero,
            child: Padding(
              padding: EdgeInsets.all(m.kSpace16),
              child: Wrap(
                spacing: m.kSpace16,
                runSpacing: m.kSpace12,
                children: [
                  for (var i = 0; i < 3; i++)
                    SkeletonLine(
                      width: scaleW(88),
                      height: m.kSpace32,
                      radius: m.radiusPill,
                    ),
                ],
              ),
            ),
          ),
          SizedBox(height: m.kSpace16),
          SkeletonLine(width: scaleW(96), height: m.fontSize15),
          SizedBox(height: m.kSpace8),
          for (var i = 0; i < 6; i++) ...[
            Card(
              margin: EdgeInsets.only(bottom: m.kSpace8),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace12,
                  vertical: m.kSpace10,
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        SkeletonLine(width: scaleW(72), height: m.fontSize12),
                        const Spacer(),
                        SkeletonLine(width: scaleW(48), height: m.fontSize12),
                      ],
                    ),
                    SizedBox(height: m.kSpace8),
                    SkeletonLine(
                      width: double.infinity,
                      height: m.kSpace4,
                      radius: m.radiusPill,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 游戏库设置：开关项 Card 列表 + 排序选择项 + 备份操作卡。
class GameSettingsSkeleton extends StatelessWidget {
  const GameSettingsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _GameChromeSkeleton(
      title: '游戏库设置',
      child: ListView(
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.all(m.kSpace16),
        children: [
          for (var i = 0; i < 3; i++) ...[
            Card(
              margin: EdgeInsets.symmetric(vertical: m.kSpace4),
              child: Padding(
                padding: EdgeInsets.symmetric(
                  horizontal: m.kSpace16,
                  vertical: m.kSpace12,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SkeletonLine(
                            width: scaleW(140),
                            height: m.fontSize14,
                          ),
                          SizedBox(height: m.kSpace6),
                          SkeletonLine(
                            width: scaleW(216),
                            height: m.fontSize12,
                          ),
                        ],
                      ),
                    ),
                    SizedBox(width: m.kSpace12),
                    SkeletonLine(
                      width: m.kSpace44,
                      height: m.kSpace24,
                      radius: m.radiusPill,
                    ),
                  ],
                ),
              ),
            ),
          ],
          Card(
            margin: EdgeInsets.symmetric(vertical: m.kSpace4),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: m.kSpace16,
                vertical: m.kSpace14,
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SkeletonLine(width: scaleW(80), height: m.fontSize14),
                        SizedBox(height: m.kSpace6),
                        SkeletonLine(
                          width: scaleW(120),
                          height: m.fontSize12,
                        ),
                      ],
                    ),
                  ),
                  SkeletonLine(
                    width: scaleW(96),
                    height: m.kSpace32,
                    radius: m.radiusControl,
                  ),
                ],
              ),
            ),
          ),
          SizedBox(height: m.kSpace16),
          SkeletonCard(
            height: scaleW(140),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(width: double.infinity, height: m.kSpace12),
                SizedBox(height: m.kSpace6),
                SkeletonLine(width: scaleW(200), height: m.kSpace12),
                const Spacer(),
                Row(
                  children: [
                    SkeletonLine(
                      width: scaleW(96),
                      height: m.kSpace32,
                      radius: m.radiusControl,
                    ),
                    SizedBox(width: m.kSpace8),
                    SkeletonLine(
                      width: scaleW(96),
                      height: m.kSpace32,
                      radius: m.radiusControl,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 游戏详情：封面/标题/操作/元信息头部 + 5 个标签页 + 统计内容卡。
class GameDetailSkeleton extends StatelessWidget {
  const GameDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _GameChromeSkeleton(
      title: '游戏详情',
      showBack: true,
      child: LayoutBuilder(
        builder: (BuildContext context, BoxConstraints constraints) {
          final bool wide = constraints.maxWidth >= 1000;
          final Widget left = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SkeletonCard(height: wide ? scaleW(250) : scaleW(220)),
              SizedBox(height: m.kSpace10),
              SkeletonLine(
                width: scaleW(320),
                height: m.kSpace40,
                radius: m.radiusPill,
              ),
              SizedBox(height: m.kSpace12),
              Expanded(
                child: Column(
                  children: [
                    const Expanded(child: SkeletonCard()),
                    SizedBox(height: m.kSpace12),
                    const Expanded(child: SkeletonCard()),
                  ],
                ),
              ),
            ],
          );
          if (!wide) {
            return Padding(padding: EdgeInsets.all(m.kSpace16), child: left);
          }
          return Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace12,
              m.kSpace16,
              m.kSpace12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(flex: 2, child: left),
                SizedBox(width: m.kSpace16),
                const Expanded(flex: 4, child: SkeletonCard()),
              ],
            ),
          );
        },
      ),
    );
  }
}
