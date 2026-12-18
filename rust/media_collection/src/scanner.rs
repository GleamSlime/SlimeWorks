use anyhow::Result;
use chrono::{DateTime, Utc};
use slime_logger::sw_info;
use std::fs;
use std::path::{Component, Path, PathBuf};
use walkdir::{DirEntry, WalkDir};

use crate::types::{MediaItem, MediaKind};

fn is_hidden_entry(entry: &DirEntry) -> bool {
    is_hidden_path(entry.path())
}

fn is_hidden_path(path: &Path) -> bool {
    path.components().any(|component| {
        if let Component::Normal(name) = component {
            if let Some(name) = name.to_str() {
                return name.starts_with('.') || name.starts_with("._");
            }
        }
        false
    })
}

fn file_name_without_extension(path: &Path) -> String {
    path.file_stem()
        .and_then(|value| value.to_str())
        .map(|value| value.trim().to_string())
        .filter(|value| !value.is_empty())
        .unwrap_or_else(|| {
            path.file_name()
                .and_then(|value| value.to_str())
                .unwrap_or("未命名媒体")
                .to_string()
        })
}

const MIN_IMAGE_FILE_SIZE: u64 = 10 * 1024;
const MIN_IMAGE_DIMENSION: u32 = 100;

fn build_media_item(collection_id: &str, order: i32, path: &Path) -> Result<MediaItem> {
    let metadata = fs::metadata(path)
        .map_err(|error| anyhow::anyhow!("Cannot read metadata for {:?}: {}", path, error))?;
    let ext = path
        .extension()
        .and_then(|value| value.to_str())
        .ok_or_else(|| anyhow::anyhow!("No extension: {:?}", path))?;
    let kind = MediaKind::from_extension(ext)
        .ok_or_else(|| anyhow::anyhow!("Unsupported extension '{}': {:?}", ext, path))?;
    let modified_at = metadata
        .modified()
        .map(DateTime::<Utc>::from)
        .unwrap_or_else(|_| Utc::now());

    if matches!(kind, MediaKind::Image) && metadata.len() < MIN_IMAGE_FILE_SIZE {
        return Err(anyhow::anyhow!(
            "Image too small ({}B < {}B): {:?}",
            metadata.len(),
            MIN_IMAGE_FILE_SIZE,
            path
        ));
    }

    let decodable = matches!(
        ext.to_ascii_lowercase().as_str(),
        "jpg" | "jpeg" | "jfif" | "png" | "gif" | "webp" | "bmp"
    );
    let (width, height) = if matches!(kind, MediaKind::Image) && decodable {
        image::image_dimensions(path)
            .ok()
            .map(|(w, h)| (Some(w), Some(h)))
    } else {
        None
    }
    .unwrap_or((None, None));

    if matches!(kind, MediaKind::Image) {
        if let (Some(w), Some(h)) = (width, height) {
            if w < MIN_IMAGE_DIMENSION || h < MIN_IMAGE_DIMENSION {
                return Err(anyhow::anyhow!(
                    "Image resolution too low ({}x{} < {}x{}): {:?}",
                    w,
                    h,
                    MIN_IMAGE_DIMENSION,
                    MIN_IMAGE_DIMENSION,
                    path
                ));
            }
        }
    }

    let duration_ms = if matches!(kind, MediaKind::Audio | MediaKind::Video) {
        read_duration_ms(path)
    } else {
        None
    };

    Ok(MediaItem {
        id: format!("media_{}", uuid::Uuid::new_v4()),
        collection_id: collection_id.to_string(),
        title: file_name_without_extension(path),
        file_path: path.to_string_lossy().to_string(),
        kind,
        file_size: metadata.len(),
        modified_at,
        width,
        height,
        duration_ms,
        order,
    })
}

/// Use ffprobe to get the media duration in milliseconds.
fn read_duration_ms(path: &Path) -> Option<u64> {
    sw_info!("[ffprobe-start] scan-duration | src={}", path.display());
    let out = crate::api::run_tracked_command_output(
        std::process::Command::new(crate::api::ffprobe_cmd())
            .args([
                "-v",
                "error",
                "-show_entries",
                "format=duration",
                "-of",
                "default=noprint_wrappers=1:nokey=1",
                &path.to_string_lossy(),
            ])
            .stdout(std::process::Stdio::piped())
            .stderr(std::process::Stdio::null()),
    )
    .ok()?;
    let s = String::from_utf8_lossy(&out.stdout);
    let secs: f64 = s.trim().parse().ok()?;
    Some((secs * 1000.0) as u64)
}

