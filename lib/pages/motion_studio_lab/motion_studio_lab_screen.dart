import 'dart:async';

import 'package:flutter_motion_studio/flutter_motion_studio.dart';
import 'package:material_ui/material_ui.dart';

import 'catalog/catalog.dart';
import 'live_stage.dart';
import 'motion_stage.dart';

/// 组件库实验室：把 flutter_motion_studio 的全部 206 个动画组件列出来展示
///
/// 定位与动效实验室、交互实验室一致——**看的东西，不是用的东西**：
/// 颜色、圆角、字号全部本地自带，不读也不写全站主题。
///
/// 网格里每一格是该组件的实时预览（只读展示，避免误触与滚动抢手势）；
/// 点开后在放大层里可以手动交互、重播演示动作，并查看组件说明与示例代码。
/// 网格只构建可视区域内的格子，离屏的组件会随滚动回收，不会同时跑 206 份动画。
class MotionStudioLabScreen extends StatefulWidget {
  const MotionStudioLabScreen({super.key});

  @override
  State<MotionStudioLabScreen> createState() => _MotionStudioLabScreenState();
}

class _MotionStudioLabScreenState extends State<MotionStudioLabScreen> {
  static const _pageBg = Color(0xFFF1F3F6);
  static const _ink = Color(0xFF14171F);
  static const _muted = Color(0xFF5A6274);
  static const _chip = Color(0xFFE6E9EF);
  static const _cnFallback = <String>['PingFang SC'];

  /// 组件库自带的 13 个片元着色器，进页时提前预热，避免首帧先出简化画面
  static const _shaderNames = <String>[
    'burn_through',
    'crt_screen',
    'deep_field_planet',
    'deep_field_sky',
    'halftone_picture',
    'holo_foil',
    'ink_water',
    'kaleidoscope',
    'light_shafts',
    'liquid_metal',
    'northern_lights',
    'tide_change',
    'water_ripple',
  ];

  MotionCategory? _category;
  MotionEntry? _focused;

  @override
  void initState() {
    super.initState();
    unawaited(MotionShaders.precache(_shaderNames));
  }

  List<MotionEntry> get _shown => _category == null
      ? catalog
      : catalog.where((e) => e.category == _category).toList();

  int _countOf(MotionCategory c) => catalog.where((e) => e.category == c).length;

  void _open(MotionEntry entry) => setState(() => _focused = entry);

