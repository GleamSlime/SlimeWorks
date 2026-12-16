library;

/// 漫画详情页加载骨架：与真实详情页共用 [MangaDetailLayout] 和共享组件，
/// 区块顺序、卡片层级、高度、间距、圆角保持一致。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/breakpoints.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/pages/manga/components/manga_comic_detail_layout.dart';

class MangaComicDetailSkeleton extends StatelessWidget {
  const MangaComicDetailSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);

    return AppSkeleton(
      child: SingleChildScrollView(
        key: const ValueKey('manga-detail-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // ── 头部卡片：封面 + 信息 + 互动按钮 ──
            Padding(
              padding: MangaDetailLayout.firstSectionPadding(),
              child: MangaDetailCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    MangaDetailHeaderFrame(
                      cover: MangaDetailCover(
                        child: SkeletonLine(
                          width: double.infinity,
                          height: double.infinity,
                          radius: m.radius12,
                        ),
                      ),
                      info: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          _SkeletonTextLine(
                            placeholder: Text(
                              '漫画标题占位',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: MangaDetailTextStyles.title(context),
                            ),
                            widthFactor: 0.78,
                            expand: true,
                          ),
                          SizedBox(height: m.kSpace8),
                          Row(
                            children: [
                              SkeletonCircle(size: scaleW(22)),
                              SizedBox(width: m.kSpace8),
                              Flexible(
                                child: _SkeletonTextLine(
                                  placeholder: Text(
                                    '创作者名称',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: MangaDetailTextStyles.creator(context),
                                  ),
                                  widthFactor: 0.72,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: m.kSpace4),
                          Wrap(
                            spacing: m.kSpace12,
                            runSpacing: m.kSpace4,
                            children: [
                              _SkeletonTextLine(
                                placeholder: Text(
                                  '作者: 漫画作者',
                                  style: MangaDetailTextStyles.author(context),
                                ),
                                widthFactor: 0.78,
                              ),
                              _SkeletonTextLine(
                                placeholder: Text(
                                  '汉化: 汉化组名称',
                                  style: MangaDetailTextStyles.metaSecondary(context),
                                ),
                                widthFactor: 0.72,
                              ),
                            ],
                          ),
                          SizedBox(height: m.kSpace12),
                          Wrap(
                            spacing: m.kSpace6,
                            runSpacing: m.kSpace6,
                            children: [
                              MangaDetailChip(
                                placeholder: true,
                                icon: StrokeIcons.photoLibrary,
                                label: '12 章',
                                style: MangaDetailTextStyles.chip(context),
                              ),
                              MangaDetailChip(
                                placeholder: true,
                                icon: StrokeIcons.image,
                                label: '345 页',
                                style: MangaDetailTextStyles.chip(context),
                              ),
                              MangaDetailChip(
                                placeholder: true,
                                icon: StrokeIcons.removeRedEye,
                                label: '50.7万',
                                style: MangaDetailTextStyles.chip(context),
                              ),
                              MangaDetailChip(
                                placeholder: true,
                                icon: StrokeIcons.checkCircleOutline,
                                label: '完结',
                                highlight: true,
                                style: MangaDetailTextStyles.chip(
                                  context,
                                  highlight: true,
                                ),
                              ),
                            ],
                          ),
                          SizedBox(height: m.kSpace8),
                          Wrap(
                            spacing: m.kSpace6,
                            runSpacing: m.kSpace6,
                            children: [
                              MangaDetailChip(
                                placeholder: true,
                                label: '分类标签',
                                highlight: true,
                                style: MangaDetailTextStyles.category(context),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(height: m.kSpace16),
                    Container(height: m.strokeHairline, color: s.hairline),
                    SizedBox(height: m.kSpace12),
                    Row(
                      children: [
                        Expanded(
                          child: MangaDetailActionButton(
                            placeholder: true,
                            icon: StrokeIcons.star,
                            label: '128',
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        Expanded(
                          child: MangaDetailActionButton(
                            placeholder: true,
                            icon: StrokeIcons.favoriteBorder,
                            label: '收藏',
                          ),
                        ),
                        SizedBox(width: m.kSpace8),
                        Expanded(
                          child: MangaDetailActionButton(
                            placeholder: true,
                            icon: StrokeIcons.comment,
                            label: '36',
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),

            // ── 简介卡片 ──
            Padding(
              padding: MangaDetailLayout.sectionGap(),
              child: MangaDetailCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        _SkeletonTextLine(
                          placeholder: Text(
                            '简介',
                            style: AppTextStyles.rowTitle(context),
                          ),
                          widthFactor: 1,
                        ),
                        const Spacer(),
                        _SkeletonTextLine(
                          placeholder: Text(
                            '展开',
                            style: MangaDetailTextStyles.expandAction(context),
                          ),
                          widthFactor: 0.7,
                        ),
                      ],
                    ),
                    SizedBox(height: m.kSpace8),
                    _SkeletonTextLine(
                      placeholder: Text(
                        '简介正文内容占位',
                        style: MangaDetailTextStyles.description(context),
                      ),
                      widthFactor: 1,
                      expand: true,
                    ),
                    _SkeletonTextLine(
                      placeholder: Text(
                        '简介正文内容占位',
                        style: MangaDetailTextStyles.description(context),
                      ),
                      widthFactor: 1,
                      expand: true,
                    ),
                    _SkeletonTextLine(
                      placeholder: Text(
                        '简介正文内容占位',
                        style: MangaDetailTextStyles.description(context),
                      ),
                      widthFactor: 0.62,
                      expand: true,
                    ),
                  ],
                ),
              ),
            ),

            // ── Tags + 元数据卡片 ──
            Padding(
              padding: MangaDetailLayout.sectionGap(),
              child: MangaDetailCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _SkeletonTextLine(
                      placeholder: Text(
                        'Tags',
                        style: AppTextStyles.sectionTitle(context),
                      ),
                      widthFactor: 1,
                    ),
                    SizedBox(height: m.kSpace10),
                    Wrap(
                      spacing: m.kSpace6,
                      runSpacing: m.kSpace6,
                      children: [
                        for (final label in const [
                          'Cosplay',
                          '标签名称',
                          '主题标签',
                          '风格标签',
                          '作者标签',
                          '其他内容',
                          '分类标签',
                        ])
                          MangaDetailChip(
                            placeholder: true,
                            label: label,
                            outlined: true,
                            padding: EdgeInsets.symmetric(
                              horizontal: m.kSpace10,
                              vertical: m.kSpace4,
                            ),
                            style: MangaDetailTextStyles.tag(context),
                          ),
                      ],
                    ),
                    SizedBox(height: m.kSpace16),
                    Container(height: m.strokeHairline, color: s.hairline),
                    SizedBox(height: m.kSpace12),
                    _SkeletonTextLine(
                      placeholder: Text(
                        'ID: 000000000000000000000000',
                        style: MangaDetailTextStyles.metadata(context),
                      ),
                      widthFactor: 0.82,
                    ),
                    _SkeletonTextLine(
                      placeholder: Text(
                        '上传时间: 2020-01-01',
                        style: MangaDetailTextStyles.metadata(context),
                      ),
                      widthFactor: 0.72,
                    ),
                    _SkeletonTextLine(
                      placeholder: Text(
                        '更新时间: 2020-01-01',
                        style: MangaDetailTextStyles.metadata(context),
                      ),
                      widthFactor: 0.72,
                    ),
                  ],
                ),
              ),
            ),

            // ── 章节标题 ──
            Padding(
              padding: MangaDetailLayout.chapterHeaderPadding(),
              child: const MangaDetailChapterHeader(placeholder: true),
            ),

            // ── 章节格子 ──
            Padding(
              padding: MangaDetailLayout.horizontalGap(),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final columns = gridColumnsFor(
                    constraints.maxWidth,
                    phone: 2,
                    tablet: 3,
                    desktop: 4,
                  );
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: EdgeInsets.zero,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: columns,
                      mainAxisSpacing: m.kSpace8,
                      crossAxisSpacing: m.kSpace8,
                      mainAxisExtent: m.kSpace40,
                    ),
                    itemCount: 8,
                    itemBuilder: (_, _) =>
                        const MangaDetailChapterButton(placeholder: true),
                  );
                },
              ),
            ),
            SizedBox(height: m.kSpace24),
          ],
        ),
      ),
    );
  }
}

/// 骨架文本行：占位文本负责撑出与真实文本相同的行高，[SkeletonMask] 负责色块。
class _SkeletonTextLine extends StatelessWidget {
  const _SkeletonTextLine({
    required this.placeholder,
    this.widthFactor = 0.72,
    this.expand = false,
  });

  final Widget placeholder;
  final double widthFactor;
  final bool expand;

  @override
  Widget build(BuildContext context) {
    final mask = SkeletonMask(
      widthFactor: widthFactor,
      placeholder: placeholder,
    );
    if (!expand) return mask;
    return SizedBox(width: double.infinity, child: mask);
  }
}
