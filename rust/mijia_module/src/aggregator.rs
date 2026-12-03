use chrono::{Datelike, Local, TimeZone};

use crate::types::{EnergyBucket, EnergyStats, MijiaSample, MijiaSummary, TrendBucket};

/// 采样段超过该间隔时，功率梯形积分不可信（离线期不算电）；
/// 有累计电量的设备不受此限制（差值天然跨空窗）
const MAX_INTEGRATE_GAP_SECS: i64 = 2 * 3600;

/// 趋势图时间范围：(范围秒数, 桶秒数, 标签格式)
pub(crate) fn trend_range_config(range: &str) -> (i64, i64, &'static str) {
    match range {
        "hour" => (3600, 60, "%H:%M"),
        "1day" => (86_400, 1800, "%H:%M"),
        "7days" => (7 * 86_400, 6 * 3600, "%m-%d %H:%M"),
        "30days" => (30 * 86_400, 6 * 3600, "%m-%d %H:%M"),
        "1year" => (365 * 86_400, 86_400, "%m-%d"),
        _ => (86_400, 1800, "%H:%M"),
    }
}

fn format_label(ts: i64, fmt: &str) -> String {
    Local
        .timestamp_opt(ts, 0)
        .single()
        .map(|dt| dt.format(fmt).to_string())
        .unwrap_or_default()
}

/// 相邻采样点之间的一段电量：(起点, 终点, kWh)
/// 优先用累计电量差值（精确、可跨空窗），退化为功率梯形积分
fn segment_energy(s0: &MijiaSample, s1: &MijiaSample) -> Option<(i64, i64, f64)> {
    let gap = s1.timestamp - s0.timestamp;
    if gap <= 0 {
        return None;
    }
    if s0.cumulative_kwh >= 0.0 && s1.cumulative_kwh >= s0.cumulative_kwh {
        let e = s1.cumulative_kwh - s0.cumulative_kwh;
        // 累计电量为 0 但间隔很长的段不可信（设备刚上电且没计到数），仍走积分兜底
        if e > 0.0 {
            return Some((s0.timestamp, s1.timestamp, e));
        }
    }
    if gap > MAX_INTEGRATE_GAP_SECS {
        return None;
    }
    if s0.power_w < 0.0 || s1.power_w < 0.0 {
        return None;
    }
    let kwh = (s0.power_w + s1.power_w) / 2.0 * gap as f64 / 3_600_000.0;
    Some((s0.timestamp, s1.timestamp, kwh))
}

/// 把电量段按桶边界切分累加（段横跨多个桶时线性摊分）
fn bucketize_segments(segments: &[(i64, i64, f64)], boundaries: &[i64]) -> Vec<f64> {
    let n = boundaries.len().saturating_sub(1);
    let mut out = vec![0.0; n];
    for &(s, e, kwh) in segments {
        let dur = (e - s) as f64;
        if dur <= 0.0 {
            continue;
        }
        for i in 0..n {
            let lo = s.max(boundaries[i]);
            let hi = e.min(boundaries[i + 1]);
            if hi > lo {
                out[i] += kwh * (hi - lo) as f64 / dur;
            }
        }
    }
    out
}

