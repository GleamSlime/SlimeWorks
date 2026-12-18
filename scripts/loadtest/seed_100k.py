#!/usr/bin/env python3
"""在隔离临时目录生成 ~10 万条书籍数据 + 少量媒体集合，并写入节点存储。

- 全过程只写带隔离标记的临时目录；拒绝已有生产目录/家目录/系统目录。
- 封面只生成少量真实 PNG 复用，书籍正文是小体积真实 TXT（含章节标题与检索关键词）。
- 元数据通过独立 `cargo example`（rust/examples/loadtest_seed.rs）写入现有存储接口，
  不给 slime_node 增加任何生产后门。
"""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
from pathlib import Path
import secrets
import shutil
import socket
import struct
import subprocess
import sys
import time
import wave
import zlib

sys.path.insert(0, str(Path(__file__).resolve().parent))
from isolation import (  # noqa: E402
    ISOLATION_MARKER,
    IsolationError,
    create_isolation_root,
    default_home,
    default_production_roots,
    snapshot_production_state,
    validate_isolated_path,
)

SEARCH_KEYWORD = "压测关键词"
COVER_COUNT = 16
TOP_NAMES = ["玄幻", "都市", "科幻", "历史"]
MID_COUNT = 5
LEAF_COUNT = 5
AUTHORS = [
    "林远", "苏晴", "陈墨", "白舟", "青禾", "顾北辰", "沈星河", "陆知秋",
    "江晚", "叶青", "周明", "许安", "唐宁", "韩松", "程雪", "秦川",
]
TAG_POOL = ["玄幻", "科幻", "历史", "都市", "冒险", "悬疑", "成长", "热血", "治愈", "群像"]
PREFIXES = ["星海", "长夜", "归途", "远山", "雾港", "天亮", "回声", "北境"]
THEMES = ["远航与归乡", "旧城与新技术", "少年成长", "群像冒险", "失落文明", "侦探谜案"]


def png_bytes(width: int, height: int, seed: int) -> bytes:
    """用标准库生成一张真实可解码的 RGB PNG（小尺寸、可压缩）。"""
    r0 = (seed * 53) % 256
    g0 = (seed * 97 + 40) % 256
    b0 = (seed * 193 + 80) % 256
    rows = bytearray()
    for y in range(height):
        rows.append(0)  # filter type 0
        band = ((y * 4) // height) % 4
        for x in range(width):
            rows.extend(
                (
                    (r0 + x * 3 + band * 17) % 256,
                    (g0 + y * 2 + band * 11) % 256,
                    (b0 + (x ^ y) + band * 7) % 256,
                )
            )

    # 组装带长度与 CRC 的 PNG chunk。
    def chunk(tag: bytes, data: bytes) -> bytes:
        return (
            struct.pack("!I", len(data))
            + tag
            + data
            + struct.pack("!I", zlib.crc32(tag + data) & 0xFFFFFFFF)
        )

    header = struct.pack("!IIBBBBB", width, height, 8, 2, 0, 0, 0)
    return (
        b"\x89PNG\r\n\x1a\n"
        + chunk(b"IHDR", header)
        + chunk(b"IDAT", zlib.compress(bytes(rows), 9))
        + chunk(b"IEND", b"")
    )


# 将 Unix 时间戳格式化为 UTC ISO8601 字符串。
def iso_time(epoch_seconds: int) -> str:
    return time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime(epoch_seconds))


# 申请一个本机空闲端口。
def free_port() -> int:
    with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as sock:
        sock.bind(("127.0.0.1", 0))
        return int(sock.getsockname()[1])


