import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

/// 全局面壳契约守卫：防止新增页面再次绕开 `ScreenChrome` 或复制私有组件。
///
/// 允许保留的例外只有沉浸/实验室/样式展示页（PRD 已明确例外），其余内容页必须接入统一外壳。
const Set<String> _allowedWithoutChrome = <String>{
  'lib/pages/general_lab/general_lab_screen.dart',
  'lib/pages/interaction_lab/interaction_lab_screen.dart',
  'lib/pages/motion_lab/motion_lab_screen.dart',
  'lib/pages/surface_lab/surface_lab_screen.dart',
  'lib/pages/motion_studio_lab/motion_studio_lab_screen.dart',
  'lib/pages/music_player/components/immersive_player_screen.dart',
  'lib/pages/style_showcase_screen.dart',
};

List<File> _dartFiles(String dirPath) {
  final dir = Directory(dirPath);
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((file) => file.path.endsWith('.dart'))
      .toList();
}

String _normalizedPath(String path) => path.replaceAll('\\', '/');

void main() {
  test('页面级骨架统一走 ScreenChrome', () {
    final offenders = <String>[];
    for (final file in _dartFiles('lib/pages')) {
      final path = _normalizedPath(file.path);
      if (!path.endsWith('_screen.dart')) continue;
      if (_allowedWithoutChrome.contains(path)) continue;
      if (!file.readAsStringSync().contains('ScreenChrome(')) {
        offenders.add(path);
      }
    }
    expect(offenders, isEmpty, reason: '以下页面未接入 ScreenChrome：$offenders');
  });

  test('共享组件不再出现同名副本或私有小节标题实现', () {
    final emptyStateClasses = <String>[];
    final sectionTitleHelpers = <String>[];
    for (final file in _dartFiles('lib')) {
      final path = _normalizedPath(file.path);
      final content = file.readAsStringSync();
      if (RegExp(r'class EmptyState\b').hasMatch(content)) {
        emptyStateClasses.add(path);
      }
      if (RegExp(r'Widget _buildSection(Title|Label)\(').hasMatch(content) &&
          !path.contains('/_lab/') &&
          !path.contains('/backup/')) {
        sectionTitleHelpers.add(path);
      }
    }
    expect(emptyStateClasses, ['lib/core/widgets/empty_state.dart']);
    expect(sectionTitleHelpers, isEmpty);
  });

  test('本地强制 chrome 兼容开关已清理', () {
    final hits = <String>[];
    for (final file in _dartFiles('lib/core')) {
      if (file.readAsStringSync().contains('forceLocalChrome')) {
        hits.add(_normalizedPath(file.path));
      }
    }
    for (final file in _dartFiles('lib/components')) {
      if (file.readAsStringSync().contains('forceLocalChrome')) {
        hits.add(_normalizedPath(file.path));
      }
    }
    expect(hits, isEmpty);
  });
}
