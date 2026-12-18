import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:get/get.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/window/collapsible_sidebar.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/services/manga_service.dart';
import 'package:slime_works/pages/manga/manga_favourites_screen.dart';
import 'package:slime_works/pages/manga/models/manga_models.dart';
import 'package:slime_works/pages/manga/view_models/manga_favourites_viewmodel.dart';

import 'helpers/page_golden.dart';

class _StubMangaService implements MangaService {
  final List<MangaComic> comics;

  _StubMangaService(this.comics);

  @override
  Future<MangaComicList> getFavourites({
    int page = 1,
    MangaSortOrder sort = MangaSortOrder.dateDescending,
  }) async {
    return MangaComicList(
      comics: comics,
      pagination: MangaPagination(
        total: comics.length,
        limit: 20,
        page: 1,
        pages: 1,
      ),
    );
  }

  @override
  Future<Uint8List> fetchImageBytes(MangaImage image) async => _pngBytes;

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

final _pngBytes = Uint8List.fromList(<int>[
  0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00, 0x00, 0x00, 0x0D,
  0x49, 0x48, 0x44, 0x52, 0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01,
  0x08, 0x06, 0x00, 0x00, 0x00, 0x1F, 0x15, 0xC4, 0x89, 0x00, 0x00, 0x00,
  0x0A, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9C, 0x63, 0x00, 0x01, 0x00, 0x00,
  0x05, 0x00, 0x01, 0x0D, 0x0A, 0x2D, 0xB4, 0x00, 0x00, 0x00, 0x00, 0x49,
  0x45, 0x4E, 0x44, 0xAE, 0x42, 0x60, 0x82,
]);

MangaComic _comic({
  String id = 'c1',
  String title = '测试漫画',
  String? author = '作者A',
  String description = '普通描述',
}) {
  return MangaComic.fromJson({
    '_id': id,
    'title': title,
    'author': author,
    'description': description,
    'thumb': {
      'originalName': 'thumb.jpg',
      'path': '/thumb.jpg',
      'fileServer': 'https://cdn.example.com',
    },
    'categories': ['冒险', '日常'],
    'tags': ['热血'],
    'epsCount': 10,
    'pagesCount': 200,
    'totalLikes': 50,
    'totalViews': 300,
    'finished': true,
    'updated_at': '2026-12-18',
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    Get.reset();
    await getIt.reset();
  });

  group('MangaFavouritesViewModel 导出', () {
    test('JSON 包含 schema、时间、数量与完整漫画字段', () async {
      getIt.registerSingleton<MangaService>(_StubMangaService([_comic()]));
      final vm = MangaFavouritesViewModel();
      vm.comics.assignAll([_comic(), _comic(id: 'c2', title: '第二部')]);

      final decoded =
          jsonDecode(vm.exportJson(now: DateTime.utc(2026, 12, 18, 8)))
              as Map<String, dynamic>;
      expect(decoded['schema'], MangaFavouritesViewModel.exportSchema);
      expect(decoded['exported_at'], '2026-12-18T08:00:00.000Z');
      expect(decoded['count'], 2);
      final list = decoded['comics'] as List;
      expect(list.length, 2);
      final first = list.first as Map<String, dynamic>;
      expect(first['id'], 'c1');
      expect(first['title'], '测试漫画');
      expect((first['thumb'] as Map)['file_server'], 'https://cdn.example.com');
      expect(first['categories'], ['冒险', '日常']);
      expect(first['eps_count'], 10);
      expect(first['finished'], isTrue);
      vm.onClose();
    });

    test('CSV 转义逗号、引号与换行，空列表仍输出表头', () async {
      getIt.registerSingleton<MangaService>(_StubMangaService([]));
      final vm = MangaFavouritesViewModel();
      vm.comics.assignAll([
        _comic(
          title: '标题,带"引号"',
          description: '第一行\n第二行',
        ),
      ]);
      final csv = vm.exportCsv();
      final lines = csv.split('\n');
      expect(lines.first, startsWith('id,title,author,'));
      expect(lines.first, contains('thumb_url,updated_at,description'));
      expect(csv, contains('"标题,带""引号"""'));
      expect(csv, contains('"第一行\n第二行"'));
      expect(csv, contains('https://cdn.example.com/static//thumb.jpg'));

      vm.comics.clear();
      expect(vm.exportCsv(), lines.first);
      vm.onClose();
    });
  });

  testWidgets('收藏页顶栏提供 JSON/CSV 导出入口', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    registerPageServices();
    getIt<DesktopScreenProvider>().setWidth(1440);
    getIt.registerSingleton<MangaService>(_StubMangaService([_comic()]));
    final sidebar = SidebarController();
    sidebar.syncLocation('/manga/favourites');
    Get.put<SidebarController>(sidebar, permanent: true);

    await pumpAppPage(
      tester,
      const MangaFavouritesScreen(),
      size: const Size(1440, 900),
      designSize: const Size(1440, 900),
      withTopBar: true,
    );
    await advance(tester, steps: 20);

    expect(find.byTooltip('导出收藏'), findsOneWidget);
    await tester.tap(find.byTooltip('导出收藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('导出 JSON 备份'), findsOneWidget);
    expect(find.text('导出 CSV 表格'), findsOneWidget);
    expect(tester.takeException(), isNull);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump();
  });
}
