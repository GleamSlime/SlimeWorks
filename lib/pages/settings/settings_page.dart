import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/settings/components/aliyun_settings_tab.dart';
import 'package:slime_works/pages/settings/components/extract_settings_tab.dart';
import 'package:slime_works/pages/settings/components/game_settings_tab.dart';
import 'package:slime_works/pages/settings/components/media_settings_tab.dart';
import 'package:slime_works/pages/settings/components/music_player_settings_tab.dart';
import 'package:slime_works/pages/settings/components/node_settings_tab.dart';
import 'package:slime_works/pages/settings/components/ollama_settings_tab.dart';
import 'package:slime_works/pages/settings/components/manga_settings_tab.dart';
import 'package:slime_works/pages/settings/components/mock_mode_tab.dart';
import 'package:slime_works/pages/settings/components/sentry_settings_tab.dart';
import 'package:slime_works/pages/settings/components/debug_log_settings_tab.dart';
import 'package:slime_works/pages/settings/components/settings_tab_placeholder.dart';
import 'package:slime_works/pages/settings/components/theme_settings_tab.dart';

class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key});

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage>
    with SingleTickerProviderStateMixin {
  late final List<_SettingsTab> _tabs;
  late final TabController _controller;

  @override
  void initState() {
    super.initState();
    final isMobile = Platform.isAndroid || Platform.isIOS;
    _tabs = [
      const _SettingsTab(label: '主体设置', content: ThemeSettingsTab()),
      const _SettingsTab(label: '节点设置', content: _NodeSettingsWrapper()),
      const _SettingsTab(
        label: '账户设置',
        content: SettingsTabPlaceholder(title: '账户设置'),
      ),
      const _SettingsTab(
        label: '通知设置',
        content: SettingsTabPlaceholder(title: '通知设置'),
      ),
      // 移动端隐藏工具设置（解压、阿里云均不可用）
      if (!isMobile)
        const _SettingsTab(label: '工具设置', content: _ToolsSettingsWrapper()),
      const _SettingsTab(label: '其他设置', content: _OtherSettingsWrapper()),
    ];
    _controller = TabController(length: _tabs.length, vsync: this);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ScreenChrome(
      data: ScreenChromeData(
        title: '设置',
        toolbarHeight: AppTheme.metrics.kSpace48,
        toolbar: _SettingsTabBar(
          controller: _controller,
          tabs: _tabs.map((tab) => tab.label).toList(),
        ),
      ),
      child: Obx(() {
        final activeNode = getIt<NodeSettingsService>().activeNode;
        final view = TabBarView(
          controller: _controller,
          children: _tabs.map((tab) => tab.content).toList(),
        );
        if (activeNode == null) {
          return view;
        }
        // 全局远程节点模式：设置页明确告知当前作用对象，避免误以为改的是本机
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _RemoteSettingsNotice(nodeName: activeNode.name),
            Expanded(child: view),
          ],
        );
      }),
    );
  }
}

/// 远程节点模式下设置页顶部的节点提示条。
class _RemoteSettingsNotice extends StatelessWidget {
  const _RemoteSettingsNotice({required this.nodeName});

