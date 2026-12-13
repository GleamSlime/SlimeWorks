/// 同一任务的并发调用共享一个在途 Future；结束后清理，失败不会永久复用。
class SingleFlight<T> {
  Future<T>? _pending;

  Future<T> run(Future<T> Function() action) {
    final pending = _pending;
    if (pending != null) return pending;

    final future = action();
    _pending = future;
    void clear() {
      if (identical(_pending, future)) _pending = null;
    }

    future.then<void>((_) => clear(), onError: (_, _) => clear());
    return future;
  }
}
