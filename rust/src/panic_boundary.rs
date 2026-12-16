//! panic 边界：把 Rust panic 收敛成可返回的错误。
//!
//! 节点 action 分发与 FFI 导出层都是「外部输入 → 内部实现」的边界，深层 panic
//! 不应该继续向上冒：
//! - 节点侧：panic 会打断常驻节点进程/连接任务，客户端只看到连接被重置；
//! - FFI 侧：panic 跨过 FRB 生成的胶水层，Dart 侧拿不到可读错误。
//!
//! 这里只用 std，不引入新依赖：同步用 [`guard_blocking`]（`catch_unwind`），
//! 异步用 [`guard_future`]（在每次 `poll` 外再套一层 `catch_unwind`）。
//!
//! 注意：`rust/Cargo.toml` 的 release profile 目前是 `panic = "abort"`，abort 类
//! panic 无法被这里拦截（需要改成 unwind 才能覆盖发布包）。该配置涉及构建体积
//! 与发布链路，不在本次改动范围内，这里保证 debug/测试构建与 unwind 构建生效。

use std::any::Any;
use std::future::Future;
use std::panic::{catch_unwind, AssertUnwindSafe};
use std::pin::Pin;
use std::task::{Context, Poll};

/// 从 panic 载荷里取出可读文案（`panic!("...")` 与 `panic!("{}", x)` 两种常见形态）。
fn panic_message(payload: Box<dyn Any + Send>) -> String {
    if let Some(text) = payload.downcast_ref::<&str>() {
        (*text).to_string()
    } else if let Some(text) = payload.downcast_ref::<String>() {
        text.clone()
    } else {
        "未知 panic 载荷".to_string()
    }
}

/// 同步边界：`f` 内 panic 时返回错误，而不是继续 unwind。
pub fn guard_blocking<T>(label: &str, f: impl FnOnce() -> T) -> Result<T, String> {
    match catch_unwind(AssertUnwindSafe(f)) {
        Ok(value) => Ok(value),
        Err(payload) => Err(report(label, panic_message(payload))),
    }
}

/// 异步边界：把 `Future` 的每次 `poll` 都包进 `catch_unwind`。
///
/// 只要 panic 发生在该 future 自身的代码里（同步段、回调、`await` 前后的计算），
/// 都会在 poll 处被接住并转成 `Err`。
struct PanicGuard<F: Future> {
    // 用 Box::pin 让适配器自身 Unpin，省掉手写 pin 投影所需的 unsafe。
    inner: Pin<Box<F>>,
}

impl<F: Future> PanicGuard<F> {
    fn new(inner: F) -> Self {
        Self {
            inner: Box::pin(inner),
        }
    }
}

impl<F: Future> Future for PanicGuard<F> {
    type Output = Result<F::Output, String>;

    fn poll(self: Pin<&mut Self>, cx: &mut Context<'_>) -> Poll<Self::Output> {
        // 字段是 Pin<Box<F>>（Unpin），因此可以安全地拿 &mut。
        let inner = &mut self.get_mut().inner;
        match catch_unwind(AssertUnwindSafe(|| inner.as_mut().poll(cx))) {
            Ok(Poll::Ready(value)) => Poll::Ready(Ok(value)),
            Ok(Poll::Pending) => Poll::Pending,
            Err(payload) => Poll::Ready(Err(panic_message(payload))),
        }
    }
}

/// 异步便捷封装：panic 时返回错误文案（同时记一条错误日志）。
pub async fn guard_future<F: Future>(label: &str, inner: F) -> Result<F::Output, String> {
    match PanicGuard::new(inner).await {
        Ok(output) => Ok(output),
        Err(message) => Err(report(label, message)),
    }
}

/// 统一记错误日志并拼出返回给调用方的文案。
fn report(label: &str, message: String) -> String {
    crate::api::logger::log_error(&format!(
        "[panic] {} 触发 panic，已转成错误返回: {}",
        label, message
    ));
    format!("{} 执行发生内部错误（已拦截 panic）: {}", label, message)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::Arc;
    use std::task::Wake;

    /// 只用于手动 poll 一次的空唤醒器。
    struct NoopWaker;

    impl Wake for NoopWaker {
        fn wake(self: Arc<Self>) {}
    }

    /// 同步边界：panic 必须转成 Err，且带上原始文案。
    #[test]
    fn guard_blocking_converts_panic_to_error() {
        let result = guard_blocking("同步测试", || -> Result<(), String> {
            panic!("同步炸了");
        });
        let message = result.expect_err("panic 应被转成错误");
        assert!(message.contains("同步炸了"), "message = {message}");
    }

    /// 同步边界：正常返回不被改写。
    #[test]
    fn guard_blocking_passes_through_value() {
        let result = guard_blocking("同步测试", || -> Result<i32, String> { Ok(7) });
        assert_eq!(result.expect("不应出错"), Ok(7));
    }

    /// 异步边界：poll 内 panic 必须转成 Err，而不是把 panic 抛给驱动方。
    #[test]
    fn guard_future_converts_panic_to_error() {
        let waker = Arc::new(NoopWaker).into();
        let mut context = Context::from_waker(&waker);
        let mut future = Box::pin(guard_future("异步测试", async {
            panic!("异步炸了");
        }));
        match future.as_mut().poll(&mut context) {
            Poll::Ready(Err(message)) => assert!(message.contains("异步炸了"), "message = {message}"),
            other => panic!("应返回 Err，实际为 {other:?}"),
        }
    }

    /// 异步边界：正常完成后返回 Ok。
    #[test]
    fn guard_future_passes_through_output() {
        let waker = Arc::new(NoopWaker).into();
        let mut context = Context::from_waker(&waker);
        let mut future = Box::pin(guard_future("异步测试", async { 42 }));
        match future.as_mut().poll(&mut context) {
            Poll::Ready(Ok(value)) => assert_eq!(value, 42),
            other => panic!("应返回 Ok(42)，实际为 {other:?}"),
        }
    }
}
