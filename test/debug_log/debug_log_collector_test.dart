import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:slime_works/core/services/debug_log/debug_log_collector.dart';
import 'package:slime_works/core/services/debug_log/debug_log_models.dart';
import 'package:slime_works/core/services/debug_log/debug_log_queue.dart';
import 'package:slime_works/core/services/debug_log/debug_log_settings.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('开启后采集点击与输入，密码框只记录打码值', (tester) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'debug_log_enabled': true,
      'debug_log_device_id': 'dev_test_device',
    });
    final settings = DebugLogSettings();
    await settings.init();
    final batches = <List<DebugLogEvent>>[];
    final queue = DebugLogQueue(
      sender: (batch) async {
        batches.add(List<DebugLogEvent>.of(batch));
        return true;
      },
      batchSize: 1000,
    );
    final collector = DebugLogCollector(settings: settings, queue: queue);
    collector.start();
    collector.setRoute('/settings', previous: '/home');

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: Column(
            children: [
              TextField(
                key: ValueKey('search'),
                decoration: InputDecoration(hintText: '搜索'),
              ),
              TextField(
                key: ValueKey('password'),
                obscureText: true,
                decoration: InputDecoration(hintText: '密码'),
              ),
              ElevatedButton(onPressed: _noop, child: Text('保存设置')),
            ],
          ),
        ),
      ),
    );

    await tester.tap(find.text('保存设置'));
    await tester.pump();
    await tester.enterText(find.byKey(const ValueKey('search')), '凡人修仙传');
    await tester.pump();
    await tester.enterText(
      find.byKey(const ValueKey('password')),
      'super-secret',
    );
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();

    await queue.flush();
    final events = batches.expand((e) => e).toList();
    expect(
      events.any(
        (e) => e.category == 'navigation' && e.message.contains('/settings'),
      ),
      isTrue,
    );
    expect(events.any((e) => e.category == 'click'), isTrue);
    expect(
      events.any((e) => e.category == 'input' && e.message.contains('凡人修仙传')),
      isTrue,
    );
    final allText = events.map((e) => '${e.message}${e.extra}').join('\n');
    expect(allText, isNot(contains('super-secret')));
    expect(allText, contains('***'));

    collector.stop();
    await queue.dispose(flushRemaining: false);
  });
}

void _noop() {}
