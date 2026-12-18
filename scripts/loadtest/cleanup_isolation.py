#!/usr/bin/env python3
"""安全清理压测隔离目录：只删除带隔离标记、位于临时目录且不碰生产目录的根。"""

from __future__ import annotations

import argparse
from pathlib import Path
import shutil
import sys

from isolation import (
    IsolationError,
    default_home,
    default_production_roots,
    validate_isolated_path,
)


# 校验隔离根后递归删除，拒绝触碰生产目录。
def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--isolation-root", required=True, help="待清理的隔离根目录")
    args = parser.parse_args()

    env = None
    home = default_home()
    production_roots = default_production_roots(home=home)
    try:
        validated = validate_isolated_path(
            args.isolation_root,
            role="--isolation-root",
            production_roots=production_roots,
        )
        root = validated.marker_root
    except IsolationError as error:
        print(f"拒绝清理：{error}", file=sys.stderr)
        return 2
    print(f"清理隔离目录: {root}")
    shutil.rmtree(root)
    print("清理完成；生产目录与配置未触碰。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