# 生成三层测试文件夹结构及叶子文件夹列表。
def build_folders() -> tuple[list[dict], list[dict]]:
    folders: list[dict] = []
    leaves: list[dict] = []
    order = 0
    for t in range(len(TOP_NAMES)):
        top_id = f"lt_folder_t{t}"
        folders.append(
            {
                "id": top_id,
                "name": TOP_NAMES[t],
                "created_at": iso_time(1767225600 + order),
                "order": order,
                "parent_id": None,
            }
        )
        order += 1
        for m in range(MID_COUNT):
            mid_id = f"lt_folder_t{t}_m{m}"
            folders.append(
                {
                    "id": mid_id,
                    "name": f"{TOP_NAMES[t]}·主题{m:02d}",
                    "created_at": iso_time(1767225600 + order),
                    "order": order,
                    "parent_id": top_id,
                }
            )
            order += 1
            for l in range(LEAF_COUNT):
                leaf_id = f"lt_folder_t{t}_m{m}_l{l}"
                leaf = {
                    "id": leaf_id,
                    "name": f"{TOP_NAMES[t]}·主题{m:02d}·子类{l:02d}",
                    "created_at": iso_time(1767225600 + order),
                    "order": order,
                    "parent_id": mid_id,
                }
                folders.append(leaf)
                leaves.append(leaf)
                order += 1
    return folders, leaves


# 生成一段可被 ffprobe/音频解析识别的最小 PCM WAV，用于音乐、压缩与波形压测。
def write_wav(path: Path, duration: float, freq: float, rate: int = 8000) -> None:
    frames = max(1, int(rate * duration))
    samples = bytearray()
    for index in range(frames):
        value = int(12000 * math.sin(2 * math.pi * freq * index / rate))
        samples.extend(struct.pack("<h", value))
    with wave.open(str(path), "wb") as handle:
        handle.setnchannels(1)
        handle.setsampwidth(2)
        handle.setframerate(rate)
        handle.writeframes(bytes(samples))


# 在隔离媒体目录生成若干图片集合并返回媒体库根。
def generate_media(media_root: Path, cover_paths: list[Path], collections: int, items: int) -> Path:
    library_root = media_root / "media_library"
    library_root.mkdir(parents=True, exist_ok=True)
    for c in range(collections):
        collection_dir = library_root / f"col_{c:02d}"
        collection_dir.mkdir(parents=True, exist_ok=True)
        for j in range(items):
            source = cover_paths[(c * items + j) % len(cover_paths)]
            target = collection_dir / f"image_{j:02d}.png"
            shutil.copyfile(source, target)
    return library_root


# 生成音频/音乐/压缩/Markdown 等模块的代表性样本文件，全部位于隔离媒体根内。
def generate_module_assets(media_root: Path, cover_paths: list[Path]) -> dict[str, str]:
    av_dir = media_root / "av"
    music_dir = media_root / "music"
    compression_dir = media_root / "compression"
    markdown_dir = media_root / "markdown"
    for directory in (av_dir, music_dir, compression_dir, markdown_dir):
        directory.mkdir(parents=True, exist_ok=True)
    audio_file = av_dir / "sample.wav"
    write_wav(audio_file, 0.2, 440.0)
    for index in range(10):
        write_wav(music_dir / f"song_{index:02d}.wav", 0.05, 220.0 + index * 30)
    for index in range(12):
        write_wav(compression_dir / f"clip_{index:02d}.wav", 0.05, 330.0 + index * 20)
    markdown_image = markdown_dir / "image.png"
    shutil.copyfile(cover_paths[0], markdown_image)
    cue_path = music_dir / "sample.cue"
    cue_path.write_text(
        "PERFORMER \"Loadtest\"\n"
        "TITLE \"Loadtest Album\"\n"
        "FILE \"song_00.wav\" WAVE\n"
        "  TRACK 01 AUDIO\n"
        "    TITLE \"Track 01\"\n"
        "    PERFORMER \"Loadtest\"\n"
        "    INDEX 01 00:00:00\n"
        "  TRACK 02 AUDIO\n"
        "    TITLE \"Track 02\"\n"
        "    PERFORMER \"Loadtest\"\n"
        "    INDEX 01 00:01:00\n",
        encoding="utf-8",
    )
    return {
        "audio_path": str(audio_file.resolve()),
        "music_dir": str(music_dir.resolve()),
        "cue_path": str(cue_path.resolve()),
        "compression_dir": str(compression_dir.resolve()),
        "markdown_image": str(markdown_image.resolve()),
        "markdown_dir": str(markdown_dir.resolve()),
    }


