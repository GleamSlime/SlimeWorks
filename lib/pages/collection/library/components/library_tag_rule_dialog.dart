import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/models/novel_tag_rule.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';

/// 把多行/逗号分隔的匹配词输入拆分为去重后的词列表。
List<String> parseTagKeywordsInput(String raw) {
  final seen = <String>{};
  final result = <String>[];
  for (final part in raw.split(RegExp(r'[\n,，、;；]+'))) {
    final trimmed = part.trim();
    if (trimmed.isNotEmpty && seen.add(trimmed)) {
      result.add(trimmed);
    }
  }
  return result;
}

/// 新建/编辑标签规则弹窗；取消或关闭返回 null。
Future<NovelTagRule?> showLibraryTagRuleDialog(
  BuildContext context, {
  NovelTagRule? rule,
}) async {
  final nameController = TextEditingController(text: rule?.name ?? '');
  final regexController = TextEditingController(text: rule?.regex ?? '');
  final keywordsController = TextEditingController(
    text: (rule?.keywords ?? const <String>[]).join('\n'),
  );
  String? errorText;
  StateSetter? dialogSetState;

  try {
    return await AppDialog.show<NovelTagRule>(
      context,
      title: rule == null ? '新建标签' : '编辑标签',
      body: StatefulBuilder(
        builder: (dialogContext, setState) {
          dialogSetState = setState;
          final m = AppTheme.metrics;
          final s = AppSemantic.of(dialogContext);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              AppTextField(
                key: const ValueKey('tag-rule-name-field'),
                controller: nameController,
                autofocus: true,
                textInputAction: TextInputAction.next,
                decoration: const InputDecoration(
                  labelText: '标签名',
                  hintText: '例如：玄幻、星辰',
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                key: const ValueKey('tag-rule-regex-field'),
                controller: regexController,
                textInputAction: TextInputAction.next,
                style: AppTextStyles.mono(dialogContext),
                decoration: const InputDecoration(
                  labelText: '标签正则（可选，忽略大小写）',
                  hintText: r'例如：星.{0,2}辰',
                ),
              ),
              SizedBox(height: m.kSpace12),
              AppTextField(
                key: const ValueKey('tag-rule-keywords-field'),
                controller: keywordsController,
                maxLines: 4,
                minLines: 3,
                decoration: const InputDecoration(
                  labelText: '标签匹配词（每行一个，或用逗号分隔）',
                  hintText: '例如：星辰\n魔法',
                ),
              ),
              SizedBox(height: m.kSpace8),
              Text(
                '扫描时命中任意一个匹配词或正则即打上标签；修改规则后重新扫描会移除不再符合的书籍标签。',
                style: AppTextStyles.caption(dialogContext),
              ),
              if (errorText != null) ...[
                SizedBox(height: m.kSpace8),
                Text(
                  errorText!,
                  style: AppTextStyles.role(
                    dialogContext,
                    fontSize: m.fontSize12,
                    color: s.danger.color,
                  ),
                ),
              ],
            ],
          );
        },
      ),
      actions: [
        Builder(
          builder: (dialogContext) => Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => Navigator.of(dialogContext).pop(),
                child: const Text('取消'),
              ),
              SizedBox(width: AppTheme.metrics.kSpace8),
              AnimatedButton(
                key: const ValueKey('tag-rule-save-button'),
                onTap: () {
                  final name = nameController.text.trim();
                  if (name.isEmpty) {
                    dialogSetState?.call(() => errorText = '请输入标签名称');
                    return;
                  }
                  final regex = regexController.text.trim();
                  final keywords = parseTagKeywordsInput(keywordsController.text);
                  if (regex.isEmpty && keywords.isEmpty) {
                    dialogSetState?.call(
                      () => errorText = '标签正则和标签匹配词至少填写一项',
                    );
                    return;
                  }
                  Navigator.of(dialogContext).pop(
                    NovelTagRule(
                      id: rule?.id ?? '',
                      name: name,
                      regex: regex,
                      keywords: keywords,
                    ),
                  );
                },
                label: '保存',
              ),
            ],
          ),
        ),
      ],
    );
  } finally {
    nameController.dispose();
    regexController.dispose();
    keywordsController.dispose();
  }
}