/// 功率趋势图：按桶给 avg/max/min 与桶内电量
pub fn aggregate_trend(samples: &[MijiaSample], range: &str) -> Vec<TrendBucket> {
    if samples.is_empty() {
        return Vec::new();
    }
    let (range_secs, bucket_secs, label_fmt) = trend_range_config(range);
    let last_ts = samples.last().unwrap().timestamp;
    let start_ts = last_ts - range_secs;
    let mut cursor = start_ts - start_ts.rem_euclid(bucket_secs);

    let segments: Vec<_> = samples
        .windows(2)
        .filter_map(|w| segment_energy(&w[0], &w[1]))
        .collect();

    let mut boundaries = Vec::new();
    while cursor <= last_ts + bucket_secs {
        boundaries.push(cursor);
        cursor += bucket_secs;
    }
    if boundaries.len() < 2 {
        return Vec::new();
    }
    let energies = bucketize_segments(&segments, &boundaries);

    let mut buckets = Vec::new();
    for i in 0..boundaries.len() - 1 {
        let (b0, b1) = (boundaries[i], boundaries[i + 1]);
        let in_bucket: Vec<f64> = samples
            .iter()
            .filter(|s| s.timestamp >= b0 && s.timestamp < b1 && s.power_w >= 0.0)
            .map(|s| s.power_w)
            .collect();
        if in_bucket.is_empty() && energies[i] <= 0.0 {
            continue;
        }
        let avg = if in_bucket.is_empty() {
            0.0
        } else {
            in_bucket.iter().sum::<f64>() / in_bucket.len() as f64
        };
        buckets.push(TrendBucket {
            label: format_label(b0, label_fmt),
            timestamp: b0,
            avg_power: avg,
            max_power: in_bucket.iter().cloned().fold(0.0f64, f64::max),
            min_power: in_bucket.iter().cloned().fold(f64::MAX, f64::min).max(0.0),
            energy_kwh: energies[i],
        });
    }
    buckets
}

/// 自然边界：返回 (桶数, 边界时间戳数组, 标签格式, 锚点展示串)
fn natural_boundaries(preset: &str, anchor: Option<&str>) -> (Vec<i64>, &'static str, String) {
    let now = Local::now();
    match preset {
        "day" => {
            let date = anchor
                .and_then(|a| NaiveDateCompat::parse(a))
                .unwrap_or_else(|| NaiveDateCompat::from_naive(now.date_naive()));
            let start = date.midnight();
            let bounds: Vec<i64> = (0..25).map(|h| start + h * 3600).collect();
            (bounds, "%H", date.iso())
        }
        "week" => {
            let date = anchor
                .and_then(|a| NaiveDateCompat::parse(a))
                .unwrap_or_else(|| NaiveDateCompat::from_naive(now.date_naive()));
            // 周一为一周起点（与米家 App 一致）
            let weekday_mon0 = date.weekday_mon0();
            let start = date.midnight() - weekday_mon0 * 86_400;
            let bounds: Vec<i64> = (0..8).map(|d| start + d * 86_400).collect();
            (bounds, "%m-%d", date.iso())
        }
        "month" => {
            let (y, m) = match anchor {
                Some(a) if a.len() >= 7 => {
                    let y: i32 = a[..4].parse().unwrap_or(now.year());
                    let m: u32 = a[5..7].parse().unwrap_or(now.month());
                    (y, m)
                }
                _ => (now.year(), now.month()),
            };
            let days = days_in_month(y, m);
            let start = Local
                .with_ymd_and_hms(y, m, 1, 0, 0, 0)
                .single()
                .map(|dt| dt.timestamp())
                .unwrap_or(now.timestamp());
            let bounds: Vec<i64> = (0..=days).map(|d| start + d as i64 * 86_400).collect();
            (bounds, "%d", format!("{:04}-{:02}", y, m))
        }
        "year" => {
            let y: i32 = anchor
                .and_then(|a| a.get(..4))
                .and_then(|s| s.parse().ok())
                .unwrap_or(now.year());
            let start = Local
                .with_ymd_and_hms(y, 1, 1, 0, 0, 0)
                .single()
                .map(|dt| dt.timestamp())
                .unwrap_or(now.timestamp());
            let mut bounds = vec![start];
            let mut cursor = Local
                .timestamp_opt(start, 0)
                .single()
                .unwrap_or(now.into());
            for _ in 1..12 {
                let (ny, nm) = next_month(cursor.year(), cursor.month());
                cursor = Local
                    .with_ymd_and_hms(ny, nm, 1, 0, 0, 0)
                    .single()
                    .unwrap_or(cursor);
                bounds.push(cursor.timestamp());
            }
            bounds.push(
                Local
                    .with_ymd_and_hms(y + 1, 1, 1, 0, 0, 0)
                    .single()
                    .map(|dt| dt.timestamp())
                    .unwrap_or(start + 365 * 86_400),
            );
            (bounds, "%m", format!("{:04}", y))
        }
        _ => natural_boundaries("day", anchor),
    }
}

