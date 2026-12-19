import 'package:flutter_widget_from_html/flutter_widget_from_html.dart';
import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';

import 'package:slime_works/components/icons/draw_icon.dart';
import 'package:slime_works/components/icons/stroke_icons.g.dart';
import 'package:slime_works/core/theme/app_semantics.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/logger.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/core/widgets/app_card.dart';
import 'package:slime_works/core/widgets/empty_state.dart';
import 'package:slime_works/pages/game_library/detail/components/game_detail_utils.dart';
import 'package:slime_works/view_models/game_library/game_library_detail_viewmodel.dart';

const Loggers _logger = Loggers(name: '游戏详情');

/// 萌娘百科面板：桌面端位于详情页右侧约 4/6 宽度，窄屏时回落到统计页签底部。
class GameDetailMoegirlPanel extends StatelessWidget {
  const GameDetailMoegirlPanel({
    super.key,
    required this.viewModel,
    this.fillHeight = false,
  });

  final GameLibraryDetailViewModel viewModel;
  final bool fillHeight;

  @override
  Widget build(BuildContext context) {
    final m = AppTheme.metrics;
    final Widget content = Obx(() {
      final bool loading = viewModel.moegirlLoading.value;
      final String html = viewModel.moegirlHtml.value;
      final String error = viewModel.moegirlError.value;
      if (loading) {
        return const AppLoading(message: '正在加载萌娘百科...');
      }
      if (error.isNotEmpty) {
        return EmptyState(
          title: '萌娘百科加载失败',
          description: error,
          icon: StrokeIcons.warningAmber,
          compact: true,
          action: OutlinedButton.icon(
            onPressed: viewModel.retryMoegirl,
            icon: DrawIcon(StrokeIcons.refresh, size: m.iconSize16),
            label: const Text('重试'),
          ),
        );
      }
      if (html.isEmpty) {
        return const EmptyState(
          title: '暂无百科内容',
          description: '未找到该游戏的萌娘百科条目。',
          icon: StrokeIcons.menuBook,
          compact: true,
        );
      }
      return _buildHtml(context, html);
    });

    final Widget scrollable = SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace8,
        m.kSpace16,
        m.kSpace16,
      ),
      child: content,
    );

    return Container(
      clipBehavior: Clip.antiAlias,
      decoration: AppCard.glassDecoration(context, borderRadius: m.radiusCard),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: <Widget>[
          _buildHeader(context),
          Divider(height: m.strokeHairline, color: AppSemantic.of(context).hairline),
          if (fillHeight)
            Expanded(child: scrollable)
          else
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: scaleW(420)),
              child: scrollable,
            ),
        ],
      ),
    );
  }

  /// 面板标题与外部原文入口。
  Widget _buildHeader(BuildContext context) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return Padding(
      padding: EdgeInsets.fromLTRB(
        m.kSpace16,
        m.kSpace12,
        m.kSpace12,
        m.kSpace10,
      ),
      child: Row(
        children: <Widget>[
          DrawIcon(StrokeIcons.menuBook, size: m.iconSize18, color: s.accentText),
          SizedBox(width: m.kSpace8),
          Expanded(
            child: Text('萌娘百科', style: AppTextStyles.sectionTitle(context)),
          ),
          TextButton.icon(
            onPressed: () {
              final String name = viewModel.game.value?.name ?? '';
              if (name.isEmpty) return;
              openExternalHttpUrl(
                'https://zh.moegirl.org.cn/${Uri.encodeComponent(name)}',
              );
            },
            icon: DrawIcon(StrokeIcons.openInNew, size: m.iconSize14),
            label: const Text('原文'),
          ),
        ],
      ),
    );
  }

  /// 渲染百科正文，外链只放行 http/https。
  Widget _buildHtml(BuildContext context, String html) {
    final m = AppTheme.metrics;
    final s = AppSemantic.of(context);
    return SelectionArea(
      child: HtmlWidget(
        html,
        buildAsync: true,
        baseUrl: Uri.parse('https://zh.moegirl.org.cn'),
        textStyle: AppTextStyles.role(
          context,
          fontSize: m.fontSize13,
          color: s.textSecondary,
          height: 1.65,
        ),
        onTapUrl: (String url) async {
          if (parseSafeGameDetailHttpUri(url) == null) {
            final String scheme = Uri.tryParse(url.trim())?.scheme ?? 'invalid';
            _logger.d('忽略不支持的外链：$scheme');
            return true;
          }
          await openExternalHttpUrl(url);
          return true;
        },
        customWidgetBuilder: (element) {
          if (element.localName == 'img') {
            final String src = element.attributes['src'] ?? '';
            if (src.isEmpty || src.startsWith('data:')) {
              return const SizedBox.shrink();
            }
          }
          return null;
        },
        customStylesBuilder: (element) {
          switch (element.localName) {
            case 'img':
              return {
                'display': 'block',
                'max-width': '100%',
                'margin': '4px 0',
              };
            case 'p':
            case 'li':
              return {'margin': '0', 'padding': '0'};
            case 'ul':
            case 'ol':
              return {'margin': '2px 0', 'padding-left': '16px'};
            case 'h1':
            case 'h2':
            case 'h3':
            case 'h4':
            case 'h5':
            case 'h6':
              return {'margin': '4px 0 2px 0'};
            default:
              return null;
          }
        },
      ),
    );
  }
}