# 生成指定数量书籍 TXT、元数据 JSONL 并返回章节数映射。
def generate_books(
    media_root: Path,
    leaves: list[dict],
    cover_paths: list[Path],
    count: int,
    books_jsonl: Path,
) -> dict[str, int]:
    base_epoch = 1767225600  # 2026-01-01T00:00:00Z
    chapter_counts: dict[str, int] = {}
    leaf_meta = []
    for index, leaf in enumerate(leaves):
        top = index // (MID_COUNT * LEAF_COUNT)
        mid = (index % (MID_COUNT * LEAF_COUNT)) // LEAF_COUNT
        leaf_idx = index % LEAF_COUNT
        leaf_meta.append((top, mid, leaf_idx, leaf))

    with books_jsonl.open("w", encoding="utf-8") as handle:
        for i in range(count):
            top, mid, leaf_idx, leaf = leaf_meta[i % len(leaf_meta)]
            relative = Path("books") / f"t{top}" / f"m{mid}" / f"l{leaf_idx}" / f"book_{i:06d}.txt"
            file_path = media_root / relative
            file_path.parent.mkdir(parents=True, exist_ok=True)

            chapter_count = 2 + ((i * 7) % 11)
            lines: list[str] = []
            for chapter in range(1, chapter_count + 1):
                body = (
                    f"第{chapter}章正文片段，记录第{i:06d}册在"
                    f"{TOP_NAMES[top]}世界里的冒险。"
                )
                if chapter == 2 and i % 2000 == 0:
                    body += f"本章包含{SEARCH_KEYWORD}标记。"
                # 搜索索引基准的确定性词频：1 字、2 字、3 字各一组，便于对账命中率
                if chapter == 1:
                    if i % 10 == 0:
                        body += "他握紧长剑。"
                    if i % 25 == 0:
                        body += "夜空星辰闪耀。"
                    if i % 125 == 0:
                        body += "星辰大海在前。"
                lines.append(f"第{chapter}章 星海第{i:06d}卷第{chapter}节\n{body}\n")
            content = "\n".join(lines).encode("utf-8")
            file_path.write_bytes(content)

            resolved_path = str(file_path.resolve())
            novel_id = hashlib.md5(resolved_path.encode("utf-8")).hexdigest()
            added = base_epoch + (i * 37) % (86400 * 320)
            modified = added + (i * 13) % 86400
            prefix = PREFIXES[i % len(PREFIXES)]
            theme = THEMES[i % len(THEMES)]
            tags = [TAG_POOL[(i + offset) % len(TAG_POOL)] for offset in range(2 + (i % 3))]
            tags = list(dict.fromkeys(tags))
            metadata = {
                "id": novel_id,
                "title": f"{prefix}纪事 第{i:06d}卷",
                "author": AUTHORS[i % len(AUTHORS)],
                "file_path": resolved_path,
                "format": "Txt",
                "file_size": len(content),
                "modified_at": iso_time(modified),
                "is_favorite": i % 19 == 0,
                "tags": tags,
                "added_at": iso_time(added),
                "progress": round(((i * 37) % 101) / 100.0, 2),
                "current_chapter_id": (
                    f"{novel_id}_chapter_0" if i % 4 == 0 else None
                ),
                "last_read_at": (
                    iso_time(modified + 1800) if i % 3 == 0 else None
                ),
                "cover_path": str(cover_paths[i % len(cover_paths)].resolve()),
                "folder_id": leaf["id"],
                "custom_order": (i % 1000) if i % 4 == 0 else None,
                "notes": f"简介：第{i:06d}册，主题是{theme}，共{chapter_count}章，适合交叉查询与搜索压测。",
            }
            handle.write(json.dumps(metadata, ensure_ascii=False) + "\n")
            chapter_counts[novel_id] = chapter_count
    return chapter_counts


