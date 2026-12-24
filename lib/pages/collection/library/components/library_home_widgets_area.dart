import 'dart:async';

import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/widget/library_widget_service.dart';
import 'package:slime_works/core/services/widget/library_widget_snapshot.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/collection/library/components/library_widget_card.dart';

/// 书库首页小组件布局持久化 key。
const String kLibraryHomeWidgetsStorageKey = 'library_home_widgets_v1';

/// 首次进入书库首页默认展示的分类，其余分类可在「管理」里勾选。
const List<LibraryWidgetCategory> kLibraryHomeDefaultWidgets = [
  LibraryWidgetCategory.favorites,
  LibraryWidgetCategory.continueReading,
];

/// 首页小组件区被下拉刷新时统一重取共享快照。
Future<void> refreshLibraryWidgets() async {
  if (!GetIt.I.isRegistered<LibraryWidgetService>()) return;
  await GetIt.I<LibraryWidgetService>().refresh(force: true);
}

/// 书库首页可放置的 App 内小组件区，选择和顺序持久化到本地偏好。
class LibraryHomeWidgetsArea extends StatefulWidget {
  const LibraryHomeWidgetsArea({
    super.key,
    required this.onOpenLibrary,
    this.onBookTap,
  });

  final VoidCallback onOpenLibrary;

  /// 点击小组件内单本书时打开对应书籍详情。
  final ValueChanged<LibraryWidgetBook>? onBookTap;

  @override
  State<LibraryHomeWidgetsArea> createState() => _LibraryHomeWidgetsAreaState();
}

class _LibraryHomeWidgetsAreaState extends State<LibraryHomeWidgetsArea> {
  List<LibraryWidgetCategory> _selected = List<LibraryWidgetCategory>.of(
    kLibraryHomeDefaultWidgets,
  );
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    unawaited(_loadLayout());
    if (GetIt.I.isRegistered<LibraryWidgetService>()) {
      unawaited(GetIt.I<LibraryWidgetService>().refresh());
    }
  }

  Future<void> _loadLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final stored = prefs.getStringList(kLibraryHomeWidgetsStorageKey);
      if (!mounted) return;
      setState(() {
        if (stored != null) {
          _selected = _parseSelection(stored);
        }
        _loaded = true;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loaded = true);
    }
  }

  List<LibraryWidgetCategory> _parseSelection(List<String> ids) {
    final result = <LibraryWidgetCategory>[];
    for (final id in ids) {
      final category = LibraryWidgetCategory.fromSnapshotKey(id);
      if (category != null && !result.contains(category)) {
        result.add(category);
      }
    }
    return result;
  }

  Future<void> _saveLayout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        kLibraryHomeWidgetsStorageKey,
        _selected
            .map((category) => category.snapshotKey)
            .toList(growable: false),
      );
    } catch (_) {
      // 偏好写入失败只影响下次启动默认值，不阻断当前页面使用。
    }
  }

  Future<void> _openManager() async {
    final updated = await showDialog<List<LibraryWidgetCategory>>(
      context: context,
      builder: (dialogContext) {
        var draft = List<LibraryWidgetCategory>.of(_selected);
        return StatefulBuilder(
          builder: (context, setDialogState) {
            final s = AppSemantic.of(context);
            final m = AppTheme.metrics;
            return AlertDialog(
              title: const Text('管理首页小组件'),
              content: SizedBox(
                width: scaleW(360),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      for (final category in LibraryWidgetCategory.values)
                        CheckboxListTile(
                          key: ValueKey(
                            'library-home-widget-toggle-${category.name}',
                          ),
                          dense: true,
                          value: draft.contains(category),
                          onChanged: (checked) {
                            setDialogState(() {
                              if (checked == true) {
                                draft = [...draft, category];
                              } else {
                                draft.remove(category);
                              }
                            });
                          },
                          secondary: DrawIcon(
                            libraryWidgetIcon(category),
                            size: m.iconSize20,
                            color: s.textSecondary,
                          ),
                          title: Text(
                            category.title,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize13,
                              color: s.textPrimary,
                            ),
                          ),
                          subtitle: Text(
                            category.emptyText,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyles.role(
                              context,
                              fontSize: m.fontSize11,
                              color: s.textTertiary,
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(draft),
                  child: const Text('完成'),
                ),
              ],
            );
          },
        );
      },
    );
    if (updated == null || !mounted) return;
    setState(() => _selected = updated);
    unawaited(_saveLayout());
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    if (!_loaded) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            DrawIcon(StrokeIcons.gridView, size: m.iconSize16, color: s.accent),
            SizedBox(width: m.kSpace6),
            Expanded(
              child: Text('首页小组件', style: AppTextStyles.sectionTitle(context)),
            ),
            TextButton.icon(
              key: const ValueKey('library-home-widgets-manage'),
              onPressed: _openManager,
              icon: DrawIcon(
                StrokeIcons.settings,
                size: m.iconSize14,
                color: s.accentText,
              ),
              label: const Text('管理'),
            ),
          ],
        ),
        SizedBox(height: m.kSpace8),
        if (_selected.isEmpty)
          Container(
            width: double.infinity,
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace16,
              vertical: m.kSpace16,
            ),
            decoration: BoxDecoration(
              color: s.surfaceRaised.withValues(alpha: 0.6),
              borderRadius: m.radius12,
              border: Border.all(color: s.border),
            ),
            child: Text(
              '还没有放置首页小组件，点击「管理」选择要展示的书库分类',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.textSecondary,
              ),
            ),
          )
        else
          SizedBox(
            // 上下预留投影扩散空间，避免横向视口把卡片圆角外的阴影裁成直边。
            height: scaleH(176) + m.kSpace16 * 2,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              padding: EdgeInsets.symmetric(vertical: m.kSpace16),
              physics: const BouncingScrollPhysics(),
              itemCount: _selected.length,
              separatorBuilder: (_, _) => SizedBox(width: m.kSpace12),
              itemBuilder: (context, index) {
                final category = _selected[index];
                return SizedBox(
                  width: scaleW(264),
                  child: LibraryWidgetCard(
                    key: ValueKey('library-home-widget-${category.name}'),
                    category: category,
                    height: scaleH(176),
                    onTap: widget.onOpenLibrary,
                    onBookTap: widget.onBookTap,
                  ),
                );
              },
            ),
          ),
      ],
    );
  }
}
