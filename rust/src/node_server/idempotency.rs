//! 节点写操作幂等缓存。
//!
//! 客户端为可能重放的写操作附带 `operation_id`：同一进程内相同 `action + operation_id`
//! 的重复请求只执行一次，并返回首次成功结果。缓存有界且短时有效，避免内存无限增长；
//! 失败结果不缓存，确保真正的失败可以在修正后重试。

use serde_json::Value;
use std::collections::HashMap;
use std::future::Future;
use std::sync::{Arc, Mutex, OnceLock, Weak};
use std::time::{Duration, Instant};
use tokio::sync::Mutex as AsyncMutex;

const CACHE_TTL: Duration = Duration::from_secs(10 * 60);
const MAX_ENTRIES: usize = 512;
const MAX_VALUE_BYTES: usize = 64 * 1024;
const OPERATION_ID_MAX_LEN: usize = 128;

struct Entry {
    value: Value,
    created_at: Instant,
    expires_at: Instant,
}

struct Store {
    entries: HashMap<String, Entry>,
    locks: HashMap<String, Weak<AsyncMutex<()>>>,
}

static STORE: OnceLock<Mutex<Store>> = OnceLock::new();

fn store() -> &'static Mutex<Store> {
    STORE.get_or_init(|| {
        Mutex::new(Store {
            entries: HashMap::new(),
            locks: HashMap::new(),
        })
    })
}

fn lock_store() -> std::sync::MutexGuard<'static, Store> {
    store()
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

fn validate_operation_id(operation_id: &str) -> Result<(), String> {
    if operation_id.is_empty()
        || operation_id.len() > OPERATION_ID_MAX_LEN
        || !operation_id
            .bytes()
            .all(|byte| byte.is_ascii_alphanumeric() || matches!(byte, b'_' | b'-' | b':' | b'.'))
    {
        return Err("operation_id 格式无效".to_string());
    }
    Ok(())
}

fn acquire_lock(key: &str) -> Arc<AsyncMutex<()>> {
    let mut guard = lock_store();
    if let Some(existing) = guard.locks.get(key).and_then(Weak::upgrade) {
        return existing;
    }
    guard.locks.retain(|_, weak| weak.strong_count() > 0);
    let lock = Arc::new(AsyncMutex::new(()));
    guard.locks.insert(key.to_string(), Arc::downgrade(&lock));
    lock
}

fn lookup(key: &str) -> Option<Value> {
    let now = Instant::now();
    let mut guard = lock_store();
    guard.entries.retain(|_, entry| entry.expires_at > now);
    guard.entries.get(key).map(|entry| entry.value.clone())
}

fn remember_success(key: &str, value: Value) {
    // 只缓存小体积结果：防止偶发大响应在 512 条缓存里放大内存占用。
    let Ok(serialized_len) = serde_json::to_vec(&value).map(|bytes| bytes.len()) else {
        return;
    };
    if serialized_len > MAX_VALUE_BYTES {
        return;
    }
    let now = Instant::now();
    let mut guard = lock_store();
    guard.entries.retain(|_, entry| entry.expires_at > now);
    if guard.entries.len() >= MAX_ENTRIES {
        if let Some(oldest) = guard
            .entries
            .iter()
            .min_by_key(|(_, entry)| entry.created_at)
            .map(|(key, _)| key.clone())
        {
            guard.entries.remove(&oldest);
        }
    }
    guard.entries.insert(
        key.to_string(),
        Entry {
            value,
            created_at: now,
            expires_at: now + CACHE_TTL,
        },
    );
}

