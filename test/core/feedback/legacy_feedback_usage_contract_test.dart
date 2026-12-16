import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('业务代码不再直接使用旧 SnackBar、Get.snackbar 或 EasyLoading 结果提示', () {
    final legacy = RegExp(
      r'\bScaffoldMessenger\b|\bshowSnackBar\b|\bSnackBar(?:Action)?\s*\('
      r'|\bGet\.snackbar\b|\bFluttertoast\b|\bAppToast\b'
      r'|\bEasyLoading\.show(?:Success|Error|Info|Toast)\b',
    );
    final violations = <String>[];

    for (final entity in Directory('lib').listSync(recursive: true)) {
      if (entity is! File || !entity.path.endsWith('.dart')) continue;
      if (entity.path.endsWith('.g.dart')) continue;
      final lines = entity.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (legacy.hasMatch(lines[i])) {
          violations.add('${entity.path}:${i + 1}: ${lines[i].trim()}');
        }
      }
    }

    expect(
      violations,
      isEmpty,
      reason: '请改用 AppFeedback / AppFeedback.of(context)；'
          '原有 SnackBarAction 改为 FeedbackAction，不要删除用户动作：\n'
          '${violations.take(40).join('\n')}',
    );
  });
}
