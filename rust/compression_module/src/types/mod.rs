//! 自适应压缩的类型契约。
//!
//! 这里只放「FFI / Node / 数据库 / 调度」共享的枚举与数据结构：
//! - 枚举统一带 `as_str` / `parse`，落库与跨语言都用同一份字符串，禁止各处再写一次映射表；
//! - 状态机允许的转移集中定义在 `JobState::can_transition_to`，调度与恢复都走这一处校验；
//! - 输出到 Flutter 的 DTO 统一 camelCase，输入解析对 snake_case / camelCase 都容错。

use serde::{Deserialize, Serialize};
use std::fmt;

/// 压缩规则版本：任何会影响实际 FFmpeg 参数的变化都必须提升它，
/// 否则 Q7 的「规则变化后允许再次压缩」会失效。
pub const COMPRESSION_RULES_VERSION: i64 = 2;

/// 并发上限：PRD 规定全局并发 1–4。
pub const MAX_CONCURRENCY: i64 = 4;
pub const DEFAULT_CONCURRENCY: i64 = 1;

/// 「高于 5% 可直接删」的阈值：严格大于才删除。
pub const DIRECT_DELETE_SAVINGS_THRESHOLD: f64 = 0.05;

/// 同一文件连续启动失败多少次后停止自动重试。
pub const MAX_JOB_ATTEMPTS: i64 = 3;

/// 终态文件记录保留天数与总量上限。
pub const HISTORY_RETENTION_DAYS: i64 = 30;
pub const HISTORY_MAX_ROWS: i64 = 50_000;

// ── 枚举 ────────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Preset {
    /// 质量优先
    Quality,
    /// 速度优先
    Speed,
    /// 文件小
    Small,
    /// 保音质
    AudioFirst,
}

