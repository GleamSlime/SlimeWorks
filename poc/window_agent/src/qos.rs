//! 阶段 C 自适应 QoS：按发送排队时延与接收端反馈调节码率/帧率。
//!
//! 策略：拥塞时**先降码率，码率到底后再降帧率**；恢复需要连续健康样本，避免抖动。

use serde::{Deserialize, Serialize};

/// QoS 参数与边界。
#[derive(Clone, Debug)]
pub struct QosConfig {
    pub min_bitrate_kbps: u32,
    pub max_bitrate_kbps: u32,
    pub min_fps: u32,
    pub max_fps: u32,
    /// 发送耗时超过该值视为拥塞信号。
    pub congest_delay_ms: f64,
    /// 发送耗时低于该值视为健康样本。
    pub healthy_delay_ms: f64,
    /// 连续拥塞样本数达到后降档。
    pub congest_patience: usize,
    /// 连续健康样本数达到后升档。
    pub healthy_patience: usize,
    /// 接收端反馈达到目标帧率该比例视为跟得上。
    pub feedback_healthy_ratio: f32,
}

impl Default for QosConfig {
    fn default() -> Self {
        Self {
            min_bitrate_kbps: 300,
            max_bitrate_kbps: 6000,
            min_fps: 5,
            max_fps: 30,
            congest_delay_ms: 80.0,
            healthy_delay_ms: 20.0,
            congest_patience: 2,
            healthy_patience: 40,
            feedback_healthy_ratio: 0.9,
        }
    }
}

/// 下发给编码端的当前目标。
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
pub struct QosTarget {
    pub bitrate_kbps: u32,
    pub fps: u32,
}

/// 自适应控制器（纯计算，无 IO，便于单测）。
pub struct QosController {
    config: QosConfig,
    target: QosTarget,
    congest_streak: usize,
    healthy_streak: usize,
    client_healthy: bool,
}

impl QosController {
    pub fn new(config: QosConfig, initial_bitrate_kbps: u32, initial_fps: u32) -> Self {
        let bitrate = initial_bitrate_kbps.clamp(config.min_bitrate_kbps, config.max_bitrate_kbps);
        let fps = initial_fps.clamp(config.min_fps, config.max_fps);
        Self {
            config,
            target: QosTarget {
                bitrate_kbps: bitrate,
                fps,
            },
            congest_streak: 0,
            healthy_streak: 0,
            client_healthy: true,
        }
    }

    pub fn target(&self) -> QosTarget {
        self.target
    }

    /// 上报一次发送耗时（毫秒）；目标变化时返回新目标。
    pub fn observe_send_delay_ms(&mut self, delay_ms: f64) -> Option<QosTarget> {
        if !delay_ms.is_finite() {
            return None;
        }
        if delay_ms >= self.config.congest_delay_ms {
            self.healthy_streak = 0;
            self.congest_streak += 1;
            if self.congest_streak >= self.config.congest_patience {
                self.congest_streak = 0;
                if self.degrade() {
                    return Some(self.target);
                }
            }
            return None;
        }
        if delay_ms <= self.config.healthy_delay_ms {
            self.congest_streak = 0;
            if !self.client_healthy {
                // 接收端都跟不上时，发送再顺畅也不能升档。
                self.healthy_streak = 0;
                return None;
            }
            self.healthy_streak += 1;
            if self.healthy_streak >= self.config.healthy_patience {
                self.healthy_streak = 0;
                if self.upgrade() {
                    return Some(self.target);
                }
            }
        }
        None
    }

    /// 上报接收端每秒收到的帧数；只用于判断接收端是否跟得上，不直接降档
    /// （静态窗口本身有效帧率就低，不能误判为拥塞）。
    pub fn observe_feedback(&mut self, recv_fps: f32) {
        if !recv_fps.is_finite() {
            return;
        }
        self.client_healthy = recv_fps >= self.target.fps as f32 * self.config.feedback_healthy_ratio;
        if !self.client_healthy {
            self.healthy_streak = 0;
        }
    }

    /// 拥塞降档：先码率（-20%），码率到底后再降帧率（-25%）。
    fn degrade(&mut self) -> bool {
        let prev = self.target;
        if self.target.bitrate_kbps > self.config.min_bitrate_kbps {
            let reduced = ((self.target.bitrate_kbps as f64) * 0.8).round() as u32;
            self.target.bitrate_kbps = reduced.max(self.config.min_bitrate_kbps);
        } else if self.target.fps > self.config.min_fps {
            let reduced = ((self.target.fps as f64) * 0.75).floor() as u32;
            self.target.fps = reduced.max(self.config.min_fps);
        }
        self.target != prev
    }

