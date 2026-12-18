//! 单调时钟与分位数统计。

use crate::model::LatencyStats;
use std::sync::OnceLock;
use std::time::{Instant, SystemTime, UNIX_EPOCH};

static ORIGIN: OnceLock<Instant> = OnceLock::new();

/// 当前进程单调时钟（微秒），用于计算帧间/阶段时延。
pub fn monotonic_us() -> u64 {
    let origin = ORIGIN.get_or_init(Instant::now);
    origin.elapsed().as_micros() as u64
}

/// 当前 Unix 时间（毫秒）。
pub fn unix_ms() -> u64 {
    SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|d| d.as_millis() as u64)
        .unwrap_or(0)
}

/// 把微秒差转为毫秒。
pub fn us_to_ms(us: u64) -> f64 {
    us as f64 / 1000.0
}

/// 按最近秩计算 P50/P95，样本为空时全为 0。
pub fn latency_stats(samples: &[f64]) -> LatencyStats {
    if samples.is_empty() {
        return LatencyStats::default();
    }
    let mut sorted = samples.to_vec();
    sorted.sort_by(|a, b| a.partial_cmp(b).unwrap_or(std::cmp::Ordering::Equal));
    let mean = sorted.iter().sum::<f64>() / sorted.len() as f64;
    LatencyStats {
        samples: sorted.len(),
        p50_ms: percentile(&sorted, 0.50),
        p95_ms: percentile(&sorted, 0.95),
        mean_ms: mean,
        max_ms: *sorted.last().unwrap_or(&0.0),
    }
}

fn percentile(sorted: &[f64], fraction: f64) -> f64 {
    let rank = (fraction * sorted.len() as f64).ceil() as usize;
    sorted[rank.saturating_sub(1).min(sorted.len() - 1)]
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn percentiles_follow_nearest_rank() {
        let stats = latency_stats(&[10.0, 30.0, 20.0, 40.0, 50.0]);
        assert_eq!(stats.samples, 5);
        assert_eq!(stats.p50_ms, 30.0);
        assert_eq!(stats.p95_ms, 50.0);
        assert_eq!(stats.max_ms, 50.0);
        assert!((stats.mean_ms - 30.0).abs() < f64::EPSILON);
    }

    #[test]
    fn empty_samples_are_zero() {
        assert_eq!(latency_stats(&[]), LatencyStats::default());
    }
}
