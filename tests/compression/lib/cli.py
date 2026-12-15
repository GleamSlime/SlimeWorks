#!/usr/bin/env python3
"""tests/compression 命令行入口；由 run.sh 调用。"""

from __future__ import annotations

import argparse
import os
import sys
from pathlib import Path

from . import acceptance, calibration, fixtures, isolation, real_matrix
from .common import die, expand_path, load_json, now_stamp


def _groups(value: str) -> set[str]:
    items = {part.strip() for part in value.split(",") if part.strip()}
    return items or {"core", "extended"}


def _presets(value: str | None) -> set[str] | None:
    if not value:
        return None
    return {part.strip() for part in value.split(",") if part.strip()} or None


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="tests/compression/run.sh",
        description="自适应压缩测试、校准与验收基础设施（不修改业务代码）",
    )
    sub = parser.add_subparsers(dest="command", required=True)

    fixture_parser = sub.add_parser("fixtures", help="生成合成媒体 fixture")
    fixture_parser.add_argument("--groups", default="core,extended", help="core,extended,optional 或 all")
    fixture_parser.add_argument("--out", help="输出目录；默认 tests/compression/fixtures/generated")
    fixture_parser.add_argument("--force", action="store_true", help="强制重新生成")
    fixture_parser.add_argument("--list", action="store_true", help="只列出 fixture 清单")

    accept_parser = sub.add_parser("accept", help="跑合成素材自动化验收")
    accept_parser.add_argument("--groups", default="core,extended", help="fixture 分组")
    accept_parser.add_argument("--work-dir", help="工作目录；默认 TMPDIR/slime_compression/accept/<时间戳>")
    accept_parser.add_argument("--force-fixtures", action="store_true", help="重新生成 fixture")
    accept_parser.add_argument("--keep", action="store_true", help="保留输出媒体便于排查")

    copy_parser = sub.add_parser("prepare-copy", help="从只读样本目录复制代表样本到隔离测试目录")
    copy_parser.add_argument("--source", help="默认读 SLIME_MEDIA_SAMPLE_ROOT")
    copy_parser.add_argument("--dest", help="默认读 SLIME_MEDIA_TEST_ROOT")
    copy_parser.add_argument("--budget-gib", type=float, help="测试副本预算（GiB）")
    copy_parser.add_argument("--max-files", type=int, help="最多复制文件数")
    copy_parser.add_argument("--dry-run", action="store_true", help="只输出选择结果，不复制")
    copy_parser.add_argument("--force", action="store_true", help="清空已有 base 副本后重来")

    calibrate_parser = sub.add_parser("calibrate", help="对 fixture 或真实测试副本跑候选参数矩阵")
    calibrate_parser.add_argument("--inputs", nargs="*", default=[], help="输入文件或目录")
    calibrate_parser.add_argument("--manifest", help="prepare-copy 生成的 base 清单")
    calibrate_parser.add_argument("--work-dir", help="输出目录；默认 TMPDIR/slime_compression/calibration/<时间戳>")
    calibrate_parser.add_argument("--presets", help="quality,speed,small,audio-quality")
    calibrate_parser.add_argument("--ladders", action="store_true", help="额外跑尺寸/码率组合（样本会成倍增加）")
    calibrate_parser.add_argument("--timeout", type=int, default=1800, help="单任务编码超时秒数")
    calibrate_parser.add_argument("--hash-source", action="store_true", help="前后校验来源内容哈希（大样本较慢）")
    calibrate_parser.add_argument("--dry-run", action="store_true", help="只打印 ffmpeg 参数")

    stage_parser = sub.add_parser("stage-strategies", help="为五种源文件策略生成独立副本")
    stage_parser.add_argument("--manifest", required=True, help="base 清单路径")
    stage_parser.add_argument("--dest", required=True, help="测试目录")
    stage_parser.add_argument("--max-files", type=int, default=6)
    stage_parser.add_argument("--max-file-mib", type=int, default=256)

    matrix_parser = sub.add_parser("real-matrix", help="本机真实样本验收准备与复核")
    matrix_parser.add_argument("--test-root", help="默认读 SLIME_MEDIA_TEST_ROOT")
    matrix_parser.add_argument("--manifest", help="默认取 manifests 下最新的 base 清单")
    matrix_parser.add_argument("--stage", action="store_true", default=True, help="生成五种策略副本（默认开启）")
    matrix_parser.add_argument("--no-stage", action="store_false", dest="stage")
    matrix_parser.add_argument("--calibrate", action="store_true", help="同时跑全量候选参数矩阵（耗时）")
    matrix_parser.add_argument("--verify", action="store_true", default=True, help="复核来源与副本（默认开启）")
    matrix_parser.add_argument("--no-verify", action="store_false", dest="verify")
    matrix_parser.add_argument("--max-files", type=int, default=6)
    matrix_parser.add_argument("--max-file-mib", type=int, default=256)

    return parser