pub struct MediaFolderScanner;

impl MediaFolderScanner {
    pub fn scan_media_directories<P: AsRef<Path>>(root: P) -> Result<Vec<PathBuf>> {
        let root = root.as_ref();
        println!("[media_scan] scan_media_directories: root={:?}", root);
        if !root.exists() {
            return Err(anyhow::anyhow!("Directory does not exist: {:?}", root));
        }
        if !root.is_dir() {
            return Err(anyhow::anyhow!("Path is not a directory: {:?}", root));
        }

        let mut directories = Vec::new();
        // 不跟随符号链接：库内软链可以指向任意外部目录，跟随会把库外文件
        // 当成本库条目，也会让后续删除越过集合边界。
        for entry in WalkDir::new(root)
            .follow_links(false)
            .into_iter()
            .filter_entry(|entry| !is_hidden_entry(entry))
        {
            let entry = match entry {
                Ok(value) => value,
                Err(error) => {
                    println!("Failed to read directory entry: {}", error);
                    continue;
                }
            };

            if !entry.file_type().is_dir() {
                continue;
            }

            let has_media = match fs::read_dir(entry.path()) {
                Ok(read_dir) => {
                    let found = read_dir.filter_map(Result::ok).any(|child| {
                        child
                            .file_type()
                            .map(|file_type| file_type.is_file())
                            .unwrap_or(false)
                            && Self::is_supported_media_file(&child.path())
                    });
                    println!("[media_scan] dir {:?} has_media={}", entry.path(), found);
                    found
                }
                Err(error) => {
                    println!(
                        "Skipping unreadable directory {:?}: {}",
                        entry.path(),
                        error
                    );
                    false
                }
            };

            if has_media {
                directories.push(entry.path().to_path_buf());
            }
        }

        directories.sort();
        directories.dedup();
        Ok(directories)
    }

    pub fn collect_media_items<P: AsRef<Path>>(
        collection_id: &str,
        folder: P,
        recursive: bool,
    ) -> Result<Vec<MediaItem>> {
        let folder = folder.as_ref();
        if !folder.exists() || !folder.is_dir() {
            return Err(anyhow::anyhow!("Path is not a directory: {:?}", folder));
        }

        let mut media_paths = Vec::new();
        if recursive {
            for entry in WalkDir::new(folder)
                .follow_links(false)
                .into_iter()
                .filter_entry(|entry| !is_hidden_entry(entry))
            {
                let entry = match entry {
                    Ok(value) => value,
                    Err(error) => {
                        println!("Failed to read media entry: {}", error);
                        continue;
                    }
                };
                let path = entry.path();
                // file_type() 来自 dirent，不跟随符号链接；软链即使指向库内也跳过
                if entry.file_type().is_file() && Self::is_supported_media_file(path) {
                    media_paths.push(path.to_path_buf());
                }
            }
        } else {
            let read_dir = match fs::read_dir(folder) {
                Ok(rd) => rd,
                Err(error) => {
                    return Err(anyhow::anyhow!(
                        "Cannot read directory {:?}: {}",
                        folder,
                        error
                    ));
                }
            };
            for entry in read_dir {
                let entry = match entry {
                    Ok(value) => value,
                    Err(error) => {
                        println!("Failed to read media entry: {}", error);
                        continue;
                    }
                };
                let path = entry.path();
                let is_regular_file = entry
                    .file_type()
                    .map(|file_type| file_type.is_file())
                    .unwrap_or(false);
                if is_regular_file && !is_hidden_path(&path) && Self::is_supported_media_file(&path)
                {
                    media_paths.push(path);
                }
            }
        }

        media_paths.sort();
        println!(
            "[media_scan] collect_media_items: found {} media files in {:?}",
            media_paths.len(),
            folder
        );
        // 并行构建文件元数据：ffprobe/图片头读取是扫描的主要耗时，串行时逐个子进程排队、
        // CPU 空转。结果按原始索引回填，order 仍为排序后的位置号，
        // 与串行语义完全一致（被跳过的文件同样占号）。
        // 并发上限 8：ffprobe 是子进程，过多并发反而抢占磁盘 IO。
        let workers = std::thread::available_parallelism()
            .map(|n| n.get())
            .unwrap_or(4)
            .min(media_paths.len())
            .min(8)
            .max(1);
        let next_index = std::sync::atomic::AtomicUsize::new(0);
        let slots: std::sync::Mutex<Vec<Option<MediaItem>>> =
            std::sync::Mutex::new((0..media_paths.len()).map(|_| None).collect());
        std::thread::scope(|scope| {
            for _ in 0..workers {
                // 注意：必须共享引用，AtomicUsize 的 clone 会复制计数值导致各线程重复处理
                let next_index = &next_index;
                let slots = &slots;
                let paths = &media_paths;
                scope.spawn(move || {
                    loop {
                        let index = next_index.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
                        if index >= paths.len() {
                            break;
                        }
                        match build_media_item(collection_id, index as i32, &paths[index]) {
                            Ok(item) => {
                                if let Ok(mut guard) = slots.lock() {
                                    guard[index] = Some(item);
                                }
                            }
                            Err(error) => {
                                println!("Skipping media file {:?}: {}", paths[index], error);
                            }
                        }
                    }
                });
            }
        });
        let items = slots
            .into_inner()
            .map(|guard| guard.into_iter().flatten().collect())
            .unwrap_or_default();
        Ok(items)
    }

