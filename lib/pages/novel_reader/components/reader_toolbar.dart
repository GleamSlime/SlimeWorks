import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/widgets/glass_menu.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:slime_works/view_models/novel_reader_viewmodel.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';
import 'package:slime_works/pages/novel_reader/components/translation_config_panel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

/// 阅读器工具栏组件
class ReaderToolbar extends StatelessWidget {
  final NovelReaderViewModel controller;
  final NovelAnnotationController? annotationController;
  final VoidCallback? onShowAnnotations;

  const ReaderToolbar({
    super.key,
    required this.controller,
    this.annotationController,
    this.onShowAnnotations,
  });

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final isNarrow = isPhoneWidth(MediaQuery.of(context).size.width);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isNarrow ? m.kSpace8 : m.kSpace16,
        vertical: m.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.surface,
        boxShadow: [
          // 工具栏是停靠条，只朝内容侧压一道影，elevation 档位表达不了这个方向
          BoxShadow(
            color: s.shadowKey,
            blurRadius: m.kSpace4,
            offset: Offset(0, m.kSpace2),
          ),
        ],
      ),
      child: isNarrow
          ? _buildNarrowToolbar(context)
          : _buildWideToolbar(context),
    );
  }

  /// 宽屏工具栏
  Widget _buildWideToolbar(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Row(
      children: [
        // 章节列表切换
        IconButton(
          icon: DrawIcon(StrokeIcons.menuBook),
          tooltip: '章节列表',
          onPressed: controller.toggleChapterList,
        ),
        SizedBox(width: m.kSpace8),

        // 上一章
        Obx(
          () => IconButton(
            icon: DrawIcon(StrokeIcons.chevronLeft),
            tooltip: '上一章',
            onPressed: controller.hasPreviousChapter()
                ? controller.previousChapter
                : null,
          ),
        ),

        // 章节信息
        Obx(
          () => Container(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace12,
              vertical: m.kSpace4,
            ),
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radius12,
            ),
            child: Text(
              controller.chapters.isEmpty
                  ? '0/0'
                  : '${controller.currentChapterIndex.value + 1}/${controller.chapters.length}',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: s.accent,
                weight: FontWeight.bold,
              ),
            ),
          ),
        ),

        // 下一章
        Obx(
          () => IconButton(
            icon: DrawIcon(StrokeIcons.chevronRight),
            tooltip: '下一章',
            onPressed: controller.hasNextChapter()
                ? controller.nextChapter
                : null,
          ),
        ),

        const Spacer(),

        // 搜索相关按钮
        Obx(() {
          if (controller.searchMatches.isNotEmpty) {
            return Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                // 搜索匹配信息
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: m.kSpace8,
                    vertical: m.kSpace4,
                  ),
                  decoration: BoxDecoration(
                    color: s.warning.container,
                    borderRadius: m.radius12,
                  ),
                  child: Text(
                    '${controller.selectedSearchIndex.value + 1}/${controller.searchMatches.length}',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize11,
                      color: s.warning.color,
                      weight: FontWeight.bold,
                    ),
                  ),
                ),
                SizedBox(width: m.kSpace4),
                IconButton(
                  icon: DrawIcon(StrokeIcons.arrowUpward, size: scaleW(20)),
                  tooltip: '上一个结果',
                  onPressed: controller.previousSearchResult,
                ),
                IconButton(
                  icon: DrawIcon(StrokeIcons.list, size: scaleW(20)),
                  tooltip: '结果列表',
                  onPressed: controller.openSearchResultsList,
                ),
                IconButton(
                  icon: DrawIcon(StrokeIcons.arrowDownward, size: scaleW(20)),
                  tooltip: '下一个结果',
                  onPressed: controller.nextSearchResult,
                ),
                IconButton(
                  icon: DrawIcon(StrokeIcons.close, size: scaleW(20)),
                  tooltip: '清除搜索',
                  onPressed: controller.clearSearch,
                ),
                SizedBox(width: m.kSpace4),
                IconButton(
                  icon: DrawIcon(StrokeIcons.folderOpen, size: scaleW(20)),
                  tooltip: '在文件管理器中显示',
                  onPressed: controller.revealFileInFolder,
                ),
                SizedBox(width: m.kSpace8),
              ],
            );
          }

          // 默认：显示搜索按钮与“在文件管理器中显示”按钮
          return Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // 翻译按钮
              Obx(() {
                final isEnabled = controller.isAutoTranslateEnabled.value;
                final isTranslating = controller.isTranslating.value;
                final progress = controller.translationProgress.value;
                final total = controller.translationTotal.value;

                return Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: DrawIcon(
                        isEnabled
                            ? StrokeIcons.translate
                            : StrokeIcons.translate,
                        color: isEnabled ? s.info.color : null,
                      ),
                      tooltip: isEnabled ? '关闭自动翻译' : '开启翻译',
                      onPressed: () => _handleTranslateButton(context),
                    ),
                    if (isTranslating && total > 0) ...[
                      SizedBox(
                        width: scaleW(16),
                        height: scaleW(16),
                        child: CircularProgressIndicator(
                          strokeWidth: AppTheme.metrics.strokeRegular,
                        ),
                      ),
                      SizedBox(width: m.kSpace4),
                      Text(
                        '$progress/$total',
                        style: AppTextStyles.role(
                          context,
                          fontSize: m.fontSize11,
                          color: s.info.color,
                        ),
                      ),
                    ],
                  ],
                );
              }),
              // 重试失败翻译按钮（仅在有失败翻译时显示）
              Obx(() {
                if (controller.failedTranslations.isEmpty) {
                  return const SizedBox.shrink();
                }
                return IconButton(
                  icon: Badge(
                    label: Text('${controller.failedTranslations.length}'),
                    child: DrawIcon(
                      StrokeIcons.refresh,
                      color: s.warning.color,
                    ),
                  ),
                  tooltip: '重试失败的翻译 (${controller.failedTranslations.length}个)',
                  onPressed: controller.retryAllFailedTranslations,
                );
              }),
              // Debug: 复制原始HTML按钮（仅在Debug模式显示）
              if (kDebugMode)
                IconButton(
                  icon: DrawIcon(StrokeIcons.code, color: s.warning.color),
                  tooltip: 'Debug: 复制原始HTML',
                  onPressed: controller.copyOriginalHtmlToClipboard,
                ),
              IconButton(
                icon: DrawIcon(StrokeIcons.search),
                tooltip: '搜索',
                onPressed: controller.openSearchResultsList,
              ),
              if (annotationController != null)
                Obx(
                  () => IconButton(
                    icon: Badge(
                      isLabelVisible: annotationController!.count > 0,
                      label: Text('${annotationController!.count}'),
                      child: DrawIcon(StrokeIcons.bookmark),
                    ),
                    tooltip: '书签与批注',
                    onPressed: onShowAnnotations,
                  ),
                ),
              IconButton(
                icon: DrawIcon(StrokeIcons.folderOpen),
                tooltip: '在文件管理器中显示',
                onPressed: controller.revealFileInFolder,
              ),
            ],
          );
        }),

        // 字体大小调节
        IconButton(
          icon: DrawIcon(StrokeIcons.textDecrease),
          tooltip: '减小字体',
          onPressed: controller.decreaseFontSize,
        ),
        Obx(
          () => Container(
            padding: EdgeInsets.symmetric(
              horizontal: m.kSpace8,
              vertical: m.kSpace4,
            ),
            decoration: BoxDecoration(
              color: s.accentContainer,
              borderRadius: m.radius12,
            ),
            child: Text(
              '${controller.fontSize.value.toInt()}',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize13,
                color: s.accent,
                weight: FontWeight.bold,
              ),
            ),
          ),
        ),
        IconButton(
          icon: DrawIcon(StrokeIcons.textIncrease),
          tooltip: '增大字体',
          onPressed: controller.increaseFontSize,
        ),

        SizedBox(width: m.kSpace8),
        // 更多选项菜单
        PopupMenuButton<String>(
          icon: DrawIcon(StrokeIcons.moreVert),
          tooltip: '更多选项',
          onSelected: (value) {
            if (value == 'delete') {
              controller.showDeleteDialog();
            }
          },
          itemBuilder: (context) => [
            GlassMenuItem<String>(
              value: 'delete',
              label: '删除书本',
              icon: StrokeIcons.deleteOutline,
              destructive: true,
            ),
          ],
        ),
      ],
    );
  }

  /// 窄屏工具栏
  Widget _buildNarrowToolbar(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Column(
      children: [
        // 第一行：导航控制
        Row(
          children: [
            IconButton(
              icon: DrawIcon(StrokeIcons.menuBook),
              tooltip: '章节列表',
              onPressed: controller.toggleChapterList,
              iconSize: scaleW(20),
            ),
            Obx(
              () => IconButton(
                icon: DrawIcon(StrokeIcons.chevronLeft),
                tooltip: '上一章',
                onPressed: controller.hasPreviousChapter()
                    ? controller.previousChapter
                    : null,
                iconSize: scaleW(20),
              ),
            ),
            Obx(
              () => Expanded(
                child: Center(
                  child: Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: m.kSpace8,
                      vertical: m.kSpace4,
                    ),
                    decoration: BoxDecoration(
                      color: s.accentContainer,
                      borderRadius: m.radius12,
                    ),
                    child: Text(
                      controller.chapters.isEmpty
                          ? '0/0'
                          : '${controller.currentChapterIndex.value + 1}/${controller.chapters.length}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize11,
                        color: s.accent,
                        weight: FontWeight.bold,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Obx(
              () => IconButton(
                icon: DrawIcon(StrokeIcons.chevronRight),
                tooltip: '下一章',
                onPressed: controller.hasNextChapter()
                    ? controller.nextChapter
                    : null,
                iconSize: scaleW(20),
              ),
            ),
            IconButton(
              icon: DrawIcon(StrokeIcons.search),
              tooltip: '搜索',
              onPressed: controller.openSearchResultsList,
              iconSize: scaleW(20),
            ),
            if (annotationController != null)
              Obx(
                () => IconButton(
                  icon: Badge(
                    isLabelVisible: annotationController!.count > 0,
                    label: Text('${annotationController!.count}'),
                    child: DrawIcon(StrokeIcons.bookmark),
                  ),
                  tooltip: '书签与批注',
                  onPressed: onShowAnnotations,
                  iconSize: scaleW(20),
                ),
              ),
            // 翻译按钮
            Obx(() {
              final isEnabled = controller.isAutoTranslateEnabled.value;
              final isTranslating = controller.isTranslating.value;
              final progress = controller.translationProgress.value;
              final total = controller.translationTotal.value;

              return Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    icon: DrawIcon(
                      isEnabled ? StrokeIcons.translate : StrokeIcons.translate,
                      color: isEnabled ? s.info.color : null,
                    ),
                    tooltip: isEnabled ? '关闭自动翻译' : '开启翻译',
                    onPressed: () => _handleTranslateButton(context),
                    iconSize: scaleW(20),
                  ),
                  if (isTranslating && total > 0) ...[
                    SizedBox(
                      width: scaleW(14),
                      height: scaleW(14),
                      child: CircularProgressIndicator(
                        strokeWidth: AppTheme.metrics.strokeRegular,
                      ),
                    ),
                    SizedBox(width: m.kSpace4),
                    Text(
                      '$progress/$total',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize11,
                        color: s.info.color,
                      ),
                    ),
                  ],
                ],
              );
            }),
            // 重试失败翻译按钮（仅在有失败翻译时显示）
            Obx(() {
              if (controller.failedTranslations.isEmpty) {
                return const SizedBox.shrink();
              }
              return IconButton(
                icon: Badge(
                  label: Text('${controller.failedTranslations.length}'),
                  child: DrawIcon(StrokeIcons.refresh, color: s.warning.color),
                ),
                tooltip: '重试失败的翻译',
                onPressed: controller.retryAllFailedTranslations,
                iconSize: scaleW(20),
              );
            }),
            // Debug: 复制原始HTML按钮（仅在Debug模式显示）
            if (kDebugMode)
              IconButton(
                icon: DrawIcon(StrokeIcons.code, color: s.warning.color),
                tooltip: 'Debug: 复制原始HTML',
                onPressed: controller.copyOriginalHtmlToClipboard,
                iconSize: scaleW(20),
              ),
            IconButton(
              icon: DrawIcon(StrokeIcons.folderOpen),
              tooltip: '在文件管理器中显示',
              onPressed: controller.revealFileInFolder,
              iconSize: scaleW(20),
            ),
          ],
        ),

        // 第二行：搜索结果控制（仅在有搜索结果时显示）
        Obx(() {
          if (controller.searchMatches.isNotEmpty) {
            return Container(
              padding: EdgeInsets.only(top: m.kSpace4),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Container(
                    padding: EdgeInsets.symmetric(
                      horizontal: m.kSpace8,
                      vertical: m.kSpace4,
                    ),
                    decoration: BoxDecoration(
                      color: s.warning.container,
                      borderRadius: m.radius12,
                    ),
                    child: Text(
                      '${controller.selectedSearchIndex.value + 1}/${controller.searchMatches.length}',
                      style: AppTextStyles.role(
                        context,
                        fontSize: m.fontSize11,
                        color: s.warning.color,
                        weight: FontWeight.bold,
                      ),
                    ),
                  ),
                  SizedBox(width: m.kSpace4),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.arrowUpward),
                    onPressed: controller.previousSearchResult,
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(m.kSpace4),
                    constraints: const BoxConstraints(),
                  ),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.list),
                    onPressed: controller.openSearchResultsList,
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(m.kSpace4),
                    constraints: const BoxConstraints(),
                  ),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.arrowDownward),
                    onPressed: controller.nextSearchResult,
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(m.kSpace4),
                    constraints: const BoxConstraints(),
                  ),
                  IconButton(
                    icon: DrawIcon(StrokeIcons.close),
                    onPressed: controller.clearSearch,
                    iconSize: scaleW(16),
                    padding: EdgeInsets.all(m.kSpace4),
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
            );
          }
          return const SizedBox.shrink();
        }),
      ],
    );
  }

  /// 处理翻译按钮点击
  void _handleTranslateButton(BuildContext context) async {
    // 如果已开启自动翻译，点击后关闭
    if (controller.isAutoTranslateEnabled.value) {
      controller.toggleAutoTranslate();
      return;
    }

    // 如果未开启，点击后打开配置面板
    final result = await showDialog<bool>(
      context: context,
      builder: (context) =>
          Dialog(child: TranslationConfigPanel(viewModel: controller)),
    );

    // 如果用户确认了配置，开启自动翻译
    if (result == true && !controller.isAutoTranslateEnabled.value) {
      controller.toggleAutoTranslate();
    }
  }
}
