#!/usr/bin/env python3
"""调整 flutter_patcher 对大型应用 baseline 元数据的体积上限。

flutter_patcher 1.1.3 将所有 baseline JSON 限制为 64 MiB。SlimeWorks 的
interface_detailed.json 约 71.3 MB，并非损坏或重复键，因此在 CI 的临时
pub cache 中仅放宽这一处元数据上限。不修改补丁签名、归档或设备端限制。

这是上游支持可配置上限前的受控兼容层；每次运行都必须匹配唯一原文，
插件升级后若文本变化会直接失败，避免静默漏补丁。
"""

from __future__ import annotations

import argparse
import pathlib
import sys

LIMIT_OLD = "await File(path).length() <= 64 * 1024 * 1024"
LIMIT_NEW = "await File(path).length() <= 256 * 1024 * 1024"


def patch_manifest(path: pathlib.Path) -> bool:
    text = path.read_text(encoding="utf-8")
    if LIMIT_NEW in text and LIMIT_OLD not in text:
        return False
    count = text.count(LIMIT_OLD)
    if count != 1:
        raise RuntimeError(
            f"{path}: 期望唯一 baseline JSON 64 MiB 限制，实际 {count} 处；"
            "请重新评估 flutter_patcher 版本"
        )
    path.write_text(text.replace(LIMIT_OLD, LIMIT_NEW, 1), encoding="utf-8")
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("manifest", type=pathlib.Path)
    args = parser.parse_args()
    changed = patch_manifest(args.manifest)
    print(
        "flutter_patcher baseline JSON 上限已调整为 256 MiB"
        if changed
        else "flutter_patcher 已使用 256 MiB 上限"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError) as exc:
        print(f"patch_patcher: {exc}", file=sys.stderr)
        raise SystemExit(1)