impl Preset {
    pub fn as_str(self) -> &'static str {
        match self {
            Preset::Quality => "quality",
            Preset::Speed => "speed",
            Preset::Small => "small",
            Preset::AudioFirst => "audio_first",
        }
    }

    /// 容错解析：接受英文枚举、旧的别名与界面上的中文名。
    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "quality" | "quality_first" | "best" | "质量优先" | "质量" => Some(Preset::Quality),
            "speed" | "fast" | "速度优先" | "速度" => Some(Preset::Speed),
            "small" | "size" | "文件小" | "小体积" => Some(Preset::Small),
            "audio_first" | "audio" | "lossless_audio" | "保音质" => Some(Preset::AudioFirst),
            _ => None,
        }
    }

    pub fn label(self) -> &'static str {
        match self {
            Preset::Quality => "质量优先",
            Preset::Speed => "速度优先",
            Preset::Small => "文件小",
            Preset::AudioFirst => "保音质",
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SourcePolicy {
    /// 不删除（默认）
    Keep,
    /// 直接永久删除
    DeletePermanent,
    /// 任务完成后全量二次确认
    ConfirmAfterBatch,
    /// 高于 5% 可直接删
    DeleteIfOver5Percent,
    /// 直接移入回收站
    Trash,
}

impl SourcePolicy {
    pub fn as_str(self) -> &'static str {
        match self {
            SourcePolicy::Keep => "keep",
            SourcePolicy::DeletePermanent => "delete_permanent",
            SourcePolicy::ConfirmAfterBatch => "confirm_after_batch",
            SourcePolicy::DeleteIfOver5Percent => "delete_if_over_5",
            SourcePolicy::Trash => "trash",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        match raw.trim().to_ascii_lowercase().as_str() {
            "keep" | "none" | "不删除" | "保留" => Some(SourcePolicy::Keep),
            "delete_permanent" | "delete" | "permanent_delete" | "直接永久删除" | "永久删除" => {
                Some(SourcePolicy::DeletePermanent)
            }
            "confirm_after_batch" | "confirm" | "ask_after_batch" | "任务完成后全量二次确认"
            | "全量二次确认" => Some(SourcePolicy::ConfirmAfterBatch),
            "delete_if_over_5" | "delete_if_over_5_percent" | "over_5" | "高于5%可直接删"
            | "高于 5% 可直接删" => Some(SourcePolicy::DeleteIfOver5Percent),
            "trash" | "recycle" | "recycle_bin" | "直接移入回收站" | "回收站" => {
                Some(SourcePolicy::Trash)
            }
            _ => None,
        }
    }

    /// 该策略在成品验证通过后是否需要处理源文件。
    pub fn removes_source(self) -> bool {
        !matches!(self, SourcePolicy::Keep)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum MediaKind {
    Video,
    Audio,
    /// 扩展名像媒体，但 ffprobe 判定不是可处理媒体（如 .ts 代码文件、封面误判）
    Ignored,
}

impl MediaKind {
    pub fn as_str(self) -> &'static str {
        match self {
            MediaKind::Video => "video",
            MediaKind::Audio => "audio",
            MediaKind::Ignored => "ignored",
        }
    }
}

/// 文件任务状态机。
///
/// 正常链路：
/// `queued → running → verifying → finalizing → [deleting_source → restoring_name] → completed`
/// 不删除源时跳过方括号；全量二次确认在 `finalizing` 后进入 `pending_delete_confirmation`。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum JobState {
    Queued,
    Running,
    Verifying,
    Finalizing,
    DeletingSource,
    RestoringName,
    Completed,
    PendingDeleteConfirmation,
    Skipped,
    Failed,
    Cancelled,
    NeedsAttention,
    /// 应用/节点正常退出时持久化的「被打断」，重启后按恢复规则重新排队。
    Interrupted,
}

impl JobState {
    pub fn as_str(self) -> &'static str {
        match self {
            JobState::Queued => "queued",
            JobState::Running => "running",
            JobState::Verifying => "verifying",
            JobState::Finalizing => "finalizing",
            JobState::DeletingSource => "deleting_source",
            JobState::RestoringName => "restoring_name",
            JobState::Completed => "completed",
            JobState::PendingDeleteConfirmation => "pending_delete_confirmation",
            JobState::Skipped => "skipped",
            JobState::Failed => "failed",
            JobState::Cancelled => "cancelled",
            JobState::NeedsAttention => "needs_attention",
            JobState::Interrupted => "interrupted",
        }
    }

    pub fn parse(raw: &str) -> Option<Self> {
        Some(match raw {
            "queued" => JobState::Queued,
            "running" => JobState::Running,
            "verifying" => JobState::Verifying,
            "finalizing" => JobState::Finalizing,
            "deleting_source" => JobState::DeletingSource,
            "restoring_name" => JobState::RestoringName,
            "completed" => JobState::Completed,
            "pending_delete_confirmation" => JobState::PendingDeleteConfirmation,
            "skipped" => JobState::Skipped,
            "failed" => JobState::Failed,
            "cancelled" => JobState::Cancelled,
            "needs_attention" => JobState::NeedsAttention,
            "interrupted" => JobState::Interrupted,
            _ => return None,
        })
    }

    pub fn is_terminal(self) -> bool {
        matches!(
            self,
            JobState::Completed
                | JobState::Skipped
                | JobState::Failed
                | JobState::Cancelled
                | JobState::NeedsAttention
        )
    }

    /// 是否算作「有效总数」：取消的任务不计入分母，
    /// 避免取消后出现 `N/N` 卡死或进度回退。
    pub fn counts_as_effective(self) -> bool {
        !matches!(self, JobState::Cancelled)
    }

    pub fn is_finished_for_progress(self) -> bool {
        matches!(
            self,
            JobState::Completed
                | JobState::Skipped
                | JobState::Failed
                | JobState::NeedsAttention
        )
    }

    /// 状态转移白名单。取消后的迟到进程事件不能把任务改回 completed，
    /// 因此所有写状态的路径都必须先过这里。
    pub fn can_transition_to(self, next: JobState) -> bool {
        if self == next {
            return true;
        }
        match self {
            JobState::Queued => matches!(
                next,
                JobState::Running
                    | JobState::Cancelled
                    | JobState::Skipped
                    | JobState::Failed
                    | JobState::NeedsAttention
            ),
            JobState::Running => matches!(
                next,
                JobState::Verifying
                    // 探测和参数决策可能在编码前直接判定无需处理（如已高效编码、
                    // 无损保音质或规则不匹配）；此时尚未进入 verifying。
                    | JobState::Skipped
                    | JobState::Cancelled
                    | JobState::Failed
                    | JobState::NeedsAttention
                    | JobState::Interrupted
            ),
            JobState::Verifying => matches!(
                next,
                JobState::Finalizing
                    // 校验阶段发现「成品没有变小」时直接跳过，保留源文件
                    | JobState::Skipped
                    | JobState::Failed
                    | JobState::Cancelled
                    | JobState::NeedsAttention
                    | JobState::Interrupted
            ),
            JobState::Finalizing => matches!(
                next,
                JobState::DeletingSource
                    | JobState::RestoringName
                    | JobState::Completed
                    | JobState::PendingDeleteConfirmation
                    | JobState::NeedsAttention
                    | JobState::Failed
            ),
            JobState::DeletingSource => matches!(
                next,
                JobState::RestoringName
                    | JobState::Completed
                    | JobState::NeedsAttention
                    | JobState::Failed
            ),
            JobState::RestoringName => {
                matches!(next, JobState::Completed | JobState::NeedsAttention)
            }
            JobState::PendingDeleteConfirmation => matches!(
                next,
                JobState::DeletingSource | JobState::NeedsAttention | JobState::Completed
            ),
            JobState::Interrupted => matches!(
                next,
                JobState::Queued | JobState::Failed | JobState::NeedsAttention
            ),
            // 终态只能由「清除历史」删除记录，不在这里做状态回退。
            JobState::Completed
            | JobState::Skipped
            | JobState::Failed
            | JobState::Cancelled
            | JobState::NeedsAttention => false,
        }
    }
}

