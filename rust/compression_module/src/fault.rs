//! 仅在调试/测试构建启用的故障注入入口。
//!
//! 发布构建中所有钩子都是空操作；测试通过环境变量 `SLIME_COMPRESSION_FAULT`
//! 精确触发中断或错误路径，用于验证崩溃恢复与故障矩阵。

/// 可注入的故障点。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum FaultPoint {
    /// 编码进行中强制终止进程。
    Encoding,
    /// 进入校验阶段后、校验开始前强制终止。
    Verifying,
    /// 成品已重命名就位、尚未落库前强制终止。
    FinalizedOutput,
    /// 源文件删除完成后、改名恢复前强制终止。
    AfterSourceDelete,
    /// 已进入 `restoring_name`、改名动作前强制终止。
    BeforeRestoreName,
    /// 模拟磁盘空间不足。
    DiskSpace,
    /// 模拟输出目录只读导致临时文件不可写。
    ReadOnly,
    /// 模拟回收站不可用。
    TrashFail,
}

impl FaultPoint {
    fn key(self) -> &'static str {
        match self {
            Self::Encoding => "encoding",
            Self::Verifying => "verifying",
            Self::FinalizedOutput => "finalized_output",
            Self::AfterSourceDelete => "after_source_delete",
            Self::BeforeRestoreName => "before_restore_name",
            Self::DiskSpace => "disk_space",
            Self::ReadOnly => "read_only",
            Self::TrashFail => "trash_fail",
        }
    }
}

fn requested(point: FaultPoint) -> bool {
    #[cfg(debug_assertions)]
    {
        std::env::var("SLIME_COMPRESSION_FAULT")
            .map(|value| value.eq_ignore_ascii_case(point.key()))
            .unwrap_or(false)
    }
    #[cfg(not(debug_assertions))]
    {
        let _ = point;
        false
    }
}

/// 命中强制终止点：调试构建直接 abort，发布构建为空操作。
pub fn hit(point: FaultPoint) {
    if requested(point) {
        #[cfg(debug_assertions)]
        {
            eprintln!("[compression-test] fault injected: {}", point.key());
            std::process::abort();
        }
    }
}

/// 错误注入点：返回是否要求当前步骤按故障失败。
pub fn error_requested(point: FaultPoint) -> bool {
    requested(point)
}
