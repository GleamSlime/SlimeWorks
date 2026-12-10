// Figma 导出专用 Rust 初始化桩。
//
// 演示数据 seam（game/manga/media 等）已经覆盖实际业务读取，但部分 Service
// 仍会先检查 RustLib 是否初始化。这里只让“初始化/就绪”类调用成功，其余方法
// 仍显式抛错，避免把缺失的数据调用伪装成空成功。

import 'package:slime_rust/rust/frb_generated.dart';

class FigmaRustApi implements RustLibApi {
  @override
  dynamic noSuchMethod(Invocation invocation) {
    final name = invocation.memberName.toString();
    if (name.contains('crateApiSimpleInitApp')) return Future<void>.value();
    if (name.contains('GameLibraryIsReady')) return true;
    if (name.contains('GameLibraryInit')) return null;
    if (name.contains('GameLibraryClose')) return null;
    throw StateError('Figma 导出未实现的 Rust 调用：$name');
  }
}

void installFigmaRustMock() {
  RustLib.initMock(api: FigmaRustApi());
}
