import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_rust/rust/api/novel_reader.dart';
import 'package:slime_works/view_models/novel_library_viewmodel.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/core/widgets/novel_text_cover.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/page_container.dart';

class LibraryBookInfoDialog extends StatefulWidget {
  final NovelMetadata metadata;
  final NovelLibraryViewModel viewModel;

  const LibraryBookInfoDialog({
    super.key,
    required this.metadata,
    required this.viewModel,
  });

  @override
  State<LibraryBookInfoDialog> createState() => _LibraryBookInfoDialogState();
}

class _LibraryBookInfoDialogState extends State<LibraryBookInfoDialog> {
  bool _editing = false;
  bool _saving = false;

  /// 本次弹窗内是否临时揭开隐私内容；不写回全局偏好，关闭即失效。
  bool _temporarilyVisible = false;
  StreamSubscription<bool>? _privacySubscription;

  late TextEditingController _titleCtrl;
  late TextEditingController _authorCtrl;
  late TextEditingController _notesCtrl;
  late TextEditingController _tagsCtrl; // 逗号分隔

  String? _pendingCoverPath; // 用户选择的新封面（本地路径）

  @override
  void initState() {
    super.initState();
    final m = widget.metadata;
    _titleCtrl = TextEditingController(text: m.title);
    _authorCtrl = TextEditingController(text: m.author ?? '');
    _notesCtrl = TextEditingController(text: m.notes ?? '');
    _tagsCtrl = TextEditingController(text: m.tags.join(', '));
    if (getIt.isRegistered<MediaPrefsService>()) {
      _privacySubscription = getIt<MediaPrefsService>().privacyMode.listen((enabled) {
        // 重新开启隐私时，连本弹窗的临时揭开授权一起作废。
        if (enabled && mounted) {
          setState(() {
            _temporarilyVisible = false;
            _editing = false;
          });
        }
      });
    }
  }

  Future<void> _searchByTag(String tag) async {
    final keyword = tag.trim();
    if (keyword.isEmpty) return;

    widget.viewModel.searchByContent.value = true;
    widget.viewModel.searchQuery.value = keyword;
    await widget.viewModel.searchInContent(keyword);
    if (!mounted) return;
    Navigator.of(context).pop();
  }

