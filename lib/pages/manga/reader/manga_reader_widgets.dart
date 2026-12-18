part of 'manga_reader_screen.dart';

/// 底部操作栏（背景由外层磨砂玻璃容器提供，此处透明）
class _ReaderBottomBar extends StatelessWidget {
  const _ReaderBottomBar({
    required this.onEpsTap,
    required this.onSettingsTap,
    required this.currentEps,
    required this.totalEps,
  });

  final VoidCallback onEpsTap;
  final VoidCallback onSettingsTap;
  final int currentEps;
  final int totalEps;

  @override
  Widget build(BuildContext context) {
    // 底栏 chrome 恒不反转：分隔线取黑舞台色的算术档
    final s = AppSemantic.of(context);
    return SizedBox(
      // 底栏是固定高度的窄条，尺寸一律宽度族；栏内内容用 FittedBox 收住，
      // 字号滑杆拉到顶也不会顶破这一条。
      height: scaleW(60),
      child: Row(
        children: [
          Expanded(
            child: _BarBtn(
              icon: StrokeIcons.menuBook,
              label: '章节',
              badge: '$currentEps / $totalEps',
              onTap: onEpsTap,
            ),
          ),
          // 分隔线压在白色磨砂底上，深色描边固定不随主题翻转
          Container(
            width: scaleW(0.5),
            height: AppTheme.metrics.kSpace32,
            color: s.mediaStage.withValues(alpha: 0.1),
          ),
          Expanded(
            child: _BarBtn(
              icon: StrokeIcons.tune,
              label: '设置',
              onTap: onSettingsTap,
            ),
          ),
        ],
      ),
    );
  }
}

/// 白磨砂条上的那一组墨色（恒不反转）
///
/// 图标和文字固定使用深色，以适配白色磨砂背景：覆盖层的底是 `s.onMedia`
/// 的 62% 白（压在漫画画面之上），底恒白则墨恒深，跟着主题翻转会在浅色档
/// 糊成一片。语义层目前只有 `onMediaInk`（#0A0A0A）一档纯黑墨，套不出
/// 这三档浓度，先在阅读器文件内集中成一组常量，等 theme 目录补上对应档位再并过去。
abstract final class _FrostedBarInk {
  /// 图标（最重一档）
  static const Color icon = Color(0xFF1A1A1A);

  /// 标签文字
  static const Color label = Color(0xFF444444);

  /// 角标（最弱一档）
  static const Color badge = Color(0xFF888888);
}