    /// 健康升档：先码率（+10%），码率到顶后再升帧率（+5，或到上限）。
    fn upgrade(&mut self) -> bool {
        let prev = self.target;
        if self.target.bitrate_kbps < self.config.max_bitrate_kbps {
            let raised = ((self.target.bitrate_kbps as f64) * 1.10).round() as u32;
            self.target.bitrate_kbps = raised.min(self.config.max_bitrate_kbps).max(prev.bitrate_kbps + 1);
        } else if self.target.fps < self.config.max_fps {
            self.target.fps = (self.target.fps + 5).min(self.config.max_fps);
        }
        self.target != prev
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn controller() -> QosController {
        QosController::new(QosConfig::default(), 2000, 15)
    }

    #[test]
    fn congestion_reduces_bitrate_first() {
        let mut qos = controller();
        assert_eq!(qos.observe_send_delay_ms(120.0), None);
        let target = qos.observe_send_delay_ms(120.0).expect("degrade after patience");
        assert_eq!(target.bitrate_kbps, 1600);
        assert_eq!(target.fps, 15);
    }

    #[test]
    fn bitrate_floor_then_fps_drop() {
        let mut qos = QosController::new(QosConfig::default(), 400, 15);
        // 400 -> 320 -> 300(min)
        assert_eq!(qos.observe_send_delay_ms(150.0), None);
        assert_eq!(qos.observe_send_delay_ms(150.0).unwrap().bitrate_kbps, 320);
        assert_eq!(qos.observe_send_delay_ms(150.0), None);
        assert_eq!(qos.observe_send_delay_ms(150.0).unwrap().bitrate_kbps, 300);
        // 码率已到下限，再拥塞降帧率
        assert_eq!(qos.observe_send_delay_ms(150.0), None);
        let target = qos.observe_send_delay_ms(150.0).unwrap();
        assert_eq!(target.bitrate_kbps, 300);
        assert_eq!(target.fps, 11); // 15 * 0.75 = 11.25 -> floor 11
    }

    #[test]
    fn healthy_samples_raise_bitrate_with_patience() {
        let mut qos = controller();
        for _ in 0..39 {
            assert_eq!(qos.observe_send_delay_ms(5.0), None);
        }
        let target = qos.observe_send_delay_ms(5.0).unwrap();
        assert_eq!(target.bitrate_kbps, 2200);
        assert_eq!(target.fps, 15);
    }

    #[test]
    fn unhealthy_client_blocks_upgrade_and_resets_streak() {
        let mut qos = controller();
        for _ in 0..30 {
            qos.observe_send_delay_ms(5.0);
        }
        qos.observe_feedback(3.0); // 3 < 15 * 0.9，接收端跟不上
        for _ in 0..40 {
            assert_eq!(qos.observe_send_delay_ms(5.0), None, "unhealthy client must block upgrades");
        }
        // 接收端恢复健康后，需要重新攒满健康样本才升档。
        qos.observe_feedback(15.0);
        for _ in 0..39 {
            assert_eq!(qos.observe_send_delay_ms(5.0), None);
        }
        assert_eq!(qos.observe_send_delay_ms(5.0).unwrap().bitrate_kbps, 2200);
    }

    #[test]
    fn upgrade_caps_at_max_and_then_raises_fps() {
        let mut qos = QosController::new(
            QosConfig {
                healthy_patience: 2,
                ..Default::default()
            },
            5900,
            10,
        );
        // 5900 -> 6000 (clamped)
        assert_eq!(qos.observe_send_delay_ms(1.0), None);
        assert_eq!(qos.observe_send_delay_ms(1.0).unwrap().bitrate_kbps, 6000);
        // 码率到顶后升帧率
        assert_eq!(qos.observe_send_delay_ms(1.0), None);
        let target = qos.observe_send_delay_ms(1.0).unwrap();
        assert_eq!(target.bitrate_kbps, 6000);
        assert_eq!(target.fps, 15);
    }

    #[test]
    fn nan_delay_is_ignored() {
        let mut qos = controller();
        assert_eq!(qos.observe_send_delay_ms(f64::NAN), None);
        qos.observe_feedback(f32::NAN);
        assert_eq!(qos.target().bitrate_kbps, 2000);
    }
}
