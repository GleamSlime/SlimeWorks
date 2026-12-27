import 'dart:async';
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/animations/content_resolve.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_pill_tab_bar.dart';
import 'package:slime_works/pages/debug_lab/widgets/lab_ui.dart';

/// 通用实验室实验一：内容解析（Content resolve）。
///
/// 复刻 uistacks.dev/components/content-resolve 的效果：加载中按真实排版量出
/// 文字行、图片、标签的骨架；解析时紫色柔光扫过，内容按阅读顺序擦除显现。
class ContentResolveExperiment extends StatefulWidget {
  const ContentResolveExperiment({super.key});

  @override
  State<ContentResolveExperiment> createState() =>
      _ContentResolveExperimentState();
}

class _ContentResolveExperimentState extends State<ContentResolveExperiment> {
  static const List<ContentResolveOrder> _orders = <ContentResolveOrder>[
    ContentResolveOrder.flow,
    ContentResolveOrder.together,
    ContentResolveOrder.random,
  ];
  static const List<String> _orderLabels = <String>[
    'Flow',
    'Together',
    'Random',
  ];
  static const List<double> _speeds = <double>[0.5, 1, 2];
  static const List<String> _speedLabels = <String>['0.5×', '1×', '2×'];

  int _orderIndex = 0;
  int _speedIndex = 1;
  bool _loading = true;
  bool _resolved = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _scheduleResolve(const Duration(milliseconds: 1100));
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _scheduleResolve(Duration delay) {
    _timer?.cancel();
    _timer = Timer(delay, () {
      if (!mounted) return;
      setState(() => _loading = false);
    });
  }

  void _regenerate() {
    setState(() {
      _loading = true;
      _resolved = false;
    });
    _scheduleResolve(const Duration(milliseconds: 1200));
  }

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final status = _loading ? '生成中…' : (_resolved ? '解析完成' : '解析中…');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        LabCard(
          title: '实验 01 · 内容解析',
          subtitle: 'Content resolve：加载时把每行文字、图片、标签量成精确骨架；解析时柔光扫过并按阅读顺序擦除显现。',
          children: [
            Wrap(
              spacing: m.kSpace12,
              runSpacing: m.kSpace12,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                _ControlBlock(
                  label: '解析顺序',
                  child: SizedBox(
                    width: scaleW(286),
                    child: AppPillTabBar(
                      selectedIndex: _orderIndex,
                      onSelected: (index) =>
                          setState(() => _orderIndex = index),
                      items: <AppTabItem>[
                        for (final label in _orderLabels)
                          AppTabItem(label: label),
                      ],
                    ),
                  ),
                ),
                _ControlBlock(
                  label: '速度',
                  child: SizedBox(
                    width: scaleW(204),
                    child: AppPillTabBar(
                      selectedIndex: _speedIndex,
                      onSelected: (index) =>
                          setState(() => _speedIndex = index),
                      items: <AppTabItem>[
                        for (final label in _speedLabels)
                          AppTabItem(label: label),
                      ],
                    ),
                  ),
                ),
                Padding(
                  padding: EdgeInsets.only(top: m.kSpace16),
                  child: AnimatedButton(
                    key: const ValueKey<String>('content-resolve-regenerate'),
                    label: '重新生成',
                    onTap: _regenerate,
                  ),
                ),
              ],
            ),
            SizedBox(height: m.kSpace12),
            Row(
              children: [
                Container(
                  width: scaleW(8),
                  height: scaleW(8),
                  decoration: BoxDecoration(
                    color: _loading ? s.textTertiary : s.accent,
                    shape: BoxShape.circle,
                  ),
                ),
                SizedBox(width: m.kSpace8),
                Text(
                  status,
                  key: const ValueKey<String>('content-resolve-demo-status'),
                  style: AppTextStyles.caption(context),
                ),
              ],
            ),
            SizedBox(height: m.kSpace16),
            Center(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: scaleW(440)),
                child: ContentResolve(
                  key: const ValueKey<String>('content-resolve-demo'),
                  loading: _loading,
                  order: _orders[_orderIndex],
                  speed: _speeds[_speedIndex],
                  seed: 7,
                  label: '生成中',
                  onResolved: () {
                    if (!mounted) return;
                    setState(() => _resolved = true);
                  },
                  child: const _ProductCard(),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _ControlBlock extends StatelessWidget {
  const _ControlBlock({required this.label, required this.child});

  final String label;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label, style: AppTextStyles.caption(context)),
        SizedBox(height: m.kSpace4),
        child,
      ],
    );
  }
}