  final String nodeName;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Container(
      margin: EdgeInsets.fromLTRB(m.kSpace20, m.kSpace8, m.kSpace20, 0),
      padding: EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace8),
      decoration: BoxDecoration(
        color: s.accentContainer,
        borderRadius: m.radius8,
      ),
      child: Row(
        children: [
          DrawIcon(StrokeIcons.dns, size: m.iconSize16, color: s.accent),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text(
              '当前节点：$nodeName，设置与数据均作用于该节点',
              style: AppTextStyles.role(
                context,
                fontSize: m.fontSize12,
                color: s.accentText,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _NodeSettingsWrapper extends StatelessWidget {
  const _NodeSettingsWrapper();

  @override
  Widget build(BuildContext context) {
    return DefaultTabController(
      length: 2,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final controller = DefaultTabController.of(context);
          return SizedBox(
            height: constraints.maxHeight,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _SettingsTabBar(
                  controller: controller,
                  tabs: const ['设置', 'Ollama 设置'],
                ),
                Expanded(
                  child: TabBarView(
                    children: [NodeSettingsTab(), OllamaSettingsTab()],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _OtherSettingsWrapper extends StatelessWidget {
  const _OtherSettingsWrapper();

  @override
  Widget build(BuildContext context) {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    // Manga/游戏是远程节点模式下仍保留的本机内容模块，其设置也继续显示；
    // Sentry/Mock 等远程不支持的入口仍按原规则隐藏。
    return Obx(() {
      final remoteMode = getIt<NodeSettingsService>().isRemoteMode;
      final tabLabels = <String>[
        '资源库',
        '诊断日志',
        'Manga',
        '游戏设置',
        if (!isMobile) '播放器设置',
        if (!isMobile && !remoteMode) 'Sentry',
        if (kDebugMode && !remoteMode) 'Mock 演示',
      ];
      final children = <Widget>[
        const _ResourcesSettingsTab(),
        const DebugLogSettingsTab(),
        const MangaSettingsTab(),
        const GameSettingsTab(),
        if (!isMobile) const MusicPlayerSettingsTab(),
        if (!isMobile && !remoteMode) const SentrySettingsTab(),
        if (kDebugMode && !remoteMode) const MockModeTab(),
      ];

      return DefaultTabController(
        length: tabLabels.length,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final controller = DefaultTabController.of(context);
            return SizedBox(
              height: constraints.maxHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SettingsTabBar(
                    controller: controller,
                    tabs: tabLabels,
                  ),
                  Expanded(
                    child: TabBarView(
                      children: children,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    });
  }
}

class _ToolsSettingsWrapper extends StatelessWidget {
  const _ToolsSettingsWrapper();

  @override
  Widget build(BuildContext context) {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    // 远程模式下解压工具入口已隐藏，这里不再给它的设置
    return Obx(() {
      final remoteMode = getIt<NodeSettingsService>().isRemoteMode;
      final tabLabels = <String>[
        if (!isMobile && !remoteMode) '解压设置',
        if (!isMobile) '阿里云',
      ];
      final children = <Widget>[
        if (!isMobile && !remoteMode) const ExtractSettingsTab(),
        if (!isMobile) const AliyunSettingsTab(),
      ];

      if (tabLabels.isEmpty) {
        return const Center(child: Text('当前平台无可用工具设置'));
      }

      return DefaultTabController(
        length: tabLabels.length,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final controller = DefaultTabController.of(context);
            return SizedBox(
              height: constraints.maxHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _SettingsTabBar(
                    controller: controller,
                    tabs: tabLabels,
                  ),
                  Expanded(
                    child: TabBarView(
                      children: children,
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    });
  }
}

class _ResourcesSettingsTab extends StatelessWidget {
  const _ResourcesSettingsTab();

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(length: 2, child: MediaSettingsTab());
  }
}

class _SettingsTab {
  final String label;
  final Widget content;

  const _SettingsTab({required this.label, required this.content});
}

/// 自定义设置页 TabBar：圆角标签 + hover/按住交互 + 选中动画
class _SettingsTabBar extends StatelessWidget {
  final TabController? controller;
  final List<String> tabs;

  const _SettingsTabBar({
    this.controller,
    required this.tabs,
  });

  @override
  Widget build(BuildContext context) {
    final tabController = controller ?? DefaultTabController.of(context);
    return Align(
      alignment: Alignment.centerLeft,
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        // 长标签行可以横向滚动，但首尾不能贴着窗口边缘；padding 属于滚动内容，
        // 滚到最右端时最后一项同样保留间距（节点/其他/工具子页共用此组件）。
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.metrics.kSpace12,
        ),
        child: Row(
          children: List.generate(tabs.length, (index) {
            return _SettingsTabItem(
              label: tabs[index],
              index: index,
              controller: tabController,
            );
          }),
        ),
      ),
    );
  }
}

class _SettingsTabItem extends StatefulWidget {
  final String label;
  final int index;
  final TabController controller;

  const _SettingsTabItem({
    required this.label,
    required this.index,
    required this.controller,
  });

  @override
  State<_SettingsTabItem> createState() => _SettingsTabItemState();
}

class _SettingsTabItemState extends State<_SettingsTabItem> {
  bool _hovered = false;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onTabChanged);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onTabChanged);
    super.dispose();
  }

  void _onTabChanged() {
    if (mounted) setState(() {});
  }

  bool get _isSelected => widget.controller.index == widget.index;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    final selected = _isSelected;

    Color bgColor;
    Color textColor;
    Color? borderColor;
    List<BoxShadow> shadows = const [];

    if (selected) {
      // 选中档走强调容器：底 + 描边 + 极轻抬升同一条时间轴（§6.4 的选中形变）
      bgColor = s.accentContainer;
      textColor = s.accentText;
      borderColor = s.accentContainerBorder;
      shadows = s.elevation(Elevation.raised);
    } else if (_pressed) {
      bgColor = s.surfaceActive;
      textColor = s.textPrimary;
    } else if (_hovered) {
      bgColor = s.surfaceHover;
      textColor = s.textPrimary;
      shadows = s.elevation(Elevation.raised);
    } else {
      bgColor = Colors.transparent;
      textColor = s.textSecondary;
    }

    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) {
        setState(() => _pressed = false);
        widget.controller.animateTo(widget.index);
      },
      onTapCancel: () => setState(() => _pressed = false),
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() {
          _hovered = false;
          _pressed = false;
        }),
        child: AnimatedContainer(
          duration: AppMotion.base,
          curve: AppMotion.standard,
          margin: EdgeInsets.only(right: m.kSpace6),
          padding: EdgeInsets.symmetric(
            horizontal: m.kSpace14,
            vertical: m.kSpace8,
          ),
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: m.radius10,
            border: borderColor == null
                ? null
                : Border.all(color: borderColor, width: AppTheme.metrics.strokeHairline),
            boxShadow: shadows,
          ),
          child: Text(
            widget.label,
            style: AppTextStyles.role(
              context,
              fontSize: m.fontSize13,
              color: textColor,
              weight: selected ? FontWeight.w600 : FontWeight.w500,
              height: 1.3,
            ).copyWith(decoration: TextDecoration.none),
          ),
        ),
      ),
    );
  }
}
