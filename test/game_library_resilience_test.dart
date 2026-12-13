import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/provider/main.dart';
import 'package:slime_works/core/services/game_library_service.dart';
import 'package:slime_works/core/services/game_process_tracker.dart';
import 'package:slime_works/pages/game_library/library/game_library_filter_bar.dart';
import 'package:slime_works/pages/game_library/models/game_library_models.dart';
import 'package:slime_works/view_models/game_library/game_library_library_viewmodel.dart';

import 'helpers/page_golden.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeGameLibraryService service;
  late GameLibraryViewModel viewModel;

  setUp(() {
    service = _FakeGameLibraryService();
    getIt.registerSingleton<GameLibraryService>(service);
    getIt.registerSingleton<GameProcessTracker>(
      GameProcessTracker(service: service),
    );
    viewModel = GameLibraryViewModel();
  });

  tearDown(() {
    viewModel.onClose();
    getIt.unregister<GameLibraryService>();
    getIt.unregister<GameProcessTracker>();
  });

  test('并发刷新复用同一个全量请求，避免重复加载', () async {
    final Completer<List<GameItem>> completer = Completer<List<GameItem>>();
    service.pendingGames = completer;

    final Future<void> first = viewModel.refresh();
    final Future<void> second = viewModel.refresh();
    completer.complete(<GameItem>[]);
    await Future.wait(<Future<void>>[first, second]);

    expect(service.getGamesCalls, 1);
  });

  test('刷新失败保留已有游戏，重试成功后清错且不重复追加', () async {
    final GameItem game = _game('g1');
    viewModel.games.add(game);
    final Object error = Exception('读取失败');
    service.getGamesError = error;

    await expectLater(viewModel.refresh(), throwsA(same(error)));
    expect(viewModel.games.map((GameItem g) => g.id), <String>['g1']);
    expect(viewModel.loadError.value, same(error));

    service.getGamesError = null;
    service.games = <GameItem>[game];
    await viewModel.refresh();

    expect(viewModel.games.map((GameItem g) => g.id), <String>['g1']);
    expect(viewModel.loadError.value, isNull);
  });

  test('筛选恢复校验枚举且只生效一次，空快照不阻止默认排序', () {
    viewModel.restorePageState(const {
      'status': 'playing',
      'sort': 'rating_desc',
      'tag': '休闲',
    });
    expect(viewModel.selectedStatus.value, GameStatus.playing);
    expect(viewModel.selectedSort.value, 'rating_desc');
    expect(viewModel.selectedTag.value, '休闲');
    expect(viewModel.exportPageState(), {
      'status': 'playing',
      'sort': 'rating_desc',
      'tag': '休闲',
    });

    viewModel.restorePageState(const {'sort': 'name_asc'});
    expect(viewModel.selectedSort.value, 'rating_desc');

    final fresh = GameLibraryViewModel();
    addTearDown(fresh.onClose);
    fresh.restorePageState(const {});
    fresh.restorePageState(const {'sort': 'name_asc'});
    expect(fresh.selectedSort.value, 'name_asc');
  });

  testWidgets('手机宽度下筛选栏不溢出，排序入口可横向滚动到达', (tester) async {
    await pumpAppPage(
      tester,
      GameLibraryFilterBar(viewModel: viewModel),
      size: const Size(390, 844),
      designSize: const Size(390, 844),
    );
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final filterScroll = find.byKey(const ValueKey('game-library-filter-scroll'));
    final scrollable = find
        .descendant(of: filterScroll, matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(find.text('最近更新'), 120, scrollable: scrollable);
    await tester.pumpAndSettle();
    expect(find.text('最近更新').hitTestable(), findsOneWidget);
  });

  test('写入后刷新等待旧请求结束并重新读取，避免复用旧结果', () async {
    final Completer<List<GameItem>> stale = Completer<List<GameItem>>();
    service.pendingGames = stale;
    final Future<void> first = viewModel.refresh();

    service.pendingGames = null;
    service.games = <GameItem>[_game('new')];
    final Future<void> afterWrite = viewModel.refreshAfterWrite();
    stale.complete(<GameItem>[]);
    await Future.wait(<Future<void>>[first, afterWrite]);

    expect(service.getGamesCalls, 2);
    expect(viewModel.games.map((GameItem g) => g.id), <String>['new']);
  });
}

GameItem _game(String id) {
  return GameItem(
    id: id,
    name: '游戏 $id',
    coverPath: '',
    company: '',
    summary: '',
    rating: 0,
    releaseDate: '',
    path: '',
    status: GameStatus.notStarted,
    createdAt: DateTime(2026),
    updatedAt: DateTime(2026),
    totalPlayTimeSec: 0,
    tags: const <String>[],
    exePaths: const <String>[],
    gameDir: '',
  );
}

class _FakeGameLibraryService implements GameLibraryService {
  int getGamesCalls = 0;
  Completer<List<GameItem>>? pendingGames;
  Object? getGamesError;
  List<GameItem> games = <GameItem>[];

  @override
  Future<List<GameItem>> getGames() {
    getGamesCalls++;
    final Completer<List<GameItem>>? pending = pendingGames;
    if (pending != null) return pending.future;
    final Object? error = getGamesError;
    if (error != null) return Future<List<GameItem>>.error(error);
    return Future<List<GameItem>>.value(games);
  }

  @override
  Future<Set<String>> getFavoriteIds() async => <String>{};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
