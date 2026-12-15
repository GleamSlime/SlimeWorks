#!/usr/bin/env python3
"""真实样本验收矩阵：只在本机执行，负责生成隔离副本、清单和可回填证据骨架。"""

from __future__ import annotations

import os
from pathlib import Path
from typing import Any

from . import calibration, isolation
from .common import (
    ToolError,
    ensure_dir,
    expand_path,
    git_state,
    human_size,
    load_json,
    now_iso,
    now_stamp,
    render_template,
    sha256_file,
    tool_version,
    write_json,
    write_text,
)
from .probe import classify

CHECKLIST_TEMPLATE = Path(__file__).resolve().parents[1] / "templates" / "real-sample-checklist.md"


def find_latest_manifest(test_root: Path) -> Path:
    manifests = sorted((test_root / "manifests").glob("*-base.json"), key=lambda path: path.stat().st_mtime)
    if not manifests:
        raise ToolError(f"未找到 base 清单：{test_root}/manifests/*-base.json；请先运行 prepare-copy")
    return manifests[-1]


def _sample_table(manifest: dict[str, Any]) -> str:
    lines = [
        "| 样本 | 类型 | 体积 | 视频编码 | 音频编码 | 时长 | 覆盖桶 | 截取 |",
        "|---|---|---:|---|---|---:|---|---|",
    ]
    for entry in manifest.get("entries") or []:
        probe = entry.get("probe") or {}
        video = "/".join(probe.get("video_codecs") or []) or "—"
        audio = "/".join(probe.get("audio_codecs") or []) or "—"
        duration = probe.get("duration") or 0
        lines.append(
            f"| {entry['relative_path']} | {entry.get('kind', '—')} | {human_size(entry.get('dest_size', 0))} | "
            f"{video} | {audio} | {duration:.1f}s | {'、'.join(entry.get('buckets') or []) or '—'} | "
            f"{'是' if entry.get('clipped') else '否'} |"
        )
    return "\n".join(lines)


def _coverage_table(manifest: dict[str, Any]) -> str:
    lines = ["| 覆盖桶 | 目标 | 实际 | 状态 |", "|---|---:|---:|---|"]
    for item in manifest.get("coverage") or []:
        lines.append(
            f"| {item.get('label', item.get('id'))} | {item.get('target', 0)} | {item.get('selected', 0)} | "
            f"{'满足' if item.get('ok') else '缺口'} |"
        )
    return "\n".join(lines)


def _strategy_table(staged: dict[str, Any] | None, test_root: Path) -> str:
    lines = ["| 策略 | 目录 | 文件数 | 清单 |", "|---|---|---:|---|"]
    staged = staged or {}
    for strategy_id in isolation.DEFAULT_STRATEGIES:
        strategy_dir = test_root / "strategies" / strategy_id
        manifest_path = strategy_dir / "strategy-manifest.json"
        count = 0
        if manifest_path.exists():
            try:
                count = len(load_json(manifest_path).get("entries") or [])
            except (ToolError, OSError):
                count = 0
        lines.append(f"| {strategy_id} | {strategy_dir} | {count} | {manifest_path if manifest_path.exists() else '未生成'} |")
    return "\n".join(lines)


def _verify_strategy_copies(test_root: Path) -> list[str]:
    problems = []
    existing = 0
    for strategy_id in isolation.DEFAULT_STRATEGIES:
        manifest_path = test_root / "strategies" / strategy_id / "strategy-manifest.json"
        if not manifest_path.exists():
            continue
        existing += 1
        payload = load_json(manifest_path)
        root = Path(payload.get("root", ""))
        for entry in payload.get("entries") or []:
            path = root / entry["relative_path"]
            if not path.is_file():
                problems.append(f"{strategy_id}/{entry['relative_path']} 缺失")
                continue
            if entry.get("sha256") and sha256_file(path) != entry["sha256"]:
                problems.append(f"{strategy_id}/{entry['relative_path']} 哈希变化")
    if existing == 0:
        problems.append("未生成任何策略副本（可加 --stage）")
    return problems


def run_real_matrix(
    test_root: Path,
    *,
    manifest_path: Path | None = None,
    stage: bool = True,
    calibrate: bool = False,
    verify: bool = True,
    max_files: int = 6,
    max_file_mib: int = 256,
) -> dict[str, Any]:
    test_root = expand_path(test_root)
    if not test_root.is_dir():
        raise ToolError(f"测试目录不存在：{test_root}")
    manifest_file = manifest_path or find_latest_manifest(test_root)
    manifest = load_json(manifest_file)
    source_root = Path(manifest.get("source_root", ""))

    staged = None
    if stage:
        staged = isolation.stage_strategies(manifest, test_root, max_files=max_files, max_file_mib=max_file_mib)

    verify_lines = []
    base_problems = isolation.verify_manifest(manifest)
    verify_lines.append("base 副本哈希：" + ("一致" if not base_problems else "；".join(base_problems)))
    strategy_problems = _verify_strategy_copies(test_root) if verify else []
    verify_lines.append("策略副本：" + ("一致" if not strategy_problems else "；".join(strategy_problems)))
    source_problems = []
    if source_root.is_dir():
        source_problems = isolation.compare_snapshot(manifest.get("source_snapshot_before") or {}, isolation.snapshot_tree(source_root))
        verify_lines.append("来源目录：" + ("未变化" if not source_problems else "；".join(source_problems)))
    else:
        verify_lines.append("来源目录：当前不可用，跳过来源快照复核")

    calibration_result = None
    if calibrate:
        inputs = calibration.load_inputs([], str(manifest_file), limit=None, max_duration=None)
        calibration_result = calibration.calibrate(
            inputs,
            calibration.load_config(),
            test_root / "work" / f"calibration-{now_stamp()}",
            preset_ids=None,
            timeout=1800,
            hash_source=False,
            source_root=source_root if source_root.is_dir() else None,
        )

    values = {
        "GENERATED_AT": now_iso(),
        "TEST_ROOT": str(test_root),
        "SAMPLE_ROOT": str(source_root) if source_root else "未记录",
        "BASE_MANIFEST": str(manifest_file),
        "SAMPLE_TABLE": _sample_table(manifest),
        "COVERAGE_TABLE": _coverage_table(manifest),
        "STRATEGY_TABLE": _strategy_table(staged, test_root),
        "VERIFY_RESULT": "\n".join(f"- {line}" for line in verify_lines),
        "COMMIT": git_state()["commit"],
        "FFMPEG": tool_version("ffmpeg"),
    }
    template = CHECKLIST_TEMPLATE.read_text(encoding="utf-8")
    rendered, unresolved = render_template(template, values)
    if unresolved:
        raise ToolError("真实样本清单模板存在未替换占位符：" + "、".join(unresolved))
    output = test_root / "real-matrix-checklist.md"
    write_text(output, rendered)
    summary = {
        "schema": 1,
        "created_at": now_iso(),
        "test_root": str(test_root),
        "manifest": str(manifest_file),
        "checklist": str(output),
        "source_problems": source_problems,
        "base_problems": base_problems,
        "strategy_problems": strategy_problems,
        "calibration": calibration_result,
    }
    write_json(test_root / "real-matrix-summary.json", summary)
    print(f"清单：{output}")
    print("来源目录：" + ("未变化" if not source_problems else "；".join(source_problems)))
    print("base 副本：" + ("一致" if not base_problems else "；".join(base_problems)))
    if strategy_problems:
        print("策略副本异常：" + "；".join(strategy_problems))
    if calibration_result:
        print(f"校准报告：{calibration_result['report']}")
    return summary
