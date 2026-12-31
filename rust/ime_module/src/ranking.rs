//! 多态统一联想排序：节点与客户端共用同一套公式与候选去重合并规则。

use crate::types::{Candidate, CandidateInput};
pub use crate::types::RankingConfig;

impl Default for RankingConfig {
    fn default() -> Self {
        Self {
            alpha: 1.0,
            beta: 0.6,
            gamma: 0.25,
            half_life_days: 30.0,
        }
    }
}

/// 按时间半衰期衰减后的频次：`freq * 0.5^(age_days / half_life_days)`。
pub fn decayed_user_freq(freq: i64, last_used_at: i64, now: i64, half_life_days: f64) -> f64 {
    if freq <= 0 {
        return 0.0;
    }
    let half_life = if half_life_days > 0.0 {
        half_life_days
    } else {
        30.0
    };
    let age_secs = (now - last_used_at).max(0) as f64;
    let age_days = age_secs / 86_400.0;
    freq as f64 * 0.5_f64.powf(age_days / half_life)
}

/// 最近使用增益：`0.5^(age_days / half_life_days)`，越近越接近 1。
pub fn recency_boost(last_used_at: i64, now: i64, half_life_days: f64) -> f64 {
    if last_used_at <= 0 {
        return 0.0;
    }
    let half_life = if half_life_days > 0.0 {
        half_life_days
    } else {
        30.0
    };
    let age_days = (now - last_used_at).max(0) as f64 / 86_400.0;
    0.5_f64.powf(age_days / half_life)
}

/// 统一排序公式（单点实现）：
/// `final_score = normalized_base_score + α·ln(1 + decayed_user_freq) + β·context_match + γ·recency_boost`
pub fn final_score(
    base_score: f64,
    user_freq: i64,
    last_used_at: i64,
    context_match: bool,
    now: i64,
    config: &RankingConfig,
) -> f64 {
    let base = if base_score.is_finite() {
        base_score.clamp(0.0, 1.0)
    } else {
        0.0
    };
    let decayed = decayed_user_freq(user_freq, last_used_at, now, config.half_life_days);
    let context = if context_match { 1.0 } else { 0.0 };
    let recency = recency_boost(last_used_at, now, config.half_life_days);
    base + config.alpha * (1.0 + decayed).ln() + config.beta * context + config.gamma * recency
}

