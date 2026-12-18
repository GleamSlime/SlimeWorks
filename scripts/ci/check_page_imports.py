#!/usr/bin/env python3
"""page 层禁止直接 import slime_rust：存量按基线，新增一律拒绝。

页面只该拿 UI 数据（GetX/GetIt 里的 service、viewmodel），Rust FFI 调用属于
业务层。页面直连 `package:slime_rust/...` 的后果是：节点模式下这条调用链绕开
`NodeSettingsService` 直接打本机 FFI，同一功能出现两份实现、两条路径。

存量已经长在页面里，短时间拆不完，因此按文件登记基线：基线内的文件只许减少
导入行数，任何新文件出现 `slime_rust` 导入直接失败。
"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
BASELINE = Path(__file__).with_name("page_rust_import_baseline.txt")
SCAN_ROOT = Path("lib/pages")
IMPORT_PATTERN = re.compile(r"^\s*(?:import|export)\s+['\"]package:slime_rust/")


def import_counts() -> dict[str, int]:
    base = ROOT / SCAN_ROOT
    if not base.exists():
        return {}
    counts = {}
    for path in sorted(base.rglob("*.dart")):
        try:
            with path.open("r", encoding="utf-8", errors="ignore") as handle:
                count = sum(1 for line in handle if IMPORT_PATTERN.match(line))
        except OSError as error:
            raise ValueError(f"无法读取 {path.relative_to(ROOT)}: {error}") from error
        if count:
            counts[path.relative_to(ROOT).as_posix()] = count
    return counts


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
            raise ValueError(f"{BASELINE.name}:{number} 格式应为 '导入行数 路径'") from error
        if path in baseline:
            raise ValueError(f"基线存在重复路径: {path}")
        baseline[path] = count
    return baseline


def check(update: bool = False) -> int:
    current = import_counts()
    baseline = load_baseline()
    errors: list[str] = []
    warnings: list[str] = []

    for path, count in current.items():
        allowed = baseline.get(path)
        if allowed is None:
            errors.append(
                f"新增 {path} 直接 import package:slime_rust（{count} 行）；"
                "页面层请改用 service/viewmodel，Rust 调用留在业务层"
            )
            continue
        if count > allowed:
            errors.append(f"{path} 的 slime_rust 导入从基线 {allowed} 行增至 {count} 行；存量只降不升")

    for path in sorted(set(baseline) - set(current)):
        warnings.append(f"基线文件已清理或删除：{path}，可从基线移除")

    if update:
        if not baseline:
            # 首次登记允许一次性收录存量；之后只能下调，不能给新文件开口子。
            retained = dict(current)
        else:
            retained = {
                path: count
                for path, count in current.items()
                if path in baseline and count <= baseline[path]
            }
        lines = [
            "# page 层 slime_rust 导入基线：只降不升；清理到 0 行后删除对应条目。",
            "# 新文件出现 package:slime_rust 导入一律失败，不得通过登记基线绕过。",
            "# 格式：导入行数 路径",
        ]
        lines.extend(f"{count} {path}" for path, count in sorted(retained.items()))
        BASELINE.write_text("\n".join(lines) + "\n", encoding="utf-8")
        print(f"已更新 page 导入基线：{len(retained)} 个存量文件")
        return 0

    for message in warnings:
        print(f"::warning::{message}")
    for message in errors:
        print(f"::error::{message}", file=sys.stderr)
    if errors:
        print(f"page 层 slime_rust 导入检查失败：{len(errors)} 项", file=sys.stderr)
        return 1

    print(f"page 层 slime_rust 导入基线通过：{len(current)} 个存量文件，无新增")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--update-baseline", action="store_true", help="仅在首次登记或主动清理后更新基线")
    args = parser.parse_args()
    try:
        return check(update=args.update_baseline)
    except ValueError as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