/// 极简日期桥接：只用到 midnight/weekday/iso，避免在 types 里铺 chrono 类型
struct NaiveDateCompat {
    y: i32,
    m: u32,
    d: u32,
}

impl NaiveDateCompat {
    fn parse(s: &str) -> Option<Self> {
        let mut it = s.split('-');
        Some(Self {
            y: it.next()?.parse().ok()?,
            m: it.next()?.parse().ok()?,
            d: it.next()?.parse().ok()?,
        })
    }
    fn from_naive(d: chrono::NaiveDate) -> Self {
        Self {
            y: d.year(),
            m: d.month(),
            d: d.day(),
        }
    }
    /// 本地零点（按东八区近似处理夏令时不存在的中国大陆场景）
    fn midnight(&self) -> i64 {
        Local
            .with_ymd_and_hms(self.y, self.m, self.d, 0, 0, 0)
            .single()
            .map(|dt| dt.timestamp())
            .unwrap_or(0)
    }
    fn weekday_mon0(&self) -> i64 {
        // chrono Mon=0..Sun=6，本身就满足「周一起算」
        Local
            .with_ymd_and_hms(self.y, self.m, self.d, 0, 0, 0)
            .single()
            .map(|dt| dt.weekday().num_days_from_monday() as i64)
            .unwrap_or(0)
    }
    fn iso(&self) -> String {
        format!("{:04}-{:02}-{:02}", self.y, self.m, self.d)
    }
}

fn next_month(y: i32, m: u32) -> (i32, u32) {
    if m == 12 {
        (y + 1, 1)
    } else {
        (y, m + 1)
    }
}

fn days_in_month(y: i32, m: u32) -> u32 {
    match m {
        1 | 3 | 5 | 7 | 8 | 10 | 12 => 31,
        4 | 6 | 9 | 11 => 30,
        2 => {
            if (y % 4 == 0 && y % 100 != 0) || y % 400 == 0 {
                29
            } else {
                28
            }
        }
        _ => 30,
    }
}

/// 用电量统计：preset=day（24 小时桶）/ week / month / year
/// 超越米家的部分：每桶同时给平均/最大功率与开启时长
pub fn energy_stats(samples: &[MijiaSample], preset: &str, anchor: Option<&str>) -> EnergyStats {
    let (boundaries, label_fmt, anchor_str) = natural_boundaries(preset, anchor);
    let segments: Vec<_> = samples
        .windows(2)
        .filter_map(|w| segment_energy(&w[0], &w[1]))
        .collect();
    let energies = bucketize_segments(&segments, &boundaries);
    let start = *boundaries.first().unwrap_or(&0);
    let end = *boundaries.last().unwrap_or(&0);

    let mut buckets = Vec::new();
    let mut total = 0.0;
    let mut on_seconds: i64 = 0;
    let mut max_power = 0.0f64;
    let mut max_power_at = String::new();
    let mut max_power_ts = 0i64;
    let mut sum_power = 0.0f64;
    let mut power_cnt = 0usize;

    for i in 0..boundaries.len().saturating_sub(1) {
        let (b0, b1) = (boundaries[i], boundaries[i + 1]);
        let in_bucket: Vec<&MijiaSample> = samples
            .iter()
            .filter(|s| s.timestamp >= b0 && s.timestamp < b1)
            .collect();
        let powers: Vec<f64> = in_bucket
            .iter()
            .filter(|s| s.power_w >= 0.0)
            .map(|s| s.power_w)
            .collect();
        let avg = if powers.is_empty() {
            0.0
        } else {
            powers.iter().sum::<f64>() / powers.len() as f64
        };
        let bmax = powers.iter().cloned().fold(0.0f64, f64::max);
        buckets.push(EnergyBucket {
            label: format_label(b0, label_fmt),
            timestamp: b0,
            energy_kwh: energies[i],
            avg_power: avg,
            max_power: bmax,
        });
        total += energies[i];
        sum_power += powers.iter().sum::<f64>();
        power_cnt += powers.len();

        // 开启时长：段起点开关状态 × 与桶的重叠（离线长空窗不虚增）
        for w in samples.windows(2) {
            if !w[0].switch_on {
                continue;
            }
            let lo = w[0].timestamp.max(b0);
            let hi = w[1].timestamp.min(b1);
            if hi > lo && hi - lo <= MAX_INTEGRATE_GAP_SECS {
                on_seconds += hi - lo;
            }
        }
    }

    for s in samples.iter().filter(|s| s.timestamp >= start && s.timestamp < end) {
        if s.power_w > max_power {
            max_power = s.power_w;
            max_power_ts = s.timestamp;
        }
    }
    if max_power_ts > 0 {
        max_power_at = format_label(
            max_power_ts,
            if preset == "day" || preset == "week" {
                "%m-%d %H:%M"
            } else {
                "%m-%d %H:%M"
            },
        );
    }

    let peak_hour = if preset == "day" {
        buckets
            .iter()
            .enumerate()
            .max_by(|(_, a), (_, b)| a.energy_kwh.partial_cmp(&b.energy_kwh).unwrap_or(std::cmp::Ordering::Equal))
            .filter(|(_, b)| b.energy_kwh > 0.0)
            .map(|(i, _)| i as i64)
            .unwrap_or(-1)
    } else {
        -1
    };

    EnergyStats {
        did: String::new(),
        preset: preset.to_string(),
        anchor: anchor_str,
        buckets,
        total_kwh: total,
        avg_power: if power_cnt > 0 { sum_power / power_cnt as f64 } else { 0.0 },
        max_power,
        max_power_at,
        on_seconds,
        peak_hour,
        sample_count: samples
            .iter()
            .filter(|s| s.timestamp >= start && s.timestamp < end)
            .count() as u64,
    }
}

