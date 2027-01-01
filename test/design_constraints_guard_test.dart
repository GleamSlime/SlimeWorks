import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 生产代码里不允许再直接使用 `FilledButton`，统一走项目封装的动画按钮。
const List<String> _filledButtonAllowPrefixes = <String>[
  // 主题令牌与组件主题定义本身保留了 FilledButton 样式样本。
  'lib/core/theme/',
  // 实验室/展示页用于演示材质控件。
  'lib/pages/debug_lab/',
  // 组件库实验室直接复刻 flutter_motion_studio 官方演示代码，按原样展示。
  'lib/pages/motion_studio_lab/',
];

const Set<String> _filledButtonAllowedFiles = <String>{
  'lib/components/buttons/animated_button.dart',
  'lib/pages/style_showcase_screen.dart',
  'lib/pages/theme_preview_screen.dart',
};

/// 布局数值必须走 AppTheme.metrics / scaleW / scaleS 等缩放入口。
const List<String> _layoutLiteralExcludePrefixes = <String>[
  'lib/core/theme/',
  'lib/gen/',
  'lib/pages/debug_lab/',
  'lib/pages/surface_lab/',
  'lib/pages/motion_lab/',
  'lib/pages/interaction_lab/',
  'lib/pages/motion_studio_lab/',
  'lib/pages/demo/',
  'lib/pages/backup/',
];

const Set<String> _layoutLiteralExcludeFiles = <String>{
  'lib/pages/style_showcase_screen.dart',
  'lib/pages/theme_preview_screen.dart',
};

final RegExp _filledButtonCall = RegExp(r'\bFilledButton\s*(?:\.\w+)?\s*\(');
final String _numberLiteral = r'(?<![\w.])(?:[1-9]\d*(?:\.\d+)?)(?![\w.])';
final RegExp _layoutLiteral = RegExp(
  '\\b(?:size|horizontal|vertical|fontSize)\\s*:\\s*$_numberLiteral',
);
final List<RegExp> _edgeInsetsLiteralPatterns = <RegExp>[
  RegExp('EdgeInsets\\.all\\(\\s*$_numberLiteral'),
  RegExp('EdgeInsets\\.fromLTRB\\(\\s*$_numberLiteral'),
  RegExp(
    'EdgeInsets\\.(?:symmetric|only)\\([^)]*\\b(?:horizontal|vertical|left|right|top|bottom|start|end|spacing)\\s*:\\s*$_numberLiteral',
  ),
];
final RegExp _metricOrScaleRef = RegExp(
  r'(?:scale[WHSR]|kSpace\w*)\s*\(?[^,)\]]*\)?|(?:\w+\.)?metrics\.\w+|appMetrics\.\w+',
);

Iterable<File> _dartFiles(String dir) sync* {
  for (final entity in Directory(dir).listSync(recursive: true, followLinks: false)) {
    if (entity is File && entity.path.endsWith('.dart')) {
      yield entity;
    }
  }
}

String _relative(File file) => file.path.replaceAll('\\', '/');

bool _startsWithAny(String path, List<String> prefixes) => prefixes.any(path.startsWith);

String _stripComment(String line) {
  final idx = line.indexOf('//');
  return idx == -1 ? line : line.substring(0, idx);
}

void main() {
  test('生产代码不得直接使用 FilledButton', () {
    final offenders = <String>[];
    for (final file in _dartFiles('lib')) {
      final path = _relative(file);
      if (_filledButtonAllowedFiles.contains(path) || _startsWithAny(path, _filledButtonAllowPrefixes)) {
        continue;
      }
      for (final (index, line) in file.readAsLinesSync().indexed) {
        if (_filledButtonCall.hasMatch(_stripComment(line))) {
          offenders.add('$path:${index + 1}');
        }
      }
    }
    expect(offenders, isEmpty, reason: '请改用 AnimatedButton：\n${offenders.join('\n')}');
  });

  test('生产代码不得残留写死的布局数值字面量', () {
    final offenders = <String>[];
    for (final file in _dartFiles('lib')) {
      final path = _relative(file);
      if (_layoutLiteralExcludeFiles.contains(path) || _startsWithAny(path, _layoutLiteralExcludePrefixes)) {
        continue;
      }
      for (final (index, line) in file.readAsLinesSync().indexed) {
        var code = _stripComment(line);
        // const 构造默认值无法引用运行时 metrics，按约定放行 `this.xxx = ...` 行。
        if (RegExp(r'^\s*this\.\w+\s*=').hasMatch(code)) continue;
        // 先抹掉已令牌化/已缩放的引用，避免把 kSpace16、scaleW(10) 里的数字误判成字面量。
        code = code.replaceAll(_metricOrScaleRef, 'X');
        if (_layoutLiteral.hasMatch(code) || _edgeInsetsLiteralPatterns.any((pattern) => pattern.hasMatch(code))) {
          offenders.add('$path:${index + 1}: ${line.trim()}');
        }
      }
    }
    expect(offenders, isEmpty, reason: '请改用 AppTheme.metrics / scaleW：\n${offenders.join('\n')}');
  });
}
