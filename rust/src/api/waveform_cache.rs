//! 波形缓存目录/文件的符号链接安全校验（从 api/media_collection.rs 拆出）。

/// 资源旁的波形缓存文件路径：`<父目录>/.SlimeWorks/waveform/<文件名>.w<bins>.json`。
#[allow(dead_code)]
pub(crate) fn waveform_cache_path(file_path: &str, bins: u32) -> Option<std::path::PathBuf> {
    let src = std::path::Path::new(file_path);
    let parent = src.parent()?;
    let name = src.file_name()?.to_string_lossy();
    if name.is_empty() {
        return None;
    }
    Some(
        parent
            .join(".SlimeWorks")
            .join("waveform")
            .join(format!("{}.w{}.json", name, bins)),
    )
}

/// 安全解析资源旁的 `.SlimeWorks/waveform` 目录：禁止任一层级为符号链接，
/// 并确认 canonical 后仍在资源父目录之内，避免缓存写入被软链带到父目录之外。
pub(crate) fn safe_waveform_dir(file_path: &str, create: bool) -> Option<std::path::PathBuf> {
    let src = std::path::Path::new(file_path);
    let parent_real = src.parent()?.canonicalize().ok()?;
    let mut dir = parent_real.clone();
    for component in [".SlimeWorks", "waveform"] {
        dir.push(component);
        match std::fs::symlink_metadata(&dir) {
            Ok(meta) => {
                if meta.file_type().is_symlink() || !meta.is_dir() {
                    return None;
                }
            }
            Err(error) if error.kind() == std::io::ErrorKind::NotFound => {
                if !create {
                    return None;
                }
                std::fs::create_dir(&dir).ok()?;
            }
            Err(_) => return None,
        }
        let real = dir.canonicalize().ok()?;
        if !real.starts_with(&parent_real) {
            return None;
        }
        dir = real;
    }
    Some(dir)
}

pub(crate) fn safe_waveform_cache_path(
    file_path: &str,
    bins: u32,
    create_dir: bool,
) -> Option<std::path::PathBuf> {
    let src = std::path::Path::new(file_path);
    let name = src.file_name()?.to_string_lossy();
    if name.is_empty() {
        return None;
    }
    let dir = safe_waveform_dir(file_path, create_dir)?;
    Some(dir.join(format!("{}.w{}.json", name, bins)))
}

pub(crate) fn safe_waveform_no_audio_marker_path(
    file_path: &str,
    create_dir: bool,
) -> Option<std::path::PathBuf> {
    let src = std::path::Path::new(file_path);
    let name = src.file_name()?.to_string_lossy();
    if name.is_empty() {
        return None;
    }
    let dir = safe_waveform_dir(file_path, create_dir)?;
    Some(dir.join(format!("{}.noaudio", name)))
}

/// 缓存文件本身也必须是普通文件（不能是软链指向外部敏感文件）。
pub(crate) fn is_safe_cache_file(path: &std::path::Path) -> bool {
    std::fs::symlink_metadata(path)
        .map(|meta| !meta.file_type().is_symlink() && meta.is_file())
        .unwrap_or(false)
}


#[cfg(test)]
mod waveform_cache_security_tests {
    use super::super::read_video_waveform;
    use super::*;

    #[cfg(unix)]
    #[test]
    fn waveform_cache_refuses_symlinked_slimeworks_dir_and_cache_file() {
        use std::os::unix::fs::symlink;
        let base = std::env::temp_dir().join(format!(
            "sw_waveform_sec_{}_{}",
            std::process::id(),
            std::time::SystemTime::now()
                .duration_since(std::time::UNIX_EPOCH)
                .unwrap()
                .as_nanos()
        ));
        let media = base.join("media");
        let outside = base.join("outside");
        std::fs::create_dir_all(&media).unwrap();
        std::fs::create_dir_all(&outside).unwrap();
        let src = media.join("a.mp4");
        std::fs::write(&src, b"fake").unwrap();
        let src_str = src.to_string_lossy().to_string();

        // `.SlimeWorks` 被替换成指向界外的软链：缓存路径整体拒绝
        symlink(&outside, media.join(".SlimeWorks")).unwrap();
        assert!(safe_waveform_cache_path(&src_str, 1200, true).is_none());
        assert!(safe_waveform_cache_path(&src_str, 1200, false).is_none());
        assert!(read_video_waveform(src_str.clone(), 1200).is_none());

        // 清理后换成正常目录，但缓存文件本体是指向外部秘密文件的软链：读取必须拒绝
        std::fs::remove_file(media.join(".SlimeWorks")).unwrap();
        std::fs::create_dir_all(media.join(".SlimeWorks").join("waveform")).unwrap();
        let secret = outside.join("secret.json");
        std::fs::write(&secret, br#"{"identity":"x","bins":1200,"algo":1,"data":[1.0]}"#).unwrap();
        let cache = waveform_cache_path(&src_str, 1200).unwrap();
        symlink(&secret, &cache).unwrap();
        assert!(read_video_waveform(src_str, 1200).is_none());

        let _ = std::fs::remove_dir_all(&base);
    }
}
