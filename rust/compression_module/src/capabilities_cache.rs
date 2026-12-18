//! 压缩能力探测缓存。
//!
//! 能力探测会启动多个 ffmpeg/ffprobe 子进程，成本较高；节点/桌面端在
//! ffmpeg 路径与回收站支持状态不变时复用上次结果，初始化状态与并发数
//! 仍由 `api::capabilities` 每次实时补充。

use crate::probe;
use crate::trash::TrashSupport;
use crate::types::Capabilities;
use std::sync::{Mutex, OnceLock};

type CapabilitiesCacheKey = (String, String, bool, String);

static CAPABILITIES_CACHE: OnceLock<Mutex<Option<(CapabilitiesCacheKey, Capabilities)>>> =
    OnceLock::new();

fn capabilities_cache() -> &'static Mutex<Option<(CapabilitiesCacheKey, Capabilities)>> {
    CAPABILITIES_CACHE.get_or_init(|| Mutex::new(None))
}

/// 按 ffmpeg/ffprobe 路径与回收站支持状态缓存能力探测结果。
pub fn detect_capabilities_cached(support: &TrashSupport) -> Capabilities {
    let key: CapabilitiesCacheKey = (
        probe::ffmpeg_executable(),
        probe::ffprobe_executable(),
        support.supported,
        support.reason.clone(),
    );
    {
        let guard = capabilities_cache()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        if let Some((cached_key, caps)) = guard.as_ref() {
            if cached_key == &key {
                return caps.clone();
            }
        }
    }
    let caps = probe::detect_capabilities(support.supported, &support.reason);
    let mut guard = capabilities_cache()
        .lock()
        .unwrap_or_else(|e| e.into_inner());
    *guard = Some((key, caps.clone()));
    caps
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn capabilities_probe_result_is_cached_by_key() {
        let support = crate::trash::support();
        let first = detect_capabilities_cached(&support);
        let second = detect_capabilities_cached(&support);
        assert_eq!(
            serde_json::to_value(&first).unwrap(),
            serde_json::to_value(&second).unwrap()
        );
        let guard = capabilities_cache()
            .lock()
            .unwrap_or_else(|e| e.into_inner());
        let (key, cached) = guard.as_ref().expect("能力探测结果应写入缓存");
        assert_eq!(key.0, probe::ffmpeg_executable());
        assert_eq!(key.1, probe::ffprobe_executable());
        assert_eq!(
            serde_json::to_value(cached).unwrap(),
            serde_json::to_value(&first).unwrap()
        );
    }
}
