#!/usr/bin/env python3
"""真实样本的隔离测试副本策略。

原则（PRD 5.1 / 6.2）：
- 来源目录只读，脚本只读取元数据和文件内容；
- 选择覆盖较全的代表样本，而不是复制整个 649 GiB 库；
- 大文件可在测试目录截取 30–90 秒片段；
- 测试前记录数量/大小/mtime/哈希，测试后核对来源未被改动；
- 每种源文件策略使用独立工作副本，绝不在 base 副本上做删除测试。
"""

from __future__ import annotations

import hashlib
import os
import shutil
from pathlib import Path
from typing import Any

from .common import (
    ToolError,
    assert_isolated_roots,
    copy_file_verified,
    ensure_dir,
    expand_path,
    human_size,
    load_json,
    now_iso,
    print_table,
    run_cmd,
    sha256_file,
    write_json,
)
from .probe import MediaInfo, ProbeError, classify

SELECTION_CONFIG = Path(__file__).resolve().parents[1] / "config" / "sample-selection.json"
DEFAULT_STRATEGIES = ["keep", "delete", "confirm", "over5", "trash"]


def _tree_entries(root: Path) -> dict[str, dict[str, Any]]:
    """只遍历，不跟随符号链接；记录普通文件的大小与 mtime。"""
    entries: dict[str, dict[str, Any]] = {}
    for current, dirs, files in os.walk(root, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in {".git", ".SlimeWorks", "node_modules"})
        base = Path(current)
        for name in sorted(files):
            path = base / name
            relative = path.relative_to(root).as_posix()
            try:
                stat = path.lstat()
            except OSError:
                continue
            if path.is_symlink():
                entries[relative] = {"type": "symlink", "size": 0, "mtime_ns": stat.st_mtime_ns}
            elif path.is_file():
                entries[relative] = {"type": "file", "size": stat.st_size, "mtime_ns": stat.st_mtime_ns}
    return entries


def snapshot_tree(root: Path) -> dict[str, Any]:
    entries = _tree_entries(root)
    digest = hashlib.sha256()
    total = 0
    for relative in sorted(entries):
        item = entries[relative]
        total += int(item["size"])
        digest.update(f"{relative}\0{item['type']}\0{item['size']}\0{item['mtime_ns']}\n".encode("utf-8"))
    return {
        "root": str(root),
        "file_count": len(entries),
        "total_size": total,
        "digest": digest.hexdigest(),
        "captured_at": now_iso(),
    }


def compare_snapshot(before: dict[str, Any], after: dict[str, Any]) -> list[str]:
    problems = []
    for key in ("file_count", "total_size", "digest"):
        if before.get(key) != after.get(key):
            problems.append(f"来源目录 {key} 变化：{before.get(key)} -> {after.get(key)}")
    return problems


def collect_candidates(source: Path, extensions: set[str], limit: int) -> tuple[list[dict[str, Any]], list[dict[str, str]]]:
    """递归收集扩展名候选并 ffprobe；损坏/非媒体单独记录。"""
    media: list[dict[str, Any]] = []
    skipped: list[dict[str, str]] = []
    seen = 0
    for current, dirs, files in os.walk(source, followlinks=False):
        dirs[:] = sorted(d for d in dirs if d not in {".git", ".SlimeWorks", "node_modules"})
        for name in sorted(files):
            if seen >= limit:
                return media, skipped
            path = Path(current) / name
            if path.is_symlink() or not path.is_file():
                continue
            suffix = path.suffix.lower()
            if suffix not in extensions:
                continue
            seen += 1
            try:
                info = classify(path)
            except (ProbeError, OSError) as error:
                skipped.append({"path": str(path.relative_to(source)), "reason": str(error)})
                continue
            if info.kind not in {"video", "audio"}:
                skipped.append({"path": str(path.relative_to(source)), "reason": f"kind={info.kind}"})
                continue
            media.append({"path": path, "relative": path.relative_to(source).as_posix(), "info": info})
            if seen % 50 == 0:
                print(f"  已探测 {seen} 个候选文件...")
    return media, skipped


