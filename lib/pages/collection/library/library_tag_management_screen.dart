import 'dart:async';

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_dialog.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/models/novel_tag_rule.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/pages/collection/library/components/library_tag_rule_dialog.dart';
import 'package:slime_works/view_models/library_tag_management_viewmodel.dart';
import 'package:slime_works/view_models/tag_management_controller.dart';

/// 书库标签管理独立页：规则增删改 + 全库正文扫描（带 N/N 进度）。
class LibraryTagManagementScreen
    extends BasePage<LibraryTagManagementViewModel> {
  const LibraryTagManagementScreen({super.key, this.controller});

  /// 测试可注入受控控制器；正式路由不传。
  final TagManagementController? controller;

  @override
  State<LibraryTagManagementScreen> createState() =>
      _LibraryTagManagementScreenState();
}

class _LibraryTagManagementScreenState
    extends BasePageState<LibraryTagManagementViewModel, LibraryTagManagementScreen> {
  @override
  bool get showAppBar => false;

  @override
  bool get enableNetworkMonitoring => false;

  @override
  LibraryTagManagementViewModel createViewModel() =>
      LibraryTagManagementViewModel(controller: widget.controller);

  TagManagementController get _controller => viewModel.controller;

  Future<void> _openEditor({NovelTagRule? rule}) async {
    final input = await showLibraryTagRuleDialog(context, rule: rule);
    if (input == null || !mounted) return;
    final ok = await _controller.saveRule(
      id: input.id.isEmpty ? null : input.id,
      name: input.name,
      regex: input.regex,
      keywords: input.keywords,
    );
    if (!mounted) return;
    if (ok) {
      AppFeedback.success(rule == null ? '已创建标签' : '已保存标签');
    } else {
      AppFeedback.error(
        '保存失败',
        body: _controller.errorMessage.value,
      );
    }
  }

  Future<void> _confirmDelete(NovelTagRule rule) async {
    final confirmed = await AppDialog.confirm(
      context,
      title: '删除标签',
      message: '删除「${rule.name}」会同时移除书籍上的同名标签，且不可恢复。',
      confirmLabel: '删除',
      destructive: true,
      onConfirm: () async {},
    );
    if (!confirmed || !mounted) return;
    final ok = await _controller.deleteRule(rule.id);
    if (!mounted) return;
    if (ok) {
      AppFeedback.success('已删除标签「${rule.name}」');
    } else {
      AppFeedback.error('删除失败', body: _controller.errorMessage.value);
    }
  }

  Future<void> _startScan(NovelTagRule rule) async {
    final ok = await _controller.startScan(rule.id);
    if (!mounted) return;
    if (!ok && _controller.errorMessage.value.isNotEmpty) {
      AppFeedback.warning('无法开始扫描', body: _controller.errorMessage.value);
    }
  }

  Widget _buildHeader(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('书库标签规则', style: AppTextStyles.sectionTitle(context)),
              SizedBox(height: m.kSpace4),
              Text(
                '按标签正则或匹配词扫描全库书籍正文；EPUB 会先去除 HTML 标签后按纯文本匹配。',
                style: AppTextStyles.caption(context),
              ),
            ],
          ),
        ),
        SizedBox(width: m.kSpace12),
        AnimatedButton(
          key: const ValueKey('tag-management-create-button'),
          onTap: () => _openEditor(),
          icon: StrokeIcons.add,
          iconSize: m.iconSize16,
          label: '新建标签',
        ),
        if (_controller.isSaving.value) ...[
          SizedBox(width: m.kSpace8),
          SizedBox(
            width: m.iconSize16,
            height: m.iconSize16,
            child: CircularProgressIndicator(
              strokeWidth: m.strokeRegular,
              color: s.accent,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildScanSummary(BuildContext context, TagScanStatus status) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final stateLabel = switch (status.state) {
      'running' => '扫描中',
      'completed' => '扫描完成',
      'failed' => '扫描失败',
      _ => status.state,
    };
    final tone = switch (status.state) {
      'completed' => Tone.success,
      'failed' => Tone.danger,
      _ => Tone.info,
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            StatusChip(label: stateLabel, tone: tone, showDot: status.isRunning),
            SizedBox(width: m.kSpace8),
            Text(
              '${status.completed}/${status.total} '
              '· 匹配 ${status.matched} 本 · 新增 ${status.added} · 移除 ${status.removed}',
              key: const ValueKey('tag-scan-progress-text'),
              style: AppTextStyles.caption(context),
            ),
          ],
        ),
        SizedBox(height: m.kSpace8),
        ClipRRect(
          borderRadius: m.radiusPill,
          child: LinearProgressIndicator(
            value: status.progress,
            minHeight: m.kSpace4,
            backgroundColor: s.surfaceSunken,
            color: status.isFailed ? s.danger.color : s.accent,
          ),
        ),
        if (status.isRunning && status.currentTitle.isNotEmpty) ...[
          SizedBox(height: m.kSpace4),
          Text(
            '正在扫描：${status.currentTitle}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.caption(context),
          ),
        ],
        if (status.error != null) ...[
          SizedBox(height: m.kSpace4),
          Text(
            status.error!,
            style: AppTextStyles.caption(context).copyWith(
              color: s.danger.color,
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildRuleCard(
    BuildContext context,
    NovelTagRule rule,
    TagScanStatus? status,
  ) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final isCurrentRule = status?.ruleId == rule.id;
    final anyScanning = status?.isRunning ?? false;
    final ruleScanning = anyScanning && isCurrentRule;

    return AppCard(
      key: ValueKey('tag-rule-card-${rule.id}'),
      fullWidth: true,
      padding: EdgeInsets.all(m.kSpace16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              DrawIcon(StrokeIcons.labelOutline, size: m.iconSize20, color: s.accent),
              SizedBox(width: m.kSpace8),
              Expanded(
                child: Text(
                  rule.name,
                  style: AppTextStyles.cardTitle(context),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              TextButton.icon(
                key: ValueKey('tag-rule-scan-${rule.id}'),
                onPressed: anyScanning
                    ? null
                    : () => _startScan(rule),
                icon: DrawIcon(
                  ruleScanning ? StrokeIcons.refresh : StrokeIcons.autoAwesome,
                  size: m.iconSize16,
                ),
                label: Text(ruleScanning ? '扫描中' : '扫描'),
              ),
              IconButton(
                key: ValueKey('tag-rule-edit-${rule.id}'),
                tooltip: '编辑',
                onPressed: anyScanning ? null : () => _openEditor(rule: rule),
                icon: DrawIcon(StrokeIcons.edit, size: m.iconSize16),
              ),
              IconButton(
                key: ValueKey('tag-rule-delete-${rule.id}'),
                tooltip: '删除',
                onPressed: anyScanning ? null : () => _confirmDelete(rule),
                icon: DrawIcon(StrokeIcons.deleteOutline, size: m.iconSize16),
              ),
            ],
          ),
          SizedBox(height: m.kSpace8),
          Text(
            rule.regex.trim().isEmpty ? '正则：未设置' : '正则：${rule.regex}',
            style: rule.regex.trim().isEmpty
                ? AppTextStyles.caption(context)
                : AppTextStyles.mono(context),
          ),
          SizedBox(height: m.kSpace8),
          if (rule.keywords.isEmpty)
            Text('匹配词：未设置', style: AppTextStyles.caption(context))
          else
            Wrap(
              spacing: m.kSpace6,
              runSpacing: m.kSpace6,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('匹配词：', style: AppTextStyles.caption(context)),
                for (final keyword in rule.keywords)
                  StatusChip(label: keyword, tone: Tone.neutral, dense: true),
              ],
            ),
          if (isCurrentRule && status != null) ...[
            SizedBox(height: m.kSpace12),
            _buildScanSummary(context, status),
          ],
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    final m = AppTheme.metrics;
    return Obx(() {
      final controller = _controller;
      final rules = controller.rules;
      final loading = controller.isLoading.value;
      final error = controller.errorMessage.value;
      // 在 Obx 同步构建阶段读取扫描状态，确保列表项里的进度也能随轮询刷新
      final scanStatus = controller.scanStatus.value;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              m.kSpace16,
              m.kSpace16,
              m.kSpace16,
              m.kSpace8,
            ),
            child: _buildHeader(context),
          ),
          if (error.isNotEmpty)
            Padding(
              padding: EdgeInsets.symmetric(horizontal: m.kSpace16, vertical: m.kSpace4),
              child: Text(
                error,
                key: const ValueKey('tag-management-error'),
                style: AppTextStyles.role(
                  context,
                  fontSize: m.fontSize12,
                  color: AppSemantic.of(context).danger.color,
                ),
              ),
            ),
          if (loading && rules.isEmpty)
            Expanded(
              child: Center(
                child: CircularProgressIndicator(color: AppSemantic.of(context).accent),
              ),
            )
          else if (rules.isEmpty)
            Expanded(
              child: EmptyState(
                title: '暂无标签规则',
                description: '点击右上角「新建标签」，填写标签名与匹配规则后即可扫描全库书籍。',
                icon: StrokeIcons.labelOutline,
                action: AnimatedButton(
                  onTap: () => _openEditor(),
                  label: '新建标签',
                ),
              ),
            )
          else
            Expanded(
              child: ListView.separated(
                padding: EdgeInsets.fromLTRB(
                  m.kSpace16,
                  m.kSpace8,
                  m.kSpace16,
                  m.kSpace24,
                ),
                itemCount: rules.length,
                separatorBuilder: (_, _) => SizedBox(height: m.kSpace12),
                itemBuilder: (context, index) =>
                    _buildRuleCard(context, rules[index], scanStatus),
              ),
            ),
        ],
      );
    });
  }

  @override
  Widget buildContent(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: ScreenChromeData(
        leading: IconButton(
          tooltip: '返回',
          icon: DrawIcon(StrokeIcons.arrowBack),
          onPressed: () => Navigator.of(context).maybePop(),
        ),
        title: '标签管理',
        actions: [
          IconButton(
            tooltip: '刷新',
            onPressed: () => unawaited(_controller.refreshRules()),
            icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize16),
          ),
          SizedBox(width: m.kSpace8),
        ],
      ),
      child: SafeArea(
        top: false,
        child: ContentContainer(
          width: ContentWidth.regular,
          padding: EdgeInsets.zero,
          child: _buildBody(context),
        ),
      ),
    );
  }
}
