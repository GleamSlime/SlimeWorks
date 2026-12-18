use anyhow::{anyhow, Result};
use image::imageops::FilterType;
use image::{DynamicImage, Rgb, RgbImage};
use std::collections::HashSet;
use std::fs;
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use crate::types::{NovelFolder, NovelMetadata};

/// 文件夹封面缓存文件名（固定，位于该文件夹数据目录的 `.SlimeWorks/` 下）。
pub const FOLDER_COVER_FILE_NAME: &str = "folder_cover.jpg";

/// 合成网格最多使用的书籍封面数（与卡片六宫格一致）。
pub const MAX_GRID_BOOKS: usize = 6;

/// 候选封面最多检查数：跳过缺失/损坏封面时最多多试几本，避免对整棵子树逐本解码。
pub const MAX_COVER_CANDIDATES: usize = MAX_GRID_BOOKS * 3;

/// 与书库卡片 `childAspectRatio`（0.65）一致的输出尺寸，最长边 800px。
pub const COVER_WIDTH: u32 = 520;
pub const COVER_HEIGHT: u32 = 800;

/// JPEG 质量：卡片级别预览，兼顾体积与清晰度。
const JPEG_QUALITY: u8 = 82;

/// 网格最大行列数：3 列 × 2 行（与 UI 六宫格排布一致）。
const GRID_COLS: u32 = 3;
const GRID_ROWS: u32 = 2;

/// 按文件夹内实际书籍数量计算封面网格的（列数，行数）。
///
/// 1 本铺满，2 本左右各半，3 本三等分，4 本 2×2，5 本及以上沿用 3×2。
pub fn grid_layout_for_book_count(book_count: usize) -> (u32, u32) {
    match book_count {
        0 | 1 => (1, 1),
        2 => (2, 1),
        3 => (3, 1),
        4 => (2, 2),
        _ => (GRID_COLS, GRID_ROWS),
    }
}

/// 空位/损坏封面占位的底色。
fn placeholder_color() -> Rgb<u8> {
    Rgb([58, 63, 78])
}

/// 逻辑文件夹在磁盘上的私有数据目录。
///
/// 书库文件夹是数据库中的逻辑分组，没有独立磁盘路径；这里为每个文件夹分配
/// `<app_data>/novel_folders/<folder_id>/` 作为其数据目录，缓存落在该目录的
/// `.SlimeWorks/folder_cover.jpg`，既不污染任何媒体目录，也能随缓存统一清理。
pub fn folder_data_dir(folder_id: &str) -> Option<PathBuf> {
    if !is_safe_folder_id(folder_id) {
        return None;
    }
    Some(
        crate::api::get_app_data_dir()
            .join("novel_folders")
            .join(folder_id),
    )
}

/// `.SlimeWorks` 缓存目录：`<文件夹数据目录>/.SlimeWorks/`。
pub fn folder_cover_cache_dir(folder_id: &str) -> Option<PathBuf> {
    folder_data_dir(folder_id).map(|dir| dir.join(".SlimeWorks"))
}

/// 文件夹合成封面缓存文件的固定路径。
pub fn folder_cover_cache_path(folder_id: &str) -> Option<PathBuf> {
    folder_cover_cache_dir(folder_id).map(|dir| dir.join(FOLDER_COVER_FILE_NAME))
}

/// `folder_id` 会被拼进路径，只允许安全字符，防止路径穿越。
fn is_safe_folder_id(folder_id: &str) -> bool {
    !folder_id.is_empty()
        && folder_id.len() <= 128
        && folder_id
            .chars()
            .all(|c| c.is_ascii_alphanumeric() || c == '_' || c == '-')
}

/// 缓存文件的版本号（纳秒级 mtime）：客户端用它做 URL/解码缓存失效标记。
/// 文件不存在、为空或不是普通文件时返回 None。
pub fn folder_cover_cache_version(folder_id: &str) -> Option<i64> {
    let path = folder_cover_cache_path(folder_id)?;
    let meta = fs::metadata(&path).ok()?;
    if !meta.is_file() || meta.len() == 0 {
        return None;
    }
    let modified = meta.modified().ok()?;
    let duration = modified.duration_since(UNIX_EPOCH).ok()?;
    // 纳秒在 i64 范围内（当前 epoch ≈ 1.7e18 < 9.2e18），同毫秒内多次重写也能区分。
    Some(duration.as_nanos() as i64)
}