    pub fn is_supported_media_file(path: &Path) -> bool {
        path.extension()
            .and_then(|value| value.to_str())
            .and_then(MediaKind::from_extension)
            .is_some()
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::fs;
    use tempfile::TempDir;

    fn make_temp_dir() -> TempDir {
        tempfile::Builder::new()
            .prefix("media_test_")
            .tempdir()
            .expect("create temp dir")
    }

    // ── is_supported_media_file ────────────────────────────────────────────

    #[test]
    fn supported_media_files_are_recognised() {
        for name in &[
            "photo.jpg", "clip.mp4", "track.flac", "img.png", "book.txt", "book.epub",
            "book.docx", "book.pdf",
        ] {
            let path = PathBuf::from(name);
            assert!(
                MediaFolderScanner::is_supported_media_file(&path),
                "{name} should be recognised as a media file"
            );
        }
    }

    #[test]
    fn non_media_files_are_rejected() {
        for name in &["doc.doc", "book.chm", "book.mobi", "archive.zip", "README.md", "no_ext"] {
            let path = PathBuf::from(name);
            assert!(
                !MediaFolderScanner::is_supported_media_file(&path),
                "{name} should not be recognised as a media file"
            );
        }
    }

    // ── is_hidden_path ─────────────────────────────────────────────────────

    #[test]
    fn hidden_dot_paths_are_detected() {
        assert!(is_hidden_path(Path::new(".hidden")));
        assert!(is_hidden_path(Path::new("/some/dir/.hidden/file.jpg")));
        assert!(is_hidden_path(Path::new("._resource_fork.jpg")));
    }

    #[test]
    fn visible_paths_are_not_hidden() {
        assert!(!is_hidden_path(Path::new("visible")));
        assert!(!is_hidden_path(Path::new("/users/photos/vacation.jpg")));
    }

    // ── scan_media_directories ─────────────────────────────────────────────

    #[test]
    fn scan_finds_directory_with_images() {
        let root = make_temp_dir();
        let photo_dir = root.path().join("photos");
        fs::create_dir(&photo_dir).unwrap();
        fs::write(photo_dir.join("img.jpg"), b"fake-jpeg").unwrap();

        let dirs = MediaFolderScanner::scan_media_directories(root.path()).unwrap();
        assert!(
            dirs.contains(&photo_dir),
            "Expected photo_dir in results: {dirs:?}"
        );
    }

    #[test]
    fn scan_skips_directory_with_only_non_media_files() {
        let root = make_temp_dir();
        let docs_dir = root.path().join("docs");
        fs::create_dir(&docs_dir).unwrap();
        fs::write(docs_dir.join("notes.md"), b"text").unwrap();

        let dirs = MediaFolderScanner::scan_media_directories(root.path()).unwrap();
        assert!(
            !dirs.contains(&docs_dir),
            "docs dir should not appear when it has no supported media or book files"
        );
    }

    #[test]
    fn scan_skips_hidden_directories() {
        let root = make_temp_dir();
        let hidden_dir = root.path().join(".hidden_photos");
        fs::create_dir(&hidden_dir).unwrap();
        fs::write(hidden_dir.join("photo.jpg"), b"fake").unwrap();

        let dirs = MediaFolderScanner::scan_media_directories(root.path()).unwrap();
        assert!(
            !dirs.contains(&hidden_dir),
            "Hidden directories should be skipped"
        );
    }

    #[test]
    fn scan_returns_error_for_nonexistent_path() {
        let result = MediaFolderScanner::scan_media_directories("/nonexistent/path/xyz");
        assert!(result.is_err(), "Expected an error for non-existent path");
    }

    #[test]
    fn scan_returns_error_for_file_path() {
        let root = make_temp_dir();
        let file_path = root.path().join("file.txt");
        fs::write(&file_path, b"data").unwrap();

        let result = MediaFolderScanner::scan_media_directories(&file_path);
        assert!(result.is_err(), "Expected error when path is a file");
    }

    // ── collect_media_items ────────────────────────────────────────────────

    #[test]
    fn collect_non_recursive_returns_only_direct_files() {
        let root = make_temp_dir();
        // 图片有最小文件大小限制（10KB），测试文件需超过阈值才不会被过滤
        fs::write(root.path().join("top.jpg"), vec![0u8; 11 * 1024]).unwrap();
        let sub = root.path().join("sub");
        fs::create_dir(&sub).unwrap();
        fs::write(sub.join("nested.jpg"), vec![0u8; 11 * 1024]).unwrap();

        let items = MediaFolderScanner::collect_media_items("col-1", root.path(), false).unwrap();
        // Non-recursive: only direct children of root
        assert_eq!(
            items.len(),
            1,
            "Expected only top-level file, got {items:?}"
        );
        assert!(items[0].file_path.contains("top.jpg"));
    }

    #[test]
    fn collect_recursive_includes_nested_files() {
        let root = make_temp_dir();
        // 图片有最小文件大小限制（10KB），测试文件需超过阈值才不会被过滤
        fs::write(root.path().join("top.jpg"), vec![0u8; 11 * 1024]).unwrap();
        let sub = root.path().join("sub");
        fs::create_dir(&sub).unwrap();
        fs::write(sub.join("nested.png"), vec![0u8; 11 * 1024]).unwrap();

        let items = MediaFolderScanner::collect_media_items("col-2", root.path(), true).unwrap();
        assert_eq!(items.len(), 2);
    }

    #[test]
    fn collect_assigns_correct_collection_id() {
        let root = make_temp_dir();
        // 图片有最小文件大小限制（10KB），测试文件需超过阈值才不会被过滤
        fs::write(root.path().join("img.jpg"), vec![0u8; 11 * 1024]).unwrap();

        let items = MediaFolderScanner::collect_media_items("my-col", root.path(), false).unwrap();
        assert_eq!(items[0].collection_id, "my-col");
    }

    #[test]
    fn collect_includes_book_without_parsing_or_media_probe() {
        let root = make_temp_dir();
        let book_path = root.path().join("长篇小说.txt");
        fs::write(&book_path, "第一章 起风了\n正文").unwrap();
        let expected_size = fs::metadata(&book_path).unwrap().len();

        let items = MediaFolderScanner::collect_media_items("books", root.path(), false)
            .expect("书籍只需扩展名和文件元数据即可登记");

        assert_eq!(items.len(), 1);
        let item = &items[0];
        assert_eq!(item.kind, MediaKind::Book);
        assert_eq!(item.title, "长篇小说");
        assert_eq!(item.file_path, book_path.to_string_lossy());
        assert_eq!(item.file_size, expected_size);
        assert_eq!(item.width, None);
        assert_eq!(item.height, None);
        assert_eq!(item.duration_ms, None);
    }

    #[test]
    fn collect_returns_error_for_nonexistent_path() {
        let result = MediaFolderScanner::collect_media_items("c", Path::new("/no/such/dir"), false);
        assert!(result.is_err());
    }

    #[cfg(unix)]
    #[test]
    fn scan_does_not_follow_symlink_directories_or_files() {
        use std::os::unix::fs::symlink;
        let root = make_temp_dir();
        let outside = make_temp_dir();
        std::fs::write(outside.path().join("secret.jpg"), vec![0u8; 11 * 1024]).unwrap();
        symlink(outside.path(), root.path().join("linked_dir")).unwrap();
        symlink(
            outside.path().join("secret.jpg"),
            root.path().join("linked_file.jpg"),
        )
        .unwrap();

        let dirs = MediaFolderScanner::scan_media_directories(root.path()).unwrap();
        assert!(
            !dirs.contains(&root.path().join("linked_dir")),
            "符号链接目录不能被扫描进入: {dirs:?}"
        );
        let items = MediaFolderScanner::collect_media_items("c-symlink", root.path(), true).unwrap();
        assert!(
            items.is_empty(),
            "符号链接目录与文件都不应成为库条目: {items:?}"
        );
    }
}
