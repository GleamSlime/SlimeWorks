import 'dart:async';
import 'dart:ui' as ui;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/feedback_portal.dart';
import 'package:slime_works/core/feedback/feedback_store.dart';
import 'package:slime_works/core/services/novel_annotation.dart';
import 'package:slime_works/core/theme/app_colors.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/novel_reader/components/reader_theme.dart';
import 'package:slime_works/view_models/novel_annotation_controller.dart';

const Duration _searchDebounce = Duration(milliseconds: 500);
const Duration _detailTransition = Duration(milliseconds: 300);
const int _noteLengthLimit = 1000;
const double _detailContentMaxWidth = 640;

mixin _LocalFeedback<T extends StatefulWidget> on State<T> {
  final _feedbackKey = GlobalKey();
  AppFeedback get feedback => AppFeedback.of(_feedbackKey.currentContext ?? context);
  Widget feedbackScope(Widget child) =>
      FeedbackScopeHost(owner: this, child: child);
  Widget get feedbackHost => Padding(
    padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace16),
    child: LocalFeedbackHost(key: _feedbackKey, owner: this),
  );
  @override
  void dispose() {
    FeedbackStore.instance.clearOwner(this);
    super.dispose();
  }
}

/// 全屏显示想法详情，保留正文标记入口的原有调用方式。
Future<void> showReaderAnnotationDetail(
  BuildContext context, {
  required NovelAnnotation annotation,
  required NovelAnnotationController controller,
  String Function(int chapterIndex)? chapterTitle,
  Future<void> Function(NovelAnnotation annotation)? onJump,
  VoidCallback? onClosePanel,
}) => showGeneralDialog<void>(
  context: context,
  useRootNavigator: false,
  barrierDismissible: true,
  barrierLabel: '关闭批注详情',
  barrierColor: Colors.transparent,
  transitionDuration: _detailTransition,
  pageBuilder: (context, animation, secondaryAnimation) =>
      _AnnotationDetailOverlay(
        annotation: annotation,
        controller: controller,
        chapterTitle: chapterTitle,
        onJump: onJump,
        onClosePanel: onClosePanel,
      ),
  transitionBuilder: (context, animation, secondaryAnimation, child) =>
      FadeTransition(opacity: animation, child: child),
);

/// 笔记与划线共用的全高底部面板。
Future<void> showReaderAnnotationPanel(
  BuildContext context, {
  required NovelAnnotationController controller,
  required String Function(int chapterIndex) chapterTitle,
  required Future<void> Function(NovelAnnotation annotation) onJump,
  Color paperColor = AppReaderPaper.snow,
  VoidCallback? onClose,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierLabel: '关闭笔记与划线',
    builder: (context) => ReaderPaperTheme(
      paperColor: paperColor,
      child: AnimatedPadding(
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        padding: EdgeInsets.only(
          bottom: MediaQuery.viewInsetsOf(context).bottom,
        ),
        child: FractionallySizedBox(
          heightFactor: 1,
          child: ReaderAnnotationPanel(
            controller: controller,
            chapterTitle: chapterTitle,
            onJump: onJump,
            paperColor: paperColor,
            onClose: onClose ?? () => Navigator.of(context).pop(),
          ),
        ),
      ),
    ),
  );
}

class ReaderAnnotationPanel extends StatefulWidget {
  final NovelAnnotationController controller;
  final String Function(int chapterIndex) chapterTitle;
  final Future<void> Function(NovelAnnotation annotation) onJump;
  final Color paperColor;
  final VoidCallback? onClose;

  const ReaderAnnotationPanel({
    super.key,
    required this.controller,
    required this.chapterTitle,
    required this.onJump,
    this.paperColor = AppReaderPaper.snow,
    this.onClose,
  });

  @override
  State<ReaderAnnotationPanel> createState() => _ReaderAnnotationPanelState();
}

