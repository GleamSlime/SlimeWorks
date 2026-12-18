use anyhow::{anyhow, bail, Context, Result};
use std::path::Path;

use crate::types::NcmFileInfo;

/// 校验并收集用户显式选择的 .ncm 文件，拒绝非 NCM、目录与符号链接。
pub(super) fn collect_selected_files(files: &[String]) -> Result<Vec<NcmFileInfo>> {
    let mut targets = Vec::with_capacity(files.len());
    for raw in files {
        let trimmed = raw.trim();
        if trimmed.is_empty() {
            bail!("文件路径不能为空");
        }
        let path = Path::new(trimmed);
        let ext = path
            .extension()
            .and_then(|value| value.to_str())
            .map(|value| value.to_ascii_lowercase());
        if ext.as_deref() != Some("ncm") {
            bail!("仅支持解密 .ncm 文件: {}", trimmed);
        }
        let metadata = std::fs::symlink_metadata(path)
            .with_context(|| format!("无法读取文件: {}", trimmed))?;
        if metadata.file_type().is_symlink() {
            bail!("不支持解密符号链接文件: {}", trimmed);
        }
        if !metadata.is_file() {
            bail!("不是有效的文件: {}", trimmed);
        }
        let file_name = path
            .file_name()
            .and_then(|value| value.to_str())
            .filter(|value| !value.is_empty())
            .ok_or_else(|| anyhow!("文件名无效: {}", trimmed))?
            .to_string();
        targets.push(NcmFileInfo {
            path: path.to_string_lossy().into_owned(),
            file_name,
            file_size: metadata.len(),
        });
    }
    Ok(targets)
}
