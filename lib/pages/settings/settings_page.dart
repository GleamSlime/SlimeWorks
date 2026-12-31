import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_motion.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/settings/components/aliyun_settings_tab.dart';
import 'package:slime_works/pages/settings/components/extract_settings_tab.dart';
import 'package:slime_works/pages/settings/components/game_settings_tab.dart';
import 'package:slime_works/pages/settings/components/ime_settings_tab.dart';
import 'package:slime_works/pages/settings/components/media_settings_tab.dart';
import 'package:slime_works/pages/settings/components/music_player_settings_tab.dart';
import 'package:slime_works/pages/settings/components/node_settings_tab.dart';
import 'package:slime_works/pages/settings/components/notification_settings_tab.dart';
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

class _SettingsPageState extends State<SettingsPage> with SingleTickerProviderStateMixin {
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
      const _SettingsTab(label: '通知设置', content: NotificationSettingsTab()),
      // 移动端隐藏工具设置（解压、阿里云均不可用）
      if (!isMobile) const _SettingsTab(label: '工具设置', content: _ToolsSettingsWrapper()),
      const _SettingsTab(label: '其他设置', content: _OtherSettingsWrapper()),
    ];
    _controller = TabController(
      length: _tabs.length,
      vsync: this,
      animationDuration: AppMotion.base,
    );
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
        mobileBodyHandlesInsets: true,
        toolbarHeight: AppPillTabBar.preferredHeight(context),
        toolbar: _buildSettingsPillTabs(
          context,
          controller: _controller,
          tabs: _tabs.map((tab) => tab.label).toList(growable: false),
          inToolbar: true,
        ),
      ),
      child: TabBarView(
        controller: _controller,
        children: _tabs.map((tab) => tab.content).toList(),
      ),
    );
  }
}

/// 把带固定二级 tab 的设置子页整体让到 AppBar 下方。
///
/// 正文铺到 AppBar 背后后，子页顶部的固定 tab 行会顶到系统状态栏后面；这里先
/// 让出顶栏高度，再把子树的 MediaQuery 顶部 Insets 清零，避免子页滚动 padding
/// 重复叠加一次顶栏高度。
Widget _belowAppBar(BuildContext context, Widget child) {
  final media = MediaQuery.of(context);
  final top = media.padding.top;
  if (top <= 0) return child;
  return Padding(
    padding: EdgeInsets.only(top: top),
    child: MediaQuery(
      data: media.copyWith(padding: media.padding.copyWith(top: 0)),
      child: child,
    ),
  );
}

class _NodeSettingsWrapper extends StatelessWidget {
  const _NodeSettingsWrapper();

  @override
  Widget build(BuildContext context) {
    return _belowAppBar(
      context,
      DefaultTabController(
        length: 2,
        animationDuration: AppMotion.base,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final controller = DefaultTabController.of(context);
            return SizedBox(
              height: constraints.maxHeight,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildSettingsPillTabs(
                    context,
                    controller: controller,
                    tabs: const ['设置', 'Ollama 设置'],
                  ),
                  Expanded(child: TabBarView(children: [NodeSettingsTab(), OllamaSettingsTab()])),
                ],
              ),
            );
          },
        ),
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
        // 输入法设置：本机/远程模式均显示，固定挂在「其他设置」子页签下（不加顶级路由）。
        '输入法',
        if (!isMobile && !remoteMode) 'Sentry',
        if (kDebugMode && !remoteMode) 'Mock 演示',
      ];
      final children = <Widget>[
        const _ResourcesSettingsTab(),
        const DebugLogSettingsTab(),
        const MangaSettingsTab(),
        const GameSettingsTab(),
        if (!isMobile) const MusicPlayerSettingsTab(),
        const ImeSettingsTab(),
        if (!isMobile && !remoteMode) const SentrySettingsTab(),
        if (kDebugMode && !remoteMode) const MockModeTab(),
      ];

      return _belowAppBar(
        context,
        DefaultTabController(
          length: tabLabels.length,
          animationDuration: AppMotion.base,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final controller = DefaultTabController.of(context);
              return SizedBox(
                height: constraints.maxHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSettingsPillTabs(
                      context,
                      controller: controller,
                      tabs: tabLabels,
                    ),
                    Expanded(child: TabBarView(children: children)),
                  ],
                ),
              );
            },
          ),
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
      final tabLabels = <String>[if (!isMobile && !remoteMode) '解压设置', if (!isMobile) '阿里云'];
      final children = <Widget>[
        if (!isMobile && !remoteMode) const ExtractSettingsTab(),
        if (!isMobile) const AliyunSettingsTab(),
      ];

      if (tabLabels.isEmpty) {
        return const Center(child: Text('当前平台无可用工具设置'));
      }

      return _belowAppBar(
        context,
        DefaultTabController(
          length: tabLabels.length,
          animationDuration: AppMotion.base,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final controller = DefaultTabController.of(context);
              return SizedBox(
                height: constraints.maxHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildSettingsPillTabs(
                      context,
                      controller: controller,
                      tabs: tabLabels,
                    ),
                    Expanded(child: TabBarView(children: children)),
                  ],
                ),
              );
            },
          ),
        ),
      );
    });
  }
}

class _ResourcesSettingsTab extends StatelessWidget {
  const _ResourcesSettingsTab();

  @override
  Widget build(BuildContext context) {
    return const DefaultTabController(
      length: 2,
      animationDuration: AppMotion.base,
      child: MediaSettingsTab(),
    );
  }
}

class _SettingsTab {
  final String label;
  final Widget content;

  const _SettingsTab({required this.label, required this.content});
}

/// 用全局胶囊页签承载设置页及其子页的分组切换。
Widget _buildSettingsPillTabs(
  BuildContext context, {
  required TabController controller,
  required List<String> tabs,
  bool inToolbar = false,
}) {
  final m = AppTheme.metrics;
  final Widget bar = AppPillTabBar(
    controller: controller,
    items: tabs
        .map((String label) => AppTabItem(label: label))
        .toList(growable: false),
  );
  if (inToolbar) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: m.kSpace12),
      child: bar,
    );
  }
  return Padding(
    padding: EdgeInsets.fromLTRB(m.kSpace12, m.kSpace8, m.kSpace12, m.kSpace4),
    child: Align(alignment: Alignment.centerLeft, child: bar),
  );
}