class _ReaderAnnotationPanelState extends State<ReaderAnnotationPanel>
    with SingleTickerProviderStateMixin, _LocalFeedback<ReaderAnnotationPanel> {
  late final TabController _tabController;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchTimer;
  String _searchKeywords = '';

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(_onTabChanged);
    unawaited(widget.controller.load().catchError((Object _) {}));
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _searchController.dispose();
    _tabController.dispose();
    super.dispose();
  }

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    // 输入时立即刷新取消按钮，列表仍按 RK 的节奏防抖过滤。
    setState(() {});
    _searchTimer = Timer(_searchDebounce, () {
      if (mounted) setState(() => _searchKeywords = value);
    });
  }

  void _cancelSearch() {
    _searchTimer?.cancel();
    _searchController.clear();
    FocusScope.of(context).unfocus();
    setState(() => _searchKeywords = '');
  }

  List<_ChapterAnnotations> _chapterGroups({required bool notes}) {
    final keyword = _searchKeywords.trim().toLowerCase();
    final grouped = <int, List<NovelAnnotation>>{};
    for (final annotation in widget.controller.annotations) {
      final isNote = annotation.kind == NovelAnnotationKind.thought;
      if (isNote != notes) continue;
      if (keyword.isNotEmpty) {
        final title = widget.chapterTitle(annotation.chapterIndex);
        final haystack = '${annotation.note ?? ''}\n${annotation.quote}\n$title'
            .toLowerCase();
        if (!haystack.contains(keyword)) continue;
      }
      grouped.putIfAbsent(annotation.chapterIndex, () => []).add(annotation);
    }
    final chapters = grouped.keys.toList()..sort();
    return [
      for (final chapterIndex in chapters)
        _ChapterAnnotations(
          chapterIndex: chapterIndex,
          title: widget.chapterTitle(chapterIndex),
          annotations: grouped[chapterIndex]!,
        ),
    ];
  }

  Future<void> _openDetail(NovelAnnotation annotation) {
    return showReaderAnnotationDetail(
      context,
      annotation: annotation,
      controller: widget.controller,
      chapterTitle: widget.chapterTitle,
      onJump: widget.onJump,
      onClosePanel: widget.onClose,
    );
  }

  Future<void> _editThought(NovelAnnotation annotation) async {
    await _showAnnotationEditor(context, annotation, widget.controller);
  }

  Future<void> _jump(NovelAnnotation annotation) async {
    final navigator = Navigator.of(context);
    if (widget.onClose != null) {
      widget.onClose!();
    } else {
      navigator.pop();
    }
    try {
      await widget.onJump(annotation);
    } catch (error) {
      if (navigator.context.mounted) AppFeedback.error('操作失败：$error');
    }
  }

  Future<bool> _perform(Future<void> Function() action) async {
    try {
      await action();
      return true;
    } catch (error) {
      if (mounted) feedback.errorLocal('操作失败：$error');
      return false;
    }
  }

  Future<void> _delete(NovelAnnotation annotation) async {
    final success = await _perform(
      () => widget.controller.delete(annotation.id),
    );
    if (!success || !mounted) return;
    feedback.successLocal('已删除');
  }

  Future<void> _changeColor(NovelAnnotation annotation, int color) async {
    await _perform(
      () => widget.controller.updateColor(
        annotationId: annotation.id,
        color: color,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return feedbackScope(ClipRRect(
      borderRadius: BorderRadius.zero,
      child: Material(
        color: widget.paperColor,
        child: SafeArea(
          top: false,
          child: Column(
            children: [
              feedbackHost,
              _SheetDragHandle(color: semantic.borderStrong),
              _AnnotationSearchBar(
                controller: _searchController,
                showCancel:
                    _searchKeywords.isNotEmpty ||
                    _searchController.text.isNotEmpty,
                onChanged: _onSearchChanged,
                onCancel: _cancelSearch,
              ),
              SizedBox(height: metrics.kSpace10),
              TabBar(
                controller: _tabController,
                isScrollable: true,
                tabAlignment: TabAlignment.center,
                labelColor: semantic.textPrimary,
                unselectedLabelColor: semantic.textTertiary,
                labelStyle: AppTextStyles.role(
                  context,
                  fontSize: metrics.fontSize16,
                  color: semantic.textPrimary,
                  weight: FontWeight.w600,
                ),
                unselectedLabelStyle: AppTextStyles.role(
                  context,
                  fontSize: metrics.fontSize16,
                  color: semantic.textTertiary,
                ),
                indicator: _ReaderNoteIndicator(semantic.accent),
                indicatorSize: TabBarIndicatorSize.label,
                padding: EdgeInsets.zero,
                dividerColor: Colors.transparent,
                overlayColor: WidgetStatePropertyAll(Colors.transparent),
                tabs: const [
                  Tab(text: '笔记'),
                  Tab(text: '划线'),
                ],
              ),
              SizedBox(height: metrics.kSpace4),
              Expanded(
                child: Obx(() {
                  if (widget.controller.isLoading.value) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final error = widget.controller.errorMessage.value;
                  if (error.isNotEmpty) {
                    return _PanelMessage(
                      icon: StrokeIcons.error,
                      title: '加载失败',
                      detail: error,
                      actionLabel: '重试',
                      onAction: widget.controller.load,
                    );
                  }
                  final notes = _tabController.index == 0;
                  final chapters = _chapterGroups(notes: notes);
                  if (chapters.isEmpty) {
                    return _PanelMessage(
                      icon: StrokeIcons.searchOff,
                      title: _searchKeywords.isEmpty
                          ? (notes ? '暂无笔记' : '暂无划线')
                          : '没有匹配的内容',
                      detail: _searchKeywords.isEmpty
                          ? (notes ? '选择正文写想法，记录阅读灵感' : '选择正文添加划线或书签')
                          : '试试其他关键词',
                    );
                  }
                  final enabled = !widget.controller.isWorking.value;
                  return ListView.builder(
                    key: PageStorageKey(notes),
                    padding: EdgeInsets.symmetric(
                      horizontal: metrics.kSpace16,
                      vertical: metrics.kSpace16,
                    ),
                    itemCount: chapters.length,
                    itemBuilder: (context, index) {
                      final chapter = chapters[index];
                      return Column(
                        key: ValueKey('chapter-${chapter.chapterIndex}-$notes'),
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Padding(
                            padding: EdgeInsets.only(bottom: metrics.kSpace10),
                            child: Text(
                              chapter.title,
                              style: AppTextStyles.role(
                                context,
                                fontSize: metrics.fontSize16,
                                color: semantic.textPrimary,
                                weight: FontWeight.w600,
                              ),
                            ),
                          ),
                          for (final annotation in chapter.annotations)
                            if (notes)
                              _ThoughtCard(
                                annotation: annotation,
                                chapterTitle: chapter.title,
                                keyword: _searchKeywords,
                                enabled: enabled,
                                onOpenDetail: () => _openDetail(annotation),
                                onJump: () => _jump(annotation),
                                onEdit: () => _editThought(annotation),
                                onDelete: () => _delete(annotation),
                              )
                            else
                              _UnderlineCard(
                                annotation: annotation,
                                chapterTitle: chapter.title,
                                keyword: _searchKeywords,
                                enabled: enabled,
                                onJump: () => _jump(annotation),
                                onOpenDetail: () => _openDetail(annotation),
                                onChangeColor: (color) =>
                                    _changeColor(annotation, color),
                                onDelete: () => _delete(annotation),
                              ),
                          SizedBox(height: metrics.kSpace12),
                        ],
                      );
                    },
                  );
                }),
              ),
            ],
          ),
        ),
      ),
    ));
  }
}

