import 'dart:io' show Platform;
import 'package:flutter_test/flutter_test.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/components/buttons/animated_button.dart';
import 'package:slime_works/core/services/clipboard_service.dart';
import 'package:slime_works/core/services/ime_service.dart';
import 'package:slime_works/core/services/node/node_actions.dart';
import 'package:slime_works/core/services/node/node_settings_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/core/utils/screen_metrics.dart';
import 'package:slime_works/pages/settings/components/ime_settings_tab.dart';

/// 可控的假节点：按 action/op 返回输入法/剪切板数据，默认返回正常节点数据。
class _FakeNodes extends NodeSettingsService {
  _FakeNodes({this.onIme, this.onClipboard});

  Map<String, dynamic> Function(String action, Map<String, dynamic> params)?
  onIme;
  Map<String, dynamic> Function(String action, Map<String, dynamic> params)?
  onClipboard;

  final List<({String action, Map<String, dynamic> params})> calls =
      <({String action, Map<String, dynamic> params})>[];

  @override
  Future<Map<String, dynamic>> callLocalNodeAction({
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = true,
  }) async {
    calls.add((action: action, params: params));
    if (action.startsWith('ime_')) {
      final fn = onIme;
      final data = fn != null
          ? fn(action, params)
          : _defaultImeHandler(action, params);
      return <String, dynamic>{'success': true, 'data': data};
    }
    if (action.startsWith('clipboard_')) {
      final fn = onClipboard;
      final data = fn != null
          ? fn(action, params)
          : _defaultClipboardHandler(action, params);
      return <String, dynamic>{'success': true, 'data': data};
    }
    return <String, dynamic>{'success': true, 'data': <String, dynamic>{}};
  }

  @override
  Future<Map<String, dynamic>> callNodeAction({
    required String nodeId,
    required String action,
    Map<String, dynamic> params = const {},
    bool silent = false,
  }) async {
    throw StateError('本机模式不应调用远程节点: $nodeId');
  }
}

Map<String, dynamic> _defaultImeHandler(
  String action,
  Map<String, dynamic> params,
) {
  if (action == NodeActions.imeDictionaryManifest) {
    return <String, dynamic>{
      'supported': true,
      'ready': true,
      'version': '2026.12.1',
      'tier': 'full',
      'sha256': 'ab' * 32,
      'size_bytes': 2048,
      'min_client_version': '1.0.0',
      'schemas': ['luna_pinyin'],
      'download_path': '/node/ime/dict',
    };
  }
  final op = params['op'];
  switch (op) {
    case 'stats':
      return <String, dynamic>{'term_count': 2, 'event_count': 5};
    case 'list':
      return <String, dynamic>{
        'terms': [
          {
            'key_pinyin': 'ni hao',
            'text': '你好',
            'freq': 3,
            'last_used_at': 1767225600,
            'deleted': false,
          },
          {
            'key_pinyin': 'ni hao',
            'text': '泥壕',
            'freq': 1,
            'last_used_at': 1767225600,
            'deleted': false,
          },
        ],
        'term_count': 2,
        'event_count': 5,
      };
    case 'ranking_get':
    case 'ranking_set':
      final raw = op == 'ranking_set' ? params['config'] : null;
      return <String, dynamic>{
        'config':
            raw ??
            <String, dynamic>{
              'alpha': 1.0,
              'beta': 0.6,
              'gamma': 0.25,
              'half_life_days': 30.0,
            },
      };
    default:
      return <String, dynamic>{'deleted': true, 'freq': 9, 'cleared': 2};
  }
}

