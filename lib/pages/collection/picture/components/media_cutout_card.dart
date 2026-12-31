import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';

import 'package:slime_works/core/index.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/pages/collection/picture/components/debug_image_size_badge.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';

import 'media_cutout_geometry.dart';
export 'media_cutout_geometry.dart';

/// 媒体库四类卡共用的外壳：封面挖洞 + 实色文字区
///
/// 白表面咬进图里：左下的类型标签贴着图的左边缘和下边缘长出来，它的上边和右边
/// 各接一块内凹垫角；右上的深色标签用同一条弧的另一头，一块垫角往左铺、一块往下铺。
/// 标签底色取 [AppSemantic.surface]（也就是卡片自己那层表面），所以暗色档下
/// 挖出来的仍然是同一个形状，不会变成一块贴上去的白贴纸。
///
/// 三层动效各走各的时长：外壳描边+投影（[AppMotion.emphasis]）→ 封面推近
/// （[AppMotion.entrance]，比壳慢一档，所以悬停途中壳已稳而图还在推）→ 右下那颗
/// 按钮浮出（[AppMotion.slow]）。
class MediaCutoutCard extends StatelessWidget {
  const MediaCutoutCard({
    super.key,
    required this.media,
    required this.label,
    required this.title,
    this.tagLabel,
    this.tagIcon,
    this.topLeftTag,
    this.titleMaxLines = 1,
    this.body,
    this.bodyMono = false,
    this.footIcon,
    this.footName,
    this.footReadout,
    this.trailingIcon,
    this.trailingOnTap,
    this.trailingAtRest = false,
    this.mediaOverlay,
    this.selected = false,
    this.hovered = false,
    this.withFoot = true,
  });

  /// 封面本体（占位、模糊、调试徽标都由调用方决定，镂空层不关心图源）
  final Widget media;

  /// 左下镂空标签：卡片类型
  final String label;

  /// 右上镂空标签：主读数（条数 / 时长），为空则不挖这一块
  final String? tagLabel;
  final StrokeIcon? tagIcon;

  /// 左上角小标签：资源标签，为空不显示
  final String? topLeftTag;

  final String title;

  /// 标题行数：资源名允许两行，集合/文件夹保持单行
  final int titleMaxLines;

  /// 次级说明：集合的所在目录 / 文件夹的资源摘要 / 智能文件夹的正则
  final String? body;

  /// 正文走等宽（正则模式）
  final bool bodyMono;

  final StrokeIcon? footIcon;
  final String? footName;

  /// 页脚右读数：体积
  final String? footReadout;

  /// 右下那颗悬停才浮出的按钮（收藏 / 编辑）
  final StrokeIcon? trailingIcon;
  final VoidCallback? trailingOnTap;

  /// 静止时也把它显示出来（已收藏要常驻可读，不能只在悬停时露一下）
  final bool trailingAtRest;

  /// 图区内的覆盖层：丢失徽标、悬停抽帧进度条
  final Widget? mediaOverlay;

  final bool selected;
  final bool hovered;