  @override
  void dispose() {
    _privacySubscription?.cancel();
    _titleCtrl.dispose();
    _authorCtrl.dispose();
    _notesCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  // ── 选择封面 ──────────────────────────────────────────────────────────────

  Future<void> _pickCover() async {
    final result = await FilePicker.platform.pickFiles(type: FileType.image, allowMultiple: false);
    if (result != null && result.files.isNotEmpty) {
      final path = result.files.first.path;
      if (path != null) {
        setState(() => _pendingCoverPath = path);
      }
    }
  }

  // ── 保存 ─────────────────────────────────────────────────────────────────

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      // 更新封面
      if (_pendingCoverPath != null) {
        await widget.viewModel.updateNovelCover(widget.metadata.id, _pendingCoverPath!);
      }
      // 更新文本信息
      final tagsRaw = _tagsCtrl.text.trim();
      final tags = tagsRaw.isEmpty
          ? <String>[]
          : tagsRaw.split(',').map((t) => t.trim()).where((t) => t.isNotEmpty).toList();
      await widget.viewModel.updateNovelInfo(
        novelId: widget.metadata.id,
        title: _titleCtrl.text.trim().isEmpty ? null : _titleCtrl.text.trim(),
        author: _authorCtrl.text.trim().isEmpty ? null : _authorCtrl.text.trim(),
        notes: _notesCtrl.text.trim().isEmpty ? null : _notesCtrl.text.trim(),
        tags: tags,
      );
      if (mounted) setState(() => _editing = false);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  // ── 工具方法 ──────────────────────────────────────────────────────────────

  String _formatSize(BigInt bytes) {
    final b = bytes.toInt();
    if (b < 1024) return '$b B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  String _formatDate(int timestamp) {
    final dt = DateTime.fromMillisecondsSinceEpoch(timestamp * 1000);
    final y = dt.year.toString().padLeft(4, '0');
    final mo = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$y-$mo-$d $h:$mi';
  }

  // ── 封面区域 ─────────────────────────────────────────────────────────────

  /// 无封面/加载失败时的文字封面
  Widget _coverPlaceholder({bool privacyHidden = false}) {
    return NovelTextCover(
      title: privacyHidden ? '' : widget.metadata.title,
      fontSize: 64,
    );
  }

  Widget _buildCover(BuildContext context, {bool privacyHidden = false}) {
    final s = AppSemantic.of(context);
    if (privacyHidden) return _coverPlaceholder(privacyHidden: true);
    final coverSource = _pendingCoverPath ?? widget.metadata.coverPath;

    // 封面来源分三档：远程按需 URL / data URI（旧节点内嵌 base64）/ 本地文件。
    // 原实现只认 File.existsSync——远程书封面恒显示占位（data URI/URL 被当路径 stat）
    Widget coverWidget;
    if (coverSource != null && (coverSource.startsWith('http://') || coverSource.startsWith('https://'))) {
      coverWidget = Image.network(
        coverSource,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
        errorBuilder: (_, _, _) => _coverPlaceholder(),
      );
    } else if (coverSource != null && coverSource.startsWith('data:image/')) {
      final commaIndex = coverSource.indexOf(',');
      if (commaIndex > 0 && commaIndex < coverSource.length - 1) {
        try {
          final bytes = base64Decode(coverSource.substring(commaIndex + 1));
          coverWidget = Image.memory(
            bytes,
            fit: BoxFit.cover,
            width: double.infinity,
            height: double.infinity,
            errorBuilder: (_, _, _) => _coverPlaceholder(),
          );
        } catch (_) {
          coverWidget = _coverPlaceholder();
        }
      } else {
        coverWidget = _coverPlaceholder();
      }
    } else if (coverSource != null && File(coverSource).existsSync()) {
      coverWidget = Image.file(
        File(coverSource),
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      );
    } else {
      coverWidget = _coverPlaceholder();
    }

    return GestureDetector(
      onTap: _editing ? _pickCover : null,
      child: Stack(
        fit: StackFit.expand,
        children: [
          coverWidget,
          if (_editing)
            Container(
              color: s.scrim,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 封面是恒深的 art，压在它上面的白不参与明暗反转；
                    // 相册图标比编辑笔更明确表达「更换封面」。
                    DrawIcon(StrokeIcons.photoLibrary, color: s.onMedia, size: AppTheme.metrics.iconSize28),
                    SizedBox(height: AppTheme.metrics.kSpace4),
                    Text(
                      '更换封面',
                      style: AppTextStyles.role(
                        context,
                        fontSize: AppTheme.metrics.fontSize11,
                        color: s.onMedia,
                      ),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  // ── 信息行 ────────────────────────────────────────────────────────────────

  Widget _infoRow(String label, String value, {bool privacySensitive = true}) {
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace4),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: scaleW(72),
            child: Text(
              label,
              style: AppTextStyles.role(
                context,
                fontSize: AppTheme.metrics.fontSize11,
                weight: FontWeight.w500,
                color: s.textTertiary,
              ),
            ),
          ),
          // 隐私态不使用 SelectableText，避免长按/光标菜单暴露或复制原文。
          Expanded(
            child: privacySensitive
                ? PrivateText(
                    value,
                    visible: _temporarilyVisible,
                    maxLines: null,
                    overflow: TextOverflow.visible,
                    style: AppTextStyles.body(context),
                  )
                : SelectableText(value, style: AppTextStyles.body(context)),
          ),
        ],
      ),
    );
  }

  Widget _editField(
    String label,
    TextEditingController ctrl, {
    int maxLines = 1,
  }) {
    return Padding(
      padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace6),
      child: AppTextField(
        controller: ctrl,
        maxLines: maxLines,
        // 字号、内距、描边、圆角都由主题的 inputDecorationTheme 统一给，
        // 这里再写一遍就是第二个基准（历史上正是这样凑出几十种输入框的）。
        decoration: InputDecoration(labelText: label),
      ),
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final m = widget.metadata;
    final s = AppSemantic.of(context);

    return Obx(() {
      final privacyLocked = privacyModeEnabled() && !_temporarilyVisible;
      return _buildDialog(context, m, s, privacyLocked);
    });
  }

  Widget _buildDialog(
    BuildContext context,
    NovelMetadata m,
    AppSemantic s,
    bool privacyLocked,
  ) {
    return Dialog(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: AppTheme.metrics.radius16),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: ContentWidth.narrow.rawMaxWidth,
          maxHeight: scaleH(680),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // ── 头部：封面 + 主要信息 ──────────────────────────────────────
            SizedBox(
              height: scaleW(200),
              child: Row(
                children: [
                  // 封面
                  SizedBox(
                    width: scaleW(130),
                    height: double.infinity,
                    child: ClipRRect(
                      child: _buildCover(context, privacyHidden: privacyLocked),
                    ),
                  ),
                  // 主要信息
                  Expanded(
                    child: Padding(
                      padding: EdgeInsets.all(AppTheme.metrics.kSpace16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (!_editing || privacyLocked) ...[
                            PrivateText(
                              m.title,
                              visible: !privacyLocked,
                              style: AppTextStyles.role(
                                context,
                                fontSize: AppTheme.metrics.fontSize15,
                                weight: FontWeight.bold,
                                color: s.textSecondary,
                              ),
                              maxLines: 2,
                            ),
                            SizedBox(height: AppTheme.metrics.kSpace4),
                            if (privacyLocked || (m.author != null && m.author!.isNotEmpty))
                              PrivateText(
                                m.author ?? '',
                                visible: !privacyLocked,
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize13,
                                  color: s.textPrimary.withValues(alpha: 0.6),
                                ),
                              ),
                          ] else ...[
                            _editField('书名', _titleCtrl),
                            _editField('作者', _authorCtrl),
                          ],
                          const Spacer(),
                          // 格式 / 大小
                          Row(
                            children: [
                              _formatBadge(context, _formatLabel(m.format)),
                              SizedBox(width: AppTheme.metrics.kSpace8),
                              Text(
                                _formatSize(m.fileSize),
                                style: AppTextStyles.role(
                                  context,
                                  fontSize: AppTheme.metrics.fontSize11,
                                  color: s.textPrimary.withValues(alpha: 0.5),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),

            const Divider(height: 1),

            // ── 滚动信息区 ────────────────────────────────────────────────
            Flexible(
              child: SingleChildScrollView(
                padding: EdgeInsets.symmetric(
                  horizontal: AppTheme.metrics.kSpace20,
                  vertical: AppTheme.metrics.kSpace12,
                ),
                child: (!privacyLocked && _editing)
                    ? _buildEditBody()
                    : _buildViewBody(m),
              ),
            ),

            const Divider(height: 1),

            // ── 底部按钮 ──────────────────────────────────────────────────
            Padding(
              padding: EdgeInsets.symmetric(
                horizontal: AppTheme.metrics.kSpace16,
                vertical: AppTheme.metrics.kSpace8,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  if (_editing && !privacyLocked) ...[
                    TextButton(
                      onPressed: _saving
                          ? null
                          : () => setState(() {
                              _editing = false;
                              _pendingCoverPath = null;
                              _titleCtrl.text = m.title;
                              _authorCtrl.text = m.author ?? '';
                              _notesCtrl.text = m.notes ?? '';
                              _tagsCtrl.text = m.tags.join(', ');
                            }),
                      child: const Text('取消'),
                    ),
                    SizedBox(width: AppTheme.metrics.kSpace8),
                    FilledButton.icon(
                      onPressed: _saving ? null : _save,
                      icon: _saving
                          ? SizedBox(
                              width: AppTheme.metrics.kSpace14,
                              height: AppTheme.metrics.kSpace14,
                              // 转圈压在实心强调底上，颜色跟着强调底反相
                              child: CircularProgressIndicator(
                                strokeWidth: AppTheme.metrics.strokeRegular,
                                color: s.accentOn,
                              ),
                            )
                          : DrawIcon(
                              StrokeIcons.save,
                              size: AppTheme.metrics.iconSize16,
                            ),
                      label: const Text('保存'),
                    ),
                  ] else ...[
                    if (privacyModeEnabled()) ...[
                      TextButton.icon(
                        key: const ValueKey('privacy-reveal-book-info'),
                        onPressed: () => setState(() {
                          _temporarilyVisible = !_temporarilyVisible;
                          if (!_temporarilyVisible) _editing = false;
                        }),
                        icon: DrawIcon(
                          _temporarilyVisible ? StrokeIcons.lockOutline : StrokeIcons.visibility,
                          size: AppTheme.metrics.iconSize16,
                        ),
                        label: Text(_temporarilyVisible ? '重新隐藏' : '临时查看'),
                      ),
                      const Spacer(),
                    ],
                    TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: const Text('关闭'),
                    ),
                    SizedBox(width: AppTheme.metrics.kSpace8),
                    if (!privacyLocked)
                    FilledButton.icon(
                      onPressed: () => setState(() => _editing = true),
                        icon: DrawIcon(
                          StrokeIcons.edit,
                          size: AppTheme.metrics.iconSize16,
                        ),
                      label: const Text('编辑'),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildViewBody(NovelMetadata m) {
    final s = AppSemantic.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 进度
        _infoRow(
          '阅读进度',
          '${(m.progress * 100).toStringAsFixed(1)}%',
          privacySensitive: false,
        ),
        if (widget.viewModel.isRemoteNovel(m.id)) _infoRow('节点', widget.viewModel.getNovelNodeName(m.id) ?? '未知节点'),
        // 添加时间
        _infoRow(
          '添加时间',
          _formatDate(m.addedAt.toInt()),
          privacySensitive: false,
        ),
        // 上次阅读
        if (m.lastReadAt != null)
          _infoRow(
            '上次阅读',
            _formatDate(m.lastReadAt!.toInt()),
            privacySensitive: false,
          ),
        // 标签（可点击搜索）
        if (m.tags.isNotEmpty || privacyModeEnabled()) ...[
          SizedBox(height: AppTheme.metrics.kSpace4),
          Padding(
            padding: EdgeInsets.symmetric(vertical: AppTheme.metrics.kSpace4),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: scaleW(72),
                  child: Text(
                    '标签',
                    style: AppTextStyles.role(
                      context,
                      fontSize: AppTheme.metrics.fontSize11,
                      weight: FontWeight.w500,
                      color: s.textTertiary,
                    ),
                  ),
                ),
                Expanded(
                  child: Wrap(
                    spacing: AppTheme.metrics.kSpace6,
                    runSpacing: AppTheme.metrics.kSpace6,
                    children: privacyModeEnabled() && !_temporarilyVisible
                        ? const [Chip(label: Text(kPrivacyHiddenText))]
                        : m.tags
                        .map(
                          (tag) => ActionChip(
                            label: Text(
                              tag,
                              style: AppTextStyles.role(
                                context,
                                fontSize: AppTheme.metrics.fontSize11,
                                color: s.textSecondary,
                              ),
                            ),
                            onPressed: () => _searchByTag(tag),
                          ),
                        )
                        .toList(),
                  ),
                ),
              ],
            ),
          ),
        ],
        // 文件路径
        _infoRow('文件路径', m.filePath),
        // 备注
        if ((m.notes != null && m.notes!.isNotEmpty) || privacyModeEnabled()) ...[
          Divider(height: AppTheme.metrics.kSpace20),
          Text(
            '备注',
            style: AppTextStyles.role(
              context,
              fontSize: AppTheme.metrics.fontSize11,
              weight: FontWeight.w500,
              color: s.textTertiary,
            ),
          ),
          SizedBox(height: AppTheme.metrics.kSpace4),
          if (privacyModeEnabled() && !_temporarilyVisible)
            Text(kPrivacyHiddenText, style: AppTextStyles.body(context))
          else
            SelectableText(m.notes ?? '', style: AppTextStyles.body(context)),
        ],
      ],
    );
  }

  Widget _buildEditBody() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [_editField('标签（逗号分隔）', _tagsCtrl), _editField('备注', _notesCtrl, maxLines: 4)],
    );
  }

  /// 格式徽标文字：跟着 NovelFormat 枚举补全，不要把新格式一律显示成 TXT
  String _formatLabel(NovelFormat format) {
    if (format == NovelFormat.epub) return 'EPUB';
    if (format == NovelFormat.docx) return 'DOCX';
    if (format == NovelFormat.pdf) return 'PDF';
    return 'TXT';
  }

  Widget _formatBadge(BuildContext context, String text) {
    final s = AppSemantic.of(context);
    return Container(
      padding: EdgeInsets.symmetric(horizontal: AppTheme.metrics.kSpace6, vertical: AppTheme.metrics.kSpace2),
      decoration: BoxDecoration(
        color: s.accent.withValues(alpha: 0.12),
        borderRadius: AppTheme.metrics.radius4,
      ),
      child: Text(
        text,
        style: AppTextStyles.role(
          context,
          fontSize: AppTheme.metrics.fontSize10,
          weight: FontWeight.bold,
          color: s.accent,
        ),
      ),
    );
  }
}