impl fmt::Display for JobState {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        f.write_str(self.as_str())
    }
}

/// 任务阶段：比状态更细，用于恢复时判断「成品是否已就位」。
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Stage {
    Discovered,
    Probing,
    Fingerprinting,
    Encoding,
    Verifying,
    Finalizing,
    DeletingSource,
    RestoringName,
    Done,
}

impl Stage {
    pub fn as_str(self) -> &'static str {
        match self {
            Stage::Discovered => "discovered",
            Stage::Probing => "probing",
            Stage::Fingerprinting => "fingerprinting",
            Stage::Encoding => "encoding",
            Stage::Verifying => "verifying",
            Stage::Finalizing => "finalizing",
            Stage::DeletingSource => "deleting_source",
            Stage::RestoringName => "restoring_name",
            Stage::Done => "done",
        }
    }

    pub fn parse(raw: &str) -> Self {
        match raw {
            "discovered" => Stage::Discovered,
            "probing" => Stage::Probing,
            "fingerprinting" => Stage::Fingerprinting,
            "verifying" => Stage::Verifying,
            "finalizing" => Stage::Finalizing,
            "deleting_source" => Stage::DeletingSource,
            "restoring_name" => Stage::RestoringName,
            "done" => Stage::Done,
            _ => Stage::Encoding,
        }
    }
}

// ── 目录配置 ────────────────────────────────────────────────────────────────

/// 目录级偏好（来自目录弹窗，也可能来自 `compression_update_directory`）。
#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectoryConfig {
    pub path: String,
    pub preset: Preset,
    pub include_audio: bool,
    pub include_video: bool,
    /// 是否启用「调整尺寸/视频码率」
    pub resize_enabled: bool,
    /// 长边上限，0 表示原始
    pub max_long_edge: u32,
    /// 视频目标码率（bps），0 表示跟随预设
    pub video_bitrate_bps: i64,
    pub source_policy: SourcePolicy,
}