  /// 资源卡不带页脚：瀑布流里每格多一行元数据只会糊成噪声
  final bool withFoot;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final lifted = selected || hovered;
    final textScale = MediaCutoutGeometry.textScaleOf(context);
    return Container(
      decoration: AppCard.glassDecoration(
        context,
        borderRadius: appMetrics.radiusCard,
        selected: selected,
        lifted: lifted,
      ),
      // Container 已经把描边让进盒子，这里只补上圆角差
      child: ClipRRect(
        borderRadius: BorderRadius.all(
          Radius.circular(appMetrics.radiusCard.topLeft.x - MediaCutoutGeometry.edge),
        ),
        child: Stack(
          children: [
            Column(
              children: [
                Expanded(
                  child: Obx(() {
                    final privacyOn = privacyModeEnabled();
                    return _CutoutMedia(
                      label: label,
                      tagLabel: tagLabel,
                      tagIcon: tagIcon,
                      // 左上角是用户标签/智能匹配规则等自由文本，隐私态一并隐藏。
                      topLeftTag: privacyOn ? null : topLeftTag,
                      overlay: mediaOverlay,
                      hovered: hovered,
                      child: media,
                    );
                  }),
                ),
                SizedBox(
                  height: MediaCutoutGeometry.contentExtent(
                    withFoot: withFoot,
                    titleLines: titleMaxLines,
                    textScale: textScale,
                  ),
                  child: _CutoutContent(
                    title: title,
                    titleMaxLines: titleMaxLines,
                    body: body,
                    bodyMono: bodyMono,
                    footIcon: footIcon,
                    footName: footName,
                    footReadout: footReadout,
                    withFoot: withFoot,
                  ),
                ),
              ],
            ),
            // 右下那颗按钮压在文字区右下角，浮出时盖住右读数
            if (trailingIcon != null) _trailing(s),
          ],
        ),
      ),
    );
  }

  /// 悬停浮出的按钮：静止是淡掉 + 往下沉
  ///
  /// 移动端没有悬停这一档，按钮常驻，否则收藏/编辑就没有入口了。
  Widget _trailing(AppSemantic s) {
    final visible = hovered || trailingAtRest || PlatformUtil.isMobile;
    return Positioned(
      right: MediaCutoutGeometry.trailingInset,
      bottom: MediaCutoutGeometry.trailingInset,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: AppMotion.slow,
          curve: AppMotion.decelerate,
          child: AnimatedSlide(
            offset: visible ? Offset.zero : const Offset(0, 0.3),
            duration: AppMotion.slow,
            curve: AppMotion.decelerate,
            child: GestureDetector(
              onTap: trailingOnTap,
              behavior: HitTestBehavior.opaque,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: s.accentSolid,
                  borderRadius: appMetrics.radiusPill,
                  boxShadow: s.elevation(Elevation.raised),
                ),
                child: SizedBox(
                  width: MediaCutoutGeometry.trailingSize,
                  height: MediaCutoutGeometry.trailingSize,
                  child: Center(
                    child: DrawIcon(trailingIcon!, size: scaleW(14), color: s.accentOn),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 封面那一格：图 + 底部白纱 + 两块镂空标签
///
/// 推近只推画层：垫角和标签钉在格子上，图在它们底下自己放大，接缝不会跟着抖。
class _CutoutMedia extends StatelessWidget {
  const _CutoutMedia({
    required this.child,
    required this.label,
    required this.hovered,
    this.tagLabel,
    this.tagIcon,
    this.topLeftTag,
    this.overlay,
  });

  final Widget child;
  final String label;
  final String? tagLabel;
  final StrokeIcon? tagIcon;
  final String? topLeftTag;
  final Widget? overlay;
  final bool hovered;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final scrim = s.surface;
    return ClipRect(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: AnimatedScale(
              scale: hovered ? 1.05 : 1.0,
              duration: AppMotion.entrance,
              curve: AppMotion.decelerate,
              child: child,
            ),
          ),
          // 白纱：从底部往上走到透明。中间那档必须是同一种透明的表面色，
          // 否则淡出会往黑走。
          Positioned.fill(
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: <Color>[
                      scrim.withAlpha((MediaCutoutGeometry.scrimAlpha * 255).round()),
                      scrim.withAlpha(0),
                      scrim.withAlpha(0),
                    ],
                    stops: const <double>[0, 0.5, 1],
                  ),
                ),
              ),
            ),
          ),
          if (overlay != null) Positioned.fill(child: overlay!),
          // 资源标签贴左上角，直接盖在图上：用户扫一眼就能看出分类
          if (topLeftTag != null && topLeftTag!.isNotEmpty)
            Positioned(
              left: appMetrics.kSpace6,
              top: appMetrics.kSpace6,
              child: _CutoutTopTag(text: topLeftTag!),
            ),
          // 资源卡关掉叠加信息时 label 是空串：不挖这一格，否则图上贴一枚空标签
          if (label.isNotEmpty) Positioned(left: 0, bottom: 0, child: _CutoutLabel(text: label)),
          if (tagLabel != null && tagLabel!.isNotEmpty)
            Positioned(
              right: 0,
              top: 0,
              child: _CutoutTag(text: tagLabel!, icon: tagIcon),
            ),
        ],
      ),
    );
  }
}