class _ProductCard extends StatelessWidget {
  const _ProductCard();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Container(
      key: const ValueKey<String>('content-resolve-product-card'),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: s.surfaceRaised,
        borderRadius: m.radiusCard,
        border: Border.all(color: s.hairline, width: m.strokeHairline),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: s.shadowKey.withValues(alpha: 0.10),
            blurRadius: scaleW(24),
            offset: Offset(0, scaleW(10)),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ContentResolvePiece(
            block: true,
            radius: scaleW(12),
            child: const AspectRatio(aspectRatio: 4 / 3, child: _ThrowPhoto()),
          ),
          Padding(
            padding: EdgeInsets.all(m.kSpace20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                ContentResolvePiece(
                  child: Text(
                    'Stacks Shop · Living room',
                    style: AppTextStyles.caption(
                      context,
                    ).copyWith(color: s.textSecondary, letterSpacing: 0.4),
                  ),
                ),
                SizedBox(height: m.kSpace6),
                ContentResolvePiece(
                  child: Text(
                    'Chunky wool throw, oat',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize20,
                      weight: FontWeight.w600,
                      color: s.textPrimary,
                      height: 1.25,
                    ),
                  ),
                ),
                SizedBox(height: m.kSpace8),
                ContentResolvePiece(
                  child: Text(
                    '\$128',
                    style: AppTextStyles.role(
                      context,
                      fontSize: m.fontSize18,
                      weight: FontWeight.w500,
                      color: s.textPrimary,
                      height: 1.2,
                    ),
                  ),
                ),
                SizedBox(height: m.kSpace12),
                ContentResolvePiece(
                  child: Text(
                    'Knitted from soft merino in a loose, airy weave that drapes '
                    'over a sofa arm or the foot of the bed. Warm in winter, '
                    'light enough for cool summer nights.',
                    style: AppTextStyles.body(
                      context,
                    ).copyWith(color: s.textSecondary),
                  ),
                ),
                SizedBox(height: m.kSpace16),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: const <Widget>[
                    Expanded(
                      child: _MetaColumn(label: 'Weight', value: '4 lb'),
                    ),
                    Expanded(
                      child: _MetaColumn(label: 'Care', value: 'Hand wash'),
                    ),
                    Expanded(
                      child: _MetaColumn(label: 'In stock', value: '46'),
                    ),
                  ],
                ),
                SizedBox(height: m.kSpace16),
                Wrap(
                  spacing: m.kSpace8,
                  runSpacing: m.kSpace8,
                  children: const <Widget>[
                    _Chip(text: 'Merino wool'),
                    _Chip(text: '50 × 67 in'),
                    _Chip(text: 'Ships in 2 days'),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _MetaColumn extends StatelessWidget {
  const _MetaColumn({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ContentResolvePiece(
          child: Text(label, style: AppTextStyles.caption(context)),
        ),
        SizedBox(height: m.kSpace2),
        ContentResolvePiece(
          child: Text(value, style: AppTextStyles.rowTitle(context)),
        ),
      ],
    );
  }
}

class _Chip extends StatelessWidget {
  const _Chip({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return ContentResolvePiece(
      block: true,
      radius: m.radiusPill.topLeft.x,
      child: Container(
        padding: EdgeInsets.symmetric(
          horizontal: m.kSpace10,
          vertical: m.kSpace6,
        ),
        decoration: BoxDecoration(
          color: s.surfaceSunken,
          borderRadius: m.radiusPill,
          border: Border.all(color: s.hairline, width: m.strokeHairline),
        ),
        child: Text(
          text,
          style: AppTextStyles.caption(
            context,
          ).copyWith(color: s.textSecondary),
        ),
      ),
    );
  }
}

/// 暖燕麦色针织毯的占位图：不依赖网络图片，但保留与参考图一致的暖色块。
class _ThrowPhoto extends StatelessWidget {
  const _ThrowPhoto();

  @override
  Widget build(BuildContext context) {
    return const DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[
            Color(0xFFF0E4CF),
            Color(0xFFD9C2A0),
            Color(0xFFC1A47C),
          ],
        ),
      ),
      child: CustomPaint(painter: _KnitThrowPainter()),
    );
  }
}

class _KnitThrowPainter extends CustomPainter {
  const _KnitThrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final base = Paint()
      ..color = const Color(0x33FFFFFF)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, size.width * 0.008)
      ..strokeCap = StrokeCap.round;
    final fold = Paint()
      ..color = const Color(0x267A5C37)
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, size.width * 0.012)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 8; i++) {
      final y = size.height * (0.12 + i * 0.105);
      final path = Path()..moveTo(-size.width * 0.1, y);
      for (var x = 0; x <= 6; x++) {
        final px = size.width * (-0.1 + x * 0.2);
        final py = y + (x.isEven ? -1 : 1) * size.height * 0.035;
        path.quadraticBezierTo(px, py, px + size.width * 0.1, y);
      }
      canvas.drawPath(path, i.isEven ? base : fold);
    }
    final highlight = Paint()
      ..color = const Color(0x22FFFFFF)
      ..style = PaintingStyle.fill;
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset(size.width * 0.28, size.height * 0.24),
        width: size.width * 0.34,
        height: size.height * 0.22,
      ),
      highlight,
    );
  }

  @override
  bool shouldRepaint(covariant _KnitThrowPainter oldDelegate) => false;
}