class _ChapterAnnotations {
  const _ChapterAnnotations({
    required this.chapterIndex,
    required this.title,
    required this.annotations,
  });

  final int chapterIndex;
  final String title;
  final List<NovelAnnotation> annotations;
}

class _SheetDragHandle extends StatelessWidget {
  const _SheetDragHandle({required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: EdgeInsets.only(
          top: AppTheme.metrics.kSpace12,
          bottom: AppTheme.metrics.kSpace8,
        ),
        child: Container(
          width: scaleW(36),
          height: scaleH(4),
          decoration: BoxDecoration(
            color: color,
            borderRadius: AppTheme.metrics.radiusPill,
          ),
        ),
      ),
    );
  }
}

class _AnnotationSearchBar extends StatelessWidget {
  const _AnnotationSearchBar({
    required this.controller,
    required this.showCancel,
    required this.onChanged,
    required this.onCancel,
  });

  final TextEditingController controller;
  final bool showCancel;
  final ValueChanged<String> onChanged;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.only(
        left: metrics.kSpace16,
        right: showCancel ? metrics.kSpace8 : metrics.kSpace16,
      ),
      child: Container(
        height: scaleH(36),
        decoration: BoxDecoration(
          color: semantic.surfaceSunken,
          borderRadius: metrics.radius32,
        ),
        clipBehavior: Clip.hardEdge,
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: controller,
                onChanged: onChanged,
                textInputAction: TextInputAction.search,
                textAlignVertical: TextAlignVertical.center,
                style: AppTextStyles.role(
                  context,
                  fontSize: metrics.fontSize14,
                  color: semantic.textPrimary,
                ),
                decoration: InputDecoration(
                  hintText: '搜索本书内容',
                  isDense: true,
                  filled: false,
                  border: InputBorder.none,
                  enabledBorder: InputBorder.none,
                  focusedBorder: InputBorder.none,
                  contentPadding: EdgeInsets.zero,
                  prefixIcon: Padding(
                    padding: EdgeInsets.only(
                      left: metrics.kSpace12,
                      right: metrics.kSpace4,
                    ),
                    child: DrawIcon(
                      StrokeIcons.search,
                      size: metrics.iconSize16,
                      color: semantic.textTertiary,
                    ),
                  ),
                  prefixIconConstraints: const BoxConstraints(),
                  hintStyle: AppTextStyles.role(
                    context,
                    fontSize: metrics.fontSize14,
                    color: semantic.textTertiary,
                  ),
                ),
              ),
            ),
            if (showCancel) ...[
              SizedBox(
                height: scaleH(20),
                child: VerticalDivider(
                  width: scaleW(1),
                  color: semantic.hairline,
                ),
              ),
              TextButton(
                onPressed: onCancel,
                style: TextButton.styleFrom(
                  minimumSize: Size(scaleW(0), scaleH(36)),
                  padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16),
                  foregroundColor: semantic.textTertiary,
                ),
                child: Text(
                  '取消',
                  style: AppTextStyles.role(
                    context,
                    fontSize: metrics.fontSize12,
                    color: semantic.textTertiary,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PanelMessage extends StatelessWidget {
  const _PanelMessage({
    required this.icon,
    required this.title,
    required this.detail,
    this.actionLabel,
    this.onAction,
  });

  final StrokeIcon icon;
  final String title;
  final String detail;
  final String? actionLabel;
  final Future<void> Function()? onAction;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Center(
      child: Padding(
        padding: EdgeInsets.all(metrics.kSpace24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            DrawIcon(
              icon,
              size: metrics.iconSize48,
              color: semantic.textDisabled,
              trigger: StrokeTrigger.none,
            ),
            SizedBox(height: metrics.kSpace12),
            Text(title, style: AppTextStyles.body(context)),
            SizedBox(height: metrics.kSpace4),
            Text(
              detail,
              textAlign: TextAlign.center,
              style: AppTextStyles.caption(context),
            ),
            if (actionLabel != null && onAction != null) ...[
              SizedBox(height: metrics.kSpace16),
              FilledButton(onPressed: onAction, child: Text(actionLabel!)),
            ],
          ],
        ),
      ),
    );
  }
}

class _ThoughtCard extends StatelessWidget {
  const _ThoughtCard({
    required this.annotation,
    required this.chapterTitle,
    required this.keyword,
    required this.enabled,
    required this.onOpenDetail,
    required this.onJump,
    required this.onEdit,
    required this.onDelete,
  });

  final NovelAnnotation annotation;
  final String chapterTitle;
  final String keyword;
  final bool enabled;
  final VoidCallback onOpenDetail;
  final VoidCallback onJump;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final note = annotation.note?.trim() ?? '';
    return Padding(
      padding: EdgeInsets.only(bottom: metrics.kSpace12),
      child: Material(
        color: semantic.surfaceRaised,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: metrics.radius8,
          side: BorderSide(
            color: semantic.hairline,
            width: metrics.strokeHairline,
          ),
        ),
        child: InkWell(
          onTap: enabled ? onOpenDetail : null,
          child: Padding(
            padding: EdgeInsets.all(metrics.kSpace16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _HighlightedText(
                  text: note.isEmpty ? '暂无想法内容' : note,
                  keyword: keyword,
                  maxLines: 3,
                  style: AppTextStyles.role(
                    context,
                    fontSize: metrics.fontSize14,
                    color: note.isEmpty
                        ? semantic.textTertiary
                        : semantic.textPrimary,
                    height: 1.6,
                  ),
                ),
                SizedBox(height: metrics.kSpace12),
                Material(
                  color: semantic.surfaceSunken,
                  clipBehavior: Clip.antiAlias,
                  shape: RoundedRectangleBorder(borderRadius: metrics.radius8),
                  child: InkWell(
                    onTap: enabled ? onJump : null,
                    child: Container(
                      width: double.infinity,
                      padding: EdgeInsets.all(metrics.kSpace12),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _HighlightedText(
                              text: annotation.quote,
                              keyword: keyword,
                              maxLines: 3,
                              style: AppTextStyles.role(
                                context,
                                fontSize: metrics.fontSize13,
                                color: semantic.textTertiary,
                                height: 1.5,
                              ),
                            ),
                          ),
                          SizedBox(width: metrics.kSpace8),
                          Padding(
                            padding: EdgeInsets.only(top: metrics.kSpace2),
                            child: DrawIcon(
                              StrokeIcons.chevronRight,
                              size: metrics.iconSize16,
                              color: semantic.textTertiary,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                SizedBox(height: metrics.kSpace10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _formatDate(annotation.updatedAt),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyles.caption(context),
                      ),
                    ),
                    _CardAction(
                      icon: StrokeIcons.edit,
                      label: '编辑想法',
                      enabled: enabled,
                      onTap: onEdit,
                    ),
                    SizedBox(width: metrics.kSpace4),
                    _CardAction(
                      icon: StrokeIcons.delete,
                      label: '删除想法',
                      enabled: enabled,
                      onTap: onDelete,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _UnderlineCard extends StatelessWidget {
  const _UnderlineCard({
    required this.annotation,
    required this.chapterTitle,
    required this.keyword,
    required this.enabled,
    required this.onJump,
    required this.onOpenDetail,
    required this.onChangeColor,
    required this.onDelete,
  });

  final NovelAnnotation annotation;
  final String chapterTitle;
  final String keyword;
  final bool enabled;
  final VoidCallback onJump;
  final VoidCallback onOpenDetail;
  final ValueChanged<int> onChangeColor;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final isBookmark = annotation.kind == NovelAnnotationKind.bookmark;
    return Padding(
      padding: EdgeInsets.only(bottom: metrics.kSpace12),
      child: Material(
        color: semantic.surfaceRaised,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: metrics.radius6,
          side: BorderSide(
            color: semantic.hairline,
            width: metrics.strokeHairline,
          ),
        ),
        child: InkWell(
          onTap: enabled ? onJump : null,
          child: Padding(
            padding: EdgeInsets.all(metrics.kSpace12),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (isBookmark)
                  Padding(
                    padding: EdgeInsets.only(
                      top: metrics.kSpace2,
                      right: metrics.kSpace12,
                    ),
                    child: DrawIcon(
                      StrokeIcons.bookmark,
                      size: metrics.iconSize16,
                      color: Color(annotation.color),
                    ),
                  )
                else
                  Container(
                    width: metrics.kSpace4,
                    height: scaleH(16),
                    margin: EdgeInsets.only(
                      top: metrics.kSpace3,
                      right: metrics.kSpace12,
                    ),
                    decoration: BoxDecoration(
                      color: Color(annotation.color),
                      borderRadius: metrics.radiusPill,
                    ),
                  ),
                Expanded(
                  child: _HighlightedText(
                    text: annotation.quote,
                    keyword: keyword,
                    maxLines: 3,
                    style: AppTextStyles.role(
                      context,
                      fontSize: metrics.fontSize14,
                      color: semantic.textPrimary,
                      height: 1.6,
                    ),
                  ),
                ),
                PopupMenuButton<String>(
                  key: ValueKey('annotation-menu-${annotation.id}'),
                  enabled: enabled,
                  tooltip: '更多操作',
                  icon: DrawIcon(
                    StrokeIcons.dots,
                    size: metrics.iconSize20,
                    color: semantic.textTertiary,
                  ),
                  onSelected: (value) {
                    if (value == 'detail') {
                      onOpenDetail();
                    } else if (value == 'delete') {
                      onDelete();
                    } else if (value.startsWith('color:')) {
                      onChangeColor(
                        ReaderAnnotationColors
                            .palette[int.parse(value.substring(6))]
                            .toARGB32(),
                      );
                    }
                  },
                  itemBuilder: (_) => [
                    PopupMenuItem(
                      value: 'detail',
                      child: Text('查看${annotation.kind.label}详情'),
                    ),
                    if (!isBookmark)
                      for (
                        var index = 0;
                        index < ReaderAnnotationColors.palette.length;
                        index++
                      )
                        PopupMenuItem(
                          value: 'color:$index',
                          child: Row(
                            children: [
                              Container(
                                width: metrics.kSpace16,
                                height: metrics.kSpace16,
                                decoration: BoxDecoration(
                                  color: ReaderAnnotationColors.palette[index],
                                  shape: BoxShape.circle,
                                ),
                              ),
                              SizedBox(width: metrics.kSpace8),
                              Text(ReaderAnnotationColors.names[index]),
                            ],
                          ),
                        ),
                    const PopupMenuItem(value: 'delete', child: Text('删除')),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _CardAction extends StatelessWidget {
  const _CardAction({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
  });

  final StrokeIcon icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: enabled ? onTap : null,
      tooltip: label,
      padding: EdgeInsets.all(AppTheme.metrics.kSpace6),
      constraints: BoxConstraints.tightFor(
        width: AppTheme.metrics.kSpace32,
        height: AppTheme.metrics.kSpace32,
      ),
      icon: DrawIcon(
        icon,
        size: AppTheme.metrics.iconSize16,
        color: AppSemantic.of(context).textTertiary,
      ),
    );
  }
}

class _AnnotationDetailOverlay extends StatefulWidget {
  const _AnnotationDetailOverlay({
    required this.annotation,
    required this.controller,
    required this.chapterTitle,
    required this.onJump,
    required this.onClosePanel,
  });

  final NovelAnnotation annotation;
  final NovelAnnotationController controller;
  final String Function(int chapterIndex)? chapterTitle;
  final Future<void> Function(NovelAnnotation annotation)? onJump;
  final VoidCallback? onClosePanel;

  @override
  State<_AnnotationDetailOverlay> createState() =>
      _AnnotationDetailOverlayState();
}

class _AnnotationDetailOverlayState extends State<_AnnotationDetailOverlay>
    with _LocalFeedback<_AnnotationDetailOverlay> {
  late NovelAnnotation _annotation = widget.annotation;
  double _dragOffset = 0;
  bool _quoteExpanded = false;
  bool _working = false;

  void _close() => Navigator.of(context).pop();

  void _handleDragUpdate(DragUpdateDetails details) {
    final delta = details.primaryDelta ?? 0;
    if (delta > 0) setState(() => _dragOffset += delta);
  }

  void _handleDragEnd(DragEndDetails details) {
    final threshold = MediaQuery.sizeOf(context).height * 0.15;
    if (_dragOffset > threshold || (details.primaryVelocity ?? 0) > 600) {
      _close();
    } else {
      setState(() => _dragOffset = 0);
    }
  }

  Future<void> _copyQuote() async {
    await Clipboard.setData(ClipboardData(text: _annotation.quote));
    if (!mounted) return;
    feedback.successLocal('已复制引用');
  }

  Future<void> _edit() async {
    if (_working) return;
    final saved = await _showAnnotationEditor(
      context,
      _annotation,
      widget.controller,
    );
    if (saved != null && mounted) setState(() => _annotation = saved);
  }

  Future<void> _delete() async {
    if (_working) return;
    setState(() => _working = true);
    try {
      await widget.controller.delete(_annotation.id);
      if (mounted) _close();
    } catch (error) {
      if (mounted) feedback.errorLocal('操作失败：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _changeColor(int color) async {
    if (_working) return;
    setState(() => _working = true);
    try {
      final saved = await widget.controller.updateColor(
        annotationId: _annotation.id,
        color: color,
      );
      if (mounted) setState(() => _annotation = saved);
    } catch (error) {
      if (mounted) feedback.errorLocal('操作失败：$error');
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  Future<void> _showColors() async {
    final color = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (context) => _AnnotationColorPicker(selected: _annotation.color),
    );
    if (color != null && mounted) await _changeColor(color);
  }

  Future<void> _jump() async {
    final onJump = widget.onJump;
    if (onJump == null || _working) return;
    final navigator = Navigator.of(context);
    navigator.pop();
    widget.onClosePanel?.call();
    try {
      await onJump(_annotation);
    } catch (error) {
      if (navigator.context.mounted) AppFeedback.error('操作失败：$error');
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    return feedbackScope(SizedBox.expand(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _close,
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(
            sigmaX: semantic.glassBlur,
            sigmaY: semantic.glassBlur,
          ),
          child: ColoredBox(
            color: Colors.black.withValues(alpha: semantic.isDark ? 0.7 : 0.4),
            child: _buildContent(),
          ),
        ),
      ),
    ));
  }

  Widget _buildContent() {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return GestureDetector(
      // 拦截内容区点击，避免穿透到后面的书页；面板本身不响应点击动作。
      onTap: () {},
      child: Material(
        color: Colors.transparent,
        child: Transform.translate(
          offset: Offset(0, _dragOffset),
          child: Stack(
            children: [
              Positioned.fill(
                child: SingleChildScrollView(
                  padding: EdgeInsets.symmetric(
                    horizontal: metrics.kSpace16,
                    vertical: metrics.kSpace20,
                  ),
                  child: Center(
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        maxWidth: scaleW(_detailContentMaxWidth),
                      ),
                      child: GestureDetector(
                        onTap: () {},
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Center(
                              child: Text(
                                switch (_annotation.kind) {
                                  NovelAnnotationKind.bookmark => '书签',
                                  NovelAnnotationKind.highlight => '划线',
                                  NovelAnnotationKind.thought => '想法',
                                },
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: metrics.fontSize16,
                                  color: semantic.onMedia,
                                  weight: FontWeight.w600,
                                ),
                              ),
                            ),
                            SizedBox(height: scaleH(60)),
                            _buildQuoteCard(),
                            SizedBox(height: metrics.kSpace16),
                            _buildNoteCard(),
                            SizedBox(height: scaleH(80)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(top: scaleH(48), left: metrics.kSpace16, right: metrics.kSpace16, child: feedbackHost),
              Positioned(
                top: 0,
                left: 0,
                right: 0,
                child: SafeArea(
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onVerticalDragUpdate: _handleDragUpdate,
                    onVerticalDragEnd: _handleDragEnd,
                    child: Center(
                      child: Padding(
                        padding: EdgeInsets.symmetric(
                          vertical: metrics.kSpace14,
                        ),
                        child: Container(
                          width: scaleW(36),
                          height: scaleH(4),
                          decoration: BoxDecoration(
                            color: semantic.onMedia.withValues(alpha: 0.4),
                            borderRadius: metrics.radiusPill,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                bottom: scaleW(10),
                left: 0,
                right: 0,
                child: SafeArea(
                  child: Center(
                    child: Container(
                      width: metrics.iconSize44,
                      height: metrics.iconSize44,
                      margin: EdgeInsets.only(bottom: scaleH(20)),
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.black.withValues(alpha: 0.8),
                      ),
                      child: IconButton(
                        onPressed: _close,
                        tooltip: '关闭详情',
                        color: semantic.onMedia,
                        icon: DrawIcon(
                          StrokeIcons.close,
                          size: metrics.iconSize22,
                          color: semantic.onMedia,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildQuoteCard() {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final chapterTitle = widget.chapterTitle?.call(_annotation.chapterIndex);
    final actions = <Widget>[
      _buildAction(StrokeIcons.copy, '复制', _copyQuote),
      if (widget.onJump != null)
        _buildAction(StrokeIcons.centerFocusStrong, '定位', _jump),
      if (_annotation.kind != NovelAnnotationKind.bookmark)
        _buildAction(StrokeIcons.palette, '颜色', _showColors),
      if (_annotation.kind == NovelAnnotationKind.thought)
        _buildAction(StrokeIcons.edit, '编辑', _edit),
      _buildAction(StrokeIcons.delete, '删除', _delete),
    ];
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(metrics.kSpace16),
      decoration: BoxDecoration(
        color: semantic.immersivePanel,
        borderRadius: metrics.radius16,
        border: Border.all(
          color: semantic.immersiveBorder,
          width: metrics.strokeHairline,
        ),
      ),
      child: Column(
        children: [
          if (chapterTitle != null && chapterTitle.isNotEmpty)
            Padding(
              padding: EdgeInsets.only(bottom: metrics.kSpace12),
              child: Row(
                children: [
                  DrawIcon(
                    switch (_annotation.kind) {
                      NovelAnnotationKind.bookmark => StrokeIcons.bookmark,
                      NovelAnnotationKind.highlight => StrokeIcons.edit,
                      NovelAnnotationKind.thought => StrokeIcons.note,
                    },
                    size: metrics.iconSize16,
                    color: semantic.onMediaTertiary,
                  ),
                  SizedBox(width: metrics.kSpace6),
                  Expanded(
                    child: Text(
                      chapterTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.role(
                        context,
                        fontSize: metrics.fontSize12,
                        color: semantic.onMediaTertiary,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Text(
                  _annotation.quote,
                  maxLines: _quoteExpanded ? null : 2,
                  overflow: _quoteExpanded ? null : TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: metrics.fontSize14,
                    color: semantic.onMediaSecondary,
                    height: 1.6,
                  ),
                ),
              ),
              IconButton(
                onPressed: () =>
                    setState(() => _quoteExpanded = !_quoteExpanded),
                tooltip: _quoteExpanded ? '收起原文' : '展开原文',
                padding: EdgeInsets.all(metrics.kSpace4),
                constraints: BoxConstraints.tightFor(
                  width: metrics.kSpace24,
                  height: metrics.kSpace24,
                ),
                icon: AnimatedRotation(
                  turns: _quoteExpanded ? 0.5 : 0,
                  duration: const Duration(milliseconds: 200),
                  child: DrawIcon(
                    StrokeIcons.expandMore,
                    size: metrics.iconSize16,
                    color: semantic.onMedia,
                  ),
                ),
              ),
            ],
          ),
          Divider(
            color: semantic.onMedia.withValues(alpha: 0.1),
            height: metrics.kSpace32,
          ),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: actions,
          ),
        ],
      ),
    );
  }

  Widget _buildAction(StrokeIcon icon, String label, VoidCallback onTap) {
    final semantic = AppSemantic.of(context);
    return Expanded(
      child: InkWell(
        onTap: _working ? null : onTap,
        borderRadius: AppTheme.metrics.radiusControl,
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace6),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              DrawIcon(
                icon,
                size: AppTheme.metrics.iconSize16,
                color: _working ? semantic.onMediaFaint : semantic.onMedia,
              ),
              SizedBox(height: AppTheme.metrics.kSpace4),
              Text(
                label,
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize11,
                  color: _working ? semantic.onMediaFaint : semantic.onMedia,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNoteCard() {
    final note = _annotation.note?.trim() ?? '';
    if (note.isEmpty) return const SizedBox.shrink();
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(metrics.kSpace16),
      decoration: BoxDecoration(
        color: semantic.immersivePanel,
        borderRadius: metrics.radius16,
        border: Border.all(
          color: semantic.immersiveBorder,
          width: metrics.strokeHairline,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            note,
            style: AppTextStyles.role(
              context,
              fontSize: metrics.fontSize14,
              color: semantic.onMedia,
              height: 1.7,
            ),
          ),
          if (_annotation.kind == NovelAnnotationKind.thought) ...[
            SizedBox(height: metrics.kSpace16),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(
                  onPressed: _working ? null : _edit,
                  style: TextButton.styleFrom(
                    foregroundColor: semantic.onMedia,
                  ),
                  child: const Text('编辑想法'),
                ),
                SizedBox(width: metrics.kSpace8),
                TextButton(
                  onPressed: _working ? null : _delete,
                  style: TextButton.styleFrom(
                    foregroundColor: semantic.onMedia,
                  ),
                  child: const Text('删除'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _AnnotationColorPicker extends StatelessWidget {
  const _AnnotationColorPicker({required this.selected});

  final int selected;

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    return SafeArea(
      child: Material(
        color: semantic.surfaceRaised,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(
            top: metrics.radiusOverlay.topLeft,
          ),
        ),
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            metrics.kSpace16,
            metrics.kSpace20,
            metrics.kSpace16,
            metrics.kSpace24,
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('批注颜色', style: AppTextStyles.sectionTitle(context)),
              SizedBox(height: metrics.kSpace20),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                children: [
                  for (
                    var index = 0;
                    index < ReaderAnnotationColors.palette.length;
                    index++
                  )
                    _ColorChoice(
                      color: ReaderAnnotationColors.palette[index],
                      label: ReaderAnnotationColors.names[index],
                      selected:
                          selected ==
                          ReaderAnnotationColors.palette[index].toARGB32(),
                      onTap: () => Navigator.of(
                        context,
                      ).pop(ReaderAnnotationColors.palette[index].toARGB32()),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ColorChoice extends StatelessWidget {
  const _ColorChoice({
    required this.color,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final metrics = AppTheme.metrics;
    return InkWell(
      onTap: onTap,
      borderRadius: metrics.radiusControl,
      child: SizedBox(
        width: scaleW(56),
        child: Column(
          children: [
            Container(
              width: metrics.kSpace32,
              height: metrics.kSpace32,
              decoration: BoxDecoration(
                color: color,
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected
                      ? AppSemantic.of(context).textPrimary
                      : Colors.transparent,
                  width: metrics.strokeRegular,
                ),
              ),
              child: selected
                  ? Icon(
                      Icons.check,
                      size: metrics.iconSize16,
                      color: AppSemantic.of(context).onMediaInk,
                    )
                  : null,
            ),
            SizedBox(height: metrics.kSpace6),
            Text(label, style: AppTextStyles.caption(context)),
          ],
        ),
      ),
    );
  }
}

Future<NovelAnnotation?> showReaderThoughtComposer(
  BuildContext context, {
  required String quote,
  required int color,
  required Future<NovelAnnotation?> Function(String note, int color) onSave,
}) {
  return showModalBottomSheet<NovelAnnotation>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierLabel: '关闭想法编辑',
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.88,
      child: _AnnotationEditor(
        quote: quote,
        initialColor: color,
        onCreate: onSave,
      ),
    ),
  );
}

Future<NovelAnnotation?> _showAnnotationEditor(
  BuildContext context,
  NovelAnnotation annotation,
  NovelAnnotationController controller,
) {
  return showModalBottomSheet<NovelAnnotation>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    showDragHandle: false,
    backgroundColor: Colors.transparent,
    barrierLabel: '关闭想法编辑',
    builder: (context) => FractionallySizedBox(
      heightFactor: 0.88,
      child: _AnnotationEditor(annotation: annotation, controller: controller),
    ),
  );
}

class _AnnotationEditor extends StatefulWidget {
  const _AnnotationEditor({
    this.annotation,
    this.controller,
    this.quote,
    this.initialColor,
    this.onCreate,
  });

  final NovelAnnotation? annotation;
  final NovelAnnotationController? controller;
  final String? quote;
  final int? initialColor;
  final Future<NovelAnnotation?> Function(String note, int color)? onCreate;

  @override
  State<_AnnotationEditor> createState() => _AnnotationEditorState();
}

class _AnnotationEditorState extends State<_AnnotationEditor>
    with _LocalFeedback<_AnnotationEditor> {
  late final TextEditingController _textController = TextEditingController(
    text: widget.annotation?.note ?? '',
  );
  bool _saving = false;
  late int _color =
      widget.initialColor ?? widget.annotation?.color ?? 0xFFEC5764;

  @override
  void dispose() {
    _textController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final text = _textController.text.trim();
    if (text.isEmpty || _saving) return;
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      final saved = widget.onCreate != null
          ? await widget.onCreate!(text, _color)
          : await widget.controller!.updateThought(
              annotationId: widget.annotation!.id,
              note: text,
            );
      if (mounted) Navigator.of(context).pop(saved);
    } catch (error) {
      if (mounted) feedback.errorLocal('保存失败：$error');
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final semantic = AppSemantic.of(context);
    final metrics = AppTheme.metrics;
    final text = _textController.text;
    return feedbackScope(ClipRRect(
      borderRadius: BorderRadius.vertical(top: metrics.radiusOverlay.topLeft),
      child: Material(
        color: semantic.surfaceRaised,
        child: SafeArea(
          top: false,
          child: Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.viewInsetsOf(context).bottom,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SheetDragHandle(color: semantic.borderStrong),
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16),
                  child: Text(
                    widget.onCreate == null ? '编辑想法' : '写想法',
                    style: AppTextStyles.sectionTitle(context),
                  ),
                ),
                feedbackHost,
                if ((widget.annotation?.quote.isNotEmpty ?? false) ||
                    (widget.quote?.isNotEmpty ?? false)) ...[
                  Container(
                    width: double.infinity,
                    margin: EdgeInsets.fromLTRB(
                      metrics.kSpace16,
                      metrics.kSpace12,
                      metrics.kSpace16,
                      metrics.kSpace8,
                    ),
                    padding: EdgeInsets.all(metrics.kSpace12),
                    constraints: BoxConstraints(maxHeight: scaleH(120)),
                    decoration: BoxDecoration(
                      color: semantic.surfaceSunken,
                      borderRadius: metrics.radius8,
                    ),
                    child: SingleChildScrollView(
                      child: Text(
                        widget.annotation?.quote ?? widget.quote ?? '',
                        style: AppTextStyles.role(
                          context,
                          fontSize: metrics.fontSize14,
                          color: semantic.textTertiary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ],
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: metrics.kSpace16),
                    child: TextField(
                      controller: _textController,
                      autofocus: true,
                      minLines: 3,
                      maxLines: 8,
                      maxLength: _noteLengthLimit,
                      inputFormatters: [
                        LengthLimitingTextInputFormatter(_noteLengthLimit),
                      ],
                      onChanged: (_) => setState(() {}),
                      style: AppTheme.fieldTextStyle,
                      decoration: InputDecoration(
                        border: InputBorder.none,
                        enabledBorder: InputBorder.none,
                        focusedBorder: InputBorder.none,
                        filled: false,
                        counterText: '',
                        contentPadding: EdgeInsets.zero,
                        hintText: '记录此刻的灵感和想法',
                        hintStyle: AppTextStyles.role(
                          context,
                          fontSize: metrics.fontSize14,
                          color: semantic.textTertiary,
                          height: 1.5,
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.fromLTRB(
                    metrics.kSpace16,
                    metrics.kSpace8,
                    metrics.kSpace16,
                    0,
                  ),
                  child: Row(
                    children: [
                      for (final color in const [
                        0xFFEC5764,
                        0xFF8165F5,
                        0xFF478CF0,
                        0xFF36CC31,
                        0xFFF6BF29,
                      ]) ...[
                        GestureDetector(
                          onTap: () {
                            final next = color;
                            setState(() => _color = next);
                          },
                          child: Container(
                            width: metrics.iconSize24,
                            height: metrics.iconSize24,
                            decoration: BoxDecoration(
                              color: Color(color),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: _color == color
                                    ? semantic.accent
                                    : Colors.transparent,
                                width: 2,
                              ),
                            ),
                          ),
                        ),
                        SizedBox(width: metrics.kSpace12),
                      ],
                    ],
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(
                    right: metrics.kSpace16,
                    bottom: metrics.kSpace4,
                  ),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: Text(
                      '${text.runes.length} / $_noteLengthLimit',
                      style: AppTextStyles.caption(context),
                    ),
                  ),
                ),
                Container(
                  padding: EdgeInsets.symmetric(
                    horizontal: metrics.kSpace16,
                    vertical: metrics.kSpace10,
                  ),
                  decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: semantic.hairline)),
                  ),
                  child: Row(
                    children: [
                      const Spacer(),
                      FilledButton(
                        onPressed: text.trim().isEmpty || _saving
                            ? null
                            : _save,
                        child: _saving
                            ? SizedBox(
                                width: metrics.iconSize20,
                                height: metrics.iconSize20,
                                child: CircularProgressIndicator(
                                  strokeWidth: metrics.strokeRegular,
                                ),
                              )
                            : const Text('保存'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }
}

class _HighlightedText extends StatelessWidget {
  const _HighlightedText({
    required this.text,
    required this.keyword,
    required this.style,
    this.maxLines,
  });

  final String text;
  final String keyword;
  final TextStyle style;
  final int? maxLines;

  @override
  Widget build(BuildContext context) {
    final query = keyword.trim();
    if (query.isEmpty) {
      return Text(
        text,
        style: style,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
      );
    }
    final lowerText = text.toLowerCase();
    final lowerQuery = query.toLowerCase();
    final semantic = AppSemantic.of(context);
    final spans = <TextSpan>[];
    var start = 0;
    while (start < text.length) {
      final index = lowerText.indexOf(lowerQuery, start);
      if (index < 0) {
        spans.add(TextSpan(text: text.substring(start)));
        break;
      }
      if (index > start) {
        spans.add(TextSpan(text: text.substring(start, index)));
      }
      spans.add(
        TextSpan(
          text: text.substring(index, index + query.length),
          style: TextStyle(
            color: semantic.accentText,
            fontWeight: FontWeight.w600,
            backgroundColor: semantic.accentContainer,
          ),
        ),
      );
      start = index + query.length;
    }
    return RichText(
      text: TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: maxLines == null ? TextOverflow.clip : TextOverflow.ellipsis,
    );
  }
}

class _ReaderNoteIndicator extends Decoration {
  const _ReaderNoteIndicator(this.color);

  final Color color;

  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) =>
      _ReaderNotePainter(color);
}

class _ReaderNotePainter extends BoxPainter {
  _ReaderNotePainter(this.color);

  final Color color;

  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration configuration) {
    final size = configuration.size;
    if (size == null) return;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(
          offset.dx + (size.width - 24) / 2,
          offset.dy + size.height - 3,
          24,
          3,
        ),
        const Radius.circular(1.5),
      ),
      Paint()..color = color,
    );
  }
}

String _formatDate(DateTime date) {
  if (date.millisecondsSinceEpoch == 0) return '';
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year}.${two(local.month)}.${two(local.day)}';
}
