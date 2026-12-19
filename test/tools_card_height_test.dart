import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_card.dart';
import 'package:slime_works/pages/tools/components/extract_card.dart';
import 'package:slime_works/pages/tools/tools_screen.dart';

import 'helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() async {
    Get.reset();
    await getIt.reset();
  });

  testWidgets('工具页同一行卡片高度一致', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await getIt.reset();
    getIt.registerSingleton<NodeSettingsService>(NodeSettingsService());
    await pumpAppPage(
      tester,
      const ToolsScreen(),
      size: const Size(1280, 900),
    );
    await tester.pumpAndSettle();

    final adaptive = tester.getRect(find.byType(AdaptiveCompressionCard));
    final extract = tester.getRect(find.byType(ExtractCard));
    expect(adaptive.top, extract.top);
    expect(adaptive.height, extract.height);
  });
}
