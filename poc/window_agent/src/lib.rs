//! 阶段 A 本机单窗口捕获 PoC 的公共框架与平台后端。

pub mod agent;
pub mod annexb;
pub mod cli;
pub mod client;
pub mod h264_ipcm;
pub mod helper_stream;
pub mod input;
pub mod macos_protocol;
pub mod mock;
pub mod model;
pub mod output;
pub mod pipeline;
pub mod pixel;
pub mod platform;
pub mod protocol;
pub mod qos;
pub mod relay;
pub mod stats;
pub mod traits;

pub use model::*;
pub use traits::*;

/// PoC 版本，供 CLI 与报告使用。
pub const VERSION: &str = env!("CARGO_PKG_VERSION");