Map<String, dynamic> _defaultClipboardHandler(
  String action,
  Map<String, dynamic> params,
) {
  if (action == NodeActions.clipboardGetConfig ||
      action == NodeActions.clipboardSetConfig) {
    return <String, dynamic>{
      'config': {'max_items': 100, 'retention_days': 7},
    };
  }
  return <String, dynamic>{};
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  tearDown(() async {
    await GetIt.instance.reset();
  });

  Future<void> pumpTab(WidgetTester tester, _FakeNodes fake) async {
    final getIt = GetIt.instance;
    getIt.registerSingleton<NodeSettingsService>(fake);
    getIt.registerSingleton<ImeService>(ImeService(fake));
    getIt.registerSingleton<ClipboardService>(ClipboardService(fake));

    tester.view.physicalSize = const Size(1280, 1000);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      ScreenMetricsScope(
        designSize: const Size(1280, 1000),
        builder: (context, _) {
          AppTheme.resetMetrics();
          return MaterialApp(
            theme: AppTheme.lightTheme,
            home: const Scaffold(body: ImeSettingsTab()),
          );
        },
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tapVisible(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  testWidgets('正常节点：展示词库版本、排序参数、词频词条与剪切板保留策略，开关与皮肤持久化', (tester) async {
    final fake = _FakeNodes();
    await pumpTab(tester, fake);
    expect(tester.takeException(), isNull);

    // 词库版本与状态
    expect(find.text('词库版本 2026.12.1'), findsOneWidget);
    expect(find.text('当前节点：本机节点'), findsOneWidget);
    expect(find.textContaining('完整（full）'), findsOneWidget);
    expect(find.textContaining('2.0 KB'), findsOneWidget);

    // 排序参数默认值
    expect(find.textContaining('α 权重'), findsOneWidget);
    expect(find.text('1.0'), findsWidgets);
    expect(find.textContaining('30.0 天'), findsOneWidget);

    // 个人词频统计与词条
    expect(find.text('你好'), findsOneWidget);
    expect(find.text('泥壕'), findsOneWidget);
    expect(find.textContaining('ni hao · 频次 3'), findsOneWidget);
    expect(find.text('尚未手动同步'), findsOneWidget);

    // 剪切板保留策略
    await tester.ensureVisible(find.textContaining('保留最近 100 条 / 7 天'));
    await tester.pumpAndSettle();
    expect(find.textContaining('保留最近 100 条 / 7 天'), findsOneWidget);
    expect(find.textContaining('实时剪切板'), findsOneWidget);
    expect(
      find.text(
        (Platform.isMacOS || Platform.isWindows)
            ? '原生桥待探测'
            : '仅桌面端支持',
      ),
      findsOneWidget,
    );

    // 节点在线联想开关：默认开启，关闭后持久化
    final ime = GetIt.instance<ImeService>();
    expect(ime.nodePredictEnabled.value, isTrue);
    final predictSwitch = find.descendant(
      of: find
          .ancestor(of: find.text('节点在线联想'), matching: find.byType(Row))
          .first,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(predictSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(predictSwitch).value, isTrue);
    expect(tester.widget<Switch>(predictSwitch).onChanged, isNotNull);
    await tester.tap(predictSwitch);
    await tester.pumpAndSettle();
    expect(ime.nodePredictEnabled.value, isFalse);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool(ImeService.prefsNodePredictEnabled), isFalse);

    // 键盘皮肤选择：点击「黑猫粉灰」后持久化
    final catSkin = find.widgetWithText(ChoiceChip, '黑猫粉灰');
    await tester.ensureVisible(catSkin);
    await tester.pumpAndSettle();
    await tester.tap(catSkin);
    await tester.pumpAndSettle();
    expect(ime.skin.value, ImeKeyboardSkin.blackCatPink);
    expect(prefs.getString(ImeService.prefsSkin), 'black_cat_pink');

    // 吉祥物开关：默认开启，关闭后持久化
    final mascotSwitch = find.descendant(
      of: find
          .ancestor(of: find.text('吉祥物互动'), matching: find.byType(Row))
          .first,
      matching: find.byType(Switch),
    );
    await tester.ensureVisible(mascotSwitch);
    await tester.pumpAndSettle();
    expect(tester.widget<Switch>(mascotSwitch).value, isTrue);
    await tester.tap(mascotSwitch);
    await tester.pumpAndSettle();
    expect(ime.mascotEnabled.value, isFalse);
    expect(prefs.getBool(ImeService.prefsMascotEnabled), isFalse);
  });

  testWidgets('旧节点不支持 ime_*：提示升级节点并禁用远程联想与词频操作', (tester) async {
    final fake = _FakeNodes(
      onIme: (action, params) =>
          throw Exception('ime_unknown_action: 未知输入法动作 $action'),
      onClipboard: (action, params) =>
          throw Exception('clipboard_unknown_action: 未知剪切板动作 $action'),
    );
    await pumpTab(tester, fake);
    expect(tester.takeException(), isNull);

    expect(find.text('节点版本不支持'), findsOneWidget);
    expect(find.text('节点版本不支持，请升级节点'), findsWidgets);
    expect(find.text('节点输入法能力不可用，排序参数暂不可编辑。'), findsOneWidget);
    expect(find.text('节点输入法能力不可用，无法读取或修改个人词频。'), findsOneWidget);

    // 远程联想开关禁用
    final predictSwitch = find.descendant(
      of: find
          .ancestor(of: find.text('节点在线联想'), matching: find.byType(Row))
          .first,
      matching: find.byType(Switch),
    );
    expect(tester.widget<Switch>(predictSwitch).onChanged, isNull);

    // 远程词频/排序操作禁用
    AnimatedButton buttonOf(String label) => tester.widget<AnimatedButton>(
      find.ancestor(
        of: find.text(label),
        matching: find.byType(AnimatedButton),
      ),
    );
    expect(buttonOf('编辑排序参数').onTap, isNull);
    expect(buttonOf('恢复默认').onTap, isNull);
    expect(buttonOf('手动同步').onTap, isNull);
    expect(buttonOf('清空个人模型').onTap, isNull);

    // 本地个性化与剪切板历史入口仍可用
    expect(buttonOf('打开历史').onTap, isNotNull);
    // 剪切板旧节点同样给出明确错误，不伪造数据
    expect(find.text('节点版本不支持剪切板同步，请升级节点'), findsOneWidget);
  });

  testWidgets('排序参数弹窗：非法值范围校验，恢复默认后可保存', (tester) async {
    final fake = _FakeNodes();
    await pumpTab(tester, fake);

    await tapVisible(tester, find.text('编辑排序参数'));
    expect(find.text('编辑排序参数'), findsWidgets);
    expect(find.byKey(const ValueKey('ime-ranking-alpha')), findsOneWidget);

    // 输入非法 α（-1）→ 保存被拦截并显示错误
    await tester.enterText(
      find.byKey(const ValueKey('ime-ranking-alpha')),
      '-1',
    );
    await tester.tap(find.byKey(const ValueKey('ime-ranking-save')));
    await tester.pumpAndSettle();
    expect(find.text('α 需在 0–10 之间'), findsOneWidget);
    expect(find.byKey(const ValueKey('ime-ranking-save')), findsOneWidget);

    // 半衰期超出范围
    await tester.enterText(
      find.byKey(const ValueKey('ime-ranking-alpha')),
      '2',
    );
    await tester.enterText(
      find.byKey(const ValueKey('ime-ranking-half-life')),
      '400',
    );
    await tester.tap(find.byKey(const ValueKey('ime-ranking-save')));
    await tester.pumpAndSettle();
    expect(find.text('半衰期需在 1–365 天之间'), findsOneWidget);

    // 恢复默认后保存：应把默认配置发给节点
    await tester.tap(find.byKey(const ValueKey('ime-ranking-reset')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('ime-ranking-save')));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('ime-ranking-save')), findsNothing);
    final calls = fake.calls
        .where((call) => call.params['op'] == 'ranking_set')
        .toList();
    expect(calls, hasLength(1));
    final config = calls.single.params['config'] as Map<String, dynamic>;
    expect(config['alpha'], 1.0);
    expect(config['beta'], 0.6);
    expect(config['gamma'], 0.25);
    expect(config['half_life_days'], 30.0);
  });

  testWidgets('清空个人模型需经确认弹窗，确认后调用节点并刷新列表', (tester) async {
    final fake = _FakeNodes();
    await pumpTab(tester, fake);
    expect(find.text('你好'), findsOneWidget);

    await tapVisible(tester, find.text('清空个人模型'));
    // 弹出确认弹窗，此时页面标题 + 弹窗标题同时存在
    expect(find.byKey(const ValueKey('app-dialog-confirm')), findsOneWidget);
    expect(find.textContaining('将清空'), findsOneWidget);

    // 取消不调用节点
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pumpAndSettle();
    expect(fake.calls.where((call) => call.params['op'] == 'clear'), isEmpty);

    // 再次打开并确认
    await tapVisible(tester, find.text('清空个人模型'));
    await tester.tap(find.byKey(const ValueKey('app-dialog-confirm')));
    await tester.pumpAndSettle();
    expect(
      fake.calls.where((call) => call.params['op'] == 'clear'),
      hasLength(1),
    );
  });

  testWidgets('剪切板保留策略弹窗：非法值拦截，合法值保存并刷新展示', (tester) async {
    final fake = _FakeNodes(
      onClipboard: (action, params) {
        if (action == NodeActions.clipboardSetConfig) {
          return <String, dynamic>{
            'config': {
              'max_items': params['max_items'],
              'retention_days': params['retention_days'],
            },
          };
        }
        return <String, dynamic>{
          'config': {'max_items': 100, 'retention_days': 7},
        };
      },
    );
    await pumpTab(tester, fake);

    await tapVisible(tester, find.text('编辑策略'));
    expect(find.text('编辑剪切板保留策略'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('clipboard-config-max-items')),
      '0',
    );
    await tester.tap(find.byKey(const ValueKey('clipboard-config-save')));
    await tester.pumpAndSettle();
    expect(find.text('保留条数需在 1–5000 之间'), findsOneWidget);
    expect(
      fake.calls.where((c) => c.action == NodeActions.clipboardSetConfig),
      isEmpty,
    );

    await tester.enterText(
      find.byKey(const ValueKey('clipboard-config-max-items')),
      '50',
    );
    await tester.enterText(
      find.byKey(const ValueKey('clipboard-config-retention-days')),
      '14',
    );
    await tester.tap(find.byKey(const ValueKey('clipboard-config-save')));
    await tester.pumpAndSettle();
    expect(find.textContaining('保留最近 50 条 / 14 天'), findsOneWidget);
  });
}
