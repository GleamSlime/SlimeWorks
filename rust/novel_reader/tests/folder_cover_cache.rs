//! 文件夹合成封面缓存的集成测试（走真实 redb 落库与真实图片编解码）。
//!
//! 集成测试是独立进程，这里在首次调用 api 前把 HOME 重定向到临时目录，
//! 并用全局锁串行，避免触碰真实用户书库。

use image::{DynamicImage, ImageFormat, Rgb, RgbImage};
use novel_reader::folder_cover::{
    ensure_folder_covers, folder_cover_cache_path, folder_cover_cache_version,
    regenerate_folder_cover, FOLDER_COVER_FILE_NAME,
};
use novel_reader::{
    add_novel_to_folder, clear_all_novels, create_child_folder, create_folder, delete_folder,
    get_all_folders, get_all_novels, move_novel_to_folder, move_novels_to_folder_batch,
    remove_novel, update_novel_cover,
};
use std::fs;
use std::path::{Path, PathBuf};
use std::sync::{Mutex, OnceLock};

const PLACEHOLDER: [u8; 3] = [58, 63, 78];

struct TestGuard {
    _lock: std::sync::MutexGuard<'static, ()>,
    dir: PathBuf,
}

impl Drop for TestGuard {
    fn drop(&mut self) {
        let _ = fs::remove_dir_all(&self.dir);
    }
}

fn isolated_home() -> &'static PathBuf {
    static HOME: OnceLock<PathBuf> = OnceLock::new();
    HOME.get_or_init(|| {
        let home = std::env::temp_dir().join(format!(
            "novel_folder_cover_it_home_{}",
            std::process::id()
        ));
        let _ = fs::remove_dir_all(&home);
        fs::create_dir_all(&home).expect("创建隔离 HOME 失败");
        std::env::set_var("HOME", &home);
        home
    })
}

fn serial_guard(case: &str) -> TestGuard {
    static LOCK: Mutex<()> = Mutex::new(());
    let lock = LOCK.lock().unwrap_or_else(|e| e.into_inner());
    isolated_home();
    clear_all_novels(true).expect("清空书库失败");
    for folder in get_all_folders().unwrap_or_default() {
        let _ = delete_folder(folder.id);
    }
    let dir = std::env::temp_dir().join(format!(
        "novel_folder_cover_it_{}_{}",
        case,
        uuid::Uuid::new_v4()
    ));
    let _ = fs::remove_dir_all(&dir);
    fs::create_dir_all(&dir).unwrap();
    TestGuard { _lock: lock, dir }
}

fn write_txt(dir: &Path, name: &str, body: &str) -> String {
    let path = dir.join(format!("{}.txt", name));
    fs::write(&path, body).unwrap();
    path.to_string_lossy().to_string()
}

fn write_solid_image(dir: &Path, name: &str, color: [u8; 3]) -> String {
    let path = dir.join(format!("{}.png", name));
    let image = DynamicImage::ImageRgb8(RgbImage::from_pixel(120, 180, Rgb(color)));
    image.save_with_format(&path, ImageFormat::Png).unwrap();
    path.to_string_lossy().to_string()
}

fn write_corrupt_image(dir: &Path, name: &str) -> String {
    let path = dir.join(format!("{}.png", name));
    fs::write(&path, b"not a real image").unwrap();
    path.to_string_lossy().to_string()
}

fn decode_cache(folder_id: &str) -> DynamicImage {
    let path = folder_cover_cache_path(folder_id).expect("文件夹 ID 应合法");
    assert_eq!(path.file_name().unwrap(), FOLDER_COVER_FILE_NAME);
    let bytes = fs::read(&path).expect("缓存文件应存在");
    image::load_from_memory_with_format(&bytes, ImageFormat::Jpeg).expect("缓存应为可解码 JPEG")
}

fn pixel_at(image: &DynamicImage, x_ratio: f32, y_ratio: f32) -> Rgb<u8> {
    let rgb = image.to_rgb8();
    let x = ((rgb.width() as f32) * x_ratio) as u32;
    let y = ((rgb.height() as f32) * y_ratio) as u32;
    *rgb.get_pixel(x.min(rgb.width() - 1), y.min(rgb.height() - 1))
}

