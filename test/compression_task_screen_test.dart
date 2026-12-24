import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:get_it/get_it.dart';
import 'package:material_ui/material_ui.dart';
import 'package:slime_works/components/buttons/animated_button.dart';

import 'package:slime_works/core/provider/screen_provider.dart';
import 'package:slime_works/core/provider/screen_provider_impl.dart';
import 'package:slime_works/core/services/compression_service.dart';
import 'package:slime_works/core/theme/app_theme.dart';
import 'package:slime_works/pages/tools/components/adaptive_compression_task_screen.dart';
import 'package:slime_works/view_models/compression/compression_status_controller.dart';

class _FakeBackend implements CompressionBackend {
  final List<Map<String, dynamic>> calls = [];
  bool removed = false;

  @override
  Future<Object?> call(String action, Map<String, dynamic> params) async {
    calls.add({'action': action, ...params});
    if (action == 'compression_remove_directory') removed = true;
    if (action == 'compression_get_status') {
      return {
        'dirs': [
          if (!removed)
            {
              'id': 'dir-1',
              'rootPath': '/media/测试目录',
              'scanState': 'done',
              'total': 4,
              'completed': 0,
              'succeeded': 0,
              'skipped': 4,
              'processed': 4,
              'totalJobs': 4,
            },
        ],
        'totals': {
          'directories': removed ? 0 : 1,
          'totalJobs': 4,
          'processed': 4,
          'skipped': 4,
        },
        'dataVersion': removed ? 2 : 1,
        'concurrency': 1,
      };
    }
    if (action == 'compression_get_capabilities') {
      return {
        'available': true,
        'ffmpegAvailable': true,
        'ffprobeAvailable': true,
        'encoders': ['libx264', 'aac'],
        'concurrencyMin': 1,
        'concurrencyMax': 4,
        'sourcePolicies': ['keep', 'trash'],
      };
    }
    if (action == 'compression_add_directory') {
      return {
        'created': false,
        'directory': {
          'id': 'dir-1',
          'rootPath': params['path'],
          'scanState': 'done',
        },
      };
    }
    if (action == 'compression_retry_directory') {
      return {'retried': 4};
    }
    if (action == 'compression_clear_finished') {
      return {'removed': 4};
    }
    if (action == 'compression_list_jobs') {
      return {
        'jobs': [
          {
            'id': 'job-1',
            'directoryId': 'dir-1',
            'directoryName': '测试目录',
            'relativePath': 'a.mp4',
            'state': 'skipped',
            'sourceSize': 1000,
            'outputSize': 900,
            'savingsRatio': 0.1,
            'errorMessage': '压缩无收益',
          },
        ],
        'hasMore': false,
      };
    }
    return {};
  }
}