/// 删除某个文件夹的合成封面缓存（文件夹变空/删除时使用）。
pub fn remove_folder_cover_cache(folder_id: &str) {
    let Some(path) = folder_cover_cache_path(folder_id) else {
        return;
    };
    let _ = fs::remove_file(&path);
    if let Some(cache_dir) = path.parent() {
        let _ = fs::remove_dir(cache_dir);
        if let Some(folder_dir) = cache_dir.parent() {
            let _ = fs::remove_dir(folder_dir);
        }
    }
}

/// 清空全部文件夹缓存目录（清空书库时调用）。
pub fn clear_all_folder_cover_caches() {
    let root = crate::api::get_app_data_dir().join("novel_folders");
    let _ = fs::remove_dir_all(root);
}

/// 计算需要刷新封面的文件夹集合：传入文件夹自身 + 全部祖先，去重保序。
pub fn collect_refresh_targets(folder_ids: &[String], folders: &[NovelFolder]) -> Vec<String> {
    let mut targets = Vec::new();
    let mut seen = HashSet::new();
    for raw_id in folder_ids {
        let mut current = Some(raw_id.clone());
        while let Some(folder_id) = current {
            if folder_id.is_empty() || !seen.insert(folder_id.clone()) {
                break;
            }
            let Some(folder) = folders.iter().find(|f| f.id == folder_id) else {
                break;
            };
            targets.push(folder_id);
            current = folder
                .parent_id
                .clone()
                .filter(|parent| !parent.is_empty() && parent != &folder.id);
        }
    }
    targets
}

/// 子树范围（自身 + 全部子孙文件夹，DFS 去重），与前端卡片统计口径一致。
pub fn collect_subtree_folder_ids(folder_id: &str, folders: &[NovelFolder]) -> Vec<String> {
    let mut result = Vec::new();
    let mut seen = HashSet::new();
    let mut stack = vec![folder_id.to_string()];
    while let Some(current) = stack.pop() {
        if !seen.insert(current.clone()) {
            continue;
        }
        result.push(current.clone());
        for folder in folders {
            if folder.parent_id.as_deref() == Some(current.as_str()) {
                stack.push(folder.id.clone());
            }
        }
    }
    result
}

/// 刷新一组文件夹及其全部父级文件夹的合成封面。
///
/// 批量操作应一次性传入所有受影响的文件夹，函数内部会去重并统一重新生成，
/// 避免每本书都触发一次全量重算。
pub fn refresh_folder_covers(folder_ids: &[String]) {
    if folder_ids.is_empty() {
        return;
    }
    let folders = match crate::api::get_all_folders() {
        Ok(folders) => folders,
        Err(_) => return,
    };
    let novels = match crate::api::get_all_novels() {
        Ok(novels) => novels,
        Err(_) => return,
    };
    let targets = collect_refresh_targets(folder_ids, &folders);
    for folder_id in targets {
        let _ = regenerate_with_snapshot(&folder_id, &folders, &novels);
    }
}

/// 刷新指定书籍当前所属文件夹及其父级的封面（扫描/导入/删除后使用）。
pub fn refresh_folder_covers_for_book_ids(book_ids: &[String]) {
    if book_ids.is_empty() {
        return;
    }
    let Ok(novels) = crate::api::get_all_novels() else {
        return;
    };
    let mut folder_ids = Vec::new();
    for book_id in book_ids {
        if let Some(novel) = novels.iter().find(|n| n.id == *book_id) {
            if let Some(folder_id) = novel.folder_id.as_deref().filter(|id| !id.is_empty()) {
                folder_ids.push(folder_id.to_string());
            }
        }
    }
    refresh_folder_covers(&folder_ids);
}

/// 重新生成单个文件夹的合成封面（读取当前书库/文件夹快照）。
/// 返回缓存路径；文件夹无有效封面时返回 None（旧缓存会被移除）。
pub fn regenerate_folder_cover(folder_id: &str) -> Option<PathBuf> {
    let folders = crate::api::get_all_folders().ok()?;
    let novels = crate::api::get_all_novels().ok()?;
    regenerate_with_snapshot(folder_id, &folders, &novels).ok().flatten()
}

