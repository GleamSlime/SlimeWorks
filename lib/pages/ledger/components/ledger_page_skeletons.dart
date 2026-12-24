import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/section_header.dart';
import 'package:slime_works/pages/ledger/components/ledger_shared.dart';

/// 账本各子页首屏骨架共用外壳：保留真实 `ScreenChrome` 标题、底部标签栏与
/// 返回入口，只把操作按钮和内容区替换为骨架，避免初始化完成后整页下移。
class _LedgerSkeletonShell extends StatelessWidget {
  const _LedgerSkeletonShell({
    required this.title,
    required this.child,
    this.tabPath,
    this.showBack = false,
  });

  final String title;
  final String? tabPath;
  final bool showBack;
  final Widget child;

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
        toolbar: tabPath != null && !ledgerBottomNavMode(context)
            ? LedgerTabs(current: tabPath!)
            : null,
        toolbarHeight: tabPath == null ? null : m.kSpace44,
        actions: <Widget>[
          Padding(
            padding: EdgeInsets.only(right: m.kSpace12),
            child: SkeletonLine(
              width: scaleW(64),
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

Widget _listShell(BuildContext context, List<Widget> children) {
  final m = AppTheme.metrics;
  return ListView(
    physics: const NeverScrollableScrollPhysics(),
    padding: EdgeInsets.fromLTRB(
      m.kSpace16,
      m.kSpace8,
      m.kSpace16,
      m.kSpace32,
    ),
    children: children,
  );
}

/// 流水账首页：月份条 + 本月结余卡 + 最近流水列表。
class LedgerHomeSkeleton extends StatelessWidget {
  const LedgerHomeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '流水账',
      tabPath: '/ledger',
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace8,
              m.kSpace16,
              0,
            ),
            child: Row(
              children: [
                SkeletonCircle(size: m.kSpace24),
                Expanded(
                  child: Center(
                    child: SkeletonLine(
                      width: scaleW(88),
                      height: m.fontSize15,
                    ),
                  ),
                ),
                SkeletonCircle(size: m.kSpace24),
              ],
            ),
          ),
          Expanded(
            child: _listShell(context, [
              SizedBox(height: m.kSpace12),
              SkeletonCard(height: scaleW(196)),
              SizedBox(height: m.kSpace20),
              const SectionHeader(title: '最近流水'),
              SizedBox(height: m.kSpace8),
              SkeletonCard(height: scaleW(280)),
            ]),
          ),
        ],
      ),
    );
  }
}

/// 待确认账单：账户选择行 + 邮件账单卡列表。
class LedgerPendingSkeleton extends StatelessWidget {
  const LedgerPendingSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '待确认账单',
      tabPath: '/ledger/pending',
      child: _listShell(context, [
        Row(
          children: [
            SkeletonLine(
              width: scaleW(132),
              height: m.kSpace32,
              radius: m.radiusPill,
            ),
            const Spacer(),
            SkeletonLine(width: scaleW(72), height: m.fontSize12),
          ],
        ),
        SizedBox(height: m.kSpace12),
        for (var i = 0; i < 3; i++) ...[
          SkeletonCard(height: scaleW(176)),
          if (i < 2) SizedBox(height: m.kSpace12),
        ],
      ]),
    );
  }
}

/// 导入与导出：导出卡 + 导入卡。
class LedgerDataSkeleton extends StatelessWidget {
  const LedgerDataSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '导入与导出',
      showBack: true,
      child: _listShell(context, [
        SkeletonCard(height: scaleW(260)),
        SizedBox(height: m.kSpace24),
        SkeletonCard(height: scaleW(240)),
      ]),
    );
  }
}

/// 分类与标签：支出/收入类别树 + 标签分组卡。
class LedgerOrganizeSkeleton extends StatelessWidget {
  const LedgerOrganizeSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '分类与标签',
      showBack: true,
      child: _listShell(context, [
        const SectionHeader(title: '支出类别'),
        SizedBox(height: m.kSpace4),
        SkeletonCard(height: scaleW(264)),
        SizedBox(height: m.kSpace20),
        const SectionHeader(title: '收入类别'),
        SizedBox(height: m.kSpace4),
        SkeletonCard(height: scaleW(220)),
        SizedBox(height: m.kSpace24),
        const SectionHeader(title: '标签分组'),
        SizedBox(height: m.kSpace4),
        SkeletonCard(height: scaleW(180)),
      ]),
    );
  }
}

