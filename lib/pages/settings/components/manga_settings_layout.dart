library;

/// Manga 设置页共享布局：分组标题、卡片外壳、文案与分区间距由真实内容与骨架共用。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/icons/stroke_geometry.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/section_header.dart';

const String kMangaDefaultCdnIp = '104.18.227.172';

const List<String> kMangaImageServers = [
  'storage1.picacomic.com',
  's3.picacomic.com',
  's2.picacomic.com',
  'storage-b.picacomic.com',
  'storage.diwodiwo.xyz',
];

const Map<MangaChannelMode, String> kMangaChannelSubtitles = {
  MangaChannelMode.direct: '标准 DNS 解析，网络环境良好时使用',
  MangaChannelMode.channel2: 'IP 直连 104.21.91.145（Cloudflare 节点，推荐）',
  MangaChannelMode.channel3: 'IP 直连 188.114.98.153（Cloudflare 节点）',
  MangaChannelMode.cdnIp: '自定义 CDN IP，可填入获取的节点地址',
  MangaChannelMode.jpProxy: '反代节点 bika-api.jpacg.cc（JP）',
  MangaChannelMode.usProxy: '反代节点 bika2-api.jpacg.cc（US）',
};

const String kMangaApiSectionDescription =
    '分流通过 IP 直连或反向代理绕过 DNS 封锁，使用分流时通常无需设置代理。';
const String kMangaProxySectionDescription =
    '支持 HTTP 代理（http://host:port）或 SOCKS5 代理（socks5://host:port）。清空后保存以禁用代理。';
const String kMangaImageServerSectionDescription =
    '当某个服务器访问缓慢时可以切换。通常 storage1 或 s3 速度较快。';

/// 设置页列表内边距。
EdgeInsets mangaSettingsListPadding(BuildContext context) {
  final m = AppTheme.metrics;
  return mobileContentPadding(
    context,
    EdgeInsets.symmetric(horizontal: m.kSpace12, vertical: m.kSpace16),
  );
}

/// 设置页卡片外壳：统一卡片圆角、外边距与 12 内边距。
class MangaSettingsCardShell extends StatelessWidget {
  const MangaSettingsCardShell({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: EdgeInsets.all(m.kSpace12),
        child: child,
      ),
    );
  }
}

/// 设置页分组标题：骨架使用同样的 24 高图标位与标题行高。
class MangaSettingsSectionTitle extends StatelessWidget {
  const MangaSettingsSectionTitle(
    this.title, {
    super.key,
    this.icon,
    this.skeleton = false,
  });

  final String title;
  final StrokeIcon? icon;
  final bool skeleton;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    if (!skeleton) {
      return SectionBadgeTitle(
        title,
        icon: icon,
        padding: EdgeInsets.only(bottom: m.kSpace8),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: m.kSpace8),
      child: Row(
        children: [
          SkeletonLine(
            width: m.kSpace24,
            height: m.kSpace24,
            radius: m.radius6,
          ),
          SizedBox(width: m.kSpace8),
          Flexible(
            child: SkeletonMask(
              placeholder: Text(
                title,
                style: AppTextStyles.sectionTitle(context),
              ),
              widthFactor: 0.55,
            ),
          ),
        ],
      ),
    );
  }
}

/// 单行文本在给定样式与系统字号缩放下的实际行高。
double mangaSettingsLineHeight(BuildContext context, TextStyle style) {
  final fontSize = style.fontSize ?? 12;
  final scaled = MediaQuery.textScalerOf(context).scale(fontSize);
  return scaled * (style.height ?? 1.2);
}

/// 设置卡片里的单选行：不可见真实 RadioListTile 撑高，表面统一骨架行。
class MangaSettingsRadioRowSkeleton extends StatelessWidget {
  const MangaSettingsRadioRowSkeleton({
    super.key,
    required this.placeholder,
  });

  final Widget placeholder;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final lineHeight = mangaSettingsLineHeight(
      context,
      AppTextStyles.body(context),
    );
    return SkeletonSlot(
      placeholder: SizedBox(width: double.infinity, child: placeholder),
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: EdgeInsets.symmetric(horizontal: m.kSpace16),
            child: Row(
              children: [
                SkeletonCircle(size: m.iconSize18),
                SizedBox(width: m.kSpace16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FractionallySizedBox(
                        widthFactor: 0.42,
                        child: SkeletonLine(height: lineHeight),
                      ),
                      SizedBox(height: m.kSpace6),
                      FractionallySizedBox(
                        widthFactor: 0.72,
                        child: SkeletonLine(
                          height: mangaSettingsLineHeight(
                            context,
                            AppTextStyles.caption(context),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
