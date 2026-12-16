//! zip 解压落盘路径安全校验：逐级拒绝 symlink，并在创建后确认仍位于输出目录内。

use anyhow::{bail, Context, Result};
use std::fs;
use std::path::{Component, Path};

/// 逐级检查 `dir` 的每一段路径：已存在的条目若为符号链接或非目录立即拒绝，
/// 不存在则逐级创建；最终 canonicalize 并确认仍在 `output_root` 之内。
pub(crate) fn ensure_no_symlink_dir(output_root: &Path, dir: &Path) -> Result<()> {
    let relative = dir.strip_prefix(output_root).map_err(|_| {
        anyhow::anyhow!("解压目标路径越界: {}", dir.display())
    })?;
    let canonical_root = output_root
        .canonicalize()
        .with_context(|| format!("无法解析输出目录: {}", output_root.display()))?;
    let mut current = output_root.to_path_buf();
    for component in relative.components() {
        match component {
            Component::Normal(name) => {
                current.push(name);
                ensure_directory_component(&current)?;
            }
            _ => bail!("非法解压目标路径: {}", dir.display()),
        }
    }
    let canonical_dir = current
        .canonicalize()
        .with_context(|| format!("无法解析目标目录: {}", dir.display()))?;
    if !canonical_dir.starts_with(&canonical_root) {
        bail!("解压目标路径越界: {}", dir.display());
    }
    Ok(())
}

fn ensure_directory_component(path: &Path) -> Result<()> {
    match fs::symlink_metadata(path) {
        Ok(meta) => {
            if meta.file_type().is_symlink() {
                bail!("目标目录包含符号链接，拒绝解压: {}", path.display());
            }
            if !meta.file_type().is_dir() {
                bail!("目标路径不是目录，拒绝解压: {}", path.display());
            }
            Ok(())
        }
        Err(e) if e.kind() == std::io::ErrorKind::NotFound => match fs::create_dir(path) {
            Ok(()) => Ok(()),
            Err(create_err) if create_err.kind() == std::io::ErrorKind::AlreadyExists => {
                // 并发创建或刚被替换成软链：重新用 symlink_metadata 校验
                let meta = fs::symlink_metadata(path)
                    .with_context(|| format!("读取目标目录元数据失败: {}", path.display()))?;
                if meta.file_type().is_symlink() {
                    bail!("目标目录包含符号链接，拒绝解压: {}", path.display());
                }
                if !meta.file_type().is_dir() {
                    bail!("目标路径不是目录，拒绝解压: {}", path.display());
                }
                Ok(())
            }
            Err(create_err) => Err(create_err)
                .with_context(|| format!("创建目标目录失败: {}", path.display())),
        },
        Err(e) => Err(e).with_context(|| format!("读取目标目录元数据失败: {}", path.display())),
    }
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::fs::File;
    use std::io::Write;
    use std::path::PathBuf;

    struct TempDir(PathBuf);

    impl TempDir {
        fn new(label: &str) -> Self {
            let dir = std::env::temp_dir().join(format!(
                "sw_zip_symlink_{}_{}",
                std::process::id(),
                label
            ));
            let _ = fs::remove_dir_all(&dir);
            fs::create_dir_all(&dir).unwrap();
            Self(dir)
        }
    }

    impl Drop for TempDir {
        fn drop(&mut self) {
            let _ = fs::remove_dir_all(&self.0);
        }
    }

    impl std::ops::Deref for TempDir {
        type Target = PathBuf;
        fn deref(&self) -> &PathBuf {
            &self.0
        }
    }

    fn write_zip(path: &Path, entry: &str) {
        let file = File::create(path).unwrap();
        let mut writer = zip::ZipWriter::new(file);
        let options: zip::write::FileOptions<'_, ()> = zip::write::FileOptions::default();
        writer.start_file(entry, options).unwrap();
        writer.write_all(b"escape-payload").unwrap();
        writer.finish().unwrap();
    }

    fn write_dir_zip(path: &Path, entry: &str) {
        let file = File::create(path).unwrap();
        let mut writer = zip::ZipWriter::new(file);
        let options: zip::write::FileOptions<'_, ()> = zip::write::FileOptions::default();
        writer.add_directory(entry, options).unwrap();
        writer.finish().unwrap();
    }

    #[test]
    fn zip_extract_rejects_symlinked_parent_directory() {
        let base = TempDir::new("parent");
        let output = base.join("out");
        let outside = base.join("outside");
        fs::create_dir_all(&output).unwrap();
        fs::create_dir_all(&outside).unwrap();
        std::os::unix::fs::symlink(&outside, output.join("link")).unwrap();

        let archive = base.join("evil.zip");
        write_zip(&archive, "link/escape.txt");
        let err = crate::extractor::extract_archive(
            archive.to_str().unwrap(),
            output.to_str().unwrap(),
            None,
            &|_| {},
        )
        .expect_err("父目录是软链时必须拒绝解压")
        .to_string();
        assert!(err.contains("符号链接"), "got: {err}");
        assert!(!outside.join("escape.txt").exists(), "不得写到输出目录之外");
    }

    #[test]
    fn zip_extract_rejects_nested_and_directory_symlinks() {
        let base = TempDir::new("nested");
        let output = base.join("out");
        let outside = base.join("outside");
        fs::create_dir_all(output.join("a")).unwrap();
        fs::create_dir_all(&outside).unwrap();
        std::os::unix::fs::symlink(&outside, output.join("a/link")).unwrap();

        let nested = base.join("nested.zip");
        write_zip(&nested, "a/link/escape.txt");
        let err = crate::extractor::extract_archive(
            nested.to_str().unwrap(),
            output.to_str().unwrap(),
            None,
            &|_| {},
        )
        .expect_err("深层软链父目录必须拒绝")
        .to_string();
        assert!(err.contains("符号链接"), "got: {err}");
        assert!(!outside.join("escape.txt").exists());

        // 目录条目本身指向输出目录外的软链同样必须拒绝
        fs::remove_dir_all(output.join("a")).unwrap();
        std::os::unix::fs::symlink(&outside, output.join("dirlink")).unwrap();
        let dir_archive = base.join("dir.zip");
        write_dir_zip(&dir_archive, "dirlink");
        let err = crate::extractor::extract_archive(
            dir_archive.to_str().unwrap(),
            output.to_str().unwrap(),
            None,
            &|_| {},
        )
        .expect_err("目录条目命中软链必须拒绝")
        .to_string();
        assert!(err.contains("符号链接"), "got: {err}");
    }
}