  void _close() => setState(() => _focused = null);

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    return DefaultTextStyle(
      style: const TextStyle(
        fontFamilyFallback: _cnFallback,
        fontSize: 14,
        color: _ink,
      ),
      child: Stack(
        children: [
          ColoredBox(
            color: _pageBg,
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(),
                  Expanded(
                    child: TickerMode(
                      // 放大层打开时暂停网格里的动画，避免后台几十格同时吃帧
                      enabled: _focused == null,
                      child: LayoutBuilder(
                        builder: (context, box) {
                          const gap = 16.0;
                          final columns = (box.maxWidth / 250).floor().clamp(2, 8);
                          final tile =
                              (box.maxWidth - gap * (columns - 1)) / columns;
                          final stageH =
                              tile * stageSize.height / stageSize.width;
                          final extent = stageH +
                              8 +
                              scaler.scale(14) * 1.3 +
                              scaler.scale(12) * 1.3 +
                              4;
                          final shown = _shown;
                          return GridView.builder(
                            padding: const EdgeInsets.fromLTRB(24, 8, 24, 40),
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: columns,
                              crossAxisSpacing: gap,
                              mainAxisSpacing: gap,
                              mainAxisExtent: extent,
                            ),
                            itemCount: shown.length,
                            itemBuilder: (context, i) {
                              final entry = shown[i];
                              return _ComponentCard(
                                key: ValueKey(entry.id),
                                entry: entry,
                                onTap: () => _open(entry),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          if (_focused != null)
            Positioned.fill(
              child: _FocusPanel(
                key: ValueKey(_focused!.id),
                entry: _focused!,
                onClose: _close,
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            '组件库实验室',
            style: TextStyle(
              fontFamilyFallback: _cnFallback,
              fontSize: 20,
              fontWeight: FontWeight.w600,
              color: _ink,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            '${_shown.length} / ${catalog.length} 个组件，来自 flutter_motion_studio 0.5.0；'
            '每格一个实时预览，点开可交互、重播并查看示例代码。',
            style: const TextStyle(
              fontFamilyFallback: _cnFallback,
              fontSize: 13,
              color: _muted,
            ),
          ),
          const SizedBox(height: 14),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _chipButton(
                  label: '全部 ${catalog.length}',
                  selected: _category == null,
                  onTap: () => setState(() => _category = null),
                ),
                for (final cat in categories)
                  _chipButton(
                    label: '${cat.label} ${_countOf(cat)}',
                    selected: _category == cat,
                    onTap: () => setState(
                      () => _category = _category == cat ? null : cat,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _chipButton({
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.ease,
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? _ink : _chip,
            borderRadius: BorderRadius.circular(40),
          ),
          child: Text(
            label,
            style: TextStyle(
              fontFamilyFallback: _cnFallback,
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: selected ? Colors.white : _muted,
            ),
          ),
        ),
      ),
    );
  }
}

/// 网格里的一格：上半部分是组件的只读预览，下半部分是名称与类型
class _ComponentCard extends StatelessWidget {
  const _ComponentCard({
    super.key,
    required this.entry,
    required this.onTap,
  });

  final MotionEntry entry;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: IgnorePointer(
                child: ExcludeFocus(
                  child: RepaintBoundary(
                    child: MediaQuery(
                      // 艺术类组件在网格里按静帧展示，一屏几十个动态画面会抢人眼也抢电
                      data: MediaQuery.of(context).copyWith(
                        disableAnimations: entry.category.isArt ? true : null,
                      ),
                      child: MotionStage(
                        entry: entry,
                        knobs: KnobValues(entry.knobs),
                        radius: 20,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              entry.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamilyFallback: ['PingFang SC'],
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: _MotionStudioPalette.ink,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              '${entry.component} · ${entry.category.label}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontFamilyFallback: ['PingFang SC'],
                fontSize: 12,
                color: _MotionStudioPalette.muted,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

abstract final class _MotionStudioPalette {
  static const ink = Color(0xFF14171F);
  static const muted = Color(0xFF5A6274);
  static const faint = Color(0xFF9AA2B2);
  static const paper = Color(0xFFFFFFFF);
  static const codeBg = Color(0xFF14171F);
  static const cnFallback = <String>['PingFang SC'];
}

/// 放大层：同一份组件，接上脚本自动演示，右侧给出说明与示例代码
class _FocusPanel extends StatefulWidget {
  const _FocusPanel({super.key, required this.entry, required this.onClose});

  final MotionEntry entry;
  final VoidCallback onClose;

  @override
  State<_FocusPanel> createState() => _FocusPanelState();
}

class _FocusPanelState extends State<_FocusPanel> {
  late final LiveStageController _controller = LiveStageController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final entry = widget.entry;
    final code = entry.fullCode(KnobValues(entry.knobs));
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: widget.onClose,
      child: ColoredBox(
        color: const Color(0xE6FFFFFF),
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: GestureDetector(
              // 点内容本身不该关掉放大层
              onTap: () {},
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 980, maxHeight: 660),
                child: Material(
                  color: _MotionStudioPalette.paper,
                  elevation: 12,
                  borderRadius: BorderRadius.circular(24),
                  clipBehavior: Clip.antiAlias,
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: LayoutBuilder(
                      builder: (context, box) {
                        final wide = box.maxWidth >= 640;
                        final stage = _buildStage(entry, wide ? 340 : 280);
                        final info = _buildInfo(entry, code);
                        if (wide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              stage,
                              const SizedBox(width: 24),
                              Expanded(child: info),
                            ],
                          );
                        }
                        return SingleChildScrollView(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Center(child: stage),
                              const SizedBox(height: 16),
                              info,
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildStage(MotionEntry entry, double width) {
    return SizedBox(
      width: width,
      child: LiveStage(
        entry: entry,
        knobs: KnobValues(entry.knobs),
        controller: _controller,
        radius: 24,
      ),
    );
  }

  Widget _buildInfo(MotionEntry entry, String code) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                entry.name,
                style: const TextStyle(
                  fontFamilyFallback: _MotionStudioPalette.cnFallback,
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _MotionStudioPalette.ink,
                ),
              ),
            ),
            _actionButton(
              label: '重播',
              onTap: _controller.replay,
            ),
            const SizedBox(width: 8),
            _actionButton(
              label: '关闭',
              onTap: widget.onClose,
            ),
          ],
        ),
        const SizedBox(height: 6),
        Text(
          '${entry.component} · ${entry.category.label} · ${entry.technique.label} · '
          '${entry.complexity.label}',
          style: const TextStyle(
            fontFamilyFallback: _MotionStudioPalette.cnFallback,
            fontSize: 12,
            color: _MotionStudioPalette.faint,
          ),
        ),
        const SizedBox(height: 12),
        Text(
          entry.summary,
          style: const TextStyle(
            fontFamilyFallback: _MotionStudioPalette.cnFallback,
            fontSize: 14,
            height: 1.5,
            color: _MotionStudioPalette.ink,
          ),
        ),
        if (entry.hint != null) ...[
          const SizedBox(height: 8),
          Text(
            '演示动作：${entry.hint}',
            style: const TextStyle(
              fontFamilyFallback: _MotionStudioPalette.cnFallback,
              fontSize: 13,
              color: _MotionStudioPalette.muted,
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          '源文件：${entry.sourcePath}',
          style: const TextStyle(
            fontSize: 12,
            color: _MotionStudioPalette.faint,
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _MotionStudioPalette.codeBg,
              borderRadius: BorderRadius.circular(12),
            ),
            child: SingleChildScrollView(
              child: SelectableText(
                code,
                style: const TextStyle(
                  fontFamily: 'monospace',
                  fontSize: 12,
                  height: 1.45,
                  color: Color(0xFFE6E9EF),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _actionButton({required String label, required VoidCallback onTap}) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: _MotionStudioPalette.ink,
          borderRadius: BorderRadius.circular(40),
        ),
        child: Text(
          label,
          style: const TextStyle(
            fontFamilyFallback: _MotionStudioPalette.cnFallback,
            fontSize: 12,
            fontWeight: FontWeight.w600,
            color: Colors.white,
          ),
        ),
      ),
    );
  }
}
