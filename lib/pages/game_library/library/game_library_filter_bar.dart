import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/widgets/app_dropdown.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

/// 搜索与状态/排序筛选。窄屏总宽不足时整行横向滚动，不压缩下拉入口。
class GameLibraryFilterBar extends StatelessWidget {
  const GameLibraryFilterBar({super.key, required this.viewModel});

  final GameLibraryViewModel viewModel;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      return SingleChildScrollView(
        key: const ValueKey('game-library-filter-scroll'),
        scrollDirection: Axis.horizontal,
        child: Row(
          children: <Widget>[
            SizedBox(
              width: scaleW(220),
              child: AppTextField(
                decoration: const InputDecoration(
                  hintText: '搜索游戏 / 公司 / 标签',
                  prefixIcon: DrawIcon(StrokeIcons.search),
                  isDense: true,
                ),
                onChanged: (String value) => viewModel.searchQuery.value = value,
              ),
            ),
            SizedBox(width: AppTheme.metrics.kSpace8),
            AppDropdownButton<GameStatus?>(
              value: viewModel.selectedStatus.value,
              items: <DropdownMenuItem<GameStatus?>>[
                const DropdownMenuItem<GameStatus?>(value: null, child: Text('全部状态')),
                ...GameStatus.values.map(
                  (GameStatus e) => DropdownMenuItem<GameStatus?>(value: e, child: Text(e.label)),
                ),
              ],
              onChanged: (GameStatus? value) => viewModel.selectedStatus.value = value,
            ),
            SizedBox(width: AppTheme.metrics.kSpace8),
            AppDropdownButton<String>(
              value: viewModel.selectedSort.value,
              items: const <DropdownMenuItem<String>>[
                DropdownMenuItem<String>(value: 'updatedAt_desc', child: Text('最近更新')),
                DropdownMenuItem<String>(value: 'name_asc', child: Text('名称 A-Z')),
                DropdownMenuItem<String>(value: 'name_desc', child: Text('名称 Z-A')),
                DropdownMenuItem<String>(value: 'rating_desc', child: Text('评分高到低')),
                DropdownMenuItem<String>(value: 'release_desc', child: Text('发售新到旧')),
                DropdownMenuItem<String>(value: 'last_played_desc', child: Text('最近游玩')),
              ],
              onChanged: (String? value) {
                if (value != null) {
                  viewModel.selectedSort.value = value;
                }
              },
            ),
          ],
        ),
      );
    });
  }
}
