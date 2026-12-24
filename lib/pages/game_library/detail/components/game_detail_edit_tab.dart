import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';

/// 详情页「编辑」页签：基础字段、状态与元数据刷新。
class GameDetailEditTab extends StatelessWidget {
  const GameDetailEditTab({
    super.key,
    required this.nameController,
    required this.companyController,
    required this.summaryController,
    required this.ratingController,
    required this.releaseController,
    required this.pathController,
    required this.status,
    required this.onStatusChanged,
    required this.onSave,
    required this.onRefreshMetadata,
  });

  final TextEditingController nameController;
  final TextEditingController companyController;
  final TextEditingController summaryController;
  final TextEditingController ratingController;
  final TextEditingController releaseController;
  final TextEditingController pathController;
  final GameStatus status;
  final ValueChanged<GameStatus> onStatusChanged;
  final VoidCallback onSave;
  final VoidCallback onRefreshMetadata;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListView(
      padding: EdgeInsets.fromLTRB(m.kSpace4, m.kSpace8, m.kSpace4, m.kSpace16),
      children: <Widget>[
        AppCard(
          hoverable: false,
          padding: EdgeInsets.all(m.kSpace16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppTextField(
                controller: nameController,
                decoration: const InputDecoration(labelText: '游戏名'),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: companyController,
                decoration: const InputDecoration(labelText: '开发商'),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: ratingController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: '评分 (0-10)'),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: releaseController,
                decoration: const InputDecoration(
                  labelText: '发售日期',
                  hintText: 'YYYY-MM-DD',
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: pathController,
                decoration: const InputDecoration(
                  labelText: '启动路径',
                  prefixIcon: DrawIcon(StrokeIcons.folder),
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppDropdownFormField<GameStatus>(
                initialValue: status,
                decoration: const InputDecoration(labelText: '状态'),
                items: GameStatus.values
                    .map(
                      (GameStatus e) => DropdownMenuItem<GameStatus>(
                        value: e,
                        child: Text(e.label),
                      ),
                    )
                    .toList(growable: false),
                onChanged: (GameStatus? value) {
                  if (value != null) onStatusChanged(value);
                },
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: summaryController,
                minLines: 4,
                maxLines: 8,
                decoration: const InputDecoration(labelText: '简介'),
              ),
            ],
          ),
        ),
        SizedBox(height: m.kSpace12),
        Wrap(
          spacing: m.kSpace8,
          runSpacing: m.kSpace8,
          children: <Widget>[
            AnimatedButton(
              onTap: onSave,
              icon: StrokeIcons.save,
              label: '保存修改',
            ),
            OutlinedButton.icon(
              onPressed: onRefreshMetadata,
              icon: DrawIcon(StrokeIcons.cloudDownload),
              label: const Text('从网络刷新元数据'),
            ),
          ],
        ),
      ],
    );
  }
}