fn assert_color_close(pixel: Rgb<u8>, expected: [u8; 3], context: &str) {
    for channel in 0..3 {
        assert!(
            (pixel[channel] as i32 - expected[channel] as i32).abs() <= 14,
            "{}: 颜色应接近 {:?}，实际 {:?}",
            context,
            expected,
            pixel
        );
    }
}

#[test]
fn compose_cache_limits_size_and_splits_three_books_across_full_height() {
    let guard = serial_guard("compose");
    let folder = create_folder("合成夹".to_string()).unwrap();
    let red = write_solid_image(&guard.dir, "red", [220, 30, 30]);
    let green = write_solid_image(&guard.dir, "green", [30, 200, 30]);
    let blue = write_solid_image(&guard.dir, "blue", [30, 30, 210]);
    let book_a = write_txt(&guard.dir, "a", "甲。");
    let book_b = write_txt(&guard.dir, "b", "乙。");
    let book_c = write_txt(&guard.dir, "c", "丙。");

    let added = add_novel_to_folder(vec![book_a, book_b, book_c], folder.id.clone()).unwrap();
    assert_eq!(added.len(), 3);
    update_novel_cover(added[0].id.clone(), red).unwrap();
    update_novel_cover(added[1].id.clone(), green).unwrap();
    update_novel_cover(added[2].id.clone(), blue).unwrap();

    let cached = decode_cache(&folder.id);
    assert_eq!((cached.width(), cached.height()), (520, 800));
    assert!(cached.width().max(cached.height()) <= 800, "最长边不得超过 800px");
    // 3 本：三列各占 1/3，铺满整高
    assert_color_close(pixel_at(&cached, 1.0 / 6.0, 0.5), [220, 30, 30], "第 1 列");
    assert_color_close(pixel_at(&cached, 0.5, 0.5), [30, 200, 30], "第 2 列");
    assert_color_close(pixel_at(&cached, 5.0 / 6.0, 0.5), [30, 30, 210], "第 3 列");
    assert_color_close(pixel_at(&cached, 0.5, 0.95), [30, 200, 30], "三本应铺满整高");
}

#[test]
fn compose_cache_single_and_mixed_format_follow_actual_book_count() {
    let guard = serial_guard("compose_mixed");
    let folder = create_folder("单本夹".to_string()).unwrap();
    let red = write_solid_image(&guard.dir, "red_single", [220, 30, 30]);
    let txt = write_txt(&guard.dir, "single", "正文。");
    let added = add_novel_to_folder(vec![txt], folder.id.clone()).unwrap();
    update_novel_cover(added[0].id.clone(), red).unwrap();

    let cached = decode_cache(&folder.id);
    assert_color_close(pixel_at(&cached, 0.1, 0.1), [220, 30, 30], "单本左上铺满");
    assert_color_close(pixel_at(&cached, 0.9, 0.9), [220, 30, 30], "单本右下铺满");

    // 再加一本无封面的 TXT：实际 2 本 → 左右各半，右格占位
    let txt_extra = write_txt(&guard.dir, "mixed", "另一本。");
    add_novel_to_folder(vec![txt_extra], folder.id.clone()).unwrap();
    let cached = decode_cache(&folder.id);
    assert_color_close(pixel_at(&cached, 0.25, 0.5), [220, 30, 30], "混合格式第 1 格");
    assert_color_close(pixel_at(&cached, 0.75, 0.5), PLACEHOLDER, "无封面书籍保留占位格");
}

