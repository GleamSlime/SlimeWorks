import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/utils/single_flight.dart';

void main() {
  test('并发调用共享同一个在途任务', () async {
    final flight = SingleFlight<int>();
    final completers = <Completer<int>>[];
    var calls = 0;

    Future<int> action() {
      calls++;
      final completer = Completer<int>();
      completers.add(completer);
      return completer.future;
    }

    final first = flight.run(action);
    final second = flight.run(action);
    expect(calls, 1);
    expect(identical(first, second), isTrue);

    completers.single.complete(7);
    expect(await first, 7);
    final next = flight.run(action);
    expect(calls, 2);
    completers[1].complete(8);
    expect(await next, 8);
  });

  test('失败后清理在途状态，允许下一次重试', () async {
    final flight = SingleFlight<void>();
    var shouldFail = true;

    Future<void> action() async {
      if (shouldFail) throw StateError('offline');
    }

    await expectLater(flight.run(action), throwsStateError);
    shouldFail = false;
    await flight.run(action);
  });
}
