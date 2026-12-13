import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/page_state_lifecycle.dart';
import 'package:slime_works/core/services/page_state_restoration.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('后台快照可恢复路由、滚动与简单筛选，回前台后清除', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/game/library?status=playing',
        scrollOffsets: const {'grid': 320},
        filters: const {'query': '空洞骑士', 'sort': 'name_asc'},
        savedAt: DateTime.now(),
      ),
      allowedFilterKeys: const {'query'},
    );

    final restored = await restoration.read(
      allowedFilterKeys: const {'query'},
    );
    expect(restored?.location, '/game/library?status=playing');
    expect(restored?.scrollOffsets['grid'], 320);
    expect(restored?.filters['query'], '空洞骑士');

    await restoration.clear();
    expect(await restoration.read(), isNull);
  });

  test('两天内的后台快照仍可恢复，超过三天才过期', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/dashboard',
        savedAt: DateTime.now().subtract(const Duration(days: 2)),
      ),
    );
    expect(await restoration.read(), isNotNull);
  });

  test('损坏 JSON、过期快照和非法路由均安全忽略', () async {
    final prefs = await SharedPreferences.getInstance();
    final restoration = PageStateRestoration();
    await prefs.setString(pageStateSnapshotStorageKey, '{broken');
    expect(await restoration.read(), isNull);

    await restoration.save(
      PageStateSnapshot(
        location: '/dashboard',
        savedAt: DateTime.now().subtract(const Duration(days: 3)),
      ),
    );
    expect(await restoration.read(), isNull);

    await restoration.save(
      PageStateSnapshot(
        location: 'https://evil.example/steal',
        savedAt: DateTime.now(),
      ),
    );
    expect(await restoration.read(), isNull);
  });

  test('路由 query 中的搜索词、文件名和令牌不进入快照', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/manga/search?keyword=secret&category=玄幻&token=abc',
        savedAt: DateTime.now(),
      ),
    );
    final restored = await restoration.read();
    expect(restored?.location, '/manga/search?category=%E7%8E%84%E5%B9%BB');
    final raw = (await SharedPreferences.getInstance())
        .getString(pageStateSnapshotStorageKey)!;
    expect(raw, isNot(contains('secret')));
    expect(raw, isNot(contains('abc')));
  });

  test('筛选按页面隔离，分类列表可恢复，带前缀的搜索词仍剔除', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/manga/search',
        filters: const {
          'manga_search.sort': 'dateAscending',
          'manga_search.categories': ['玄幻', '热血', 7],
          'manga_search.keyword': 'secret',
          'game_library.sort': 'name_asc',
        },
        savedAt: DateTime.now(),
      ),
      allowedFilterKeys: PageStateLifecycleState.restorableFilterKeys,
    );
    final snapshot = await restoration.read(
      allowedFilterKeys: PageStateLifecycleState.restorableFilterKeys,
    );
    expect(snapshot, isNotNull);
    final manga = PageStateSnapshot.filtersForPage(
      snapshot!.filters,
      'manga_search',
    );
    expect(manga['sort'], 'dateAscending');
    expect(manga['categories'], ['玄幻', '热血']);
    expect(manga.containsKey('keyword'), isFalse);
    expect(
      PageStateSnapshot.filtersForPage(snapshot.filters, 'game_library')['sort'],
      'name_asc',
    );
    expect(
      PageStateSnapshot.filtersForPage(snapshot.filters, 'ledger_records'),
      isEmpty,
    );
  });

  test('快照限制大小并剔除敏感字段', () async {
    final restoration = PageStateRestoration();
    await restoration.save(
      PageStateSnapshot(
        location: '/ledger/records',
        filters: const {
          'keyword': '餐饮',
          'searchQuery': 'do-not-persist',
          'draft_content': 'do-not-persist',
          'accessToken': 'do-not-persist',
          'password': 'do-not-persist',
          'token': 'do-not-persist',
          'note': 'do-not-persist',
          'ledger_records.remark_text': 'do-not-persist',
          'sort': 'date_desc',
        },
        savedAt: DateTime.now(),
      ),
    );
    final restored = await restoration.read();
    expect(restored?.filters, {'sort': 'date_desc'});
    final raw = (await SharedPreferences.getInstance())
        .getString(pageStateSnapshotStorageKey)!;
    expect(raw, isNot(contains('do-not-persist')));
  });
}
