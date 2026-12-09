import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/window/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_chrome.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';

void main() {
  final getIt = GetIt.instance;

  setUp(() async {
    dotenv.loadFromString(
      envString: 'APP_SIZE_WIDTH=1440\nAPP_SIZE_HEIGHT=900',
    );
    await getIt.reset();
    getIt.registerSingleton<DesktopScreenProvider>(
      DesktopScreenProviderImpl(),
    );
  });

  tearDown(() async {
    await getIt.reset();
  });

  testWidgets('隐藏分支撤销顶栏，重新显示后恢复自己的配置', (tester) async {
    final provider = getIt<DesktopScreenProvider>();

    Widget build(bool secondEnabled) {
      return MaterialApp(
        home: Column(
          children: [
            TickerMode(
              enabled: !secondEnabled,
              child: ScreenChrome(
                data: const ScreenChromeData(
                  title: '音乐播放器',
                  actions: [Icon(Icons.favorite)],
                ),
                child: const SizedBox(),
              ),
            ),
            TickerMode(
              enabled: secondEnabled,
              child: ScreenChrome(
                data: const ScreenChromeData(
                  title: '设置',
                  toolbar: SizedBox(key: Key('settings-tabs')),
                  toolbarHeight: 40,
                ),
                child: const SizedBox(),
              ),
            ),
          ],
        ),
      );
    }

    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();
    expect(provider.screenChrome.value.data.title, '音乐播放器');

    await tester.pumpWidget(build(true));
    await tester.pumpAndSettle();
    expect(provider.screenChrome.value.data.title, '设置');
    expect(provider.screenChrome.value.data.hasActions, isFalse);
    expect(provider.screenChrome.value.data.hasToolbar, isTrue);

    await tester.pumpWidget(build(false));
    await tester.pumpAndSettle();
    expect(provider.screenChrome.value.data.title, '音乐播放器');
    expect(provider.screenChrome.value.data.hasActions, isTrue);
    expect(provider.screenChrome.value.data.hasToolbar, isFalse);
  });
}
