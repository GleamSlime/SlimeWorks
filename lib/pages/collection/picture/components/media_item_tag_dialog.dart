import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_rust/rust/api/media_collection.dart' as media_api;
import 'package:slime_works/view_models/media_library_viewmodel.dart';

/// 资源标签编辑弹窗：勾选已有标签或输入新标签，保存后写入当前数据源
/// （本地 FFI / 远程节点 action，见 `MediaLibraryViewModel.setItemTags`）。
Future<void> showMediaItemTagDialog({
  required BuildContext context,
  required MediaLibraryViewModel viewModel,
  required media_api.MediaItem item,
}) async {
  final known = <String>[...viewModel.knownItemTags];
  final selected = <String>{...viewModel.itemTagsOf(item)};
  final controller = TextEditingController();

  final saved = await showDialog<bool>(
    context: context,
    builder: (dialogContext) {
      return StatefulBuilder(
        builder: (context, setState) {
          void addTag() {
            final value = controller.text.trim();
            if (value.isEmpty) return;
            setState(() {
              if (!known.contains(value)) known.add(value);
              selected.add(value);
              controller.clear();
            });
          }

          return AlertDialog(
            title: const Text('标签'),
            content: SizedBox(
              width: scaleW(320),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (known.isEmpty)
                    Text('还没有标签，先在下方输入一个', style: AppTextStyles.caption(context))
                  else
                    Wrap(
                      spacing: appMetrics.kSpace8,
                      runSpacing: appMetrics.kSpace8,
                      children: [
                        for (final tag in known)
                          FilterChip(
                            label: Text(tag),
                            selected: selected.contains(tag),
                            onSelected: (on) {
                              setState(() {
                                if (on) {
                                  selected.add(tag);
                                } else {
                                  selected.remove(tag);
                                }
                              });
                            },
                          ),
                      ],
                    ),
                  SizedBox(height: appMetrics.kSpace12),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: controller,
                          decoration: const InputDecoration(
                            hintText: '新标签',
                            isDense: true,
                          ),
                          onSubmitted: (_) => addTag(),
                        ),
                      ),
                      IconButton(
                        onPressed: addTag,
                        icon: const Icon(Icons.add),
                        tooltip: '添加',
                      ),
                    ],
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(false),
                child: const Text('取消'),
              ),
              AnimatedButton(
                onTap: () => Navigator.of(dialogContext).pop(true),
                label: '保存',
              ),
            ],
          );
        },
      );
    },
  );
  controller.dispose();
  if (saved == true) {
    await viewModel.setItemTags(item, selected.toList());
  }
}