def _features(info: MediaInfo) -> dict[str, Any]:
    return {
        "container": info.container,
        "video_codecs": info.video_codecs,
        "audio_codecs": info.audio_codecs,
        "width": info.width,
        "height": info.height,
        "channels": max(info.channels) if info.channels else 0,
        "video_bitrate": info.video_bitrate,
        "duration": info.duration,
        "size": info.size_bytes,
        "hdr": info.hdr,
        "rotation": info.rotation,
        "vfr": info.vfr,
        "multi_audio": info.multi_audio,
        "has_subtitles": info.has_subtitles,
        "has_chapters": info.has_chapters,
        "has_cover": info.has_cover,
        "audio_only": info.kind == "audio",
        "video_only": info.has_video and not info.has_audio,
        "video_any": info.has_video,
        "audio_any": info.has_audio,
    }


def match_bucket(features: dict[str, Any], match: dict[str, Any]) -> bool:
    """按声明式条件匹配一个覆盖桶；未知键直接报错，避免静默漏配。"""
    for key, value in match.items():
        if key == "container_any":
            if not any(str(item) in features["container"] for item in value):
                return False
        elif key == "video_codec_any":
            if not any(item in features["video_codecs"] for item in value):
                return False
        elif key == "audio_codec_any":
            if not any(item in features["audio_codecs"] for item in value):
                return False
        elif key == "min_height":
            if features["height"] < int(value):
                return False
        elif key == "max_height":
            if features["height"] > int(value):
                return False
        elif key == "min_width":
            if features["width"] < int(value):
                return False
        elif key == "min_channels":
            if features["channels"] < int(value):
                return False
        elif key == "min_video_bitrate_kbps":
            if features["video_bitrate"] < int(value) * 1000:
                return False
        elif key == "max_video_bitrate_kbps":
            if features["video_bitrate"] > int(value) * 1000:
                return False
        elif key == "min_duration":
            if features["duration"] < float(value):
                return False
        elif key == "max_duration":
            if features["duration"] > float(value):
                return False
        elif key == "min_size_mib":
            if features["size"] < int(value) * 1024 * 1024:
                return False
        elif key == "max_size_mib":
            if features["size"] > int(value) * 1024 * 1024:
                return False
        elif key in {"hdr", "rotation", "vfr", "multi_audio", "has_subtitles", "has_chapters", "has_cover", "audio_only", "video_only", "video_any", "audio_any"}:
            actual = features[key]
            if key in {"rotation", "vfr"}:
                actual = bool(actual)
            if bool(actual) != bool(value):
                return False
        else:
            raise ToolError(f"sample-selection.json 中存在未知匹配键：{key}")
    return True


def select_representatives(
    media: list[dict[str, Any]],
    config: dict[str, Any],
    budget_bytes: int,
    max_files: int,
) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    """先满足每个覆盖桶的最低数量，再用小文件补足样本数。"""
    selected: list[dict[str, Any]] = []
    selected_paths: set[str] = set()
    used = 0
    buckets = config.get("buckets") or []
    coverage = []

    for bucket in buckets:
        bucket_id = str(bucket.get("id"))
        target = int(bucket.get("min", 0))
        matched = [item for item in media if match_bucket(_features(item["info"]), bucket.get("match") or {})]
        matched.sort(key=lambda item: (item["info"].size_bytes, item["relative"]))
        picked = 0
        for item in matched:
            if picked >= target or len(selected) >= max_files:
                break
            if item["relative"] in selected_paths:
                picked += 1
                continue
            size = item["info"].size_bytes
            if used + size > budget_bytes:
                continue
            item["buckets"] = item.get("buckets", []) + [bucket_id]
            selected.append(item)
            selected_paths.add(item["relative"])
            used += size
            picked += 1
        coverage.append(
            {
                "id": bucket_id,
                "label": bucket.get("label", bucket_id),
                "target": target,
                "selected": picked,
                "ok": picked >= target,
            }
        )

    min_files = int(config.get("min_files", 0))
    remaining = [item for item in media if item["relative"] not in selected_paths]
    remaining.sort(key=lambda item: (item["info"].size_bytes, item["relative"]))
    for item in remaining:
        if len(selected) >= max_files or len(selected) >= min_files:
            break
        if used + item["info"].size_bytes > budget_bytes:
            continue
        selected.append(item)
        selected_paths.add(item["relative"])
        used += item["info"].size_bytes

    selected.sort(key=lambda item: item["relative"])
    return selected, coverage


def _clip_file(source: Path, dest: Path, seconds: int) -> None:
    """在测试目录内截取片段；只读来源，不修改源文件。"""
    ensure_dir(dest.parent)
    argv = [
        "ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y",
        "-ss", "0", "-t", str(seconds), "-i", str(source),
        "-map", "0", "-c", "copy", "-avoid_negative_ts", "make_zero",
        str(dest),
    ]
    run_cmd(argv, timeout=900)