impl DirectoryConfig {
    /// 目录级配置校验：至少一种媒体类型；未勾选「调整」时忽略尺寸/码率；
    /// 码率与尺寸只允许白名单档位（UI 传错时由 Rust 兜底）。
    pub fn validate(&self) -> Result<(), String> {
        if !self.include_audio && !self.include_video {
            return Err("目录至少需要选择音频或视频一种媒体类型".to_string());
        }
        if self.resize_enabled {
            if self.max_long_edge != 0 && !SUPPORTED_LONG_EDGES.contains(&self.max_long_edge) {
                return Err(format!("不支持的尺寸档位: {}", self.max_long_edge));
            }
            if self.video_bitrate_bps != 0
                && !SUPPORTED_VIDEO_BITRATES.contains(&self.video_bitrate_bps)
            {
                return Err(format!("不支持视频码率档位: {}", self.video_bitrate_bps));
            }
        }
        Ok(())
    }

    /// 实际生效的尺寸上限（未勾选调整视为原始）。
    pub fn effective_max_long_edge(&self) -> u32 {
        if self.resize_enabled {
            self.max_long_edge
        } else {
            0
        }
    }

    /// 实际生效的视频码率（未勾选调整视为跟随预设）。
    pub fn effective_video_bitrate(&self) -> i64 {
        if self.resize_enabled {
            self.video_bitrate_bps
        } else {
            0
        }
    }
}

/// 尺寸档位：长边约束，0 为「原始」。
pub const SUPPORTED_LONG_EDGES: [u32; 7] = [0, 3840, 2560, 1920, 1280, 854, 640];

/// 视频码率档位（bps），0 为「跟随预设」。
pub const SUPPORTED_VIDEO_BITRATES: [i64; 9] = [
    0,
    12_000_000,
    8_000_000,
    5_000_000,
    3_000_000,
    2_000_000,
    1_000_000,
    800_000,
    500_000,
];

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectoryRow {
    pub id: String,
    pub root_path: String,
    pub preset: Preset,
    pub include_audio: bool,
    pub include_video: bool,
    pub resize_enabled: bool,
    pub max_long_edge: u32,
    pub video_bitrate_bps: i64,
    pub source_policy: SourcePolicy,
    pub batch_id: String,
    pub scan_state: String,
    pub scan_error: String,
    pub created_at: i64,
    pub sort_order: i64,
    pub total_files: i64,
    pub total_bytes: i64,
    pub ignored_files: i64,
    pub removed: bool,
    /// 全量二次确认批次状态：none / pending / done
    pub delete_confirm_state: String,
}

impl DirectoryRow {
    pub fn config(&self) -> DirectoryConfig {
        DirectoryConfig {
            path: self.root_path.clone(),
            preset: self.preset,
            include_audio: self.include_audio,
            include_video: self.include_video,
            resize_enabled: self.resize_enabled,
            max_long_edge: self.max_long_edge,
            video_bitrate_bps: self.video_bitrate_bps,
            source_policy: self.source_policy,
        }
    }
}

// ── 媒体探测 ────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaStream {
    pub index: i64,
    pub codec_type: String,
    pub codec_name: String,
    pub profile: String,
    pub pix_fmt: String,
    pub width: i64,
    pub height: i64,
    pub bit_rate: i64,
    pub channels: i64,
    pub channel_layout: String,
    pub sample_rate: i64,
    pub avg_frame_rate: String,
    pub duration_ms: i64,
    pub color_primaries: String,
    pub color_transfer: String,
    pub color_space: String,
    /// 封面图（attached_pic）不能当视频轨处理
    pub attached_pic: bool,
    pub rotation: i64,
}

impl MediaStream {
    pub fn is_video(&self) -> bool {
        self.codec_type == "video" && !self.attached_pic
    }

