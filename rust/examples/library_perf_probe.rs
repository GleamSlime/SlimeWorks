use std::fs;
use std::net::SocketAddr;
use std::path::{Path, PathBuf};
use std::time::Instant;

use rust_lib_slime_works::node_server::{
    dispatch_action, NodeServerConfig, RequestContext,
};
use serde_json::json;

const BOOK_COUNT: usize = 300;
const CHAPTERS_PER_BOOK: usize = 20;
const PARAGRAPH_REPEAT: usize = 40;

fn make_content(index: usize) -> String {
    let mut text = String::new();
    text.push_str(&format!("书籍 {index} 简介\n\n"));
    for chapter in 1..=CHAPTERS_PER_BOOK {
        text.push_str(&format!("第{chapter}章 标题{chapter}\n"));
        for p in 0..PARAGRAPH_REPEAT {
            text.push_str(&format!(
                "这是第{chapter}章第{p}段正文，用于模拟网文长度与章节解析开销。\n"
            ));
        }
        text.push_str("\n");
    }
    text
}

fn build_library(root: &Path) -> Vec<PathBuf> {
    let _ = fs::remove_dir_all(root);
    fs::create_dir_all(root).unwrap();
    let mut paths = Vec::with_capacity(BOOK_COUNT);
    for index in 0..BOOK_COUNT {
        let path = root.join(format!("book_{index:04}.txt"));
        fs::write(&path, make_content(index)).unwrap();
        paths.push(path);
    }
    paths
}

