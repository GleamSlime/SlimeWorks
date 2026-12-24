import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

/// 详情页「进度」页签：章节、路线与备注。
class GameDetailProgressTab extends StatelessWidget {
  const GameDetailProgressTab({
    super.key,
    required this.chapterController,
    required this.routeController,
    required this.noteController,
    required this.onSave,
  });

  final TextEditingController chapterController;
  final TextEditingController routeController;
  final TextEditingController noteController;
  final VoidCallback onSave;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ListView(
      padding: EdgeInsets.fromLTRB(m.kSpace4, m.kSpace8, m.kSpace4, m.kSpace16),
      children: <Widget>[
        const SectionBadgeTitle('游玩进度', icon: StrokeIcons.checklist),
        SizedBox(height: m.kSpace12),
        AppCard(
          hoverable: false,
          padding: EdgeInsets.all(m.kSpace16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: <Widget>[
              AppTextField(
                controller: chapterController,
                decoration: const InputDecoration(
                  labelText: '当前章节',
                  prefixIcon: DrawIcon(StrokeIcons.book),
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: routeController,
                decoration: const InputDecoration(
                  labelText: '当前路线',
                  prefixIcon: DrawIcon(StrokeIcons.altRoute),
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                controller: noteController,
                minLines: 4,
                maxLines: 10,
                decoration: const InputDecoration(
                  labelText: '进度备注',
                  alignLabelWithHint: true,
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: m.kSpace12),
        Align(
          alignment: Alignment.centerLeft,
          child: AnimatedButton(
            onTap: onSave,
            icon: StrokeIcons.save,
            label: '保存进度',
          ),
        ),
      ],
    );
  }
}