/// 左下那枚表面色标签和它的两块垫角
///
/// 垫角**锚在标签自己的边上**（探出一档、回叠 1px），不锚在量出来的横坐标上：
/// 标签宽度是内衬撑出来的，类型名换一档就差几像素，横坐标摆法会在接缝处
/// 留缝或压边，锚在边上则永远咬住。
/// 左上角资源标签：半透明表面底，暗色封面下也能读清
class _CutoutTopTag extends StatelessWidget {
  const _CutoutTopTag({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        color: s.surface.withAlpha(214),
        borderRadius: appMetrics.radiusPill,
      ),
      child: Padding(
        padding: EdgeInsets.symmetric(horizontal: appMetrics.kSpace8, vertical: appMetrics.kSpace4),
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: scaleW(110)),
          child: Text(
            text,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyles.overline(context).copyWith(color: s.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _CutoutLabel extends StatelessWidget {
  const _CutoutLabel({required this.text});

  final String text;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final over = MediaCutoutGeometry.labelFlare - MediaCutoutGeometry.edge;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Transform.translate(
          offset: Offset(0, scaleW(1)),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: s.surface,
              borderRadius: BorderRadius.only(
                topRight: Radius.circular(MediaCutoutGeometry.labelRadius),
              ),
            ),
            child: Padding(
              padding: EdgeInsets.symmetric(
                horizontal: MediaCutoutGeometry.labelPadX,
                vertical: MediaCutoutGeometry.labelPadY,
              ),
              child: Text(
                text,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyles.overline(context),
              ),
            ),
          ),
        ),
        // 上边外侧那块：内凹的斜边正好接住标签的上边
        Positioned(
          left: -MediaCutoutGeometry.edge,
          top: -over + scaleW(1),
          child: _Flare(side: MediaCutoutGeometry.labelFlare, color: s.surface),
        ),
        // 右边外侧那块：内凹斜边从标签右上角扫到图的下边
        Positioned(
          right: -over,
          bottom: -MediaCutoutGeometry.edge,
          child: _Flare(side: MediaCutoutGeometry.labelFlare, color: s.surface),
        ),
      ],
    );
  }
}

/// 右上那枚墨色标签和它的两块垫角：贴着图的上边和右边，只有左下一个圆角
///
/// 垫角用同一块弧的另一头（尖角落右上）：一块从标签左上角往左铺、
/// 一块从右下角往下铺。
class _CutoutTag extends StatelessWidget {
  const _CutoutTag({required this.text, this.icon});

  final String text;
  final StrokeIcon? icon;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    final over = MediaCutoutGeometry.tagFlare - MediaCutoutGeometry.edge;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        DecoratedBox(
          decoration: BoxDecoration(
            color: s.accentSolid,
            borderRadius: BorderRadius.only(
              bottomLeft: Radius.circular(MediaCutoutGeometry.tagRadius),
            ),
            boxShadow: s.elevation(Elevation.raised),
          ),
          child: Padding(
            padding: EdgeInsets.symmetric(
              horizontal: MediaCutoutGeometry.tagPadX,
              vertical: MediaCutoutGeometry.tagPadY,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  DrawIcon(icon!, size: MediaCutoutGeometry.avatarIcon, color: s.accentOn),
                  SizedBox(width: appMetrics.kSpace4),
                ],
                Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyles.role(
                    context,
                    fontSize: appMetrics.fontSize11,
                    weight: FontWeight.w600,
                    height: 1.4,
                    color: s.accentOn,
                  ).copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
                ),
              ],
            ),
          ),
        ),
        Positioned(
          left: -over,
          top: 0,
          child: _Flare(side: MediaCutoutGeometry.tagFlare, color: s.accentSolid, flip: false),
        ),
        Positioned(
          right: -MediaCutoutGeometry.edge,
          bottom: -over,
          child: _Flare(side: MediaCutoutGeometry.tagFlare, color: s.accentSolid, flip: false),
        ),
      ],
    );
  }
}

/// 文字区：标题 + 说明 + 一条发丝线 + 页脚
///
/// 高度由 [MediaCutoutGeometry.contentExtent] 钉死（网格按同一份数反推卡片高），
/// 多出来的余量落在正文那一段下面，所以标题和页脚的位置始终稳。
class _CutoutContent extends StatelessWidget {
  const _CutoutContent({
    required this.title,
    required this.withFoot,
    this.titleMaxLines = 1,
    this.body,
    this.bodyMono = false,
    this.footIcon,
    this.footName,
    this.footReadout,
  });

