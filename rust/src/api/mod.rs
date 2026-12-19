pub mod aliyun_ddns; // 阿里云DDNS模块
pub mod asr; // 语音识别字幕模块（SenseVoice sidecar）
pub mod capture;
pub mod compression; // 自适应压缩模块（扫描/调度/FFmpeg/源文件策略）
pub mod extract;
pub mod ffmpeg;
pub mod game_library;
pub mod http_bridge;
pub mod lan_transfer;
pub mod ledger; // 流水账模块（手工记账 + 邮件账单自动入账）
pub mod markdown; // Markdown 文档库
pub mod location; // iOS 虚拟定位（移动端仅返回“请使用远程节点”，不编译设备实现）
pub mod logger;
// pub mod module_api;         // 已删除 - 依赖旧module_manager结构
pub mod manga; // Manga 漫画平台模块
pub mod media_collection; // 媒体集合模块
pub mod mijia; // 米家设备模块（小米云插座电量采集，桌面+移动本机可跑）
pub mod module_downloader;
pub mod module_loader; // 旧 API（CaptureProxy相关）
pub mod module_manager; // 新的统一模块管理系统（使用独立 crate）
pub mod music_player; // 音乐播放器模块
pub mod ncm_decrypt; // NCM 解密模块
pub mod novel_reader; // 书籍阅读器模块
pub mod novel_search; // 书库搜索侧车索引 FFI
pub mod power_stats; // 电力定时统计模块
pub mod sentry_log; // Sentry日志收集模块
pub mod simple;
pub mod system_metrics;
pub mod websocket; // WebSocket 模块
pub mod whisper; // Whisper 语音识别模块
pub mod widget; // 系统小组件统一只读快照
pub mod novel_cache; // 书库缓存书籍离线详情 FFI

// 数据库模块
pub use db_module::*;
