import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';

/// OTA 补丁只能携带普通 Dart/UI 代码。FRB 生成层必须留在独立、含 dart:ffi
/// 的 slime_rust 包中，由宿主固定；Rust 行为变化还由发布守卫另行拦截。
void main() {
  final root = Directory.current.path;

  test('业务代码统一通过 slime_rust 引用 FRB 产物', () {
    final files = [
      ...Directory(p.join(root, 'lib')).listSync(recursive: true),
      ...Directory(p.join(root, 'test')).listSync(recursive: true),
      ...Directory(p.join(root, 'integration_test')).listSync(recursive: true),
    ].whereType<File>().where((f) => f.path.endsWith('.dart'));

    final violations = <String>[];
    for (final file in files) {
      if (p.equals(file.path, p.join(root, 'test/ota/ota_boundary_test.dart'))) {
        continue;
      }
      final content = file.readAsStringSync();
      if (content.contains('package:slime_works/src/rust/')) {
        violations.add(p.relative(file.path, from: root));
      }
    }
    expect(violations, isEmpty, reason: violations.join('\n'));
  });

  test('slime_rust 是独立包并包含 FFI 生成层', () {
    final packagePubspec = File(
      p.join(root, 'packages/slime_rust/pubspec.yaml'),
    );
    expect(packagePubspec.existsSync(), isTrue);
    expect(packagePubspec.readAsStringSync(), contains('name: slime_rust'));

    final generated = File(
      p.join(root, 'packages/slime_rust/lib/rust/frb_generated.io.dart'),
    );
    expect(generated.existsSync(), isTrue);
    expect(generated.readAsStringSync(), contains("import 'dart:ffi'"));

    final appPubspec = File(p.join(root, 'pubspec.yaml')).readAsStringSync();
    expect(appPubspec, contains('slime_rust:'));
    expect(appPubspec, contains('path: packages/slime_rust'));
  });

  test('OTA 配置只提交公钥且使用 HTTPS Pages 地址', () {
    final config = File(p.join(root, 'flutter_patcher.yaml'));
    expect(config.existsSync(), isTrue);
    final text = config.readAsStringSync();
    expect(text, contains('url: https://works.gleamslime.com/ota/ios'));
    expect(text, contains('trust:'));
    expect(text, contains('enabled: true'));
    expect(text, isNot(contains('private_key')));
  });
}
