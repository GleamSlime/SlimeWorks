part of 'dashboard_screen.dart';

/// 概览页头部、布局编辑与分组管理动作。
extension _DashboardActions on _DashboardScreenState {
  Widget _buildHeaderActions(BuildContext context) {
    final s = AppSemantic.of(context);
    final compact = MediaQuery.sizeOf(context).width <= 600;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (compact)
          IconButton(
            key: const ValueKey('dashboard-open-catalog'),
            onPressed: () => _openCatalog(),
            tooltip: '添加组件',
            icon: DrawIcon(
              StrokeIcons.addCircle,
              size: AppTheme.metrics.iconSize22,
              color: s.accentText,
            ),
          )
        else
          TextButton.icon(
            onPressed: () => _openCatalog(),
            icon: DrawIcon(StrokeIcons.add, size: AppTheme.metrics.iconSize16, color: s.accentText),
            label: const Text('添加组件'),
          ),
        if (_editing) ...[
          SizedBox(width: AppTheme.metrics.kSpace4),
          TextButton.icon(
            key: const ValueKey('dashboard-add-section'),
            onPressed: _createSection,
            icon: const Icon(Icons.create_new_folder_outlined, size: 16),
            label: const Text('新建分区'),
          ),
          SizedBox(width: AppTheme.metrics.kSpace4),
          FilledButton.tonal(
            onPressed: () => _updateState(() => _editing = false),
            child: const Text('完成'),
          ),
        ],
      ],
    );
  }

  Widget _buildEditHint(BuildContext context) {
    final s = AppSemantic.of(context);
    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace12,
        vertical: AppTheme.metrics.kSpace8,
      ),
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: AppTheme.metrics.radiusControl,
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              '长按卡片整体拖动排序，点右上角 ··· 调整尺寸或移除；配置会自动保存。',
              style: AppTextStyles.caption(context).copyWith(color: s.accentText),
            ),
          ),
          TextButton(onPressed: _resetLayout, child: const Text('恢复默认')),
        ],
      ),
    );
  }

  Future<void> _openCatalog({String? sectionId}) async {
    await _layout.ensureInitialized();
    if (!mounted) return;
    final document = _layout.document;
    if (document == null || document.sections.isEmpty) return;
    final targetSectionId = document.sectionById(sectionId ?? '')?.id ?? document.sections.first.id;
    await showDashboardWidgetCatalog(
      context: context,
      layout: _layout,
      sectionId: targetSectionId,
      remoteMode: getIt<NodeSettingsService>().isRemoteMode,
      localNodeEnabled: getIt<NodeSettingsService>().localNodeEnabled.value,
    );
  }

  Future<void> _resetLayout() async {
    await _layout.reset();
  }

  void _removeWidget(String id) {
    unawaited(_layout.remove(id));
  }

  Widget _buildSectionHeader(BuildContext context, DashboardSection section, int sectionCount) {
    final s = AppSemantic.of(context);
    final index =
        _layout.document?.sections.indexWhere((candidate) => candidate.id == section.id) ?? 0;
    return Row(
      children: [
        Container(
          width: scaleW(3),
          height: scaleW(16),
          decoration: BoxDecoration(
            color: s.accent,
            borderRadius: BorderRadius.circular(scaleW(2)),
          ),
        ),
        SizedBox(width: AppTheme.metrics.kSpace8),
        Expanded(
          child: Text(
            section.title,
            key: ValueKey('dashboard-section-title-${section.id}'),
            style: AppTextStyles.sectionTitle(context),
          ),
        ),
        if (_editing) ...[
          TextButton.icon(
            key: ValueKey('dashboard-add-to-section-${section.id}'),
            onPressed: () => _openCatalog(sectionId: section.id),
            icon: const Icon(Icons.add, size: 16),
            label: const Text('添加到此分区'),
          ),
          PopupMenuButton<String>(
            key: ValueKey('dashboard-section-menu-${section.id}'),
            tooltip: '分区操作',
            onSelected: (value) => _onSectionAction(value, section, index),
            itemBuilder: (context) => [
              const PopupMenuItem(value: 'rename', child: Text('重命名')),
              PopupMenuItem(value: 'up', enabled: index > 0, child: const Text('上移')),
              PopupMenuItem(
                value: 'down',
                enabled: index >= 0 && index < sectionCount - 1,
                child: const Text('下移'),
              ),
              const PopupMenuItem(value: 'delete', child: Text('删除')),
            ],
          ),
        ],
      ],
    );
  }

  Future<void> _onSectionAction(String action, DashboardSection section, int index) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null || !mounted) return;
    switch (action) {
      case 'rename':
        final title = await _showSectionNameDialog(
          title: '重命名分区',
          initialValue: section.title,
          confirmLabel: '保存',
        );
        if (title == null) return;
        await _commitDocument(document.renameSection(section.id, title), source: source);
      case 'up':
      case 'down':
        final nextIndex = action == 'up' ? index - 1 : index + 1;
        if (nextIndex < 0 || nextIndex >= document.sections.length) return;
        final ids = document.sections.map((item) => item.id).toList();
        final id = ids.removeAt(index);
        ids.insert(nextIndex, id);
        await _commitDocument(document.reorderSections(ids), source: source);
      case 'delete':
        await _confirmRemoveSection(section);
    }
  }

  Future<void> _createSection() async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    final title = await _showSectionNameDialog(title: '新建分区', confirmLabel: '创建');
    if (title == null) return;
    try {
      await _commitDocument(document.addSection(title), source: source);
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  Future<String?> _showSectionNameDialog({
    required String title,
    required String confirmLabel,
    String initialValue = '',
  }) async {
    final controller = TextEditingController(text: initialValue);
    final formKey = GlobalKey<FormState>();
    return showDialog<String>(
      context: context,
      builder: (dialogContext) {
        return AlertDialog(
          title: Text(title),
          content: Form(
            key: formKey,
            child: TextFormField(
              key: const ValueKey('dashboard-section-name'),
              controller: controller,
              autofocus: true,
              maxLength: 30,
              decoration: const InputDecoration(labelText: '分区名称', hintText: '1..30 个字符'),
              validator: (value) {
                final length = value?.trim().runes.length ?? 0;
                if (length < 1 || length > 30) return '名称需为 1..30 个字符';
                return null;
              },
              onFieldSubmitted: (_) {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.of(dialogContext).pop(), child: const Text('取消')),
            FilledButton(
              onPressed: () {
                if (formKey.currentState?.validate() ?? false) {
                  Navigator.of(dialogContext).pop(controller.text.trim());
                }
              },
              child: Text(confirmLabel),
            ),
          ],
        );
      },
    );
  }

  Future<void> _confirmRemoveSection(DashboardSection section) async {
    final document = _layout.document;
    final source = _layout.mutationContext;
    if (document == null || source == null) return;
    if (document.sections.length == 1) {
      if (mounted) {
        AppFeedback.warning('至少保留一个分区');
      }
      return;
    }

    final targets = document.sections.where((candidate) => candidate.id != section.id).toList();
    var moveItems = section.items.isNotEmpty;
    var targetId = targets.first.id;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              title: const Text('删除分区'),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('确认删除“${section.title}”？此操作会同步到当前节点。'),
                  if (section.items.isNotEmpty) ...[
                    const SizedBox(height: 16),
                    RadioGroup<bool>(
                      groupValue: moveItems,
                      onChanged: (value) {
                        if (value == null) return;
                        setDialogState(() => moveItems = value);
                      },
                      child: Column(
                        children: [
                          const RadioListTile<bool>(
                            value: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('移动到其他分区'),
                          ),
                          if (moveItems)
                            AppDropdownFormField<String>(
                              initialValue: targetId,
                              decoration: const InputDecoration(labelText: '目标分区'),
                              items: [
                                for (final target in targets)
                                  DropdownMenuItem(value: target.id, child: Text(target.title)),
                              ],
                              onChanged: (value) {
                                if (value != null) targetId = value;
                              },
                            ),
                          const RadioListTile<bool>(
                            value: false,
                            contentPadding: EdgeInsets.zero,
                            title: Text('同时移除分区内组件'),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogContext).pop(false),
                  child: const Text('取消'),
                ),
                FilledButton(
                  style: FilledButton.styleFrom(
                    backgroundColor: AppSemantic.of(context).danger.color,
                  ),
                  onPressed: () => Navigator.of(dialogContext).pop(true),
                  child: const Text('删除分区'),
                ),
              ],
            );
          },
        );
      },
    );
    if (confirmed != true) return;
    try {
      await _commitDocument(
        document.removeSection(
          section.id,
          moveItemsTo: moveItems && section.items.isNotEmpty ? targetId : null,
        ),
        source: source,
      );
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  Future<void> _commitDocument(
    DashboardLayoutDocument next, {
    required DashboardLayoutMutationContext source,
  }) async {
    if (!_layout.isMutationCurrent(source)) return;
    try {
      await _layout.updateDocument(next, source: source);
    } catch (error) {
      if (mounted) _showLayoutError(error);
    }
  }

  void _showLayoutError(Object error) {
    if (!mounted) return;
    AppFeedback.error('布局操作失败：$error');
  }
}
