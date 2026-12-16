import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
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
  const _GameCardListSkeleton({this.itemCount = 6});

  final int itemCount;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListView.separated(
      physics: const NeverScrollableScrollPhysics(),
      padding: EdgeInsets.all(m.kSpace16),
      itemCount: itemCount,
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
            height: 140,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SkeletonLine(width: double.infinity, height: 12),
                SizedBox(height: m.kSpace6),
                const SkeletonLine(width: 200, height: 12),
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
    final s = AppSemantic.of(context);
    return _GameChromeSkeleton(
      title: '游戏详情',
      showBack: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace24,
              m.kSpace16,
              m.kSpace24,
              m.kSpace12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonLine(
                  width: scaleW(180),
                  height: scaleW(250),
                  radius: m.radius12,
                ),
                SizedBox(width: m.kSpace24),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SkeletonLine(width: double.infinity, height: m.fontSize18),
                      SizedBox(height: m.kSpace6),
                      FractionallySizedBox(
                        widthFactor: 0.66,
                        child: SkeletonLine(height: m.fontSize18),
                      ),
                      SizedBox(height: m.kSpace12),
                      Wrap(
                        spacing: m.kSpace8,
                        runSpacing: m.kSpace8,
                        children: [
                          for (var i = 0; i < 3; i++)
                            SkeletonLine(
                              width: scaleW(84),
                              height: m.kSpace32,
                              radius: m.radiusControl,
                            ),
                        ],
                      ),
                      SizedBox(height: m.kSpace16),
                      for (var row = 0; row < 2; row++) ...[
                        Row(
                          children: [
                            Expanded(
                              child: SkeletonLine(
                                width: double.infinity,
                                height: m.fontSize12,
                              ),
                            ),
                            SizedBox(width: m.kSpace12),
                            Expanded(
                              child: SkeletonLine(
                                width: double.infinity,
                                height: m.fontSize12,
                              ),
                            ),
                          ],
                        ),
                        if (row == 0) SizedBox(height: m.kSpace8),
                      ],
                      SizedBox(height: m.kSpace12),
                      SkeletonLine(width: double.infinity, height: m.fontSize12),
                      SizedBox(height: m.kSpace6),
                      FractionallySizedBox(
                        widthFactor: 0.78,
                        child: SkeletonLine(height: m.fontSize12),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Container(
            height: m.kSpace48,
            decoration: BoxDecoration(
              border: Border(bottom: BorderSide(color: s.hairline)),
            ),
            child: Row(
              children: [
                for (var i = 0; i < 5; i++)
                  Expanded(
                    child: Center(
                      child: SkeletonLine(
                        width: scaleW(32),
                        height: m.fontSize14,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              physics: const NeverScrollableScrollPhysics(),
              padding: EdgeInsets.all(m.kSpace16),
              children: [
                const SkeletonCard(height: 180),
                SizedBox(height: m.kSpace12),
                const SkeletonCard(height: 160),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