def prepare_copy(
    source: Path,
    dest: Path,
    config: dict[str, Any],
    *,
    budget_gib: float | None = None,
    max_files: int | None = None,
    dry_run: bool = False,
    force: bool = False,
) -> dict[str, Any]:
    source = expand_path(source)
    dest = expand_path(dest)
    assert_isolated_roots(source, dest)
    budget = int((budget_gib if budget_gib is not None else float(config.get("budget_gib", 60))) * 1024**3)
    limit_files = int(max_files if max_files is not None else config.get("max_files", 80))
    extensions = {str(item).lower() for item in config.get("extensions") or []}
    if not extensions:
        raise ToolError("sample-selection.json 缺少 extensions")

    print(f"来源目录（只读）：{source}")
    print(f"测试目录：{dest}")
    print(f"预算：{human_size(budget)}，最多 {limit_files} 个文件")

    before = snapshot_tree(source)
    print(f"来源快照：{before['file_count']} 个文件，{human_size(before['total_size'])}")

    media, skipped = collect_candidates(source, extensions, int(config.get("probe_limit", 2000)))
    print(f"可处理候选：{len(media)}，跳过/损坏：{len(skipped)}")
    selected, coverage = select_representatives(media, config, budget, limit_files)

    unmet = [item for item in coverage if not item["ok"]]
    print(f"选中样本：{len(selected)} 个，共 {human_size(sum(item['info'].size_bytes for item in selected))}")
    if unmet:
        print("覆盖缺口：" + "、".join(f"{item['id']}({item['selected']}/{item['target']})" for item in unmet))

    if dry_run:
        rows = [(item["relative"], human_size(item["info"].size_bytes), item["info"].kind, ",".join(item.get("buckets", []))) for item in selected]
        print_table(rows, ["相对路径", "大小", "类型", "覆盖桶"])
        return {
            "dry_run": True,
            "source_root": str(source),
            "dest_root": str(dest),
            "source_snapshot": before,
            "selected": [
                {
                    "relative_path": item["relative"],
                    "size_bytes": item["info"].size_bytes,
                    "kind": item["info"].kind,
                    "buckets": item.get("buckets", []),
                    "probe": item["info"].to_summary(),
                }
                for item in selected
            ],
            "coverage": coverage,
            "unmet": [item["id"] for item in unmet],
            "skipped": skipped,
        }

    ensure_dir(dest)
    if force and (dest / "base").exists():
        shutil.rmtree(dest / "base")
    base_root = ensure_dir(dest / "base")
    clip_config = config.get("clip") or {}
    clip_enabled = bool(clip_config.get("enabled", True))
    clip_threshold = int(float(clip_config.get("threshold_gib", 4)) * 1024**3)
    clip_seconds = int(clip_config.get("seconds", 60))

    entries = []
    warnings = []
    for index, item in enumerate(selected, 1):
        source_path: Path = item["path"]
        relative = item["relative"]
        target = base_root / relative
        size = item["info"].size_bytes
        entry: dict[str, Any] = {
            "relative_path": relative,
            "source_size": size,
            "source_mtime_ns": source_path.stat().st_mtime_ns,
            "kind": item["info"].kind,
            "buckets": item.get("buckets", []),
            "probe": item["info"].to_summary(),
            "clipped": False,
        }
        try:
            if clip_enabled and size > clip_threshold:
                try:
                    _clip_file(source_path, target, clip_seconds)
                    entry["clipped"] = True
                    entry["clip_seconds"] = clip_seconds
                    entry["dest_size"] = target.stat().st_size
                    entry["sha256"] = sha256_file(target)
                    clipped_info = classify(target)
                    if clipped_info.kind != item["info"].kind:
                        raise ToolError(
                            f"截取后类型变化：{item['info'].kind} -> {clipped_info.kind}"
                        )
                except (ToolError, ProbeError) as error:
                    warnings.append(f"{relative} 截取失败，退回完整复制：{error}")
                    entry["sha256"] = copy_file_verified(source_path, target)
                    entry["dest_size"] = target.stat().st_size
            else:
                entry["sha256"] = copy_file_verified(source_path, target)
                entry["dest_size"] = target.stat().st_size
        except (ToolError, OSError) as error:
            warnings.append(f"{relative} 复制失败：{error}")
            entry["error"] = str(error)
            continue
        entries.append(entry)
        print(f"  [{index}/{len(selected)}] {relative} -> {human_size(entry['dest_size'])}")

    after = snapshot_tree(source)
    source_problems = compare_snapshot(before, after)
    if source_problems:
        raise ToolError("来源目录在复制过程中发生变化：" + "；".join(source_problems))

    manifest = {
        "schema": 1,
        "kind": "base-copy",
        "created_at": now_iso(),
        "source_root": str(source),
        "dest_root": str(dest),
        "base_root": str(base_root),
        "config": {
            "budget_gib": budget / 1024**3,
            "max_files": limit_files,
            "clip": {"enabled": clip_enabled, "threshold_gib": clip_threshold / 1024**3, "seconds": clip_seconds},
        },
        "source_snapshot_before": before,
        "source_snapshot_after": after,
        "entries": entries,
        "coverage": coverage,
        "unmet": [item["id"] for item in unmet],
        "skipped": skipped,
        "warnings": warnings,
    }
    manifest_path = dest / "manifests" / f"{before['captured_at'].replace(':', '').replace('+', '-')}-base.json"
    write_json(manifest_path, manifest)
    print(f"清单：{manifest_path}")
    return manifest


