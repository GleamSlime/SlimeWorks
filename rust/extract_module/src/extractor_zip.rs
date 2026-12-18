/// 目录打包与体积统计。
///
/// 从 `extractor.rs` 拆出的 zip 打包与目录大小工具，供上传打包与节点侧复用。

use anyhow::{Context, Result};
use slime_logger::sw_info;
use std::fs::{self, File};
use std::path::Path;

use super::validate_entry_root;

/// 把 `src_dir` 整棵目录树打包成 zip 写入系统临时目录，返回 zip 的绝对路径。
///
/// 压缩包内所有条目都以 `entry_root` 为顶层目录名，节点端把包解压到目标目录下即可
/// 原样还原层级。刻意跳过 `.SlimeWorks`（本应用生成的邻近缩略图缓存）与 `.DS_Store`：
/// 把派生缓存搬给对方节点既白占带宽，又可能让对端把缓存文件当资源导入。
pub fn zip_directory_to_tmp(src_dir: &str, entry_root: &str) -> Result<String> {
    let root = Path::new(src_dir);
    anyhow::ensure!(root.is_dir(), "源目录不存在或不是目录: {}", src_dir);
    let entry_root = validate_entry_root(entry_root)?;

    let stamp = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .map(|d| d.as_millis())
        .unwrap_or(0);
    let zip_path = std::env::temp_dir().join(format!("sw_upload_{stamp}.zip"));
    let file =
        File::create(&zip_path).with_context(|| format!("创建压缩包失败: {}", zip_path.display()))?;

    let mut writer = zip::ZipWriter::new(std::io::BufWriter::new(file));
    let options = zip::write::SimpleFileOptions::default()
        .compression_method(zip::CompressionMethod::Deflated);
    // 顶层目录本身也要写进去：节点端解压后才有清晰的单根目录，
    // 不会把散落文件直接摊进目标目录
    writer.add_directory(entry_root.to_string(), options)?;
    zip_tree(&mut writer, root, entry_root, options, 0)?;
    // finish() 会消费 writer 并交还缓冲层；显式 into_inner() 才能拿到 flush 的 IO 错误，
    // 否则缓冲写失败会被 Drop 静默吞掉，留下一个损坏的 zip 继续往上传
    let buffered = writer.finish().context("写入压缩包索引失败")?;
    buffered
        .into_inner()
        .map_err(|e| anyhow::anyhow!("刷新压缩包缓冲失败: {}", e))?;

    Ok(zip_path.to_string_lossy().into_owned())
}

/// 递归把 `dir` 下的内容写入压缩包，条目名前缀为 `prefix`。
/// 限深只为防御异常深的目录树（以及被误配成的自引用软链结构）。
pub fn zip_tree<'a, W: std::io::Write + std::io::Seek>(
    writer: &mut zip::ZipWriter<W>,
    dir: &Path,
    prefix: &str,
    options: zip::write::SimpleFileOptions,
    depth: usize,
) -> Result<()> {
    const MAX_DEPTH: usize = 32;
    if depth >= MAX_DEPTH {
        sw_info!("[zip_directory] 目录层级超过 {} 层，后续内容跳过: {}", MAX_DEPTH, dir.display());
        return Ok(());
    }
    let mut sub_dirs = Vec::new();
    for entry in fs::read_dir(dir).with_context(|| format!("读取目录失败: {}", dir.display()))? {
        let entry = entry?;
        let name = entry.file_name().to_string_lossy().to_string();
        if name == ".SlimeWorks" || name == ".DS_Store" {
            continue;
        }
        let path = entry.path();
        // file_type() 不跟随软链，软链一律跳过：目录环会在递归里失控，
        // 而且对端拿到的也只是个指向它自己机器上不存在路径的链接
        if entry.file_type()?.is_symlink() {
            continue;
        }
        let item_prefix = format!("{prefix}/{name}");
        // 用 file_type 判定（不跟随软链）；上面已排除软链，这里语义等价但更明确
        if entry.file_type()?.is_dir() {
            writer.add_directory(&item_prefix, options)?;
            sub_dirs.push((path, item_prefix));
        } else if let Ok(mut content) = fs::File::open(&path) {
            writer.start_file(&item_prefix, options)?;
            std::io::copy(&mut content, writer)
                .with_context(|| format!("写入压缩包失败: {}", path.display()))?;
        }
    }
    for (sub_dir, sub_prefix) in sub_dirs {
        zip_tree(writer, &sub_dir, &sub_prefix, options, depth + 1)?;
    }
    Ok(())
}

pub fn get_dir_size(path: &str) -> Result<u64> {
    let p = Path::new(path);
    if !p.exists() {
        return Ok(0);
    }
    let mut total: u64 = 0;
    // 与 zip_tree/扫描同口径：限深 + 跳软链，防目录环栈溢出
    fn walk(dir: &Path, total: &mut u64, depth: usize) -> Result<()> {
        const MAX_DEPTH: usize = 32;
        if depth >= MAX_DEPTH {
            return Ok(());
        }
        for entry in std::fs::read_dir(dir)? {
            let entry = entry?;
            let Ok(file_type) = entry.file_type() else {
                continue;
            };
            if file_type.is_symlink() {
                continue;
            }
            let path = entry.path();
            if file_type.is_dir() {
                walk(&path, total, depth + 1)?;
            } else if let Ok(meta) = entry.metadata() {
                *total += meta.len();
            }
        }
        Ok(())
    }
    walk(p, &mut total, 0)?;
    Ok(total)
}