def cmd_fixtures(args: argparse.Namespace) -> int:
    if args.list:
        for spec in fixtures.load_fixture_specs():
            print(f"{spec.get('group', 'core'):9s} {spec['id']:32s} {spec['path']}")
        return 0
    out = fixtures.fixture_out_dir(args.out)
    manifest = fixtures.generate(out, _groups(args.groups), force=args.force)
    print(f"fixture 目录：{out}")
    return 1 if manifest.get("failures") else 0


def cmd_accept(args: argparse.Namespace) -> int:
    summary = acceptance.run_acceptance(
        Path(args.work_dir).resolve() if args.work_dir else None,
        groups=_groups(args.groups),
        force_fixtures=args.force_fixtures,
        keep=args.keep,
    )
    return 1 if summary["counts"]["FAIL"] else 0


def cmd_prepare_copy(args: argparse.Namespace) -> int:
    source = args.source or os.environ.get("SLIME_MEDIA_SAMPLE_ROOT")
    dest = args.dest or os.environ.get("SLIME_MEDIA_TEST_ROOT")
    if not source or not dest:
        die("必须提供 --source/--dest，或设置 SLIME_MEDIA_SAMPLE_ROOT / SLIME_MEDIA_TEST_ROOT")
    config = load_json(isolation.SELECTION_CONFIG)
    isolation.prepare_copy(
        expand_path(source),
        expand_path(dest),
        config,
        budget_gib=args.budget_gib,
        max_files=args.max_files,
        dry_run=args.dry_run,
        force=args.force,
    )
    return 0


def cmd_calibrate(args: argparse.Namespace) -> int:
    if not args.inputs and not args.manifest:
        die("至少提供 --inputs 或 --manifest")
    source_root = None
    if args.manifest:
        manifest = load_json(Path(args.manifest).resolve())
        raw_source = manifest.get("source_root")
        if raw_source:
            source_root = Path(raw_source)
    inputs = calibration.load_inputs(args.inputs, args.manifest, limit=None, max_duration=None)
    work_dir = Path(args.work_dir).resolve() if args.work_dir else None
    if work_dir is None:
        from .common import default_tmp_root

        work_dir = default_tmp_root() / "calibration" / now_stamp()
    result = calibration.calibrate(
        inputs,
        calibration.load_config(),
        work_dir,
        preset_ids=_presets(args.presets),
        ladders=args.ladders,
        timeout=args.timeout,
        hash_source=args.hash_source,
        dry_run=args.dry_run,
        source_root=source_root,
    )
    if args.dry_run:
        return 0
    return 1 if result.get("failed") or result.get("source_problems") else 0


def cmd_stage(args: argparse.Namespace) -> int:
    manifest = load_json(Path(args.manifest).resolve())
    isolation.stage_strategies(
        manifest,
        Path(args.dest).resolve(),
        max_files=args.max_files,
        max_file_mib=args.max_file_mib,
    )
    return 0


def cmd_real_matrix(args: argparse.Namespace) -> int:
    root = args.test_root or os.environ.get("SLIME_MEDIA_TEST_ROOT")
    if not root:
        die("必须提供 --test-root，或设置 SLIME_MEDIA_TEST_ROOT")
    summary = real_matrix.run_real_matrix(
        Path(root),
        manifest_path=Path(args.manifest).resolve() if args.manifest else None,
        stage=args.stage,
        calibrate=args.calibrate,
        verify=args.verify,
        max_files=args.max_files,
        max_file_mib=args.max_file_mib,
    )
    problems = summary["source_problems"] + summary["base_problems"] + summary["strategy_problems"]
    return 1 if problems else 0


def main(argv: list[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)
    handlers = {
        "fixtures": cmd_fixtures,
        "accept": cmd_accept,
        "prepare-copy": cmd_prepare_copy,
        "calibrate": cmd_calibrate,
        "stage-strategies": cmd_stage,
        "real-matrix": cmd_real_matrix,
    }
    return handlers[args.command](args)


if __name__ == "__main__":
    sys.exit(main())