# 调用已编译或通过 cargo 运行的 loadtest_seed 写入隔离数据。
def run_rust_seed(manifest_path: Path, seed_bin: Path | None) -> None:
    repo_root = Path(__file__).resolve().parents[2]
    if seed_bin is not None:
        command = [str(seed_bin), "--manifest", str(manifest_path)]
        env = dict(os.environ)
    else:
        cargo = shutil.which("cargo") or str(Path.home() / ".cargo/bin/cargo")
        command = [
            cargo,
            "run",
            "--release",
            "--locked",
            "--manifest-path",
            str(repo_root / "rust" / "Cargo.toml"),
            "--example",
            "loadtest_seed",
            "--",
            "--manifest",
            str(manifest_path),
        ]
        env = dict(os.environ)
        # 仅编译测试专用 seed example，运行期不访问漫画平台；release 链路要求这两个编译期变量。
        env.setdefault("MANGA_API_KEY", "loadtest-seed")
        env.setdefault("MANGA_SIGN_KEY", "loadtest-seed")
    result = subprocess.run(command, env=env, check=False)
    if result.returncode != 0:
        raise SystemExit(f"seed 工具执行失败，退出码 {result.returncode}")


# 解析参数、创建隔离目录并生成压测数据与节点配置。
def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--isolation-root", help="隔离根（默认在系统临时目录自动创建）")
    parser.add_argument("--count", type=int, default=100_000, help="书籍条数")
    parser.add_argument("--media-collections", type=int, default=20)
    parser.add_argument("--media-items-per-collection", type=int, default=6)
    parser.add_argument("--seed-bin", help="已编译的 loadtest_seed 可执行文件（可选）")
    parser.add_argument("--port", type=int, default=0, help="节点监听端口（默认自动选空闲端口）")
    parser.add_argument("--keep-intermediate", action="store_true", help="保留 JSONL 中间文件")
    args = parser.parse_args()
    if args.count < 1:
        parser.error("--count 必须大于 0")

    env = os.environ
    home = default_home(env)
    production_roots = default_production_roots(env, home)
    before_snapshot = snapshot_production_state(env)
    isolation_root = create_isolation_root(args.isolation_root, env=env)
    isolation_root = validate_isolated_path(
        isolation_root,
        role="--isolation-root",
        env=env,
        home=home,
        production_roots=production_roots,
    ).resolved

    data_dir = isolation_root / "data"
    media_root = isolation_root / "media"
    books_dir = media_root / "books"
    covers_dir = media_root / "covers"
    config_path = isolation_root / "node.json"
    state_path = isolation_root / "seed-state.json"
    for directory in (data_dir, media_root, books_dir, covers_dir):
        directory.mkdir(parents=True, exist_ok=True)

    started = time.time()
    cover_paths: list[Path] = []
    for index in range(COVER_COUNT):
        path = covers_dir / f"cover_{index:02d}.png"
        path.write_bytes(png_bytes(180, 270, index + 1))
        cover_paths.append(path)

    folders, leaves = build_folders()
    folders_jsonl = isolation_root / "folders.jsonl"
    with folders_jsonl.open("w", encoding="utf-8") as handle:
        for folder in folders:
            handle.write(json.dumps(folder, ensure_ascii=False) + "\n")

    books_jsonl = isolation_root / "books.jsonl"
    chapter_counts = generate_books(media_root, leaves, cover_paths, args.count, books_jsonl)
    chapter_counts_path = isolation_root / "chapter_counts.source.json"
    chapter_counts_path.write_text(
        json.dumps(chapter_counts, ensure_ascii=False), encoding="utf-8"
    )
    media_scan_root = generate_media(
        media_root,
        cover_paths,
        args.media_collections,
        args.media_items_per_collection,
    )
    module_assets = generate_module_assets(media_root, cover_paths)

    manifest_path = isolation_root / "seed-manifest.json"
    manifest = {
        "schema": 2,
        "isolation_root": str(isolation_root),
        "data_dir": str(data_dir),
        "media_root": str(media_root),
        "books_jsonl": str(books_jsonl),
        "folders_jsonl": str(folders_jsonl),
        "chapter_counts_json": str(chapter_counts_path),
        "media_scan_root": str(media_scan_root),
        "state_path": str(state_path),
        **module_assets,
    }
    manifest_path.write_text(json.dumps(manifest, ensure_ascii=False, indent=2), encoding="utf-8")

    port = args.port or free_port()
    auth = secrets.token_hex(24)
    node_config = {
        "host": "127.0.0.1",
        "port": port,
        "name": "loadtest-100k-isolated",
        "auth": auth,
        "data_dir": str(data_dir),
        "media_roots": [str(media_root)],
        "auto_update": False,
        "trusted_tls_termination": False,
    }
    config_path.write_text(
        json.dumps(node_config, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )
    os.chmod(config_path, 0o600)

    seed_bin = Path(args.seed_bin).resolve() if args.seed_bin else None
    run_rust_seed(manifest_path, seed_bin)

    if not state_path.is_file():
        raise SystemExit(f"seed 工具未产出状态文件: {state_path}")
    if not args.keep_intermediate:
        for path in (books_jsonl, folders_jsonl, chapter_counts_path, manifest_path):
            try:
                path.unlink()
            except OSError:
                pass

    after_snapshot = snapshot_production_state(env)
    if after_snapshot != before_snapshot:
        raise SystemExit("检测到生产目录状态变化，已中止（请检查隔离路径与脚本）")

    state = json.loads(state_path.read_text(encoding="utf-8"))
    state["node_config"] = str(config_path)
    state["data_dir"] = str(data_dir)
    state["media_root"] = str(media_root)
    # 搜索索引基准对账期望：确定性注入词频（章节标题含“星海”，故“星”命中全部书）
    def count_multiples(step: int) -> int:
        return 0 if args.count <= 0 else (args.count - 1) // step + 1

    state["search_expectations"] = {
        "剑": count_multiples(10),
        "星": args.count,
        "星辰": count_multiples(25),
        "星辰大": count_multiples(125),
        SEARCH_KEYWORD: count_multiples(2000),
    }
    state["production_guard"] = {
        "marker": str(isolation_root / ISOLATION_MARKER),
        "checked_roots": sorted(before_snapshot.keys()),
        "unchanged": after_snapshot == before_snapshot,
    }
    state_path.write_text(
        json.dumps(state, ensure_ascii=False, indent=2) + "\n", encoding="utf-8"
    )

    elapsed = time.time() - started
    print(f"隔离根: {isolation_root}")
    print(f"data-dir: {data_dir}")
    print(f"config: {config_path}")
    print(f"media-root: {media_root}")
    print(
        f"数据规模: books={args.count}, folders={len(folders)}, "
        f"media_collections={args.media_collections}, "
        f"media_items={args.media_collections * args.media_items_per_collection}, "
        f"cover_images={COVER_COUNT}, music_wav=10, compression_wav=12, module_assets=5"
    )
    print(f"生成耗时: {elapsed:.1f}s；生产目录状态未变化: {after_snapshot == before_snapshot}")
    print(f"压测命令: python3 scripts/loadtest/loadtest_node.py --data-dir {data_dir} --config {config_path} --label baseline")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except IsolationError as error:
        print(f"拒绝运行：{error}", file=sys.stderr)
        raise SystemExit(2)