  final String title;
  final int titleMaxLines;
  final String? body;
  final bool bodyMono;
  final StrokeIcon? footIcon;
  final String? footName;
  final String? footReadout;
  final bool withFoot;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return ColoredBox(
      color: s.surface,
      child: Padding(
        padding: EdgeInsets.all(MediaCutoutGeometry.pad),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 标题按自身行数占高，不再和正文平分剩余空间：此前 Flexible 与
            // Expanded 各占一半，两行正文只拿到一半高度，第二行会被截掉。
            PrivateText(
              title,
              maxLines: titleMaxLines,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyles.cardTitle(context),
            ),
            SizedBox(height: MediaCutoutGeometry.titleGap),
            Expanded(
              child: body == null || body!.isEmpty
                  ? const SizedBox.shrink()
                  : PrivateText(
                      body!,
                      maxLines: withFoot ? 2 : 1,
                      overflow: TextOverflow.ellipsis,
                      style: bodyMono
                          ? AppTextStyles.mono(context, size: appMetrics.fontSize11)
                          : AppTextStyles.caption(context),
                    ),
            ),
            if (withFoot) ...[
              SizedBox(height: MediaCutoutGeometry.blockGap),
              SizedBox(
                height: appMetrics.strokeHairline,
                child: ColoredBox(color: s.hairline),
              ),
              SizedBox(height: MediaCutoutGeometry.blockGap),
              Row(
                children: [
                  if (footIcon != null) ...[
                    _Avatar(icon: footIcon!),
                    SizedBox(width: appMetrics.kSpace8),
                  ],
                  Expanded(
                    child: PrivateText(
                      footName ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyles.caption(context),
                    ),
                  ),
                  SizedBox(width: appMetrics.kSpace8),
                  Text(
                    footReadout ?? '',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyles.caption(context).copyWith(
                      color: s.textSecondary,
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 页脚那个圆底图标：容器底 + 描边，只当"这一行讲的是什么"的锚点
class _Avatar extends StatelessWidget {
  const _Avatar({required this.icon});

  final StrokeIcon icon;

  @override
  Widget build(BuildContext context) {
    final s = AppSemantic.of(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: s.accentContainer,
        border: Border.all(color: s.accentContainerBorder),
      ),
      child: SizedBox(
        width: MediaCutoutGeometry.avatarSize,
        height: MediaCutoutGeometry.avatarSize,
        child: Center(
          child: DrawIcon(icon, size: MediaCutoutGeometry.avatarIcon, color: s.textSecondary),
        ),
      ),
    );
  }
}

/// 一块内凹垫角：四块共用同一条 path，只是朝向和颜色
///
/// 视野里是贴着某一个角、斜边内凹的月牙：转 +90° 尖角落在**左下**（表面色那两块），
/// 转 −90° 落在**右上**（墨色那两块）。盒子是正方形，绕中心转正好落回自己那一格。
class _Flare extends StatelessWidget {
  const _Flare({required this.side, required this.color, this.flip = true});

  final double side;
  final Color color;

  /// true = 尖角左下，false = 尖角右上
  final bool flip;

  @override
  Widget build(BuildContext context) {
    return Transform.rotate(
      angle: flip ? math.pi / 2 : -math.pi / 2,
      child: CustomPaint(size: Size(side, side), painter: _FlarePainter(color)),
    );
  }
}

class _FlarePainter extends CustomPainter {
  const _FlarePainter(this.color);

  final Color color;

  /// 归一化系数：控制点落在 0.78 / 1.0 两档上，斜边才读起来是一条连续的弧
  static const _c1x = 0.77998, _c1y = 0.999805, _c2x = 1.000145, _c2y = 0.78154;

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.shortestSide;
    canvas.drawPath(
      Path()
        ..moveTo(0, s)
        ..cubicTo(_c1x * s, _c1y * s, _c2x * s, _c2y * s, s, 0)
        ..lineTo(s, s)
        ..close(),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(_FlarePainter old) => old.color != color;
}

/// 卡片封面那一层：取图、隐私打码、加载失败兜底、调试徽标
///
/// 四类卡的封面逻辑本来各抄了一份同样的四段（http/本地、隐私模糊、占位、debug 尺寸），
/// 收到这里一份。镂空样式只关心"图区里放什么"，图源怎么解码归这里管。
///
/// 生成中的封面必须走加载态而不是错误图标：`source` 为空只代表"还没有图"，
/// 不等于"图坏了"；远程封面首次请求时节点可能正在按需生成（或忙回 503），
/// 因此对 http 源保留有限次退避重试，生成完成后无需用户退出重进页面。
class MediaCardCover extends StatefulWidget {
  const MediaCardCover({
    super.key,
    required this.source,
    required this.placeholderIcon,
    this.lostIcon,
    this.isLost = false,
    this.loading = false,
    this.handoffSource,
    this.onDefinitiveFailure,
  });

  final String? source;

  /// 没有封面时显示的图标
  final StrokeIcon placeholderIcon;

  /// 丢失 / 解码失败时的图标，缺省沿用 [placeholderIcon]
  final StrokeIcon? lostIcon;

  final bool isLost;

  /// 封面正在生成（本地视频抽帧 / 音频提取 / 远程节点按需生成）：
  /// `source` 仍为空时显示加载指示器，而不是占位图标。
  final bool loading;

  /// 降级交接源：来源卡片刚展示过、已解码缓存的封面（如集合详情首格
  /// 垫集合卡封面）。与 [source] 不同且可用时先垫在上方秒出，真实封面
  /// 首帧到达后移除——避免首次打开详情时首格白屏。仅本地路径有效，
  /// 远程 URL 会多打一次下载，交给调用方判断。
  final String? handoffSource;

  /// 重试耗尽仍失败（确认没有封面）：宿主可据此记住否定结果，避免滚动重建后再打请求
  final VoidCallback? onDefinitiveFailure;

  @override
  State<MediaCardCover> createState() => _MediaCardCoverState();
}

class _MediaCardCoverState extends State<MediaCardCover> {
  /// 远程封面解码失败后的重试次数（节点首次按需生成可能超时，重试即可命中缓存）。
  int _retryCount = 0;

  /// 重试上限：超过后按「封面损坏」处理，避免对真实失效的资源无限打请求。
  static const int _kMaxRetries = 3;

  Timer? _retryTimer;

  /// 终态失败只上报一次，避免同一张图反复触发宿主 setState
  bool _failureNotified = false;

  /// 交接层是否已完成使命（真实封面首帧已渲染）。
  bool _handoffDone = false;

  @override
  void didUpdateWidget(covariant MediaCardCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.source != widget.source ||
        oldWidget.handoffSource != widget.handoffSource) {
      _retryTimer?.cancel();
      _retryTimer = null;
      _retryCount = 0;
      _failureNotified = false;
      _handoffDone = false;
    }
  }

  @override
  void dispose() {
    _retryTimer?.cancel();
    super.dispose();
  }

  /// 远程封面解码上限：布局宽 × dpr；布局还没量出来（首帧）时退回配置档位。
  int? _remoteDecodeWidth(MediaPrefsService? prefs, double layoutWidth, double dpr) {
    if (layoutWidth.isFinite && layoutWidth > 0) {
      final px = (layoutWidth * dpr).round();
      // 夹一个下限：超窄格子算出来只有几十像素，封面会糊成一片色块
      return px < 96 ? 96 : px;
    }
    final fallback = prefs?.effectiveRemoteCoverWidth ?? 0;
    return fallback > 0 ? fallback : null;
  }

  /// 远程封面加载失败后按 0.6s、1.2s、2.4s 退避重试，并清掉失败的图片缓存。
  void _scheduleRetry(ImageProvider provider) {
    if (_retryCount >= _kMaxRetries) return;
    if (_retryTimer?.isActive ?? false) return;
    _retryTimer = Timer(Duration(milliseconds: 600 * (1 << _retryCount)), () async {
      _retryTimer = null;
      if (!mounted) return;
      // 失败结果可能仍挂在 ImageCache 上，先驱逐再重建才能重新发起请求
      await provider.evict();
      if (mounted) setState(() => _retryCount++);
    });
  }

  @override
  Widget build(BuildContext context) {
    // 用 Obx 自己监听隐私开关，而不是靠宿主卡片那几个 ever(prefs.privacyMode) worker：
    // 伪封面是新增的第三条通路，四类卡都从这里过，一处监听就够了。
    return Obx(() => _cover(context));
  }

  Widget _cover(BuildContext context) {
    final s = AppSemantic.of(context);
    final src = widget.source;
    final prefs = getIt.isRegistered<MediaPrefsService>() ? getIt.get<MediaPrefsService>() : null;
    // 两个开关在任何提前 return 之前无条件读一遍：Obx 只登记本次构建真读到的 Rx，
    // 写在 return 后面会让没有封面的卡片这次构建漏听，之后切换开关不再重绘。
    final fakeCover = prefs?.fakeCover.value ?? false;
    final privacyOn = prefs?.privacyMode.value ?? false;
    // 「还没有封面」与「封面丢了/解码失败」是两回事：
    // 前者显示占位图标（或在生成中显示加载态），后者才显示 lostIcon。
    //
    // 底色统一用 s.surface（= 卡片本体色），不再用 surfaceSunken：
    // 文件夹卡、集合卡、智能文件夹卡都长在 MediaCutoutCard 上，差别只有
    // "有没有封面"；占位区偏深一档会让没封面的那类看着像另一种卡片。
    final placeholder = _CoverPlaceholder(icon: widget.placeholderIcon, background: s.surface);
    final broken = _CoverPlaceholder(
      icon: widget.lostIcon ?? widget.placeholderIcon,
      background: s.surface,
    );
    final loading = _CoverLoading(background: s.surface);
    if (widget.isLost) return broken;
    if (src == null || src.isEmpty) {
      return widget.loading ? loading : placeholder;
    }

    // 伪封面：整张换成设置里指定的那张无害图片，不糊也不加锁角标，优先于隐私模糊
    if (fakeCover) return const FakeCover();

    // 远程源也要给解码上限：节点 URL 没带 width 时（兜底原图、或清晰度设成原图档）
    // 会返回原尺寸字节，不设 cacheWidth 就是整张 4K 解码进内存。
    // 拿布局宽度 × devicePixelRatio 作上限——比屏幕上真有多少像素多一点，
    // 既不会糊也不会为看不见的像素付内存。
    final isHttp = src.startsWith('http');
    final dpr = MediaQuery.maybeDevicePixelRatioOf(context) ?? 1.0;
    // 远程源的解码上限要按格子实际宽度算，而宽度只有在布局阶段才知道：
    // 用 LayoutBuilder 把子节点建在布局约束里，坏处是多一层，好处是首帧就是准的。
    if (isHttp) {
      return LayoutBuilder(
        builder: (layoutContext, constraints) {
          final w = constraints.hasBoundedWidth ? constraints.maxWidth : 0.0;
          return _buildImage(
            context,
            s,
            prefs,
            src,
            isHttp: true,
            cacheWidth: _remoteDecodeWidth(prefs, w, dpr),
            privacyOn: privacyOn,
            loading: loading,
            broken: broken,
          );
        },
      );
    }
    final localWidth = prefs?.localPreviewWidth.value ?? 480;
    return _buildImage(
      context,
      s,
      prefs,
      src,
      isHttp: false,
      cacheWidth: localWidth > 0 ? localWidth : null,
      privacyOn: privacyOn,
      loading: loading,
      broken: broken,
    );
  }

  Widget _buildImage(
    BuildContext context,
    AppSemantic s,
    MediaPrefsService? prefs,
    String src, {
    required bool isHttp,
    required int? cacheWidth,
    required bool privacyOn,
    required Widget loading,
    required Widget broken,
  }) {
    // 封面与 debug 徽标共用同一个 provider，徽标才不会触发第二次下载/解码
    final provider = ResizeImage.resizeIfNeeded(
      cacheWidth,
      null,
      isHttp ? NetworkImage(src) : FileImage(File(src)),
    );
    // 交接层：来源卡片刚展示过、已在 ImageCache 的封面先垫在真实封面上方，
    // 真实封面首帧到达后移除。同图内容，切换不可见。
    final handoff = widget.handoffSource;
    final handoffActive =
        handoff != null && handoff.isNotEmpty && handoff != src && !_handoffDone;
    final image = Image(
      image: provider,
      fit: BoxFit.cover,
      // 远程封面首帧到达前显示加载态：节点生成封面可能需要数秒，空白/占位会像加载失败
      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
        if (wasSynchronouslyLoaded || frame != null) {
          if (handoffActive) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted && !_handoffDone) {
                setState(() => _handoffDone = true);
              }
            });
          }
          return child;
        }
        return loading;
      },
      errorBuilder: (_, _, _) {
        // 本地文件解码失败不可恢复；远程多半是节点还在生成或瞬时 503，退避后重试
        final willRetry = isHttp && _retryCount < _kMaxRetries;
        if (willRetry) {
          _scheduleRetry(provider);
          return loading;
        }
        if (!_failureNotified && widget.onDefinitiveFailure != null) {
          _failureNotified = true;
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) widget.onDefinitiveFailure?.call();
          });
        }
        return broken;
      },
    );
    final Widget coverWidget;
    if (handoffActive) {
      final handoffIsHttp = handoff.startsWith('http');
      // 交接层只在本地路径下启用（调用方约定），远程 URL 会多打一次下载；
      // 这里兜底按类型构造，保持与真实封面同一解码档位以便命中缓存。
      final handoffProvider = ResizeImage.resizeIfNeeded(
        cacheWidth,
        null,
        handoffIsHttp ? NetworkImage(handoff) : FileImage(File(handoff)),
      );
      coverWidget = Stack(
        fit: StackFit.expand,
        children: [
          Positioned.fill(child: image),
          Positioned.fill(
            child: IgnorePointer(
              child: Image(
                image: handoffProvider,
                fit: BoxFit.cover,
                gaplessPlayback: false,
              ),
            ),
          ),
        ],
      );
    } else {
      coverWidget = image;
    }

