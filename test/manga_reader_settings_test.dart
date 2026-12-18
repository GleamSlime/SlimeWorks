import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/pages/manga/view_models/manga_reader_viewmodel.dart';

class _StubMangaService implements MangaService {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    getIt.registerSingleton<MangaService>(_StubMangaService());
  });

  tearDown(() async {
    await getIt.reset();
  });

  test('阅读背景色默认纯黑并随设置持久化', () async {
    final vm = MangaReaderViewModel();
    await vm.loadSettings();
    expect(
      vm.backgroundColorValue.value,
      MangaReaderViewModel.defaultBackgroundColor,
    );

    vm.backgroundColorValue.value = 0xFFF5EFE0;
    vm.imageHorizontalPadding.value = 15;
    await vm.saveSettings();

    final reloaded = MangaReaderViewModel();
    await reloaded.loadSettings();
    expect(reloaded.backgroundColorValue.value, 0xFFF5EFE0);
    expect(reloaded.imageHorizontalPadding.value, 15);

    final raw = (await SharedPreferences.getInstance()).getString(
      'manga_reader_settings',
    );
    expect((jsonDecode(raw!) as Map)['bgColor'], 0xFFF5EFE0);
    vm.onClose();
    reloaded.onClose();
  });

  test('非法背景色回退默认值', () async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'manga_reader_settings',
      jsonEncode({'bgColor': 12345}),
    );
    final vm = MangaReaderViewModel();
    await vm.loadSettings();
    expect(
      vm.backgroundColorValue.value,
      MangaReaderViewModel.defaultBackgroundColor,
    );
    vm.onClose();
  });
}