void main() {
  late _FakeBackend backend;
  late CompressionStatusController status;

  setUp(() async {
    Get.reset();
    await GetIt.instance.reset();
    dotenv.loadFromString(
      envString: 'APP_SIZE_WIDTH=1440\nAPP_SIZE_HEIGHT=900',
    );
    GetIt.instance.registerSingleton<DesktopScreenProvider>(
      DesktopScreenProviderImpl(),
    );
    backend = _FakeBackend();
    final service = CompressionService(localBackend: backend);
    status = CompressionStatusController(service);
    Get.put(status, permanent: true);
  });

  tearDown(() async {
    Get.delete<CompressionStatusController>(force: true);
    await GetIt.instance.reset();
    Get.reset();
  });

  Widget buildChromeActions() {
    final provider = GetIt.instance<DesktopScreenProvider>();
    return Obx(() {
      final actions = provider.screenChrome.value.data.actions;
      return Row(mainAxisSize: MainAxisSize.min, children: actions);
    });
  }

  Future<void> pumpScreen(WidgetTester tester, {double width = 1440}) async {
    tester.view.physicalSize = Size(width, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.darkTheme,
        home: Material(
          child: Column(
            children: [
              buildChromeActions(),
              const Expanded(child: AdaptiveCompressionTaskScreen()),
            ],
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
  }

  testWidgets('移除目录确认后发出 action 并刷新', (tester) async {
    await pumpScreen(tester);
    final remove = find.byTooltip('移除目录记录');
    await tester.ensureVisible(remove);
    await tester.tap(remove);
    await tester.pumpAndSettle();
    expect(find.text('移除目录记录？'), findsOneWidget);

    await tester.tap(find.widgetWithText(AnimatedButton, '移除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      backend.calls.where(
        (call) => call['action'] == 'compression_remove_directory',
      ),
      hasLength(1),
    );
    expect(find.text('还没有压缩目录，点击右上角“添加目录”开始。'), findsOneWidget);
  });

  testWidgets('窄窗口下目录统计和操作区不横向溢出', (tester) async {
    await pumpScreen(tester, width: 720);

    expect(find.text('成功 0'), findsOneWidget);
    expect(find.text('失败 0'), findsOneWidget);
    expect(find.text('跳过 4'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('目录显示成功失败跳过，展开后请求并展示文件压缩率', (tester) async {
    await pumpScreen(tester);
    expect(find.text('成功 0'), findsOneWidget);
    expect(find.text('失败 0'), findsOneWidget);
    expect(find.text('跳过 4'), findsOneWidget);

    await tester.tap(find.text('查看文件'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final listCall = backend.calls.lastWhere(
      (call) => call['action'] == 'compression_list_jobs',
    );
    expect(listCall['directory_id'], 'dir-1');
    final jobsList = find.byKey(const ValueKey('compression-jobs-dir-1'));
    expect(jobsList, findsOneWidget);
    expect(
      find.descendant(of: jobsList, matching: find.textContaining('a.mp4')),
      findsOneWidget,
    );
    expect(find.text('无成品压缩率'), findsOneWidget);
    expect(find.textContaining('10.0%'), findsNothing);
  });

  testWidgets('已结束目录重试先打开设置面板，确认后更新并重新排队', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.text('调整设置重试'));
    await tester.pumpAndSettle();

    expect(find.text('调整设置后重试'), findsOneWidget);
    expect(find.text('/media/测试目录'), findsWidgets);
    expect(
      backend.calls.where(
        (call) => call['action'] == 'compression_retry_directory',
      ),
      isEmpty,
    );

    await tester.tap(find.widgetWithText(AnimatedButton, '按新设置重试'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final actions = backend.calls.map((call) => call['action']).toList();
    expect(actions, contains('compression_update_directory'));
    expect(actions, contains('compression_retry_directory'));
    expect(find.textContaining('重新排队 4 个文件'), findsOneWidget);
  });

  testWidgets('重试设置取消后直接关闭，不显示错误也不发写操作', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.text('调整设置重试'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, '取消'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    final actions = backend.calls.map((call) => call['action']).toList();
    expect(actions, isNot(contains('compression_update_directory')));
    expect(actions, isNot(contains('compression_retry_directory')));
    expect(find.textContaining('没有可重试的文件'), findsNothing);
    expect(find.textContaining('已按新设置重新排队'), findsNothing);
  });

  testWidgets('重复添加已有目录确认后自动转为更新并重试', (tester) async {
    await pumpScreen(tester);
    await tester.tap(find.text('添加目录').first);
    await tester.pumpAndSettle();

    final pathField = find.byType(EditableText).first;
    await tester.enterText(pathField, '/media/测试目录');
    await tester.pump();
    final submit = find.widgetWithText(AnimatedButton, '添加到队列');
    expect(tester.widget<AnimatedButton>(submit).onTap, isNotNull);
    await tester.tap(submit);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 120));

    final actions = backend.calls.map((call) => call['action']).toList();
    expect(actions, contains('compression_add_directory'));
    expect(actions, contains('compression_update_directory'));
    expect(actions, contains('compression_retry_directory'));
    expect(find.textContaining('重新排队 4 个文件'), findsOneWidget);
  });

  testWidgets('清除已完成确认后发出 action', (tester) async {
    await pumpScreen(tester);
    final clear = find.text('清除已完成记录');
    await tester.ensureVisible(clear);
    await tester.tap(clear);
    await tester.pumpAndSettle();
    expect(find.text('清除已完成记录？'), findsOneWidget);

    await tester.tap(find.widgetWithText(AnimatedButton, '清除'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      backend.calls.where(
        (call) => call['action'] == 'compression_clear_finished',
      ),
      hasLength(1),
    );
    expect(find.textContaining('已清空 4 条'), findsOneWidget);
  });
}