#[test]
fn content_mutations_invalidate_and_regenerate_folder_and_parent() {
    let guard = serial_guard("invalidate");
    let parent = create_folder("父夹".to_string()).unwrap();
    let child = create_child_folder("子夹".to_string(), parent.id.clone()).unwrap();
    let other = create_folder("目标夹".to_string()).unwrap();

    let colors = [[220, 30, 30], [30, 200, 30], [30, 30, 210]];
    let mut books = Vec::new();
    for (index, color) in colors.iter().enumerate() {
        let txt = write_txt(&guard.dir, &format!("b{}", index), "正文。");
        let cover = write_solid_image(&guard.dir, &format!("c{}", index), *color);
        let added = add_novel_to_folder(vec![txt], child.id.clone()).unwrap();
        update_novel_cover(added[0].id.clone(), cover).unwrap();
        books.push(added[0].id.clone());
    }
    let child_path = folder_cover_cache_path(&child.id).unwrap();
    let parent_path = folder_cover_cache_path(&parent.id).unwrap();
    assert!(child_path.is_file(), "子夹缓存应生成");
    assert!(parent_path.is_file(), "父夹缓存应汇总子树封面并生成");
    let child_before = fs::read(&child_path).unwrap();
    let parent_before = fs::read(&parent_path).unwrap();

    // 书籍封面变化 → 子夹与父夹都重新生成
    let yellow = write_solid_image(&guard.dir, "yellow", [220, 210, 30]);
    update_novel_cover(books[0].clone(), yellow).unwrap();
    let child_after_cover = fs::read(&child_path).unwrap();
    let parent_after_cover = fs::read(&parent_path).unwrap();
    assert_ne!(child_before, child_after_cover, "封面变化后子夹缓存应更新");
    assert_ne!(parent_before, parent_after_cover, "封面变化后父夹缓存应更新");

    // 批量移动：两本一起移出子夹 → 子夹失效（清空），父夹同步更新，目标夹生成
    let batch = move_novels_to_folder_batch(
        vec![books[1].clone(), books[2].clone()],
        Some(other.id.clone()),
    )
    .unwrap();
    assert_eq!(batch, vec![true, true]);
    assert!(child_path.is_file(), "子夹还剩一本书，缓存应保留");
    let child_after_batch = fs::read(&child_path).unwrap();
    assert_ne!(child_after_cover, child_after_batch, "批量移出后子夹缓存只应更新一次且内容变化");
    assert_ne!(parent_after_cover, fs::read(&parent_path).unwrap(), "父夹应随子夹内容变化更新");
    let other_path = folder_cover_cache_path(&other.id).unwrap();
    assert!(other_path.is_file(), "目标夹应生成缓存");

    // 删除子夹最后一本书 → 子夹与父夹都无有效封面，缓存被移除
    assert!(remove_novel(books[0].clone()).unwrap());
    assert!(!child_path.exists(), "子夹为空后缓存应失效删除");
    assert!(!parent_path.exists(), "父夹子树为空后缓存应失效删除");

    // 从目标夹移回一本到子夹 → 父子缓存重新生成
    assert!(move_novel_to_folder(books[1].clone(), Some(child.id.clone())).unwrap());
    assert!(child_path.is_file(), "移回后子夹缓存应重新生成");
    assert!(parent_path.is_file(), "移回后父夹缓存应重新生成");

    // 删除父夹：父夹缓存删除，子夹缓存仍保留
    assert!(delete_folder(parent.id.clone()).unwrap());
    assert!(!parent_path.exists(), "删除文件夹后自身缓存应删除");
    assert!(child_path.is_file(), "子夹未删除，缓存应保留");
}

