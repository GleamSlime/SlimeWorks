part of 'media_viewer_page.dart';

// ── 快进/快退反馈指示器 ─────────────────────────────────────────────

class _SeekIndicator extends StatelessWidget {
  const _SeekIndicator({required this.player, required this.target});
  final VideoPlaybackSession player;
  final Duration? target;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final t = target ?? player.state.position;
    final deltaMs = t.inMilliseconds - player.state.position.inMilliseconds;
    final deltaSec = deltaMs ~/ 1000;
    final sign = deltaSec > 0 ? '+' : (deltaSec < 0 ? '-' : '');
    // 无背景色版本：直接压在画面上，靠文字阴影保证深浅画面下都读得清
    final shadow = <Shadow>[
      Shadow(color: s.mediaStage.withValues(alpha: 0.75), blurRadius: scaleW(6)),
    ];
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: AppTheme.metrics.kSpace16,
        vertical: AppTheme.metrics.kSpace8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '$sign${deltaSec.abs()}s',
            // 深色小窗遮罩上的强调色走语义 info 紫
            style: AppTextStyles.role(
              context,
              color: s.info.color,
              weight: FontWeight.bold,
              fontSize: AppTheme.metrics.fontSize17,
            ).copyWith(shadows: shadow),
          ),
          SizedBox(height: AppTheme.metrics.kSpace4),
          Text(
            _fmt(t),
            style: AppTextStyles.role(
              context,
              color: s.onMedia,
              fontSize: AppTheme.metrics.fontSize13,
            ).copyWith(shadows: shadow),
          ),
        ],
      ),
    );
  }

  static String _fmt(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    return h > 0 ? '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}'
        : '$m:${s.toString().padLeft(2, '0')}';
  }
}

class _GlassControlIcon extends StatelessWidget {
  const _GlassControlIcon({required this.icon, required this.onTap, this.tooltip});
  final IconData icon;
  final VoidCallback onTap;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return IconButton(
      tooltip: tooltip,
      icon: Icon(
        icon,
        color: s.onMedia.withValues(alpha: 0.85),
        size: AppTheme.metrics.iconSize20,
      ),
      onPressed: onTap,
      splashRadius: 18,
      padding: EdgeInsets.all(AppTheme.metrics.kSpace8),
    );
  }
}

class _GlassPulseLoader extends StatefulWidget {
  const _GlassPulseLoader();
  @override
  State<_GlassPulseLoader> createState() => _GlassPulseLoaderState();
}

/// 脉冲加载指示器画笔：通过 repaint 直接监听动画，
/// 每帧只重绘合成层，不触发 element rebuild（避免查看器大树上每帧 markNeedsBuild）。
class _GlassPulsePainter extends CustomPainter {
  _GlassPulsePainter(this.animation, {required this.color}) : super(repaint: animation);

  final Animation<double> animation;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final t = animation.value;
    final scale = 0.8 + 0.4 * (0.5 + 0.5 * t);
    final opacity = 0.4 + 0.4 * t;
    final diameter = 56.0 * scale;
    final center = size.center(Offset.zero);
    final radius = diameter / 2;
    // 半透明填充
    final fill = Paint()..color = color.withValues(alpha: opacity * 0.15);
    canvas.drawCircle(center, radius, fill);
    // 边框
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = AppTheme.metrics.strokeRegular
      ..color = color.withValues(alpha: opacity * 0.5);
    canvas.drawCircle(center, radius, stroke);
  }

  @override
  bool shouldRepaint(_GlassPulsePainter oldDelegate) => false;
}

class _GlassPulseLoaderState extends State<_GlassPulseLoader> with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this, duration: AppMotion.pulse)..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    // RepaintBoundary 限定重绘范围；播放图标保持静态，不随动画重建
    return RepaintBoundary(
      child: SizedBox(
        width: scaleW(68),
        height: scaleW(68),
        child: CustomPaint(
          painter: _GlassPulsePainter(_ctrl, color: s.info.color),
        ),
      ),
    );
  }
}

class _AudioWavePainter extends CustomPainter {
  const _AudioWavePainter({required this.color});

  /// 波形条压在舞台渐变上，颜色由调用方给（画笔里拿不到 context）
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = AppTheme.metrics.strokeRegular
      ..strokeCap = StrokeCap.round;
    const barCount = 40;
    final barW = size.width / barCount;
    for (var i = 0; i < barCount; i++) {
      final x = i * barW + barW / 2;
      final h = (20 + 40 * ((i * 7 + 3) % 13) / 13).toDouble();
      canvas.drawLine(
        Offset(x, size.height / 2 - h / 2),
        Offset(x, size.height / 2 + h / 2),
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
