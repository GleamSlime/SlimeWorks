use std::sync::atomic::{AtomicU64, Ordering};

/// `/node/call` 已完成的非 ping 动作统计；进程重启后自然归零。
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq)]
pub struct NodeCallStatsSnapshot {
    pub requests_total: u64,
    /// 客户端上行请求体字节数。
    pub uplink_bytes: u64,
    /// 节点下行完整响应体字节数。
    pub downlink_bytes: u64,
}

static REQUESTS_TOTAL: AtomicU64 = AtomicU64::new(0);
static UPLINK_BYTES: AtomicU64 = AtomicU64::new(0);
static DOWNLINK_BYTES: AtomicU64 = AtomicU64::new(0);

/// 记录一次已解析成功且非 ping 的 `/node/call` 请求。
pub fn record_completed(request_bytes: usize, response_bytes: usize) {
    REQUESTS_TOTAL.fetch_add(1, Ordering::Relaxed);
    UPLINK_BYTES.fetch_add(request_bytes as u64, Ordering::Relaxed);
    DOWNLINK_BYTES.fetch_add(response_bytes as u64, Ordering::Relaxed);
}

/// 读取当前进程的累计值；三个计数器分别加载，不保证是同一瞬间的事务快照。
pub fn snapshot() -> NodeCallStatsSnapshot {
    NodeCallStatsSnapshot {
        requests_total: REQUESTS_TOTAL.load(Ordering::Relaxed),
        uplink_bytes: UPLINK_BYTES.load(Ordering::Relaxed),
        downlink_bytes: DOWNLINK_BYTES.load(Ordering::Relaxed),
    }
}

#[cfg(test)]
mod tests {
    use super::{record_completed, snapshot};

    #[test]
    fn record_completed_accumulates_process_counters_by_deltas() {
        let before = snapshot();
        record_completed(3, 5);
        record_completed(7, 11);
        let after = snapshot();

        assert_eq!(
            after.requests_total - before.requests_total,
            2,
            "完成请求数应按次累加；全局计数不假设从 0 开始"
        );
        assert_eq!(after.uplink_bytes - before.uplink_bytes, 10);
        assert_eq!(after.downlink_bytes - before.downlink_bytes, 16);
    }
}
