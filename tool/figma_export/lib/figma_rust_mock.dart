// Figma 导出专用 Rust 初始化桩。
//
// 演示数据 seam（game/manga/media 等）已经覆盖实际业务读取，但部分 Service
// 仍会先检查 RustLib 是否初始化。这里只让“初始化/就绪”类调用成功，其余方法
// 仍显式抛错，避免把缺失的数据调用伪装成空成功。

import 'package:slime_rust/rust/api/module_manager.dart';
import 'package:slime_rust/rust/frb_generated.dart';

class _ExportModuleManager implements ModuleManager {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _ExportModuleLoader implements ModuleLoader {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class FigmaRustApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('crateApiSimpleInitApp')) return Future<void>.value();
    if (name.contains('GameLibraryIsReady')) return true;
    if (name.contains('GameLibraryInit')) return null;
    if (name.contains('GameLibraryClose')) return null;
    // 模块管理页只需要进入“未安装模块”的正常空态；不读取用户真实模块目录。
    if (name.contains('crateApiModuleManagerCreateModuleManager')) {
      return _ExportModuleManager();
    }
    if (name.contains('crateApiModuleManagerCreateModuleLoader')) {
      return _ExportModuleLoader();
    }
    if (name.contains('crateApiModuleManagerModuleListAll')) {
      return Future<List<InstalledModule>>.value(const <InstalledModule>[]);
    }
    throw StateError('Figma 导出未实现的 Rust 调用：$name');
  }
}

void installFigmaRustMock() {
  RustLib.initMock(api: FigmaRustApi());
}