def verify_manifest(manifest: dict[str, Any], base_root: Path | None = None) -> list[str]:
    """逐项回读副本哈希，确认 base 副本没有被测试过程改动。"""
    root = base_root or Path(manifest["base_root"])
    problems = []
    for entry in manifest.get("entries") or []:
        path = root / entry["relative_path"]
        if not path.is_file():
            problems.append(f"副本缺失：{entry['relative_path']}")
            continue
        expected = entry.get("sha256")
        if expected and sha256_file(path) != expected:
            problems.append(f"副本哈希变化：{entry['relative_path']}")
    return problems


def stage_strategies(
    manifest: dict[str, Any],
    dest: Path,
    *,
    max_files: int = 6,
    max_file_mib: int = 256,
) -> dict[str, Any]:
    """为五种源文件策略各生成独立工作副本，删除测试只作用于这些副本。"""
    base_root = Path(manifest["base_root"])
    dest = expand_path(dest)
    if not base_root.is_dir():
        raise ToolError(f"base 副本目录不存在：{base_root}")
    config = load_json(SELECTION_CONFIG)
    strategies = config.get("strategies") or [{"id": name} for name in DEFAULT_STRATEGIES]
    candidates = [
        entry
        for entry in manifest.get("entries") or []
        if entry.get("dest_size", 0) <= max_file_mib * 1024 * 1024
    ]
    candidates.sort(key=lambda entry: (entry.get("dest_size", 0), entry["relative_path"]))
    picked: list[dict[str, Any]] = []
    for entry in candidates:
        picked.append(entry)
        if len(picked) >= max_files:
            break
    # 至少保留一个音频任务，便于验证音频策略分支。
    if not any(entry.get("kind") == "audio" for entry in picked):
        audio = next((entry for entry in candidates if entry.get("kind") == "audio"), None)
        if audio and audio not in picked:
            picked.append(audio)

    staged = {}
    problems = verify_manifest(manifest, base_root)
    if problems:
        raise ToolError("base 副本已损坏，拒绝生成策略副本：" + "；".join(problems))

    for strategy in strategies:
        strategy_id = str(strategy.get("id"))
        if strategy_id not in DEFAULT_STRATEGIES:
            raise ToolError(f"未知源文件策略：{strategy_id}")
        strategy_root = ensure_dir(dest / "strategies" / strategy_id)
        entries = []
        for entry in picked:
            source = base_root / entry["relative_path"]
            target = strategy_root / entry["relative_path"]
            digest = copy_file_verified(source, target)
            entries.append(
                {
                    "relative_path": entry["relative_path"],
                    "kind": entry.get("kind"),
                    "size_bytes": target.stat().st_size,
                    "sha256": digest,
                    "base_sha256": entry.get("sha256"),
                }
            )
        strategy_manifest = {
            "schema": 1,
            "kind": "strategy-copy",
            "strategy": strategy_id,
            "created_at": now_iso(),
            "base_root": str(base_root),
            "root": str(strategy_root),
            "entries": entries,
            "note": "该目录用于删除/回收站/二次确认测试，测试后不代表来源目录状态",
        }
        write_json(strategy_root / "strategy-manifest.json", strategy_manifest)
        staged[strategy_id] = strategy_manifest
        print(f"策略副本 {strategy_id}: {len(entries)} 个文件 -> {strategy_root}")
    return {"dest_root": str(dest), "strategies": staged}
