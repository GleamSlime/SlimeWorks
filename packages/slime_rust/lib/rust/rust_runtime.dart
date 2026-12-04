import 'frb_generated.dart';

/// 供主 App 查询 Rust 初始化状态；避免跨包直接使用 FRB 的内部单例。
abstract final class RustRuntime {
  const RustRuntime._();

  static bool get isInitialized => RustLib.instance.initialized;
}
