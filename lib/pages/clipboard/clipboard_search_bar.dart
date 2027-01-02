import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';

/// 剪切板历史页搜索栏：关键词输入 + 「仅收藏」筛选 + 统计说明。
///
/// 受控组件：输入内容、筛选状态均由页面持有，组件只回调变化。
class ClipboardSearchBar extends StatelessWidget {
  const ClipboardSearchBar({
    super.key,
    required this.controller,
    required this.activeCount,
    required this.favoriteCount,
    required this.filteredCount,
    required this.query,
    required this.showFavoritesOnly,
    required this.onChanged,
    required this.onToggleFavorites,
  });

  final TextEditingController controller;
  final int activeCount;
  final int favoriteCount;
  final int filteredCount;
  final String query;
  final bool showFavoritesOnly;
  final ValueChanged<String> onChanged;
  final VoidCallback onToggleFavorites;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final trimmedQuery = query.trim();
    return AppCard(
      hoverable: false,
      fullWidth: true,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('clipboard-search-field'),
                  controller: controller,
                  onChanged: onChanged,
                  decoration: InputDecoration(
                    hintText: '搜索历史（ID / 设备 / 类型 / 已解密文本）',
                    prefixIcon: Padding(
                      padding: EdgeInsets.all(m.kSpace10),
                      child: DrawIcon(
                        StrokeIcons.search,
                        size: m.iconSize16,
                        color: s.textTertiary,
                      ),
                    ),
                    isDense: true,
                  ),
                ),
              ),
              SizedBox(width: m.kSpace8),
              AnimatedButton(
                key: const ValueKey('clipboard-favorites-filter'),
                label: showFavoritesOnly
                    ? '仅收藏 · 开（$favoriteCount）'
                    : '仅收藏（$favoriteCount）',
                icon: showFavoritesOnly
                    ? StrokeIcons.star
                    : StrokeIcons.starBorder,
                variant: showFavoritesOnly
                    ? AnimatedButtonVariant.primary
                    : AnimatedButtonVariant.secondary,
                onTap: onToggleFavorites,
              ),
            ],
          ),
          SizedBox(height: m.kSpace6),
          Text(
            '共 $activeCount 条可用${trimmedQuery.isEmpty ? '' : ' · 当前筛选 $filteredCount 条'}'
            '${favoriteCount > 0 ? ' · 本地收藏 $favoriteCount 条' : ''}（收藏仅保存在本机，不同步到节点）',
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize12,
              color: s.textTertiary,
              height: 1.5,
            ),
          ),
        ],
      ),
    );
  }
}