/// 统计卡片：今日/昨日（自然日）+ 近 7/30/365 天（滚动窗口）
pub fn compute_summary(samples: &[MijiaSample]) -> MijiaSummary {
    let now = Local::now();
    let today_mid = NaiveDateCompat::from_naive(now.date_naive()).midnight();
    let yesterday_mid = today_mid - 86_400;

    let segments: Vec<_> = samples
        .windows(2)
        .filter_map(|w| segment_energy(&w[0], &w[1]))
        .collect();

    let seg_sum = |from: i64, to: i64| -> f64 {
        segments
            .iter()
            .map(|(s, e, kwh)| {
                let dur = (*e - *s) as f64;
                if dur <= 0.0 {
                    return 0.0;
                }
                let lo = (*s).max(from);
                let hi = (*e).min(to);
                if hi > lo {
                    *kwh * (hi - lo) as f64 / dur
                } else {
                    0.0
                }
            })
            .sum()
    };

    let latest = samples.last();
    let mut today_on = 0i64;
    for w in samples.windows(2) {
        if w[0].switch_on && w[0].timestamp >= today_mid {
            let gap = w[1].timestamp - w[0].timestamp;
            if gap <= MAX_INTEGRATE_GAP_SECS {
                today_on += gap;
            }
        }
    }

    MijiaSummary {
        did: String::new(),
        today_kwh: seg_sum(today_mid, now.timestamp()),
        yesterday_kwh: seg_sum(yesterday_mid, today_mid),
        week_kwh: seg_sum(now.timestamp() - 7 * 86_400, now.timestamp()),
        month_kwh: seg_sum(now.timestamp() - 30 * 86_400, now.timestamp()),
        year_kwh: seg_sum(now.timestamp() - 365 * 86_400, now.timestamp()),
        current_power_w: latest.map(|s| s.power_w).unwrap_or(0.0).max(0.0),
        today_on_seconds: today_on,
        device_today_kwh: latest.map(|s| s.today_kwh).unwrap_or(-1.0),
        sample_count: samples.len() as u64,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample(ts: i64, w: f64, cum: f64, on: bool) -> MijiaSample {
        MijiaSample {
            timestamp: ts,
            power_w: w,
            cumulative_kwh: cum,
            today_kwh: -1.0,
            voltage: 220.0,
            current_a: -1.0,
            temperature: -1.0,
            switch_on: on,
        }
    }

    #[test]
    fn segment_prefers_cumulative() {
        let s0 = sample(1000, 60.0, 10.0, true);
        let s1 = sample(50_000, 60.0, 12.5, true);
        // 跨空窗（>2h）：累计差值可信，积分不可信
        let (a, b, e) = segment_energy(&s0, &s1).unwrap();
        assert_eq!((a, b), (1000, 50_000));
        assert!((e - 2.5).abs() < 1e-9);
    }

    #[test]
    fn segment_falls_back_to_integration() {
        // 无累计电量（cuco 这类设备）：梯形积分
        let s0 = sample(0, 100.0, -1.0, true);
        let s1 = sample(3600, 300.0, -1.0, true);
        let (_, _, e) = segment_energy(&s0, &s1).unwrap();
        assert!((e - 0.2).abs() < 1e-9, "100W→300W 一小时 = 0.2kWh");
        // 空窗超 2h 且无累计：不产生段
        let s2 = sample(4 * 3600, 300.0, -1.0, true);
        assert!(segment_energy(&s0, &s2).is_none());
        // 累计回退（设备重置）不走累计段，退化为积分
        let s3 = sample(60, 50.0, 8.0, true);
        let s4 = sample(660, 50.0, 1.0, true);
        let (_, _, e) = segment_energy(&s3, &s4).unwrap();
        assert!(e > 0.0 && e < 0.1, "应为积分值 ~0.0083，实得 {}", e);
    }

    #[test]
    fn trend_and_energy_buckets_have_energy() {
        // 趋势：每 12 小时一条、60W 持续段（用累计差值），终点锚定"现在"
        let now = Local::now().timestamp();
        let mut samples = Vec::new();
        for i in (0..5i64).rev() {
            samples.push(sample(now - i * 43_200, 60.0, (4 - i) as f64 * 0.72, true));
        }
        let trend = aggregate_trend(&samples, "7days");
        assert!(!trend.is_empty());
        assert!(trend.iter().all(|b| b.energy_kwh > 0.0));

        // 用电量统计不能依赖"此刻是几点"：12 小时窗口与日桶的重叠是否落进
        // 2 小时上限，随本地钟点漂移（UTC 的 CI 上就归 0 了）。改用今日整点
        // 逐时样例——每个开启段与桶的重叠恒为 1 小时，任何时区/时刻结果一致。
        let today = NaiveDateCompat::from_naive(Local::now().date_naive());
        let mid = today.midnight();
        let hourly: Vec<MijiaSample> = (0..9i64)
            .map(|h| sample(mid + h * 3600, 60.0, 10.0 + h as f64 * 0.06, true))
            .collect();

        let stats = energy_stats(&hourly, "week", Some(&today.iso()));
        assert_eq!(stats.buckets.len(), 7);
        assert!(stats.total_kwh > 0.0);
        assert_eq!(stats.on_seconds, 8 * 3600);
        assert_eq!(stats.peak_hour, -1);

        let day = energy_stats(&hourly, "day", Some(&today.iso()));
        assert_eq!(day.buckets.len(), 24);
    }

    #[test]
    fn summary_windows_and_device_today() {
        let now = Local::now().timestamp();
        let today_mid = NaiveDateCompat::from_naive(Local::now().date_naive()).midnight();
        let mut samples = vec![
            sample(today_mid - 7200, 60.0, 100.0, true),
            sample(today_mid, 60.0, 100.12, true),
            sample(today_mid + 3600, 60.0, 100.2, true),
            sample(now.max(today_mid + 3660), 55.0, 100.25, false),
        ];
        // 设备自报当日电量挂到最后一条采样上
        samples.last_mut().unwrap().today_kwh = 0.2;
        let s = compute_summary(&samples);
        // 凌晨运行时今日段可能只落进窗口一部分，只断言非负与昨日为正
        assert!(s.today_kwh >= 0.0);
        assert!(s.yesterday_kwh > 0.0);
        assert_eq!(s.device_today_kwh, 0.2);
        assert_eq!(s.current_power_w, 55.0);
        assert!(s.week_kwh >= s.today_kwh);
        assert!(s.year_kwh >= s.month_kwh);
    }
}