/// 在幂等保护下执行一次 action。
///
/// `operation_id` 为空时直接执行，兼容旧客户端与只读请求；重复请求按 key 串行化，
/// 首个请求成功后后续请求直接复用结果，首请求失败则允许后续请求重新执行。
pub async fn run<F>(
    action: &str,
    operation_id: Option<&str>,
    action_future: F,
) -> Result<Value, String>
where
    F: Future<Output = Result<Value, String>>,
{
    let Some(operation_id) = operation_id else {
        return action_future.await;
    };
    validate_operation_id(operation_id)?;
    let key = format!("{action}\0{operation_id}");
    let lock = acquire_lock(&key);
    let _guard = lock.lock().await;
    if let Some(cached) = lookup(&key) {
        return Ok(cached);
    }
    let result = action_future.await;
    if let Ok(ref value) = result {
        remember_success(&key, value.clone());
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    use std::sync::atomic::{AtomicUsize, Ordering};

    fn block_on<F: Future>(future: F) -> F::Output {
        super::super::shared_runtime().block_on(future)
    }

    #[test]
    fn 相同操作成功结果会被缓存() {
        let counter = AtomicUsize::new(0);
        let result = block_on(async {
            let first = run("demo_action", Some("op_seq_1"), async {
                let count = counter.fetch_add(1, Ordering::SeqCst) + 1;
                Ok(json!({ "count": count }))
            })
            .await
            .expect("首次请求应成功");
            let second = run("demo_action", Some("op_seq_1"), async {
                let count = counter.fetch_add(1, Ordering::SeqCst) + 1;
                Ok(json!({ "count": count }))
            })
            .await
            .expect("重复请求应返回缓存结果");
            (first, second)
        });
        assert_eq!(result.0, result.1);
        assert_eq!(counter.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn 同一幂等键在并发请求下只执行一次() {
        let counter = AtomicUsize::new(0);
        let (first, second) = block_on(async {
            tokio::join!(
                run("concurrent_action", Some("op_concurrent_1"), async {
                    counter.fetch_add(1, Ordering::SeqCst);
                    tokio::task::yield_now().await;
                    Ok(json!({ "ok": true }))
                }),
                run("concurrent_action", Some("op_concurrent_1"), async {
                    counter.fetch_add(1, Ordering::SeqCst);
                    tokio::task::yield_now().await;
                    Ok(json!({ "ok": true }))
                }),
            )
        });
        assert!(first.is_ok() && second.is_ok());
        assert_eq!(counter.load(Ordering::SeqCst), 1);
    }

    #[test]
    fn 失败结果不缓存且非法幂等键直接拒绝() {
        let counter = AtomicUsize::new(0);
        block_on(async {
            let failed = run::<_>("retry_action", Some("op_fail_1"), async {
                counter.fetch_add(1, Ordering::SeqCst);
                Err("临时失败".to_string())
            })
            .await;
            assert!(failed.is_err());

            let retried = run("retry_action", Some("op_fail_1"), async {
                counter.fetch_add(1, Ordering::SeqCst);
                Ok(json!({ "ok": true }))
            })
            .await;
            assert!(retried.is_ok());

            let invalid = run("retry_action", Some("bad key!"), async {
                counter.fetch_add(1, Ordering::SeqCst);
                Ok(json!({}))
            })
            .await;
            assert!(invalid.is_err());
        });
        assert_eq!(counter.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn 超大成功结果不进入缓存() {
        let counter = AtomicUsize::new(0);
        let large = "x".repeat(MAX_VALUE_BYTES + 1);
        block_on(async {
            for _ in 0..2 {
                let result = run("large_action", Some("op_large_1"), async {
                    counter.fetch_add(1, Ordering::SeqCst);
                    Ok(json!({ "payload": large }))
                })
                .await;
                assert!(result.is_ok());
            }
        });
        assert_eq!(counter.load(Ordering::SeqCst), 2);
    }

    #[test]
    fn 不同动作复用同一幂等键互不影响() {
        let counter = AtomicUsize::new(0);
        let (first, second) = block_on(async {
            let first = run("action_a", Some("op_shared_1"), async {
                counter.fetch_add(1, Ordering::SeqCst);
                Ok(json!({ "action": "a" }))
            })
            .await;
            let second = run("action_b", Some("op_shared_1"), async {
                counter.fetch_add(1, Ordering::SeqCst);
                Ok(json!({ "action": "b" }))
            })
            .await;
            (first, second)
        });
        assert_eq!(first.expect("a")["action"], json!("a"));
        assert_eq!(second.expect("b")["action"], json!("b"));
        assert_eq!(counter.load(Ordering::SeqCst), 2);
    }
}