    if (privacyOn) {
      final sigma = prefs?.privacyBlurSigma.value ?? 15.0;
      return Stack(
        fit: StackFit.expand,
        children: [
          coverWidget,
          BackdropFilter(
            filter: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
            child: const ColoredBox(color: Colors.transparent),
          ),
          Center(
            child: DecoratedBox(
              decoration: BoxDecoration(color: s.scrim, borderRadius: appMetrics.radius999),
              child: Padding(
                padding: EdgeInsets.all(appMetrics.kSpace6),
                child: DrawIcon(
                  StrokeIcons.lockOutline,
                  size: appMetrics.iconSize16,
                  // 隐私遮罩压的是封面本身，图标走恒白的媒体 chrome 档
                  color: s.onMediaSecondary,
                ),
              ),
            ),
          ),
        ],
      );
    }
    if (!kDebugMode) return coverWidget;
    // 右下角标一枚真实解码尺寸，用来核对「本地/远程清晰度」到底生效了没
    return Stack(
      fit: StackFit.expand,
      children: [
        coverWidget,
        Positioned(
          right: appMetrics.kSpace4,
          bottom: appMetrics.kSpace4,
          child: DebugImageSizeBadge(provider: provider),
        ),
      ],
    );
  }
}

/// 封面生成中：实色底 + 居中加载指示器
class _CoverLoading extends StatelessWidget {
  const _CoverLoading({required this.background});

  final Color background;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: background,
      child: Center(
        child: SizedBox(
          width: scaleW(28),
          height: scaleW(28),
          child: CircularProgressIndicator(
            strokeWidth: appMetrics.strokeEmphasis,
            color: AppSemantic.of(context).textTertiary,
          ),
        ),
      ),
    );
  }
}

/// 无封面 / 封面读不出来时的实色底 + 居中图标
class _CoverPlaceholder extends StatelessWidget {
  const _CoverPlaceholder({required this.icon, required this.background});

  final StrokeIcon icon;
  final Color background;

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: background,
      child: Center(
        child: DrawIcon(icon, size: scaleW(44), color: AppSemantic.of(context).textTertiary),
      ),
    );
  }
}
