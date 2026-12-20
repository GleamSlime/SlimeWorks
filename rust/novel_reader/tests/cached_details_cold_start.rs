//! 冷启动直接解析已缓存书籍详情的集成测试。
//!
//! 远程模式/冷启动可能从未调用过本机书库接口，小说相关数据表尚未绑定；
//! 此时打开已缓存书籍详情不能因附属的阅读时长表未绑定而失败。
//! 集成测试是独立进程，在首次调用 api 前把 HOME 重定向到临时目录。

use serde_json::Value;

#[test]
fn cold_start_cached_details_parses_without_prior_library_call() {
    let base = std::env::temp_dir().join(format!(
        "novel_cached_details_cold_start_{}",
        std::process::id()
    ));
    let home = base.join("home");
    let books = base.join("books");
    let _ = std::fs::remove_dir_all(&base);
    std::fs::create_dir_all(&home).expect("创建隔离 HOME 失败");
    std::fs::create_dir_all(&books).expect("创建测试目录失败");
    std::env::set_var("HOME", &home);
    #[cfg(target_os = "windows")]
    {
        std::env::set_var("LOCALAPPDATA", &home);
        std::env::set_var("APPDATA", &home);
    }

    let book_path = books.join("cached.txt");
    std::fs::write(
        &book_path,
        "第一章\n探索星海的旅人 abcd\n第二章\n继续远航",
    )
    .expect("写入缓存书籍失败");

    let result = novel_reader::api::get_cached_novel_details(
        "remote:node-a:raw-1".to_string(),
        book_path.to_string_lossy().into_owned(),
        "txt".to_string(),
    );

    let _ = std::fs::remove_dir_all(&base);
    let raw = result.expect("冷启动解析已缓存书籍详情不应失败");
    let details: Value = serde_json::from_str(&raw).expect("详情应为合法 JSON");
    assert_eq!(details["novel_id"], "remote:node-a:raw-1");
    assert_eq!(details["reading_seconds"], 0);
    assert_eq!(details["chapter_count"], 2);
    assert!(details["word_count"].as_u64().unwrap() > 0);
}
