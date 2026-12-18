//! 阅读器 Rust 侧性能探针（仅本地基准使用，不参与业务）。
//!
//! 用法：设置隔离 HOME 后执行
//! `cargo run -p novel_reader --release --example perf_probe -- <mode> <file> [args]`
//! 每次运行输出逐次耗时、分配次数与分配字节数，便于同机优化前后对比。

use std::alloc::{GlobalAlloc, Layout, System};
use std::hint::black_box;
use std::path::Path;
use std::sync::atomic::{AtomicU64, Ordering};
use std::time::{Duration, Instant};

use novel_reader::api::{
    get_app_data_dir, get_chapter_content, get_chapter_content_with_options, get_novel_content,
    search_in_novel,
};
use novel_reader::parser::{EpubParser, TxtParser};

struct CountingAlloc;

static ALLOC_COUNT: AtomicU64 = AtomicU64::new(0);
static ALLOC_BYTES: AtomicU64 = AtomicU64::new(0);
static DEALLOC_COUNT: AtomicU64 = AtomicU64::new(0);

unsafe impl GlobalAlloc for CountingAlloc {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        ALLOC_BYTES.fetch_add(layout.size() as u64, Ordering::Relaxed);
        System.alloc(layout)
    }

    unsafe fn dealloc(&self, ptr: *mut u8, layout: Layout) {
        DEALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        System.dealloc(ptr, layout)
    }

    unsafe fn realloc(&self, ptr: *mut u8, layout: Layout, new_size: usize) -> *mut u8 {
        ALLOC_COUNT.fetch_add(1, Ordering::Relaxed);
        ALLOC_BYTES.fetch_add(new_size as u64, Ordering::Relaxed);
        System.realloc(ptr, layout, new_size)
    }
}

#[global_allocator]
static GLOBAL: CountingAlloc = CountingAlloc;

fn reset_counters() {
    ALLOC_COUNT.store(0, Ordering::Relaxed);
    ALLOC_BYTES.store(0, Ordering::Relaxed);
    DEALLOC_COUNT.store(0, Ordering::Relaxed);
}

fn snapshot() -> (u64, u64) {
    (
        ALLOC_COUNT.load(Ordering::Relaxed),
        ALLOC_BYTES.load(Ordering::Relaxed),
    )
}

fn report(label: &str, elapsed: Duration, allocs: u64, bytes: u64, extra: &str) {
    println!(
        "{} ms={:.3} allocs={} bytes={} {}",
        label,
        elapsed.as_secs_f64() * 1000.0,
        allocs,
        bytes,
        extra
    );
}

fn median(values: &mut [f64]) -> f64 {
    values.sort_by(|a, b| a.partial_cmp(b).unwrap());
    values[values.len() / 2]
}

fn wait_epub_cache_ready(timeout: Duration) {
    let root = get_app_data_dir().join("novel_book_cache");
    let started = Instant::now();
    while started.elapsed() < timeout {
        if let Ok(entries) = std::fs::read_dir(&root) {
            for entry in entries.flatten() {
                let dir = entry.path();
                let name = entry.file_name().to_string_lossy().to_string();
                if name.starts_with(".tmp-") {
                    continue;
                }
                if dir.join(".ok").is_file()
                    && dir.join("search_text.json").is_file()
                    && dir.join("content_meta.json").is_file()
                {
                    // 等后台线程彻底收尾，避免预热写入污染后续耗时与分配统计。
                    std::thread::sleep(Duration::from_millis(150));
                    return;
                }
            }
        }
        std::thread::sleep(Duration::from_millis(20));
    }
}

fn run_parse_txt(path: &Path, reps: usize) {
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let content = TxtParser::parse(path).expect("parse txt");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        report(
            &format!("parse_txt rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!(
                "chapters={} chars={}",
                content.chapters.len(),
                content
                    .chapters
                    .iter()
                    .filter_map(|c| c.content.as_ref())
                    .map(|c| c.len())
                    .sum::<usize>()
            ),
        );
        black_box(content);
    }
}

fn run_parse_epub(path: &Path, reps: usize) {
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let content = EpubParser::parse(path).expect("parse epub");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        report(
            &format!("parse_epub rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("chapters={}", content.chapters.len()),
        );
        black_box(content);
    }
}

fn run_search(path: &Path, keyword: &str, reps: usize) {
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let matches = search_in_novel(path.to_string_lossy().into_owned(), keyword.to_string())
            .expect("search");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("search rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("matches={}", matches.len()),
        );
        black_box(matches);
    }
    println!("search median_ms={:.3}", median(&mut times));
}

