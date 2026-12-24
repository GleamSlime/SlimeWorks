library;

/// Manga 设置页骨架：按真实账号/API 分流/代理/图片服务器四组生成。
///
/// 所有分组卡片统一使用 [MangaSettingsCardShell]，内部行由不可见真实控件
/// 撑出与完成态相同的高度，数据返回后不会重排。

import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_skeleton.dart';
import 'package:slime_works/core/widgets/app_text_field.dart';
import 'package:slime_works/pages/settings/components/manga_settings_layout.dart';

/// Manga 设置 Tab 首次加载骨架。
class MangaSettingsSkeleton extends StatelessWidget {
  const MangaSettingsSkeleton({super.key});

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final descriptionStyle = AppTextStyles.role(
      context,
      fontSize: m.fontSize12,
      color: s.textSecondary,
      height: 1.6,
    );

    return AppSkeleton(
      child: ListView(
        key: const ValueKey('manga-settings-skeleton'),
        physics: const NeverScrollableScrollPhysics(),
        padding: mangaSettingsListPadding(context),
        children: [
          const MangaSettingsSectionTitle(
            '账号',
            icon: StrokeIcons.personOutline,
            skeleton: true,
          ),
          const MangaSettingsCardShell(
            key: ValueKey('manga-settings-account-card'),
            child: _AccountSkeletonContent(),
          ),

          SizedBox(height: m.kSpace20),

          const MangaSettingsSectionTitle(
            'API 分流',
            icon: StrokeIcons.altRoute,
            skeleton: true,
          ),
          MangaSettingsCardShell(
            key: const ValueKey('manga-settings-api-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: SkeletonMask(
                        placeholder: Text(
                          kMangaApiSectionDescription,
                          style: descriptionStyle,
                        ),
                        widthFactor: 0.92,
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    SkeletonSlot(
                      placeholder: _testAllButtonPlaceholder(context),
                      child: Center(
                        child: SkeletonLine(
                          width: scaleW(64),
                          height: scaleW(20),
                          radius: m.radiusPill,
                        ),
                      ),
                    ),
                  ],
                ),
                SizedBox(height: m.kSpace8),
                for (final mode in MangaChannelMode.values)
                  MangaSettingsRadioRowSkeleton(
                    placeholder: RadioGroup<MangaChannelMode>(
                      groupValue: MangaChannelMode.direct,
                      onChanged: (_) {},
                      child: RadioListTile<MangaChannelMode>(
                        title: Text(mode.label),
                        subtitle: Text(
                          kMangaChannelSubtitles[mode] ?? '',
                        ),
                        value: mode,
                        dense: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          SizedBox(height: m.kSpace20),

          const MangaSettingsSectionTitle(
            '代理（使用分流时通常无需设置）',
            icon: StrokeIcons.vpnLock,
            skeleton: true,
          ),
          MangaSettingsCardShell(
            key: const ValueKey('manga-settings-proxy-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonMask(
                  placeholder: Text(
                    kMangaProxySectionDescription,
                    style: descriptionStyle,
                  ),
                  widthFactor: 0.92,
                ),
                SizedBox(height: m.kSpace12),
                Row(
                  children: [
                    Expanded(
                      child: SkeletonSlot(
                        placeholder: AppTextField(
                          readOnly: true,
                          decoration: const InputDecoration(
                            labelText: '代理地址',
                            hintText: 'http://127.0.0.1:7890',
                            isDense: true,
                            border: OutlineInputBorder(),
                          ),
                        ),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Padding(
                            padding: EdgeInsets.symmetric(
                              horizontal: m.kSpace12,
                            ),
                            child: SkeletonLine(width: scaleW(140)),
                          ),
                        ),
                      ),
                    ),
                    SizedBox(width: m.kSpace8),
                    SkeletonSlot(
                      placeholder: AnimatedButton(
                        onTap: () {},
                        label: '保存',
                        variant: AnimatedButtonVariant.secondary,
                      ),
                      child: Center(
                        child: SkeletonLine(width: scaleW(32)),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          SizedBox(height: m.kSpace20),

          const MangaSettingsSectionTitle(
            '图片服务器',
            icon: StrokeIcons.image,
            skeleton: true,
          ),
          MangaSettingsCardShell(
            key: const ValueKey('manga-settings-image-server-card'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SkeletonMask(
                  placeholder: Text(
                    kMangaImageServerSectionDescription,
                    style: descriptionStyle,
                  ),
                  widthFactor: 0.92,
                ),
                SizedBox(height: m.kSpace8),
                for (final server in kMangaImageServers)
                  MangaSettingsRadioRowSkeleton(
                    placeholder: RadioGroup<String>(
                      groupValue: kMangaImageServers.first,
                      onChanged: (_) {},
                      child: RadioListTile<String>(
                        title: Text(server),
                        value: server,
                        dense: true,
                      ),
                    ),
                  ),
              ],
            ),
          ),

          SizedBox(height: m.kSpace20),
        ],
      ),
    );
  }
}

/// 未登录账号卡片骨架：与真实账号卡片同样高的图标位、文字列与按钮。
class _AccountSkeletonContent extends StatelessWidget {
  const _AccountSkeletonContent();

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    final titleHeight = mangaSettingsLineHeight(
      context,
      AppTextStyles.cardTitle(context),
    );
    final subtitleHeight = mangaSettingsLineHeight(
      context,
      AppTextStyles.role(
        context,
        fontSize: m.fontSize12,
        color: s.textTertiary,
        height: 1.6,
      ),
    );
    return SkeletonSlot(
      placeholder: Row(
        children: [
          SizedBox(width: m.iconSize40, height: m.iconSize40),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('尚未登录', style: AppTextStyles.cardTitle(context)),
                SizedBox(height: m.kSpace2),
                Text(
                  '登录后可收藏、下载漫画',
                  style: AppTextStyles.role(
                    context,
                    fontSize: m.fontSize12,
                    color: s.textTertiary,
                    height: 1.6,
                  ),
                ),
              ],
            ),
          ),
          AnimatedButton(
            icon: StrokeIcons.login,
            iconSize: m.iconSize16,
            label: '登录',
            onTap: () {},
          ),
        ],
      ),
      child: SingleChildScrollView(
        physics: const NeverScrollableScrollPhysics(),
        child: Row(
        children: [
          SkeletonLine(
            width: m.iconSize40,
            height: m.iconSize40,
            radius: m.radius10,
          ),
          SizedBox(width: m.kSpace12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                FractionallySizedBox(
                  widthFactor: 0.42,
                  child: SkeletonLine(height: titleHeight),
                ),
                SizedBox(height: m.kSpace2),
                FractionallySizedBox(
                  widthFactor: 0.68,
                  child: SkeletonLine(height: subtitleHeight),
                ),
              ],
            ),
          ),
          SkeletonLine(
            width: scaleW(64),
            height: m.kSpace32,
            radius: m.radiusPill,
          ),
        ],
        ),
      ),
    );
  }
}

/// 与真实“全部测速”按钮同尺寸的不可见占位按钮。
Widget _testAllButtonPlaceholder(BuildContext context) {
  final m = AppTheme.metrics;
  return OutlinedButton.icon(
    icon: DrawIcon(StrokeIcons.speed, size: m.iconSize16),
    label: const Text('全部测速'),
    onPressed: () {},
    style: OutlinedButton.styleFrom(
      padding: EdgeInsets.symmetric(
        horizontal: m.kSpace10,
        vertical: m.kSpace6,
      ),
      minimumSize: Size.zero,
      tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      visualDensity: VisualDensity.compact,
    ),
  );
}