#[test]
fn ensure_folder_covers_repairs_missing_cache_and_dedupes() {
    let guard = serial_guard("ensure");
    let parent = create_folder("补生成父夹".to_string()).unwrap();
    let child = create_child_folder("补生成子夹".to_string(), parent.id.clone()).unwrap();
    let red = write_solid_image(&guard.dir, "ensure_red", [220, 30, 30]);
    let txt = write_txt(&guard.dir, "ensure_book", "正文。");
    let added = add_novel_to_folder(vec![txt], child.id.clone()).unwrap();
    update_novel_cover(added[0].id.clone(), red).unwrap();

    let child_path = folder_cover_cache_path(&child.id).unwrap();
    assert!(child_path.is_file());
    // 模拟旧版本遗留/外部清理：缓存缺失且版本为 None
    fs::remove_file(&child_path).unwrap();
    assert!(folder_cover_cache_version(&child.id).is_none());

    // 客户端只请求子夹：按需补生成只补该夹，不隐式重算父夹
    let results = ensure_folder_covers(&[
        child.id.clone(),
        child.id.clone(),
        "../escape".to_string(),
        "ghost-folder".to_string(),
    ]);
    assert_eq!(results.len(), 3, "重复 id 应去重，非法/幽灵夹各自返回一次 None");
    assert_eq!(results[0].0, child.id);
    assert!(results[0].1.is_some(), "缺失缓存应被补生成并返回版本");
    assert_eq!(results[1].0, "../escape");
    assert!(results[1].1.is_none(), "非法 id 不得生成");
    assert_eq!(results[2].0, "ghost-folder");
    assert!(results[2].1.is_none(), "不存在的文件夹不得生成");
    assert!(child_path.is_file(), "按需补生成后缓存应存在");
    let cached = decode_cache(&child.id);
    assert_eq!((cached.width(), cached.height()), (520, 800));
    assert_eq!(
        folder_cover_cache_version(&child.id),
        results[0].1,
        "返回版本应与缓存文件一致"
    );
}

#[test]
fn bad_or_missing_covers_are_skipped_and_all_invalid_removes_cache() {
    let guard = serial_guard("bad_cover");
    let folder = create_folder("坏图夹".to_string()).unwrap();
    let good_red = write_solid_image(&guard.dir, "good_red", [220, 30, 30]);
    let good_green = write_solid_image(&guard.dir, "good_green", [30, 200, 30]);
    let bad_a = write_corrupt_image(&guard.dir, "bad_a");
    let bad_b = write_corrupt_image(&guard.dir, "bad_b");
    let bad_c = write_corrupt_image(&guard.dir, "bad_c");

    let mut books = Vec::new();
    for index in 0..3 {
        let txt = write_txt(&guard.dir, &format!("bad_book_{}", index), "正文。");
        let added = add_novel_to_folder(vec![txt], folder.id.clone()).unwrap();
        books.push(added[0].id.clone());
    }
    update_novel_cover(books[0].clone(), good_red).unwrap();
    update_novel_cover(books[1].clone(), bad_a).unwrap();
    update_novel_cover(books[2].clone(), good_green).unwrap();

    let cached = decode_cache(&folder.id);
    assert_color_close(pixel_at(&cached, 1.0 / 6.0, 0.5), [220, 30, 30], "第 1 格有效图");
    // 损坏封面被跳过，下一张有效图补位而不是留下破洞
    assert_color_close(pixel_at(&cached, 0.5, 0.5), [30, 200, 30], "第 2 格应顺延有效图");
    assert_color_close(pixel_at(&cached, 5.0 / 6.0, 0.5), PLACEHOLDER, "第 3 格占位");

    // 其余两张也变坏 → 没有可用封面，缓存移除
    update_novel_cover(books[0].clone(), bad_b).unwrap();
    update_novel_cover(books[2].clone(), bad_c).unwrap();
    let cache_path = folder_cover_cache_path(&folder.id).unwrap();
    assert!(!cache_path.exists(), "全部封面损坏时应移除缓存而不是写入占位图");

    // 封面文件被外部删除（缺失文件）同样不崩溃，按无有效封面降级
    let valid = write_solid_image(&guard.dir, "valid_again", [80, 80, 220]);
    update_novel_cover(books[0].clone(), valid).unwrap();
    assert!(cache_path.is_file());
    let cover_path = get_all_novels()
        .unwrap()
        .into_iter()
        .find(|novel| novel.id == books[0])
        .and_then(|novel| novel.cover_path)
        .expect("封面路径应存在");
    fs::remove_file(&cover_path).unwrap();
    assert!(regenerate_folder_cover(&folder.id).is_none());
    assert!(!cache_path.exists(), "封面文件缺失时应删除旧缓存");
}
