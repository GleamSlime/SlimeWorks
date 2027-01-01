//! 输入事件模型：控制端以归一化坐标描述窗口内操作，被控端换算为屏幕坐标并注入。

use anyhow::{bail, Result};
use serde::{Deserialize, Serialize};

/// 鼠标按键类型。
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum MouseButton {
    Left,
    Right,
    Middle,
}

/// 修饰键集合（与平台无关的抽象，由各平台注入层映射到本地标志位）。
#[derive(Clone, Copy, Debug, Serialize, Deserialize, PartialEq, Eq, Hash)]
#[serde(rename_all = "snake_case")]
pub enum Modifier {
    Shift,
    Ctrl,
    Alt,
    Meta,
}

/// 一次输入事件；`u`/`v` 为相对目标窗口内容区的归一化坐标（0.0–1.0）。
#[derive(Clone, Debug, Serialize, Deserialize, PartialEq)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum InputEvent {
    MouseMove {
        u: f64,
        v: f64,
    },
    MouseButton {
        button: MouseButton,
        down: bool,
        u: f64,
        v: f64,
    },
    Scroll {
        dx: f64,
        dy: f64,
        u: f64,
        v: f64,
    },
    Key {
        keycode: u32,
        down: bool,
        #[serde(default)]
        modifiers: Vec<Modifier>,
    },
    Text {
        text: String,
    },
}

impl InputEvent {
    /// 校验并钳制数值：坐标必须在 0..=1，拒绝 NaN，限制文本长度。
    pub fn sanitized(mut self) -> Result<Self> {
        fn check_unit(name: &str, value: f64) -> Result<f64> {
            if !value.is_finite() {
                bail!("{name} must be a finite number");
            }
            Ok(value.clamp(0.0, 1.0))
        }
        match &mut self {
            InputEvent::MouseMove { u, v } => {
                *u = check_unit("u", *u)?;
                *v = check_unit("v", *v)?;
            }
            InputEvent::MouseButton { u, v, .. } => {
                *u = check_unit("u", *u)?;
                *v = check_unit("v", *v)?;
            }
            InputEvent::Scroll { dx, dy, u, v } => {
                *u = check_unit("u", *u)?;
                *v = check_unit("v", *v)?;
                if !dx.is_finite() || !dy.is_finite() {
                    bail!("scroll delta must be finite");
                }
                *dx = dx.clamp(-2000.0, 2000.0);
                *dy = dy.clamp(-2000.0, 2000.0);
            }
            InputEvent::Key { modifiers, .. } => {
                // 去重，避免重复修饰键标志。
                let mut seen = Vec::new();
                for m in modifiers.iter() {
                    if !seen.contains(m) {
                        seen.push(*m);
                    }
                }
                *modifiers = seen;
            }
            InputEvent::Text { text } => {
                let count = text.chars().count();
                if count > 1024 {
                    bail!("text input too long ({count} chars, max 1024)");
                }
            }
        }
        Ok(self)
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn coordinates_are_clamped_and_nan_rejected() {
        let ev = InputEvent::MouseMove { u: 1.5, v: -0.2 }.sanitized().unwrap();
        assert_eq!(ev, InputEvent::MouseMove { u: 1.0, v: 0.0 });
        assert!(InputEvent::MouseMove { u: f64::NAN, v: 0.5 }.sanitized().is_err());
    }

    #[test]
    fn json_roundtrip() {
        let ev = InputEvent::MouseButton {
            button: MouseButton::Right,
            down: true,
            u: 0.25,
            v: 0.75,
        };
        let text = serde_json::to_string(&ev).unwrap();
        assert!(text.contains("\"type\":\"mouse_button\""));
        let back: InputEvent = serde_json::from_str(&text).unwrap();
        assert_eq!(back, ev);
    }

    #[test]
    fn text_limit_is_enforced() {
        let long = "a".repeat(2000);
        assert!(InputEvent::Text { text: long }.sanitized().is_err());
        assert!(InputEvent::Text { text: "你好".into() }.sanitized().is_ok());
    }
}
