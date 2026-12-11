import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:slime_works/core/services/media_prefs_service.dart';
import 'package:slime_works/core/widgets/privacy_content.dart';
import 'package:slime_works/core/widgets/privacy_media_gate.dart';

void main() {
  setUp(() async {
    await GetIt.instance.reset();
    SharedPreferences.setMockInitialValues({});
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  testWidgets('未注册偏好服务时保持原文', (tester) async {
    await tester.pumpWidget(const MaterialApp(home: PrivateText('普通标题')));
    expect(find.text('普通标题'), findsOneWidget);
    expect(find.text(kPrivacyHiddenText), findsNothing);
  });

  testWidgets('隐私模式隐藏原文，局部临时可见可以揭开', (tester) async {
    final prefs = MediaPrefsService();
    GetIt.instance.registerSingleton<MediaPrefsService>(prefs);
    prefs.privacyMode.value = true;

    await tester.pumpWidget(
      const MaterialApp(home: Column(children: [PrivateText('不能泄露的书名'), PrivateText('临时可见的作者', visible: true)])),
    );

    expect(find.text('不能泄露的书名'), findsNothing);
    expect(find.text(kPrivacyHiddenText), findsOneWidget);
    expect(find.text('临时可见的作者'), findsOneWidget);

    prefs.privacyMode.value = false;
    await tester.pump();
    expect(find.text('不能泄露的书名'), findsOneWidget);
  });

  testWidgets('媒体隐私门未揭开时不构建原图/播放器，揭开后才挂载', (tester) async {
    var revealed = false;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) => PrivacyMediaGate(
            locked: !revealed,
            onReveal: () => setState(() => revealed = true),
            child: const Text('原图与播放器'),
          ),
        ),
      ),
    );

    expect(find.text('原图与播放器'), findsNothing);
    expect(find.text('临时查看这一项'), findsOneWidget);

    await tester.tap(find.text('临时查看这一项'));
    await tester.pump();
    expect(find.text('原图与播放器'), findsOneWidget);
  });
}
