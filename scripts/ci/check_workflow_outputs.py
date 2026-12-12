#!/usr/bin/env python3
"""检查 workflow 中 needs.<job>.outputs 引用是否存在（仅标准库）。"""

from __future__ import annotations

from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parents[2]
WORKFLOWS = ROOT / ".github" / "workflows"
PATTERN = re.compile(r"needs\.([A-Za-z0-9_-]+)\.outputs\.([A-Za-z0-9_-]+)")
JOB = re.compile(r"^  ([A-Za-z0-9_-]+):\s*$")
OUTPUT = re.compile(r"^      ([A-Za-z0-9_-]+):\s*\$\{\{.*steps\.")


def parse_jobs(text: str) -> dict[str, set[str]]:
    jobs: dict[str, set[str]] = {}
    current = None
    in_outputs = False
    for line in text.splitlines():
        job_match = JOB.match(line)
        if job_match:
            current = job_match.group(1)
            jobs[current] = set()
            in_outputs = False
            continue
        if current is None:
            continue
        if line == "    outputs:":
            in_outputs = True
            continue
        if in_outputs and line.startswith("      "):
            output_match = OUTPUT.match(line)
            if output_match:
                jobs[current].add(output_match.group(1))
            continue
        if line and not line.startswith("      "):
            in_outputs = False
    return jobs


def main() -> int:
    errors = []
    checked = 0
    for path in sorted(WORKFLOWS.glob("*.yml")):
        text = path.read_text(encoding="utf-8")
        jobs = parse_jobs(text)
        for dependency, output in PATTERN.findall(text):
            checked += 1
            if dependency not in jobs:
                errors.append(f"{path.name} 引用不存在的 needs.{dependency}")
            elif output not in jobs[dependency]:
                errors.append(f"{path.name} 引用 {dependency} 未定义的 output {output}")

    if errors:
        for error in errors:
            print(f"::error::{error}", file=sys.stderr)
        return 1
    print(f"workflow needs.outputs 引用检查通过：{checked} 处")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