    pub fn is_audio(&self) -> bool {
        self.codec_type == "audio"
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct MediaProbe {
    pub format_name: String,
    pub format_long_name: String,
    pub duration_ms: i64,
    pub size_bytes: i64,
    pub bit_rate: i64,
    pub video_streams: Vec<MediaStream>,
    pub audio_streams: Vec<MediaStream>,
    pub subtitle_streams: Vec<MediaStream>,
    pub attachment_streams: Vec<MediaStream>,
    pub data_streams: Vec<MediaStream>,
    pub chapter_count: i64,
    /// 专辑封面等 attached_pic 视频流，不参与主视频转码与多视频流判断。
    pub cover_streams: Vec<MediaStream>,
    /// 主视频轨（第一条非封面视频流）
    pub primary_video: Option<MediaStream>,
    /// 是否 HDR（基于色彩原色/传递函数/10bit 判断）
    pub hdr: bool,
}

impl MediaProbe {
    pub fn primary_audio(&self) -> Option<&MediaStream> {
        self.audio_streams.first()
    }

    pub fn kind(&self) -> MediaKind {
        if !self.video_streams.is_empty() {
            return MediaKind::Video;
        }
        if !self.audio_streams.is_empty() {
            return MediaKind::Audio;
        }
        MediaKind::Ignored
    }

    pub fn video_bitrate(&self) -> i64 {
        self.primary_video.as_ref().map(|s| s.bit_rate).unwrap_or(0)
    }

    pub fn audio_bitrates(&self) -> Vec<i64> {
        self.audio_streams.iter().map(|s| s.bit_rate).collect()
    }
}

// ── 压缩计划 ────────────────────────────────────────────────────────────────

/// 参数决策结果：`args` 只包含白名单参数，直接以数组启动进程，禁止 shell 拼接。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompressionPlan {
    pub preset: String,
    pub video_codec: String,
    pub audio_codec: String,
    pub container: String,
    pub output_extension: String,
    pub scale_filter: String,
    pub rule_fingerprint: String,
    pub args: Vec<String>,
    /// 非空表示这一条应当跳过（保留源文件），内容是给用户看的中文原因
    pub skip_reason: String,
    /// 参数快照（JSON），落库后用于「入队时参数」展示与恢复
    pub params_json: String,
}

// ── 文件任务 ────────────────────────────────────────────────────────────────

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobRow {
    pub id: String,
    pub directory_id: String,
    pub rel_path: String,
    pub source_path: String,
    pub source_size: i64,
    pub source_mtime: i64,
    pub source_fingerprint: String,
    pub probe_fingerprint: String,
    pub rule_fingerprint: String,
    pub state: JobState,
    pub stage: String,
    pub preset: String,
    pub params_snapshot: String,
    pub attempt_count: i64,
    pub recover_count: i64,
    /// 累计实际编码毫秒（只算调度器真正运行该任务的墙钟区间）
    pub active_ms: i64,
    /// 本次运行区间起点（Unix 毫秒），0 表示未在运行
    pub run_started_at: i64,
    pub temp_path: String,
    pub output_path: String,
    pub final_path: String,
    pub output_fingerprint: String,
    pub output_size: i64,
    pub media_duration_ms: i64,
    pub src_video_bitrate: i64,
    pub src_audio_bitrates: String,
    pub out_video_bitrate: i64,
    pub out_audio_bitrates: String,
    pub verified: bool,
    pub source_removed: bool,
    pub delete_state: String,
    pub delete_request_id: String,
    pub pending_op: String,
    pub error_code: String,
    pub error_message: String,
    pub reused: bool,
    pub finished_at: i64,
    pub created_at: i64,
    pub updated_at: i64,
    /// 最近一次落库的进度（按 2 秒 / 2% 节流），进程重启后仍能显示上次进度
    pub progress_percent: f64,
}

impl JobRow {
    pub fn saved_bytes(&self) -> i64 {
        if self.output_size > 0 && self.source_size > 0 {
            self.source_size - self.output_size
        } else {
            0
        }
    }

