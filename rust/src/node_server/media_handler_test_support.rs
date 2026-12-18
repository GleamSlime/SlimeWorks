use super::*;
use hyper::{Body, Request};

/// FASTSTART_INFLIGHT 是进程级全局表，而 cargo 默认多线程并发跑用例。
/// 凡是要断言「在途计数」的用例都必须拿这把锁串行执行，
/// 否则别的用例起/停的重封装任务会串进来，计数断言随机飘。
pub(crate) static INFLIGHT_TEST_LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());

pub(crate) fn lock_inflight_serial() -> std::sync::MutexGuard<'static, ()> {
    INFLIGHT_TEST_LOCK.lock().unwrap_or_else(|e| e.into_inner())
}

/// 构造带唯一后缀的临时媒体目录（与 handlers.rs 测试同一套路：
/// 纯文件级依赖，不碰 db_module 全局绑定）
pub(crate) fn test_dir(label: &str) -> std::path::PathBuf {
    // 生产白名单只认集合目录与数据目录，用例的临时目录必须显式登记进来
    // （登记函数只在 cfg(test) 里存在，发布产物不受影响）。
    super::super::path_guard::allow_temp_dir_for_test();
    let dir = std::env::temp_dir().join(format!(
        "sw_media_{}_{}",
        std::process::id(),
        label
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    dir
}

/// query 参数值走 form 解码，用官方 Serializer 做百分号编码最稳妥
pub(crate) fn media_uri(path: &str) -> String {
    let mut ser = url::form_urlencoded::Serializer::new(String::new());
    ser.append_pair("path", path);
    format!("/node/media?{}", ser.finish())
}

pub(crate) fn path_query(path: &str) -> String {
    let mut ser = url::form_urlencoded::Serializer::new(String::new());
    ser.append_pair("path", path);
    ser.finish()
}

pub(crate) fn block_on<F: std::future::Future<Output = R>, R>(f: F) -> R {
    // 复用节点服务器全局 runtime（spawn_blocking 需要它）
    super::super::shared_runtime().block_on(f)
}

/// handle_media_request 返回 Result<_, Infallible>，测试里统一拆掉
pub(crate) fn media_request(uri: &str, range: Option<&str>) -> Response<Body> {
    let mut builder = Request::builder().method("GET").uri(uri);
    if let Some(r) = range {
        builder = builder.header("range", r);
    }
    let req = builder.body(Body::empty()).unwrap();
    block_on(handle_media_request(req)).unwrap()
}

pub(crate) fn body_bytes(resp: Response<Body>) -> Vec<u8> {
    block_on(hyper::body::to_bytes(resp.into_body()))
        .unwrap()
        .to_vec()
}

pub(crate) fn sample_payload() -> Vec<u8> {
    (0u32..300).map(|i| (i % 251) as u8).collect()
}