/// 账户：账户卡列表 + 分类与标签入口 + 自动归类习惯。
class LedgerAccountsSkeleton extends StatelessWidget {
  const LedgerAccountsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '账户',
      showBack: true,
      child: _listShell(context, [
        const SectionHeader(title: '账户'),
        for (var i = 0; i < 3; i++) ...[
          SkeletonCard(height: scaleW(96)),
          SizedBox(height: m.kSpace10),
        ],
        SizedBox(height: m.kSpace12),
        SkeletonCard(height: m.kSpace64),
        SizedBox(height: m.kSpace20),
        const SectionHeader(title: '自动归类习惯'),
        SizedBox(height: m.kSpace4),
        SkeletonCard(height: scaleW(140)),
      ]),
    );
  }
}

/// 记账统计：区间/方向条 + 汇总/趋势/分类/资产卡。
class LedgerStatsSkeleton extends StatelessWidget {
  const LedgerStatsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '记账统计',
      tabPath: '/ledger/stats',
      child: _listShell(context, [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          physics: const NeverScrollableScrollPhysics(),
          child: Row(
            children: [
              for (var i = 0; i < 5; i++) ...[
                SkeletonLine(
                  width: scaleW(56),
                  height: m.kSpace24,
                  radius: m.radiusPill,
                ),
                if (i < 4) SizedBox(width: m.kSpace6),
              ],
            ],
          ),
        ),
        SizedBox(height: m.kSpace12),
        SkeletonCard(height: scaleW(180)),
        SizedBox(height: m.kSpace16),
        SkeletonCard(height: scaleW(240)),
        SizedBox(height: m.kSpace16),
        SkeletonCard(height: scaleW(220)),
        SizedBox(height: m.kSpace16),
        SkeletonCard(height: scaleW(180)),
      ]),
    );
  }
}

/// 模板与定时：模板卡列表 + 定时规则卡列表。
class LedgerTemplatesSkeleton extends StatelessWidget {
  const LedgerTemplatesSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '模板与定时',
      showBack: true,
      child: _listShell(context, [
        const SectionHeader(title: '模板'),
        SizedBox(height: m.kSpace4),
        for (var i = 0; i < 3; i++) ...[
          SkeletonCard(height: scaleW(116)),
          SizedBox(height: m.kSpace10),
        ],
        SizedBox(height: m.kSpace24),
        const SectionHeader(title: '定时记账'),
        SizedBox(height: m.kSpace12),
        for (var i = 0; i < 2; i++) ...[
          SkeletonCard(height: scaleW(140)),
          if (i == 0) SizedBox(height: m.kSpace12),
        ],
      ]),
    );
  }
}

/// 账单邮箱：调度卡 + 邮箱规则卡 + 导航入口 + 收取日志。
class LedgerSettingsSkeleton extends StatelessWidget {
  const LedgerSettingsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return _LedgerSkeletonShell(
      title: '账单邮箱',
      tabPath: '/ledger/settings',
      child: _listShell(context, [
        SkeletonCard(height: scaleW(160)),
        SizedBox(height: m.kSpace20),
        const SectionHeader(title: '邮箱规则'),
        SizedBox(height: m.kSpace8),
        for (var i = 0; i < 3; i++) ...[
          SkeletonCard(height: scaleW(176)),
          SizedBox(height: m.kSpace12),
        ],
        SizedBox(height: m.kSpace8),
        for (var i = 0; i < 4; i++) ...[
          SkeletonCard(height: m.kSpace64),
          SizedBox(height: m.kSpace4),
        ],
        SizedBox(height: m.kSpace20),
        const SectionHeader(title: '收取日志'),
        SizedBox(height: m.kSpace8),
        SkeletonCard(height: scaleW(140)),
      ]),
    );
  }
}