/// 将本地候选与节点补充候选按 `text` 去重合并，并以统一公式排序。
///
/// - 同一 `text` 合并：基础分取较大值；词频/徽标取较大值；`context_match` 任一命中即命中；
///   来源优先保留本地（本地是即时交互的主证据），注释优先取非空值。
/// - 排序稳定：`final_score` 降序 → `user_freq` 降序 → 首次出现顺序。
pub fn merge_candidates(
    local: &[CandidateInput],
    remote: &[CandidateInput],
    config: &RankingConfig,
    now: i64,
    limit: usize,
) -> Vec<Candidate> {
    struct Acc {
        order: usize,
        text: String,
        comment: String,
        source: String,
        base_score: f64,
        user_freq: i64,
        last_used_at: i64,
        badge_count: i64,
        context_match: bool,
    }

    let mut merged: Vec<Acc> = Vec::new();
    for (idx, item) in local.iter().chain(remote.iter()).enumerate() {
        let text = item.text.trim();
        if text.is_empty() {
            continue;
        }
        let source = if item.source.is_empty() {
            if idx < local.len() {
                "local_dict".to_string()
            } else {
                "node_predict".to_string()
            }
        } else {
            item.source.clone()
        };
        if let Some(acc) = merged.iter_mut().find(|acc| acc.text == text) {
            acc.base_score = acc.base_score.max(item.base_score);
            acc.user_freq = acc.user_freq.max(item.user_freq);
            acc.badge_count = acc.badge_count.max(item.badge_count);
            acc.last_used_at = acc.last_used_at.max(item.last_used_at);
            acc.context_match = acc.context_match || item.context_match;
            if acc.comment.is_empty() && !item.comment.is_empty() {
                acc.comment = item.comment.clone();
            }
            // 节点侧命中个人模型时提升来源可观测性，但不覆盖本地字典来源。
            if acc.source == "node_predict" && source != "node_predict" {
                acc.source = source;
            }
            continue;
        }
        merged.push(Acc {
            order: idx,
            text: text.to_string(),
            comment: item.comment.clone(),
            source,
            base_score: item.base_score,
            user_freq: item.user_freq.max(0),
            last_used_at: item.last_used_at,
            badge_count: item.badge_count.max(item.user_freq).max(0),
            context_match: item.context_match,
        });
    }

    let mut ranked: Vec<(f64, usize, Candidate)> = merged
        .into_iter()
        .map(|acc| {
            let score = final_score(
                acc.base_score,
                acc.user_freq,
                acc.last_used_at,
                acc.context_match,
                now,
                config,
            );
            (
                score,
                acc.order,
                Candidate {
                    text: acc.text,
                    comment: acc.comment,
                    source: acc.source,
                    base_score: if acc.base_score.is_finite() {
                        acc.base_score.clamp(0.0, 1.0)
                    } else {
                        0.0
                    },
                    user_freq: acc.user_freq,
                    last_used_at: acc.last_used_at,
                    final_score: score,
                    badge_count: acc.badge_count,
                },
            )
        })
        .collect();

    ranked.sort_by(|a, b| {
        b.0.partial_cmp(&a.0)
            .unwrap_or(std::cmp::Ordering::Equal)
            .then_with(|| b.2.user_freq.cmp(&a.2.user_freq))
            .then_with(|| a.1.cmp(&b.1))
    });

    let cap = if limit == 0 { ranked.len() } else { limit };
    ranked.into_iter().take(cap).map(|(_, _, c)| c).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn input(text: &str, base: f64, freq: i64) -> CandidateInput {
        CandidateInput {
            text: text.to_string(),
            comment: String::new(),
            source: String::new(),
            base_score: base,
            user_freq: freq,
            last_used_at: 0,
            badge_count: freq,
            context_match: false,
        }
    }

    #[test]
    fn 频次越高排序越靠前且去重合并() {
        let cfg = RankingConfig::default();
        let now = 1_000_000;
        let local = vec![input("泥壕", 0.4, 0), input("你好", 0.9, 0)];
        let mut remote = input("泥壕", 0.0, 3);
        remote.last_used_at = now - 60;
        remote.source = "user_history".into();
        let merged = merge_candidates(&local, &[remote], &cfg, now, 10);
        assert_eq!(merged.len(), 2, "同 text 必须去重");
        assert_eq!(merged[0].text, "泥壕");
        assert_eq!(merged[0].badge_count, 3);
        assert!(merged[0].final_score > merged[1].final_score);
    }

    #[test]
    fn 冷门词随时间衰减不会永久霸榜() {
        let now = 300 * 86_400;
        let old = decayed_user_freq(100, 0, now, 30.0);
        let recent = decayed_user_freq(4, now - 86_400, now, 30.0);
        assert!(old < 1.0, "300 天前的 100 次应衰减到接近 0: {old}");
        assert!(recent > old, "近期 4 次应高于 300 天前的 100 次: {recent} vs {old}");
    }

    #[test]
    fn 上下文命中获得加权且非法基础分被钳制() {
        let cfg = RankingConfig::default();
        let now = 50_000;
        let mut a = input("甲", 5.0, 0);
        a.context_match = true;
        let b = input("乙", f64::NAN, 0);
        let merged = merge_candidates(&[a, b], &[], &cfg, now, 10);
        assert_eq!(merged[0].text, "甲");
        assert!(merged[0].base_score <= 1.0);
        assert_eq!(merged[1].base_score, 0.0);
    }

    #[test]
    fn 空文本被丢弃且limit截断() {
        let cfg = RankingConfig::default();
        let local = vec![input("  ", 0.5, 1), input("一", 0.5, 0), input("二", 0.4, 0)];
        let merged = merge_candidates(&local, &[], &cfg, 10, 1);
        assert_eq!(merged.len(), 1);
    }
}