/// 按需补生成单个文件夹的合成封面（客户端发现缓存缺失时调用）。
/// 返回生成后的缓存版本（纳秒 mtime）；无有效封面或文件夹不存在时返回 None。
pub fn ensure_folder_cover(folder_id: &str) -> Option<i64> {
    regenerate_folder_cover(folder_id)?;
    folder_cover_cache_version(folder_id)
}

/// 批量按需补生成合成封面（按输入顺序去重；返回每个请求文件夹的最新缓存版本）。
///
/// 只对传入的文件夹生效，不会顺带刷新祖先链；祖先链失效重生成由内容变更
/// 写路径（`refresh_folder_covers`）负责。
pub fn ensure_folder_covers(folder_ids: &[String]) -> Vec<(String, Option<i64>)> {
    if folder_ids.is_empty() {
        return Vec::new();
    }
    let Ok(folders) = crate::api::get_all_folders() else {
        return folder_ids
            .iter()
            .filter(|id| !id.is_empty())
            .cloned()
            .map(|id| (id, None))
            .collect();
    };
    let Ok(novels) = crate::api::get_all_novels() else {
        return folder_ids
            .iter()
            .filter(|id| !id.is_empty())
            .cloned()
            .map(|id| (id, None))
            .collect();
    };
    ensure_folder_covers_with_snapshot(folder_ids, &folders, &novels)
}

/// 与 [`ensure_folder_covers`] 相同，但复用调用方已经取好的文件夹/书籍快照，
/// 避免批量补封面时每个文件夹都克隆一遍 10 万条元数据。
pub fn ensure_folder_covers_with_snapshot(
    folder_ids: &[String],
    folders: &[NovelFolder],
    novels: &[NovelMetadata],
) -> Vec<(String, Option<i64>)> {
    let mut seen = HashSet::new();
    let mut results = Vec::new();
    for folder_id in folder_ids {
        if folder_id.is_empty() || !seen.insert(folder_id.clone()) {
            continue;
        }
        let version = match regenerate_with_snapshot(folder_id, folders, novels) {
            Ok(_) => folder_cover_cache_version(folder_id),
            Err(_) => None,
        };
        results.push((folder_id.clone(), version));
    }
    results
}

/// 从当前书籍/文件夹快照生成某个文件夹的封面。
pub fn regenerate_with_snapshot(
    folder_id: &str,
    folders: &[NovelFolder],
    novels: &[NovelMetadata],
) -> Result<Option<PathBuf>> {
    let Some(cache_path) = folder_cover_cache_path(folder_id) else {
        return Err(anyhow!("非法文件夹 ID: {}", folder_id));
    };
    if !folders.iter().any(|folder| folder.id == folder_id) {
        remove_folder_cover_cache(folder_id);
        return Ok(None);
    }

    let subtree = collect_subtree_folder_ids(folder_id, folders);
    let book_count = count_subtree_books(&subtree, novels);
    let candidates = collect_cover_candidates(&subtree, novels);

    let mut covers = Vec::new();
    for candidate in candidates {
        if covers.len() >= MAX_GRID_BOOKS {
            break;
        }
        if let Ok(image) = load_cover_image(&candidate) {
            covers.push(image);
        }
    }
    // 没有可用封面：删除缓存，客户端退回原有占位/按需拼图逻辑。
    if covers.is_empty() {
        remove_folder_cover_cache(folder_id);
        return Ok(None);
    }

    let encoded = encode_grid_with_count(&covers, book_count)?;
    write_atomic(&cache_path, &encoded)?;
    Ok(Some(cache_path))
}

/// 统计子树内实际书籍数量（含无封面格式），用于决定封面网格铺法。
fn count_subtree_books(subtree: &[String], novels: &[NovelMetadata]) -> usize {
    let scope: HashSet<&str> = subtree.iter().map(String::as_str).collect();
    novels
        .iter()
        .filter(|novel| {
            novel
                .folder_id
                .as_deref()
                .map_or(false, |folder_id| scope.contains(folder_id))
        })
        .count()
}