fn main() {
    let mode = std::env::args().nth(1).unwrap_or_else(|| "full".to_string());
    let home = std::env::temp_dir().join(if mode == "empty" {
        "slime_library_perf_probe_empty_home"
    } else {
        "slime_library_perf_probe_home"
    });
    if mode != "cold" {
        let _ = fs::remove_dir_all(&home);
    }
    fs::create_dir_all(&home).unwrap();
    // 必须在首次访问 novel DB 之前重定向 HOME，避免碰到真实用户数据。
    std::env::set_var("HOME", &home);

    let root = std::env::temp_dir().join("slime_library_perf_probe_books");
    let paths: Vec<PathBuf> = if mode == "empty" {
        Vec::new()
    } else if mode == "cold" {
        (0..BOOK_COUNT)
            .map(|index| root.join(format!("book_{index:04}.txt")))
            .collect()
    } else {
        build_library(&root)
    };
    let total_bytes: u64 = paths
        .iter()
        .map(|p| fs::metadata(p).map(|m| m.len()).unwrap_or(0))
        .sum();
    println!(
        "PROBE|fixture|mode={mode}|books={}|chapters={CHAPTERS_PER_BOOK}|total_bytes={total_bytes}",
        paths.len()
    );

    if mode == "seed" || mode == "full" {
        let added = novel_reader::add_novel(
            paths
                .iter()
                .map(|p| p.to_string_lossy().into_owned())
                .collect(),
        )
        .expect("add_novel");
        assert_eq!(added.len(), BOOK_COUNT);
        let novels = novel_reader::get_all_novels().unwrap();
        println!("PROBE|library_count|{}", novels.len());
    }
    if mode == "seed" {
        return;
    }

    let runtime = tokio::runtime::Builder::new_current_thread()
        .enable_all()
        .build()
        .unwrap();
    let config = NodeServerConfig {
        host: "127.0.0.1".to_string(),
        port: 19999,
        name: "perf-probe".to_string(),
        ..NodeServerConfig::default()
    };
    let context = RequestContext::new("127.0.0.1:51234".parse::<SocketAddr>().unwrap());

    let started = Instant::now();
    let list_value = runtime
        .block_on(dispatch_action(
            "list_novels",
            json!({"with_cover": false}),
            &config,
            context,
        ))
        .expect("list_novels");
    let list_elapsed = started.elapsed();
    let list_json = serde_json::to_string(&list_value).unwrap();
    println!(
        "PROBE|list_novels|with_cover=false|count={}|json_bytes={}|elapsed_ms={}",
        list_value.as_array().map(|a| a.len()).unwrap_or(0),
        list_json.len(),
        list_elapsed.as_millis()
    );

    // 再次打开（进程内缓存/已初始化后的重复请求）。
    let started = Instant::now();
    let list_again_value = runtime
        .block_on(dispatch_action(
            "list_novels",
            json!({"with_cover": false}),
            &config,
            context,
        ))
        .expect("list_novels again");
    let list_again_elapsed = started.elapsed();
    println!(
        "PROBE|list_novels_again|with_cover=false|count={}|json_bytes={}|elapsed_ms={}",
        list_again_value.as_array().map(|a| a.len()).unwrap_or(0),
        serde_json::to_string(&list_again_value).unwrap().len(),
        list_again_elapsed.as_millis()
    );

    let started = Instant::now();
    let folders_value = runtime
        .block_on(dispatch_action(
            "list_novel_folders",
            json!({}),
            &config,
            context,
        ))
        .expect("list_novel_folders");
    let folders_elapsed = started.elapsed();
    println!(
        "PROBE|list_novel_folders|count={}|json_bytes={}|elapsed_ms={}",
        folders_value.as_array().map(|a| a.len()).unwrap_or(0),
        serde_json::to_string(&folders_value).unwrap().len(),
        folders_elapsed.as_millis()
    );
    if mode == "empty" {
        println!("PROBE|done");
        return;
    }
    if mode == "cold" {
        let novels = novel_reader::get_all_novels().unwrap();
        println!("PROBE|library_count|{}", novels.len());
    }

    // 旧首屏行为：本机对全部缺失书调用 get_novel_content（完整解析并按 FRB 序列化整本正文）。
    let started = Instant::now();
    let mut full_payload_bytes = 0usize;
    let mut full_max_book_bytes = 0usize;
    for path in &paths {
        let content =
            novel_reader::get_novel_content(path.to_string_lossy().into_owned()).expect("content");
        let serialized = serde_json::to_string(&content).unwrap();
        full_payload_bytes += serialized.len();
        full_max_book_bytes = full_max_book_bytes.max(serialized.len());
    }
    let full_elapsed = started.elapsed();
    println!(
        "PROBE|before_full_content_all|books={BOOK_COUNT}|elapsed_ms={}|payload_bytes={full_payload_bytes}|max_book_payload_bytes={full_max_book_bytes}",
        full_elapsed.as_millis()
    );

    // 仅解析不序列化（更接近旧节点 compute_chapter_counts 的逐本 parse 成本）。
    let started = Instant::now();
    let mut full_chapters = 0usize;
    for path in &paths {
        let content =
            novel_reader::get_novel_content(path.to_string_lossy().into_owned()).expect("content");
        full_chapters += content.chapters.len();
    }
    let full_parse_elapsed = started.elapsed();
    println!(
        "PROBE|before_full_parse_all|books={BOOK_COUNT}|chapters={full_chapters}|elapsed_ms={}",
        full_parse_elapsed.as_millis()
    );

    // 修复后：只统计章节数，不构造/传输正文。
    let started = Instant::now();
    let mut counted_total = 0i32;
    for path in &paths {
        counted_total += novel_reader::count_novel_chapters(path.to_string_lossy().into_owned())
            .expect("count");
    }
    let count_all_elapsed = started.elapsed();
    println!(
        "PROBE|after_lightweight_count_all|books={BOOK_COUNT}|chapters={counted_total}|elapsed_ms={}|payload_bytes={}",
        count_all_elapsed.as_millis(),
        BOOK_COUNT * std::mem::size_of::<i32>()
    );

    // 修复后首屏只补 16 本。
    let started = Instant::now();
    let mut first_open_sum = 0i32;
    for path in paths.iter().take(16) {
        first_open_sum += novel_reader::count_novel_chapters(path.to_string_lossy().into_owned())
            .expect("count");
    }
    let first_open_elapsed = started.elapsed();
    println!(
        "PROBE|after_first_open_budget_16|books=16|chapters={first_open_sum}|elapsed_ms={}|payload_bytes={}",
        first_open_elapsed.as_millis(),
        16 * std::mem::size_of::<i32>()
    );

    // 节点动作 compute_chapter_counts(limit=16) 的实际耗时与返回。
    let started = Instant::now();
    let compute_value = runtime
        .block_on(dispatch_action(
            "compute_chapter_counts",
            json!({"limit": 16}),
            &config,
            context,
        ))
        .expect("compute_chapter_counts");
    let compute_elapsed = started.elapsed();
    println!(
        "PROBE|node_compute_chapter_counts_limit_16|elapsed_ms={}|response_bytes={}|value={}",
        compute_elapsed.as_millis(),
        serde_json::to_string(&compute_value).unwrap().len(),
        compute_value
    );

    // 节点动作 compute_chapter_counts(limit=200/默认大值) 的剩余量与耗时（仅补到 200 本观察趋势）。
    let started = Instant::now();
    let compute_more = runtime
        .block_on(dispatch_action(
            "compute_chapter_counts",
            json!({"limit": 200}),
            &config,
            context,
        ))
        .expect("compute_chapter_counts");
    let compute_more_elapsed = started.elapsed();
    println!(
        "PROBE|node_compute_chapter_counts_limit_200|elapsed_ms={}|computed={}|remaining={}",
        compute_more_elapsed.as_millis(),
        compute_more["computed"],
        compute_more["remaining"]
    );

    println!("PROBE|done");
}
