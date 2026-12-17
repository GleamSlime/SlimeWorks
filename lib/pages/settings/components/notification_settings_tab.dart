import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/feedback/system_notification_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/utils/size_utils.dart' show scaleW;
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/app_switch.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/widgets/section_header.dart';

class NotificationSettingsTab extends StatefulWidget {
  const NotificationSettingsTab({super.key});

  @override
  State<NotificationSettingsTab> createState() =>
      _NotificationSettingsTabState();
}

class _NotificationSettingsTabState extends State<NotificationSettingsTab> {
  SystemNotificationService? _service;
  bool _requesting = false;

  @override
  void initState() {
    super.initState();
    if (getIt.isRegistered<SystemNotificationService>()) {
      _service = getIt<SystemNotificationService>();
      _service!.addListener(_onChanged);
      if (_service!.isSupported) {
        _service!.init();
      }
    }
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _service?.removeListener(_onChanged);
    super.dispose();
  }

  Future<void> _requestPermission() async {
    final service = _service;
    if (_requesting || service == null) return;
    setState(() => _requesting = true);
    try {
      final granted = await service.requestPermission();
      if (!mounted) return;
      if (!granted) {
        AppFeedback.warning('系统通知权限未开启，请在系统设置中允许 SlimeWorks 通知');
      }
    } catch (_) {
      if (mounted) AppFeedback.warning('暂时无法读取通知权限，请检查系统通知设置');
    } finally {
      if (mounted) setState(() => _requesting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final service = _service;
    if (service == null || !service.isSupported) {
      return const Center(child: Text('当前平台使用应用内通知中心'));
    }

    return SingleChildScrollView(
      padding: mobileContentPadding(
        context,
        EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace20),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: scaleW(720)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SectionBadgeTitle('系统通知', icon: StrokeIcons.assetTopBarNotice),
              SizedBox(height: m.kSpace8),
              Text(
                '仅在应用处于后台或失焦时提醒重要事件。前台消息、任务进度和普通成功提示进入应用内通知中心，不打扰当前操作。',
                style: AppTextStyles.caption(
                  context,
                ).copyWith(color: s.textSecondary),
              ),
              SizedBox(height: m.kSpace12),
              AppCard(
                hoverable: false,
                fullWidth: true,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '开启系统通知权限',
                        style: AppTextStyles.rowTitle(context),
                      ),
                    ),
                    TextButton(
                      onPressed: _requesting ? null : _requestPermission,
                      child: Text(_requesting ? '请求中…' : '检查 / 开启权限'),
                    ),
                  ],
                ),
              ),
              SizedBox(height: m.kSpace16),
              SectionBadgeTitle('提醒分类', icon: StrokeIcons.tune),
              SizedBox(height: m.kSpace12),
              AppCard(
                hoverable: false,
                fullWidth: true,
                child: Column(
                  children: [
                    for (final category in SystemNotificationCategory.values)
                      _CategoryRow(
                        title: _categoryTitle(category),
                        description: _categoryDescription(category),
                        value: service.enabledCategories[category] ?? true,
                        onChanged: (value) =>
                            service.setCategoryEnabled(category, value),
                      ),
                    Divider(height: m.kSpace20, color: s.hairline),
                    _CategoryRow(
                      title: '提示音',
                      description: '关闭后系统通知以静默方式展示；紧急安全提醒仍遵循系统专注模式。',
                      value: service.soundEnabled,
                      onChanged: service.setSoundEnabled,
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _categoryTitle(SystemNotificationCategory category) =>
      switch (category) {
        SystemNotificationCategory.taskComplete => '后台任务完成',
        SystemNotificationCategory.taskFailure => '任务失败待处理',
        SystemNotificationCategory.nodeAlert => '节点连接异常',
        SystemNotificationCategory.security => '安全与授权告警',
        SystemNotificationCategory.update => '版本更新准备完成',
      };

  String _categoryDescription(SystemNotificationCategory category) =>
      switch (category) {
        SystemNotificationCategory.taskComplete => '仅提醒后台结束的长任务，不提醒单文件进度。',
        SystemNotificationCategory.taskFailure => '失败记录在任务坞和通知中心保留。',
        SystemNotificationCategory.nodeAlert => '节点从可用变为不可达时提醒，重复探活不刷屏。',
        SystemNotificationCategory.security => '异常登录、授权失效等需要及时处理的事件。',
        SystemNotificationCategory.update => '更新包已就绪或需要重启完成安装。',
      };
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({
    required this.title,
    required this.description,
    required this.value,
    required this.onChanged,
  });

  final String title;
  final String description;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: m.kSpace8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: AppTextStyles.rowTitle(context)),
                SizedBox(height: scaleW(2)),
                Text(description, style: AppTextStyles.caption(context)),
              ],
            ),
          ),
          SizedBox(width: m.kSpace12),
          AppSwitch(value: value, onChanged: onChanged),
        ],
      ),
    );
  }
}
