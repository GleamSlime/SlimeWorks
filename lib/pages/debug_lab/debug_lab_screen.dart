import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/feedback/app_feedback.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/debug_lab/lab_task_simulator.dart';
import 'package:slime_works/pages/debug_lab/widgets/feedback_lab_section.dart';
import 'package:slime_works/pages/debug_lab/widgets/motion_lab_section.dart';
import 'package:slime_works/pages/debug_lab/widgets/overlay_lab_section.dart';
import 'package:slime_works/pages/debug_lab/widgets/state_lab_section.dart';
import 'package:slime_works/pages/debug_lab/widgets/task_lab_section.dart';
import 'package:slime_works/pages/general_lab/general_lab_screen.dart';
import 'package:slime_works/pages/interaction_lab/interaction_lab_screen.dart';
import 'package:slime_works/pages/motion_lab/motion_lab_screen.dart';
import 'package:slime_works/pages/motion_studio_lab/motion_studio_lab_screen.dart';
import 'package:slime_works/pages/surface_lab/surface_lab_screen.dart';

/// 隐藏的自测实验室：人工验证全局反馈、弹窗、任务坞与状态页公共能力。
class DebugLabScreen extends StatefulWidget {
  const DebugLabScreen({super.key, this.taskSimulator});

  /// 测试可注入独立模拟器；未提供时由页面创建并负责释放。
  final LabTaskSimulator? taskSimulator;

  @override
  State<DebugLabScreen> createState() => _DebugLabScreenState();
}

class _DebugLabScreenState extends State<DebugLabScreen>
    with SingleTickerProviderStateMixin {
  static const List<String> _tabLabels = <String>[
    '反馈浮层',
    '弹窗与面板',
    '任务坞',
    '状态页',
    '动画演示',
    '动效实验室',
    '交互实验室',
    '表面实验室',
    '组件库实验室',
    '通用实验室',
  ];

  late final TabController _controller;
  late final LabTaskSimulator _simulator;
  late final bool _ownsSimulator;
  bool _pageVisible = true;

  @override
  void initState() {
    super.initState();
    _controller = TabController(length: _tabLabels.length, vsync: this);
    _simulator = widget.taskSimulator ?? LabTaskSimulator();
    _ownsSimulator = widget.taskSimulator == null;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // shell 分支隐藏时 TickerMode 关闭，立即回收假任务与定时器。
    final visible = TickerMode.valuesOf(context).enabled;
    if (visible != _pageVisible) {
      _pageVisible = visible;
      if (!visible) _cleanupLabState();
    }
  }

  void _cleanupLabState() {
    _simulator.reset();
    for (final key in kLabMessageKeys) {
      AppFeedback.clearMessage(key);
    }
  }

  @override
  void dispose() {
    _cleanupLabState();
    if (_ownsSimulator) _simulator.dispose();
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return ScreenChrome(
      data: ScreenChromeData(
        title: '自测实验室',
        mobileBodyHandlesInsets: true,
        toolbarHeight: AppPillTabBar.preferredHeight(context),
        toolbar: Padding(
          padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
          child: AppPillTabBar(
            controller: _controller,
            items: [for (final label in _tabLabels) AppTabItem(label: label)],
          ),
        ),
      ),
      child: TabBarView(
        controller: _controller,
        children: [
          const FeedbackLabSection(),
          const OverlayLabSection(),
          TaskLabSection(simulator: _simulator),
          const StateLabSection(),
          const MotionLabSection(),
          const MotionLabScreen(),
          const InteractionLabScreen(),
          const SurfaceLabScreen(),
          const MotionStudioLabScreen(),
          const GeneralLabScreen(),
        ],
      ),
    );
  }
}