    pub fn savings_ratio(&self) -> f64 {
        if self.source_size <= 0 || self.output_size <= 0 {
            return 0.0;
        }
        (self.source_size - self.output_size) as f64 / self.source_size as f64
    }

    /// 当前可编辑的「未开始」任务
    pub fn is_editable(&self) -> bool {
        matches!(
            self.state,
            JobState::Queued | JobState::Skipped | JobState::Failed | JobState::Cancelled
        )
    }
}

/// 运行中任务的实时进度（内存态，避免高频写库）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct JobProgress {
    pub job_id: String,
    pub percent: f64,
    pub media_time_ms: i64,
    pub duration_ms: i64,
    pub speed: f64,
    pub fps: f64,
    pub bitrate_kbps: f64,
    pub eta_seconds: Option<i64>,
    pub updated_at: i64,
}

#[derive(Debug, Clone, Default)]
pub struct JobFilter {
    pub directory_id: String,
    pub states: Vec<JobState>,
    pub offset: i64,
    pub limit: i64,
}

/// 目录汇总（status 里每个目录一块）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct DirectorySummary {
    pub id: String,
    pub root_path: String,
    pub preset: String,
    pub include_audio: bool,
    pub include_video: bool,
    pub resize_enabled: bool,
    pub max_long_edge: u32,
    pub video_bitrate_bps: i64,
    pub source_policy: String,
    pub scan_state: String,
    pub scan_error: String,
    pub total: i64,
    pub queued: i64,
    pub running: i64,
    pub completed: i64,
    pub skipped: i64,
    pub failed: i64,
    pub cancelled: i64,
    pub needs_attention: i64,
    pub pending_delete: i64,
    pub total_bytes: i64,
    pub saved_bytes: i64,
    pub active_ms: i64,
    pub delete_confirm_state: String,
    pub created_at: i64,
}

/// 全局状态（`compression_get_status` 的 data 部分）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct CompressionStatus {
    pub concurrency: i64,
    pub rules_version: i64,
    pub schema_version: i64,
    pub data_version: i64,
    pub server_time: i64,
    pub dirs: Vec<DirectorySummary>,
    pub totals: DirectorySummary,
    pub running_jobs: Vec<RunningJobView>,
    pub eta_seconds: Option<i64>,
    pub progress_percent: f64,
}

/// 运行中任务视图（悬浮面板 / iOS 只读态）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct RunningJobView {
    pub job_id: String,
    pub directory_id: String,
    pub directory_name: String,
    pub file_name: String,
    pub percent: f64,
    pub elapsed_ms: i64,
    pub eta_seconds: Option<i64>,
    pub speed: f64,
    pub source_size: i64,
}

/// FFmpeg 能力探测结果（`compression_get_capabilities`）。
#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct Capabilities {
    pub available: bool,
    pub ffmpeg_available: bool,
    pub ffprobe_available: bool,
    pub ffmpeg_path: String,
    pub ffprobe_path: String,
    pub ffmpeg_version: String,
    pub ffprobe_version: String,
    pub encoders: Vec<String>,
    pub missing_encoders: Vec<String>,
    pub trash_supported: bool,
    pub trash_reason: String,
    pub concurrency_min: i64,
    pub concurrency_max: i64,
    pub rules_version: i64,
    pub schema_version: i64,
    pub source_policies: Vec<String>,
    pub presets: Vec<String>,
    pub problem: String,
}

/// 节省率是否严格大于 5%（「高于 5% 可直接删」策略）。
pub fn strictly_over_direct_delete_threshold(source_size: i64, output_size: i64) -> bool {
    if source_size <= 0 || output_size <= 0 || output_size >= source_size {
        return false;
    }
    let saved = (source_size - output_size) as f64;
    saved / source_size as f64 > DIRECT_DELETE_SAVINGS_THRESHOLD
}

#[cfg(test)]
mod tests;
