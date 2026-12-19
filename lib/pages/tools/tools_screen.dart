import 'dart:io';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/mobile_shell.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/size_utils.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_card.dart';
import 'package:slime_works/pages/tools/components/extract_card.dart';
import 'package:slime_works/pages/tools/components/local_tools_card.dart';
import 'package:slime_works/pages/tools/components/ncm_decrypt_card.dart';
import 'package:slime_works/pages/tools/components/sentry_log_card.dart';

class ToolsScreen extends StatefulWidget {
  const ToolsScreen({super.key});

  @override
  State<ToolsScreen> createState() => _ToolsScreenState();
}

class _ToolsScreenState extends State<ToolsScreen> {
  @override
  Widget build(BuildContext context) {
    final isMobile = Platform.isAndroid || Platform.isIOS;
    final nodes = getIt<NodeSettingsService>();

    // 远程节点模式下只放出有节点侧实现的自适应压缩：解压/NCM/日志仍依赖本机
    // 能力，不能因为压缩可用就一并放出（PRD §3.1）。
    return Obx(() {
      final remoteMode = nodes.isRemoteMode;
      final cards = <Widget>[
        if (!isMobile) const AdaptiveCompressionCard(),
        if (!isMobile && !remoteMode) const ExtractCard(),
        if (!isMobile && !remoteMode) const NcmDecryptCard(),
        if (!isMobile && !remoteMode) const SentryLogCard(),
        if (!isMobile && !remoteMode) const LocalToolsCard(),
      ];

      return ScreenChrome(
        data: const ScreenChromeData(title: '工具', mobileBodyHandlesInsets: true),
        child: Builder(
          builder: (bodyContext) => SingleChildScrollView(
            padding: mobileContentPadding(
              bodyContext,
              EdgeInsets.all(AppTheme.metrics.kSpace24),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (cards.isEmpty) return const SizedBox.shrink();
                final m = AppTheme.metrics;
                final cardWidth = scaleW(220);
                final spacing = m.kSpace16;
                final perRow = math.max(
                  1,
                  math.min(
                    ((constraints.maxWidth + spacing) / (cardWidth + spacing))
                        .floor(),
                    cards.length,
                  ),
                );
                final rows = <Widget>[];
                for (var i = 0; i < cards.length; i += perRow) {
                  final rowCards = cards.sublist(
                    i,
                    math.min(i + perRow, cards.length),
                  );
                  rows.add(
                    IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var j = 0; j < rowCards.length; j++) ...[
                            if (j > 0) SizedBox(width: spacing),
                            SizedBox(width: cardWidth, child: rowCards[j]),
                          ],
                        ],
                      ),
                    ),
                  );
                  if (i + perRow < cards.length) {
                    rows.add(SizedBox(height: spacing));
                  }
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: rows,
                );
              },
            ),
          ),
        ),
      );
    });
  }
}
