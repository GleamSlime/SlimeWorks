import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/core/widgets/section_header.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

/// 详情页「分类」页签：勾选游戏所属分类。
class GameDetailCategoriesTab extends StatelessWidget {
  const GameDetailCategoriesTab({super.key, required this.viewModel});

  final GameLibraryDetailViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final List<GameCategory> categories = viewModel.categories;
      return ListView(
        padding: EdgeInsets.fromLTRB(m.kSpace4, m.kSpace8, m.kSpace4, m.kSpace16),
        children: <Widget>[
          const SectionBadgeTitle('分类管理', icon: StrokeIcons.category),
          SizedBox(height: m.kSpace8),
          if (categories.isEmpty)
            const EmptyState(
              title: '还没有分类',
              description: '在游戏库的「分类」页签中创建后即可在此勾选。',
              icon: StrokeIcons.folderOff,
              compact: true,
            )
          else
            AppCard(
              hoverable: false,
              padding: EdgeInsets.symmetric(vertical: m.kSpace4),
              child: Column(
                children: categories
                    .map(
                      (GameCategory category) => CheckboxListTile(
                        dense: true,
                        controlAffinity: ListTileControlAffinity.leading,
                        contentPadding: EdgeInsets.symmetric(horizontal: m.kSpace12),
                        value: viewModel.selectedCategoryIds.contains(category.id),
                        onChanged: (bool? checked) {
                          viewModel.toggleCategory(category.id, checked ?? false);
                        },
                        title: Text(
                          '${category.emoji} ${category.name}',
                          style: AppTextStyles.rowTitle(context),
                        ),
                        subtitle: category.isSystem
                            ? Text(
                                '系统分类',
                                style: AppTextStyles.caption(context),
                              )
                            : null,
                      ),
                    )
                    .toList(growable: false),
              ),
            ),
          if (categories.isNotEmpty) ...<Widget>[
            SizedBox(height: m.kSpace8),
            Row(
              children: <Widget>[
                DrawIcon(
                  StrokeIcons.info,
                  size: m.iconSize14,
                  color: AppSemantic.of(context).textTertiary,
                ),
                SizedBox(width: m.kSpace6),
                Expanded(
                  child: Text(
                    '勾选后立即保存到该游戏。',
                    style: AppTextStyles.caption(context),
                  ),
                ),
              ],
            ),
          ],
        ],
      );
    });
  }
}