fn run_chapter_hits_txt(path: &Path, reps: usize) {
    // 先触发一次整书解析填充内容 LRU，再量章节快路径 clone。
    let warm = get_chapter_content(path.to_string_lossy().into_owned(), 1).expect("warm chapter");
    black_box(warm);
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let chapter = get_chapter_content(path.to_string_lossy().into_owned(), 1).expect("chapter");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("chapter_hit_txt rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("bytes={}", chapter.len()),
        );
        black_box(chapter);
    }
    println!("chapter_hit_txt median_ms={:.3}", median(&mut times));
}

fn run_content_hit_txt(path: &Path, reps: usize) {
    // 首次解析并填充 LRU；同时生成 search_text.json，避免每次命中再启动预热线程。
    let _ = get_novel_content(path.to_string_lossy().into_owned()).expect("warm content");
    let _ = search_in_novel(path.to_string_lossy().into_owned(), "不存在".to_string());
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let content = get_novel_content(path.to_string_lossy().into_owned()).expect("content hit");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("content_hit_txt rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("chapters={}", content.chapters.len()),
        );
        black_box(content);
    }
    println!("content_hit_txt median_ms={:.3}", median(&mut times));
}

fn run_epub_chapter_cold(path: &Path, reps: usize) {
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let content = EpubParser::get_chapter_content_with_options(path, 2, false)
            .expect("epub chapter cold");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("epub_chapter_cold rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("bytes={}", content.len()),
        );
        black_box(content);
    }
    println!("epub_chapter_cold median_ms={:.3}", median(&mut times));
}

fn run_epub_chapter_disk(path: &Path, reps: usize) {
    let _ = get_novel_content(path.to_string_lossy().into_owned()).expect("warm epub content");
    wait_epub_cache_ready(Duration::from_secs(10));
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let chapter = get_chapter_content_with_options(
            path.to_string_lossy().into_owned(),
            2,
            false,
        )
        .expect("epub chapter disk");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("epub_chapter_disk rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("bytes={}", chapter.len()),
        );
        black_box(chapter);
    }
    println!("epub_chapter_disk median_ms={:.3}", median(&mut times));
}

fn run_epub_content_hit(path: &Path, reps: usize) {
    let _ = get_novel_content(path.to_string_lossy().into_owned()).expect("warm epub content");
    wait_epub_cache_ready(Duration::from_secs(10));
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let content = get_novel_content(path.to_string_lossy().into_owned()).expect("epub hit");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("epub_content_hit rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("chapters={}", content.chapters.len()),
        );
        black_box(content);
    }
    println!("epub_content_hit median_ms={:.3}", median(&mut times));
}

fn run_get_chapter_epub_cold_api(path: &Path, reps: usize) {
    let mut times = Vec::with_capacity(reps);
    for rep in 0..reps {
        reset_counters();
        let started = Instant::now();
        let chapter = get_chapter_content(path.to_string_lossy().into_owned(), 2)
            .expect("get_chapter_content epub");
        let elapsed = started.elapsed();
        let (allocs, bytes) = snapshot();
        times.push(elapsed.as_secs_f64() * 1000.0);
        report(
            &format!("epub_chapter_api_cold rep={}", rep),
            elapsed,
            allocs,
            bytes,
            &format!("bytes={}", chapter.len()),
        );
        black_box(chapter);
    }
    println!("epub_chapter_api_cold median_ms={:.3}", median(&mut times));
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    if args.len() < 3 {
        eprintln!("usage: perf_probe <mode> <file> [keyword] [reps]");
        std::process::exit(2);
    }
    let mode = args[1].as_str();
    let path = Path::new(&args[2]);
    let reps = args
        .get(4)
        .and_then(|v| v.parse::<usize>().ok())
        .or_else(|| args.get(3).and_then(|v| v.parse::<usize>().ok()))
        .unwrap_or(5);
    match mode {
        "parse-txt" => run_parse_txt(path, reps),
        "parse-epub" => run_parse_epub(path, reps),
        "search" => {
            let keyword = args.get(3).map(String::as_str).unwrap_or("星辰");
            run_search(path, keyword, reps);
        }
        "chapter-hit-txt" => run_chapter_hits_txt(path, reps),
        "content-hit-txt" => run_content_hit_txt(path, reps),
        "epub-chapter-cold" => run_epub_chapter_cold(path, reps),
        "epub-chapter-disk" => run_epub_chapter_disk(path, reps),
        "epub-content-hit" => run_epub_content_hit(path, reps),
        "epub-chapter-api-cold" => run_get_chapter_epub_cold_api(path, reps),
        other => {
            eprintln!("unknown mode: {}", other);
            std::process::exit(2);
        }
    }
}