/// 按子树顺序收集前 N 个候选封面路径（保留书籍顺序，跳过空路径）。
fn collect_cover_candidates(subtree: &[String], novels: &[NovelMetadata]) -> Vec<PathBuf> {
    let mut result = Vec::new();
    for folder_id in subtree {
        for novel in novels {
            if novel.folder_id.as_deref() != Some(folder_id.as_str()) {
                continue;
            }
            let Some(path) = novel.cover_path.as_deref().filter(|p| !p.is_empty()) else {
                continue;
            };
            result.push(PathBuf::from(path));
            if result.len() >= MAX_COVER_CANDIDATES {
                return result;
            }
        }
    }
    result
}

/// 解码单张封面；损坏/缺失文件返回 Err（调用方跳过并继续尝试下一本）。
fn load_cover_image(path: &Path) -> Result<DynamicImage> {
    let bytes = fs::read(path)?;
    let image = image::load_from_memory(&bytes)?;
    if image.width() == 0 || image.height() == 0 {
        return Err(anyhow!("封面尺寸无效"));
    }
    Ok(image)
}

/// 把 ≤6 张封面按封面数计算网格并编码为 JPEG。
pub fn encode_grid(covers: &[DynamicImage]) -> Result<Vec<u8>> {
    encode_grid_with_count(covers, covers.len())
}

/// 把 ≤6 张封面按文件夹实际书籍数量计算网格并编码为 JPEG。
pub fn encode_grid_with_count(covers: &[DynamicImage], book_count: usize) -> Result<Vec<u8>> {
    let canvas = compose_grid_with_count(covers, book_count);
    let mut bytes = Vec::new();
    let mut encoder = image::codecs::jpeg::JpegEncoder::new_with_quality(&mut bytes, JPEG_QUALITY);
    encoder.encode_image(&DynamicImage::ImageRgb8(canvas))?;
    Ok(bytes)
}

/// 纯内存合成网格（便于单测）：每格按 `BoxFit.cover` 居中裁切铺满，
/// 网格行列按实际书籍数量铺满，缺封面或单张损坏时保留占位底色。
pub fn compose_grid(covers: &[DynamicImage]) -> RgbImage {
    compose_grid_with_count(covers, covers.len())
}

/// 按实际书籍数量合成网格；不足的空位保留占位底色（含无封面格式）。
pub fn compose_grid_with_count(covers: &[DynamicImage], book_count: usize) -> RgbImage {
    let total_books = book_count.max(covers.len());
    let (cols, rows) = grid_layout_for_book_count(total_books);
    let max_cells = (cols * rows) as usize;
    let mut canvas = RgbImage::from_pixel(COVER_WIDTH, COVER_HEIGHT, placeholder_color());
    for (index, cover) in covers
        .iter()
        .take(MAX_GRID_BOOKS)
        .take(max_cells)
        .enumerate()
    {
        let col = (index as u32) % cols;
        let row = (index as u32) / cols;
        let x0 = col * COVER_WIDTH / cols;
        let x1 = (col + 1) * COVER_WIDTH / cols;
        let y0 = row * COVER_HEIGHT / rows;
        let y1 = (row + 1) * COVER_HEIGHT / rows;
        let cell_width = x1 - x0;
        let cell_height = y1 - y0;
        if cell_width == 0 || cell_height == 0 {
            continue;
        }
        let resized = cover
            .resize_to_fill(cell_width, cell_height, FilterType::Triangle)
            .to_rgb8();
        image::imageops::overlay(&mut canvas, &resized, x0 as i64, y0 as i64);
    }
    canvas
}

