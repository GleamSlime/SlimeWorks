#!/usr/bin/env python3
"""Dart/Rust 文件规模棘轮：新文件遵守上限，存量基线只降不升。"""

from __future__ import annotations

import argparse
from pathlib import Path
import sys

ROOT = Path(__file__).resolve().parents[2]
BASELINE = Path(__file__).with_name("file_size_baseline.txt")
TARGET = 800
HARD_LIMIT = 1500
SCAN_ROOTS = (Path("lib"), Path("rust"), Path("packages"))
GENERATED_SUFFIXES = (".g.dart", ".freezed.dart", ".gr.dart", ".config.dart")
GENERATED_PARTS = {
    "target", "build", ".dart_tool", "frb_generated", "generated",
}


def source_files() -> dict[str, int]:
    files = {}
    for root in SCAN_ROOTS:
        base = ROOT / root
        if not base.exists():
            continue
        for path in base.rglob("*"):
            if not path.is_file() or path.suffix not in {".dart", ".rs"}:
                continue
            relative = path.relative_to(ROOT)
            if any(part in GENERATED_PARTS for part in relative.parts):
                continue
            if path.name.endswith(GENERATED_SUFFIXES):
                continue
            if path.name.startswith("frb_generated"):
                continue
            try:
                with path.open("r", encoding="utf-8", errors="ignore") as handle:
                    count = sum(1 for _ in handle)
            except OSError as error:
                raise ValueError(f"无法读取 {relative}: {error}") from error
            files[relative.as_posix()] = count
    return files


def load_baseline() -> dict[str, int]:
    baseline = {}
    if not BASELINE.exists():
        return baseline
    for number, raw in enumerate(BASELINE.read_text(encoding="utf-8").splitlines(), 1):
        line = raw.strip()
        if not line or line.startswith("#"):
            continue
        try:
            count_text, path = line.split(maxsplit=1)
            count = int(count_text)
        except ValueError as error:
            raise ValueError(f"{BASELINE.name}:{number} 格式应为 '行数 路径'") from error
        if path in baseline:
            raise ValueError(f"基线存在重复路径: {path}")
        baseline[path] = count
    return baseline


def check(update: bool = False) -> int:
    current = source_files()
    baseline = load_baseline()
    errors = []
    warnings = []

    for path, count in current.items():
        allowed = baseline.get(path)
        if allowed is None:
            if count > HARD_LIMIT:
                errors.append(f"新文件 {path} 为 {count} 行，超过硬上限 {HARD_LIMIT}；请先拆分")
            elif count > TARGET:
                errors.append(f"新文件 {path} 为 {count} 行，超过目标 {TARGET}；请先拆分，确需保留须登记基线")
            continue

        if count > allowed:
            errors.append(f"{path} 从基线 {allowed} 行增至 {count} 行；存量文件只降不升")
        if count > HARD_LIMIT:
            warnings.append(f"{path} 为 {count} 行（硬上限 {HARD_LIMIT}，基线 {allowed}），列入最后重构")
        elif count > TARGET:
            warnings.append(f"{path} 为 {count} 行（目标 {TARGET}，基线 {allowed}）")

    missing = sorted(set(baseline) - set(current))
    for path in missing:
        warnings.append(f"基线文件已删除或排除：{path}，可从基线移除")

    if update:
        # 首次初始化允许登记全部存量；之后只能下调已有条目，不能给新文件开口子。
        initialized = not baseline
        retained = {
            path: count
            for path, count in current.items()
            if count > TARGET and (initialized or path in baseline)
        }
        lines = [
            "# 存量大文件基线：行数只降不升；低于等于 800 行后删除对应条目。",
            "# 新文件超过 800 行默认失败，不得通过登记基线绕过拆分。",
            f"# 格式：当前行数 路径；硬上限 {HARD_LIMIT} 的存量文件按重构计划消化。",
        ]
        lines.extend(f"{count} {path}" for path, count in sorted(retained.items()))
        BASELINE.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"已更新文件规模基线：{len(retained)} 个存量文件")
        return 0

    for message in warnings:
        print(f"::warning::{message}")
    for message in errors:
        print(f"::error::{message}", file=sys.stderr)
    if errors:
        print(f"文件规模检查失败：{len(errors)} 项；目标 {TARGET}，新文件硬上限 {HARD_LIMIT}", file=sys.stderr)
        return 1

    print(f"文件规模棘轮通过：{len(current)} 个源文件，{len(warnings)} 个存量大文件待逐步精简")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update-baseline", action="store_true", help="仅在首次登记或主动精简后更新基线")
    args = parser.parse_args()
    try:
        return check(update=args.update_baseline)
    except ValueError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
