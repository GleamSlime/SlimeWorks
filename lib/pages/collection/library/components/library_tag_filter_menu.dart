import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/core/widgets/app_menu.dart';

/// 书本页顶部标签按钮的下拉面板：第一项进入独立标签管理页，下方按标签多选筛选。
void showLibraryTagFilterMenu({
  required BuildContext navigatorContext,
  required BuildContext buttonContext,
  required NovelLibraryViewModel viewModel,
  required VoidCallback onOpenTagManagement,
}) {
  final RenderBox button = buttonContext.findRenderObject()! as RenderBox;
  final RenderBox overlay =
      Overlay.of(navigatorContext, rootOverlay: true).context.findRenderObject()!
          as RenderBox;

  final Offset overlayTopLeft = overlay.localToGlobal(Offset.zero);
  final Offset buttonTopLeft = button.localToGlobal(Offset.zero);
  final Offset buttonBottomRight =
      button.localToGlobal(button.size.bottomRight(Offset.zero));

  final Offset topLeft = buttonTopLeft - overlayTopLeft;
  final Offset bottomRight = buttonBottomRight - overlayTopLeft;

  final RelativeRect position = RelativeRect.fromLTRB(
    topLeft.dx,
    bottomRight.dy + 4,
    overlay.size.width - bottomRight.dx,
    0,
  );

  showMenu<void>(
    context: navigatorContext,
    useRootNavigator: true,
    position: position,
    // 标签筛选菜单的固有宽度区间：300 是浮层自身的布局约束，不是正文 maxWidth
    constraints: BoxConstraints(
      minWidth: scaleW(240),
      maxWidth: scaleW(300),
    ),
    items: [
      AppMenuItem<void>(
        enabled: false,
        padding: EdgeInsets.zero,
        child: StatefulBuilder(
          builder: (menuCtx, setMenuState) {
            final allTags = viewModel.allAvailableTags;
            final tagCounts = viewModel.allTagCounts;
            final m = AppTheme.metrics;
            final s = AppSemantic.of(navigatorContext);
            return DefaultTextStyle(
              style: AppTextStyles.body(navigatorContext),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // 第一个选项：进入标签管理独立页面
                  InkWell(
                    key: const ValueKey('library-tag-filter-manage'),
                    onTap: () {
                      Navigator.of(navigatorContext, rootNavigator: true).pop();
                      onOpenTagManagement();
                    },
                    child: Padding(
                      padding: EdgeInsets.symmetric(
                        horizontal: m.kSpace16,
                        vertical: m.kSpace10,
                      ),
                      child: Row(
                        children: [
                          DrawIcon(
                            StrokeIcons.settings,
                            size: m.iconSize16,
                            color: s.accent,
                          ),
                          SizedBox(width: m.kSpace8),
                          Expanded(
                            child: Text(
                              '标签管理',
                              style: AppTextStyles.role(
                                navigatorContext,
                                fontSize: m.fontSize13,
                                weight: FontWeight.w600,
                                height: 1.4,
                                color: s.accentText,
                              ),
                            ),
                          ),
                          DrawIcon(
                            StrokeIcons.arrowForward,
                            size: m.iconSize16,
                            color: s.textSecondary,
                          ),
                        ],
                      ),
                    ),
                  ),
                  Divider(height: m.strokeHairline, color: s.hairline),
                  Padding(
                    padding: EdgeInsets.fromLTRB(
                      m.kSpace16,
                      m.kSpace10,
                      m.kSpace8,
                      m.kSpace4,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Text(
                            '按标签筛选',
                            style: AppTextStyles.role(
                              navigatorContext,
                              fontSize: m.fontSize13,
                              weight: FontWeight.w600,
                              height: 1.5,
                              color: s.textSecondary,
                            ),
                          ),
                        ),
                        if (viewModel.selectedFilterTags.isNotEmpty)
                          TextButton(
                            style: TextButton.styleFrom(
                              visualDensity: VisualDensity.compact,
                            ),
                            onPressed: () {
                              viewModel.selectedFilterTags.clear();
                              setMenuState(() {});
                            },
                            child: Text(
                              '清除',
                              style: AppTextStyles.role(
                                navigatorContext,
                                fontSize: m.fontSize12,
                                weight: FontWeight.w500,
                                height: 1.2,
                                letterSpacing: 0.2,
                                color: s.accentText,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (allTags.isEmpty)
                    Padding(
                      padding: EdgeInsets.fromLTRB(
                        m.kSpace16,
                        m.kSpace4,
                        m.kSpace16,
                        m.kSpace12,
                      ),
                      child: const Text('暂无标签，请先为书籍添加标签。'),
                    )
                  else
                    ConstrainedBox(
                      constraints: BoxConstraints(maxHeight: scaleW(320)),
                      child: SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: allTags.map((tag) {
                            final isSelected =
                                viewModel.selectedFilterTags.contains(tag);
                            final count = tagCounts[tag] ?? 0;
                            return CheckboxListTile(
                              value: isSelected,
                              dense: true,
                              title: Text(
                                '$tag ($count)',
                                style: AppTextStyles.body(navigatorContext),
                              ),
                              onChanged: (_) {
                                if (isSelected) {
                                  viewModel.selectedFilterTags.remove(tag);
                                } else {
                                  viewModel.selectedFilterTags.add(tag);
                                }
                                setMenuState(() {});
                              },
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                  SizedBox(height: AppTheme.metrics.kSpace4),
                ],
              ),
            );
          },
        ),
      ),
    ],
  );
}