class _BarBtn extends StatelessWidget {
  const _BarBtn({
    required this.icon,
    required this.label,
    this.badge,
    required this.onTap,
  });
  final StrokeIcon icon;
  final String label;
  final String? badge;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: AppTheme.metrics.radius10,
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.metrics.kSpace16,
          vertical: AppTheme.metrics.kSpace6,
        ),
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              DrawIcon(icon, color: _FrostedBarInk.icon, size: AppTheme.metrics.iconSize20),
              SizedBox(height: AppTheme.metrics.kSpace2),
              Text(
                label,
                style: AppTextStyles.role(
                  context,
                  fontSize: AppTheme.metrics.fontSize10,
                  color: _FrostedBarInk.label,
                  weight: FontWeight.w500,
                  letterSpacing: 0.2,
                ),
              ),
              if (badge != null) ...[
                SizedBox(height: AppTheme.metrics.kSpace1),
                Text(
                  badge!,
                  maxLines: 1,
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize9,
                    color: _FrostedBarInk.badge,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 单张漫画图片组件
///
/// [Memory Optimization] 移除 AutomaticKeepAliveClientMixin，允许 ListView 回收屏幕
/// 外的图片 Widget，防止大量图片常驻内存导致 OOM（高水位内存超限）。
/// 图片字节由 MangaService 的 LRU 缓存持有，即使 Widget 被回收后滚回来时
/// 也会命中缓存，快速恢复显示。使用 initialHeight 减少布局抖动。
class _ComicPageImage extends StatefulWidget {
  const _ComicPageImage({
    required this.image,
    required this.pageIndex,
    this.backgroundColor,
    this.initialHeight,
    this.onImageLoaded,
    this.onTap,
  });

  final MangaImage image;
  final Color? backgroundColor;
  final int pageIndex;

  /// 上次已知的显示高度（从父组件传入，用于平滑 placeholder 高度防止抖动）
  final double? initialHeight;

  /// 图片成功渲染后回调实际高度
  final ValueChanged<double>? onImageLoaded;

  /// 点击本页图片（放大预览）
  final VoidCallback? onTap;

  @override
  State<_ComicPageImage> createState() => _ComicPageImageState();
}

class _ComicPageImageState extends State<_ComicPageImage> {
  final GlobalKey _containerKey = GlobalKey();

  /// 图片加载完成或刷新后测量并上报容器高度
  void _measureAndReportHeight() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final box =
          _containerKey.currentContext?.findRenderObject() as RenderBox?;
      if (box == null || !box.hasSize) return;
      final h = box.size.height;
      if (h > 0) widget.onImageLoaded?.call(h);
    });
  }

  @override
  Widget build(BuildContext context) {
    final placeholderHeight = widget.initialHeight ?? scaleW(400);
    final s = AppSemantic.of(context);
    final background = widget.backgroundColor ?? s.mediaStage;
    final foreground =
        ThemeData.estimateBrightnessForColor(background) == Brightness.dark
        ? s.onMedia
        : s.onMediaInk;
    final page = ColoredBox(
      key: _containerKey,
      color: background,
      child: MangaImageView(
        image: widget.image,
        width: double.infinity,
        fit: BoxFit.fitWidth,
        onLoad: _measureAndReportHeight,
        loadingBuilder: (_) {
          return SizedBox(
            height: placeholderHeight,
            child: Center(
              child: MangaProgressRing(
                size: scaleW(44),
                color: foreground.withValues(alpha: 0.7),
              ),
            ),
          );
        },
        errorBuilder: (_, e, onRetry) => SizedBox(
          height: placeholderHeight,
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DrawIcon(
                  StrokeIcons.brokenImage,
                  color: foreground.withValues(alpha: 0.6),
                  size: AppTheme.metrics.iconSize48,
                ),
                SizedBox(height: AppTheme.metrics.kSpace12),
                Text(
                  'P${widget.pageIndex} 加载失败',
                  style: AppTextStyles.role(
                    context,
                    fontSize: AppTheme.metrics.fontSize11,
                    color: foreground.withValues(alpha: 0.6),
                  ),
                ),
                SizedBox(height: AppTheme.metrics.kSpace8),
                TextButton.icon(
                  onPressed: onRetry,
                  style: TextButton.styleFrom(
                    foregroundColor: foreground.withValues(alpha: 0.7),
                  ),
                  icon: DrawIcon(
                    StrokeIcons.refresh,
                    color: foreground.withValues(alpha: 0.7),
                    size: AppTheme.metrics.iconSize16,
                  ),
                  label: const Text('重试'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    // 点击整页（含 letterbox）进入放大预览；纵向滚动仍由外层 ListView 赢下手势，
    // 因此不会干扰原本的滑动阅读。
    return GestureDetector(onTap: widget.onTap, child: page);
  }
}

/// 阅读器设置面板
///
/// 包含：图片左右间距 / 预加载图片数 / 自动沉浸倒计时 / 向下滚动自动沉浸开关
class _ReaderSettingsSheet extends StatefulWidget {
  const _ReaderSettingsSheet({required this.viewModel});
  final MangaReaderViewModel viewModel;

  @override
  State<_ReaderSettingsSheet> createState() => _ReaderSettingsSheetState();
}

class _ReaderSettingsSheetState extends State<_ReaderSettingsSheet> {
  late double _padding;
  late int _preloadCount;
  late int _autoImmersiveSec;
  late bool _autoImmersiveOnScroll;
  late int _backgroundColor;

  @override
  void initState() {
    super.initState();
    _padding = widget.viewModel.imageHorizontalPadding.value;
    _preloadCount = widget.viewModel.preloadCount.value;
    _autoImmersiveSec = widget.viewModel.autoImmersiveSeconds.value;
    _autoImmersiveOnScroll = widget.viewModel.autoImmersiveOnScrollDown.value;
    _backgroundColor = widget.viewModel.backgroundColorValue.value;
  }

  void _save() {
    widget.viewModel.imageHorizontalPadding.value = _padding;
    widget.viewModel.preloadCount.value = _preloadCount;
    widget.viewModel.autoImmersiveSeconds.value = _autoImmersiveSec;
    widget.viewModel.autoImmersiveOnScrollDown.value = _autoImmersiveOnScroll;
    widget.viewModel.backgroundColorValue.value = _backgroundColor;
    widget.viewModel.saveSettings();
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    // 设置项标题：小节级（15/600），说明文字：正文级（13/次要色）
    final labelStyle = AppTextStyles.body(context);
    final titleStyle = AppTextStyles.role(
      context,
      fontSize: AppTheme.metrics.fontSize15,
      color: s.textPrimary,
      weight: FontWeight.w600,
    );
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: AppTheme.metrics.kSpace20,
          vertical: AppTheme.metrics.kSpace8,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('阅读设置', style: AppTextStyles.sectionTitle(context)),
            SizedBox(height: AppTheme.metrics.kSpace18),

            // ── 图片左右间距 ──
            Row(
              children: [
                Expanded(child: Text('图片左右间距', style: titleStyle)),
                Text('${_padding.toInt()} %', style: labelStyle),
              ],
            ),
            Slider(
              value: _padding,
              min: 0,
              max: 40,
              divisions: 8,
              onChanged: (v) => setState(() => _padding = v),
            ),
            SizedBox(height: AppTheme.metrics.kSpace12),

            // ── 预加载图片数量 ──
            Text('预加载图片数量', style: titleStyle),
            SizedBox(height: AppTheme.metrics.kSpace8),
            Wrap(
              spacing: AppTheme.metrics.kSpace8,
              children: [1, 3, 5, 10].map((n) {
                final selected = _preloadCount == n;
                return ChoiceChip(
                  label: Text('$n 张'),
                  selected: selected,
                  onSelected: (_) => setState(() => _preloadCount = n),
                );
              }).toList(),
            ),
            SizedBox(height: AppTheme.metrics.kSpace16),

            // ── 自动进入沉浸式时间 ──
            Text('自动进入沉浸模式', style: titleStyle),
            SizedBox(height: AppTheme.metrics.kSpace4),
            Text('进入阅读器后自动隐藏顶底栏（0 = 关闭）', style: labelStyle),
            SizedBox(height: AppTheme.metrics.kSpace8),
            Wrap(
              spacing: AppTheme.metrics.kSpace8,
              children: [0, 3, 5, 10, 30].map((sec) {
                final selected = _autoImmersiveSec == sec;
                return ChoiceChip(
                  label: Text(sec == 0 ? '不自动' : '$sec 秒'),
                  selected: selected,
                  onSelected: (_) => setState(() => _autoImmersiveSec = sec),
                );
              }).toList(),
            ),
            SizedBox(height: AppTheme.metrics.kSpace16),

            // ── 阅读背景色 ──
            Text('阅读背景色', style: titleStyle),
            SizedBox(height: AppTheme.metrics.kSpace8),
            Wrap(
              spacing: AppTheme.metrics.kSpace8,
              runSpacing: AppTheme.metrics.kSpace8,
              children: MangaReaderViewModel.backgroundOptions.map((colorValue) {
                final selected = _backgroundColor == colorValue;
                final label =
                    MangaReaderViewModel.backgroundLabels[colorValue] ?? '';
                return ChoiceChip(
                  avatar: Container(
                    width: AppTheme.metrics.kSpace16,
                    height: AppTheme.metrics.kSpace16,
                    decoration: BoxDecoration(
                      color: Color(colorValue),
                      shape: BoxShape.circle,
                      border: Border.all(color: s.hairline),
                    ),
                  ),
                  label: Text(label),
                  selected: selected,
                  onSelected: (_) =>
                      setState(() => _backgroundColor = colorValue),
                );
              }).toList(),
            ),
            SizedBox(height: AppTheme.metrics.kSpace16),

            // ── 向下滚动自动沉浸 ──
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('向下滚动时自动沉浸', style: titleStyle),
                      SizedBox(height: AppTheme.metrics.kSpace2),
                      Text('向下滚动时自动隐藏顶底栏', style: labelStyle),
                    ],
                  ),
                ),
                AppSwitch(
                  value: _autoImmersiveOnScroll,
                  onChanged: (v) => setState(() => _autoImmersiveOnScroll = v),
                ),
              ],
            ),
            SizedBox(height: AppTheme.metrics.kSpace20),

            // ── 保存按钮 ──
            SizedBox(
              width: double.infinity,
              child: FilledButton(onPressed: _save, child: const Text('保存')),
            ),
          ],
        ),
      ),
    );
  }
}

/// 下一章引导横幅
class _NextChapterBanner extends StatelessWidget {
  const _NextChapterBanner({required this.nextEps, required this.onTap});
  final MangaEps nextEps;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final m = AppTheme.metrics;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace24,
        m.kSpace24,
        m.kSpace24,
        m.kSpace80,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Divider(color: s.hairline),
          SizedBox(height: m.kSpace16),
          Text('本章已读完', style: AppTextStyles.body(context)),
          SizedBox(height: m.kSpace12),
          FilledButton.icon(
            onPressed: onTap,
            icon: DrawIcon(StrokeIcons.navigateNext),
            label: Text('下一章：第 ${nextEps.order} 话'),
          ),
          SizedBox(height: m.kSpace8),
        ],
      ),
    );
  }
}