/// 原子写入：先写同目录临时文件，再 rename 覆盖目标文件。
///
/// 任一步失败都会清理临时文件；Unix 下 rename 原子替换目标，
/// Windows 下目标已存在时回退为删除后重命名。
pub(crate) fn write_atomic(path: &Path, bytes: &[u8]) -> Result<()> {
    let parent = path
        .parent()
        .ok_or_else(|| anyhow!("缓存路径缺少父目录: {}", path.display()))?;
    fs::create_dir_all(parent)?;
    let file_name = path
        .file_name()
        .and_then(|name| name.to_str())
        .ok_or_else(|| anyhow!("缓存路径缺少文件名: {}", path.display()))?;
    let unique = SystemTime::now()
        .duration_since(UNIX_EPOCH)
        .map(|duration| duration.as_nanos())
        .unwrap_or(0);
    let tmp_path = parent.join(format!(".{}.{}.{}.tmp", file_name, std::process::id(), unique));
    fs::write(&tmp_path, bytes)?;
    if let Err(first_error) = fs::rename(&tmp_path, path) {
        #[cfg(target_os = "windows")]
        {
            if path.exists() {
                let _ = fs::remove_file(path);
                if fs::rename(&tmp_path, path).is_ok() {
                    return Ok(());
                }
            }
        }
        let _ = fs::remove_file(&tmp_path);
        return Err(first_error.into());
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use image::{ImageFormat, Rgb};

    fn solid(width: u32, height: u32, color: [u8; 3]) -> DynamicImage {
        DynamicImage::ImageRgb8(RgbImage::from_pixel(width, height, Rgb(color)))
    }

    fn sample_pixel(image: &RgbImage, x_ratio: f32, y_ratio: f32) -> Rgb<u8> {
        let x = ((image.width() as f32) * x_ratio) as u32;
        let y = ((image.height() as f32) * y_ratio) as u32;
        *image.get_pixel(x.min(image.width() - 1), y.min(image.height() - 1))
    }

    #[test]
    fn compose_grid_places_six_covers_in_order_and_limits_size() {
        let colors = [
            [220, 30, 30],
            [30, 200, 30],
            [30, 30, 210],
            [210, 190, 30],
            [190, 30, 200],
            [30, 200, 200],
        ];
        let covers: Vec<DynamicImage> = colors
            .iter()
            .map(|color| solid(120, 180, *color))
            .collect();
        let canvas = compose_grid(&covers);
        assert_eq!((canvas.width(), canvas.height()), (COVER_WIDTH, COVER_HEIGHT));
        assert!(canvas.width().max(canvas.height()) <= 800, "最长边不得超过 800px");

        let centers = [
            (1.0 / 6.0, 0.25),
            (0.5, 0.25),
            (5.0 / 6.0, 0.25),
            (1.0 / 6.0, 0.75),
            (0.5, 0.75),
            (5.0 / 6.0, 0.75),
        ];
        for (index, (rx, ry)) in centers.iter().enumerate() {
            let pixel = sample_pixel(&canvas, *rx, *ry);
            let expected = colors[index];
            for channel in 0..3 {
                assert!(
                    (pixel[channel] as i32 - expected[channel] as i32).abs() < 10,
                    "第 {} 格颜色应为 {:?}，实际 {:?}",
                    index,
                    expected,
                    pixel
                );
            }
        }
    }

    #[test]
    fn compose_grid_single_cover_fills_canvas() {
        let canvas = compose_grid(&[solid(80, 120, [230, 40, 40])]);
        for (rx, ry) in [(0.05, 0.05), (0.5, 0.5), (0.95, 0.95)] {
            let pixel = sample_pixel(&canvas, rx, ry);
            assert!(
                pixel[0] > 180 && pixel[1] < 90 && pixel[2] < 90,
                "单本封面应铺满整张卡片，({}, {}) 实际 {:?}",
                rx,
                ry,
                pixel
            );
        }
    }

    #[test]
    fn compose_grid_splits_by_actual_book_count() {
        let red = solid(120, 180, [220, 30, 30]);
        let green = solid(120, 180, [30, 200, 30]);
        let blue = solid(120, 180, [30, 30, 210]);
        let yellow = solid(120, 180, [210, 190, 30]);

        // 2 本：左右各 1/2
        let two = compose_grid(&[red.clone(), green.clone()]);
        assert!(sample_pixel(&two, 0.25, 0.5)[0] > 180);
        assert!(sample_pixel(&two, 0.75, 0.5)[1] > 150);

        // 3 本：三列各 1/3 且铺满高度
        let three = compose_grid(&[red.clone(), green.clone(), blue.clone()]);
        assert!(sample_pixel(&three, 1.0 / 6.0, 0.5)[0] > 180);
        assert!(sample_pixel(&three, 0.5, 0.5)[1] > 150);
        assert!(sample_pixel(&three, 5.0 / 6.0, 0.5)[2] > 150);
        assert!(sample_pixel(&three, 0.5, 0.95)[1] > 150, "三本应铺满整高");

        // 4 本：2×2
        let four = compose_grid(&[
            red.clone(),
            green.clone(),
            blue.clone(),
            yellow.clone(),
        ]);
        assert!(sample_pixel(&four, 0.25, 0.25)[0] > 180);
        assert!(sample_pixel(&four, 0.75, 0.25)[1] > 150);
        assert!(sample_pixel(&four, 0.25, 0.75)[2] > 150);
        assert!(sample_pixel(&four, 0.75, 0.75)[0] > 150 && sample_pixel(&four, 0.75, 0.75)[1] > 130);

        // 5 本：3×2，最后一格占位
        let five = compose_grid(&[
            red,
            green,
            blue,
            yellow,
            solid(120, 180, [30, 200, 200]),
        ]);
        assert_eq!(
            sample_pixel(&five, 5.0 / 6.0, 0.75),
            placeholder_color(),
            "五本时第六格应为占位底色"
        );
    }

    #[test]
    fn compose_grid_uses_book_count_for_mixed_format_placeholders() {
        // 混合格式：1 本 EPUB 有封面 + 1 本 TXT 无封面，共 2 本 → 左右各半，
        // 右格留占位而不是把唯一封面铺满整张卡片。
        let red = solid(120, 180, [220, 30, 30]);
        let canvas = compose_grid_with_count(&[red], 2);
        assert!(sample_pixel(&canvas, 0.25, 0.5)[0] > 180);
        assert_eq!(
            sample_pixel(&canvas, 0.75, 0.5),
            placeholder_color(),
            "无封面格式应保留占位格"
        );
    }

    #[test]
    fn grid_layout_matches_book_count() {
        assert_eq!(grid_layout_for_book_count(0), (1, 1));
        assert_eq!(grid_layout_for_book_count(1), (1, 1));
        assert_eq!(grid_layout_for_book_count(2), (2, 1));
        assert_eq!(grid_layout_for_book_count(3), (3, 1));
        assert_eq!(grid_layout_for_book_count(4), (2, 2));
        assert_eq!(grid_layout_for_book_count(5), (3, 2));
        assert_eq!(grid_layout_for_book_count(6), (3, 2));
        assert_eq!(grid_layout_for_book_count(20), (3, 2));
    }

    #[test]
    fn encode_grid_outputs_valid_jpeg() {
        let covers: Vec<DynamicImage> = (0..6)
            .map(|i| solid(90, 140, [30 + i as u8 * 30, 90, 180]))
            .collect();
        let bytes = encode_grid(&covers).expect("合成图应编码成功");
        assert!(bytes.len() > 100);
        let decoded = image::load_from_memory_with_format(&bytes, ImageFormat::Jpeg)
            .expect("输出必须是可解码的 JPEG");
        assert_eq!((decoded.width(), decoded.height()), (COVER_WIDTH, COVER_HEIGHT));
    }

    #[test]
    fn write_atomic_replaces_target_without_leaving_temp_files() {
        let dir = std::env::temp_dir().join(format!(
            "novel_folder_cover_atomic_{}",
            uuid::Uuid::new_v4()
        ));
        let target = dir.join(".SlimeWorks").join(FOLDER_COVER_FILE_NAME);
        write_atomic(&target, b"first").expect("首次写入应成功");
        assert_eq!(fs::read(&target).unwrap(), b"first");
        write_atomic(&target, b"second").expect("覆盖写入应成功");
        assert_eq!(fs::read(&target).unwrap(), b"second");

        let entries: Vec<String> = fs::read_dir(target.parent().unwrap())
            .unwrap()
            .filter_map(|entry| entry.ok())
            .map(|entry| entry.file_name().to_string_lossy().to_string())
            .collect();
        assert_eq!(entries, vec![FOLDER_COVER_FILE_NAME.to_string()], "不应残留临时文件");

        // 目标路径被目录占用时 rename 失败，临时文件必须被清理
        let blocked = dir.join("blocked");
        fs::create_dir_all(&blocked).unwrap();
        assert!(write_atomic(&blocked, b"x").is_err());
        let leftovers: Vec<String> = fs::read_dir(&dir)
            .unwrap()
            .filter_map(|entry| entry.ok())
            .map(|entry| entry.file_name().to_string_lossy().to_string())
            .filter(|name| name.ends_with(".tmp"))
            .collect();
        assert!(leftovers.is_empty(), "失败时不应残留临时文件: {:?}", leftovers);

        let _ = fs::remove_dir_all(&dir);
    }

    #[test]
    fn refresh_targets_dedupe_and_include_ancestors() {
        let ts = chrono::Utc::now();
        let folders = vec![
            NovelFolder {
                id: "root".into(),
                name: "根".into(),
                created_at: ts,
                order: 0,
                parent_id: None,
            },
            NovelFolder {
                id: "child".into(),
                name: "子".into(),
                created_at: ts,
                order: 0,
                parent_id: Some("root".into()),
            },
            NovelFolder {
                id: "grandchild".into(),
                name: "孙".into(),
                created_at: ts,
                order: 0,
                parent_id: Some("child".into()),
            },
        ];
        let target = collect_refresh_targets(
            &["grandchild".into(), "child".into(), "grandchild".into()],
            &folders,
        );
        assert_eq!(target, vec!["grandchild", "child", "root"]);
        // 子树范围包含自身与全部子孙（用于父夹封面统计）
        let subtree = collect_subtree_folder_ids("root", &folders);
        assert_eq!(subtree.len(), 3);
        assert!(subtree.contains(&"grandchild".to_string()));
    }

    #[test]
    fn ensure_folder_covers_with_snapshot_batches_and_dedupes() {
        let _serial = crate::api::test_env::lock_db_test_serial();
        let base = crate::api::test_env::case_dir("folder_cover_batch");
        let cover_path = base.join("cover.png");
        let image = DynamicImage::ImageRgb8(RgbImage::from_pixel(60, 90, Rgb([120, 80, 200])));
        image.save(&cover_path).expect("写入测试封面");

        let now = chrono::Utc::now();
        let folders = vec![
            NovelFolder {
                id: "fc_a".into(),
                name: "A".into(),
                created_at: now,
                order: 0,
                parent_id: None,
            },
            NovelFolder {
                id: "fc_b".into(),
                name: "B".into(),
                created_at: now,
                order: 1,
                parent_id: None,
            },
        ];
        let cover_text = cover_path.to_string_lossy().into_owned();
        let make_novel = |id: &str, folder_id: &str| crate::types::NovelMetadata {
            id: id.into(),
            title: id.into(),
            author: None,
            file_path: format!("/tmp/{}.txt", id),
            format: crate::types::NovelFormat::Txt,
            file_size: 1,
            modified_at: now,
            is_favorite: false,
            tags: Vec::new(),
            added_at: now,
            progress: 0.0,
            current_chapter_id: None,
            last_read_at: None,
            cover_path: Some(cover_text.clone()),
            folder_id: Some(folder_id.into()),
            custom_order: None,
            notes: None,
        };
        let novels = vec![make_novel("n1", "fc_a"), make_novel("n2", "fc_b")];
        let requested = vec![
            "fc_a".to_string(),
            "fc_b".to_string(),
            "fc_a".to_string(),
            "fc_missing".to_string(),
        ];
        let pairs = ensure_folder_covers_with_snapshot(&requested, &folders, &novels);
        let ids: Vec<&str> = pairs.iter().map(|(id, _)| id.as_str()).collect();
        assert_eq!(ids, vec!["fc_a", "fc_b", "fc_missing"], "应按输入顺序去重");
        assert!(pairs[0].1.is_some(), "fc_a 应生成封面");
        assert!(pairs[1].1.is_some(), "fc_b 应生成封面");
        assert!(pairs[2].1.is_none(), "不存在的文件夹返回 None");
        assert!(folder_cover_cache_path("fc_a").unwrap().is_file());
        assert!(folder_cover_cache_path("fc_b").unwrap().is_file());

        remove_folder_cover_cache("fc_a");
        remove_folder_cover_cache("fc_b");
    }

    #[test]
    fn unsafe_folder_ids_are_rejected() {
        assert!(folder_cover_cache_path("../escape").is_none());
        assert!(folder_cover_cache_path("a/b").is_none());
        assert!(folder_cover_cache_path("").is_none());
        assert!(folder_cover_cache_path("folder_ok-1").is_some());
    }
}
