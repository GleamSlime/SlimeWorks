import 'package:flutter_test/flutter_test.dart';
import 'package:slime_rust/rust/api/module_manager.dart';
import 'package:slime_works/pages/module_management_screen.dart';

InstalledModule _module(
  String name, {
  String version = '1-0-0',
  String path = '/modules/dll',
  ModuleType type = ModuleType.dynamicLibrary,
}) {
  return InstalledModule(
    moduleName: name,
    version: version,
    isLocked: false,
    filePath: '$path/${name}_$version.so',
    moduleType: type,
    fileSize: BigInt.from(1024),
    installedAt: '2026-12-18 10:00:00',
  );
}

void main() {
  test('按名称大小写不敏感过滤已安装模块', () {
    final modules = [_module('capture_proxy'), _module('ffmpeg')];
    expect(
      filterInstalledModules(modules, 'CAPTURE').map((e) => e.moduleName),
      ['capture_proxy'],
    );
    expect(filterInstalledModules(modules, '  ffmpeg  ').length, 1);
  });

  test('按类型、版本与路径等描述信息过滤', () {
    final modules = [
      _module('capture_proxy', version: '1-2-0-23'),
      _module(
        'ffmpeg',
        version: '6-0-1-5',
        path: '/modules/bin/ffmpeg',
        type: ModuleType.executable,
      ),
    ];
    expect(filterInstalledModules(modules, '可执行').single.moduleName, 'ffmpeg');
    expect(filterInstalledModules(modules, '1-2-0').single.moduleName, 'capture_proxy');
    expect(filterInstalledModules(modules, 'bin/ffmpeg').single.moduleName, 'ffmpeg');
  });

  test('无匹配时返回空列表，空关键字保留全部模块', () {
    final modules = [_module('capture_proxy'), _module('ffmpeg')];
    expect(filterInstalledModules(modules, '不存在'), isEmpty);
    expect(filterInstalledModules(modules, '   '), same(modules));
  });
}
