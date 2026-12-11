import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:slime_works/core/services/node/node_actions.dart';

void main() {
  test('媒体试点 action 与 Rust 分发分支一致', () {
    final source = File('rust/src/node_server/handlers.rs').readAsStringSync();
    for (final action in NodeActions.mediaPilot) {
      expect(source, contains('"$action"'), reason: 'Rust 缺少 action: $action');
    }
  });

  test('Markdown action 与 Rust 分发分支一致', () {
    final source = File('rust/src/node_server/handlers.rs').readAsStringSync();
    final markdownSource = File(
      'rust/markdown_module/src/lib.rs',
    ).readAsStringSync();
    expect(source, contains('action.starts_with("markdown_")'));
    for (final action in NodeActions.markdown) {
      expect(
        markdownSource,
        contains('"$action"'),
        reason: 'Rust 缺少 action: $action',
      );
    }
    expect(NodeActions.markdown.toSet(), hasLength(NodeActions.markdown.length));
  });

  test('NodeActions 不重复登记', () {
    expect(NodeActions.mediaPilot.toSet(), hasLength(NodeActions.mediaPilot.length));
  });

  test('媒体试点调用点使用 NodeActions 常量', () {
    final source = File('lib/core/services/node/node_settings_service.dart').readAsStringSync();
    for (final action in NodeActions.mediaPilot) {
      expect(source, isNot(contains("action: '$action'")), reason: action);
      expect(source, isNot(contains("'action': '$action'")), reason: action);
    }
  });
}
