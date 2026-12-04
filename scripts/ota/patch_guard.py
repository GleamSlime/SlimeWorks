#!/usr/bin/env python3
"""iOS OTA 补丁输入守卫。

只允许普通 Dart/UI 与 pubspec 已声明资源进入补丁。Rust、FRB、原生工程、
依赖锁、编译 defines 等变化必须发布新的完整安装包。
"""

from __future__ import annotations

import argparse
import dataclasses
import json
import pathlib
import re
import sys
from typing import Iterable

# 这些目录即使位于 lib/ 下，也属于代码生成/FFI 边界。
_BLOCKED_PREFIXES = (
    "rust/",
    "rust_builder/",
    "packages/slime_rust/",
    "ios/",
    "android/",
    "macos/",
    "windows/",
    "linux/",
    "web/",
)
_BLOCKED_FILES = {
    ".env",
    ".fvmrc",
    "pubspec.yaml",
    "pubspec.lock",
    "flutter_rust_bridge.yaml",
    "analysis_options.yaml",
    "flutter_patcher.yaml",
    "lib/core/build_info.dart",
    "ota-build-context.json",
}
_IGNORED_PREFIXES = (
    "test/",
    "integration_test/",
    "docs/",
    ".trae/",
    ".github/",
    "scripts/",
)


@dataclasses.dataclass
class GuardResult:
    allowed: bool
    blocked: list[str]
    deleted_assets: list[str]
    patch_inputs: list[str]
    ignored: list[str]
    mismatches: list[str] = dataclasses.field(default_factory=list)

    def as_dict(self) -> dict:
        return dataclasses.asdict(self)


def _is_registered_asset(path: str, registered_assets: Iterable[str]) -> bool:
    normalized = path.lstrip("./")
    for entry in registered_assets:
        entry = entry.strip().strip('"').rstrip("/")
        if not entry:
            continue
        if entry.endswith("/") or "." not in pathlib.PurePosixPath(entry).name:
            prefix = entry.rstrip("/") + "/"
            if normalized.startswith(prefix):
                return True
        elif normalized == entry:
            return True
    return False


def classify(
    changes: Iterable[tuple[str, str]],
    registered_assets: Iterable[str],
) -> GuardResult:
    blocked: list[str] = []
    deleted_assets: list[str] = []
    patch_inputs: list[str] = []
    ignored: list[str] = []

    for status, raw_path in changes:
        path = raw_path.replace("\\", "/")
        status = status.upper()
        if path in _BLOCKED_FILES or any(
            path.startswith(prefix) for prefix in _BLOCKED_PREFIXES
        ):
            blocked.append(path)
            continue
        if path.startswith(_IGNORED_PREFIXES):
            ignored.append(path)
            continue
        if path.startswith("lib/") and path.endswith(".dart"):
            if status == "D":
                # 删除 Dart 文件可能改变 import 图；工具会做完整编译，但删除
                # 被引用文件会直接失败。这里允许删除，由编译器给出最终结论。
                patch_inputs.append(path)
            else:
                patch_inputs.append(path)
            continue
        if _is_registered_asset(path, registered_assets):
            if status == "D":
                deleted_assets.append(path)
                blocked.append(path)
            else:
                patch_inputs.append(path)
            continue
        # 未识别的顶层文件、原生配置、资源声明等不能静默放行。
        blocked.append(path)

    return GuardResult(
        allowed=not blocked and not deleted_assets,
        blocked=sorted(set(blocked)),
        deleted_assets=sorted(set(deleted_assets)),
        patch_inputs=sorted(set(patch_inputs)),
        ignored=sorted(set(ignored)),
    )


def verify_context(expected: dict, actual: dict) -> GuardResult:
    # source_commit 是宿主流水线的来源证据；补丁必然包含新的修复提交，
    # 因此不要求它等于当前 checkout。其余字段才是必须复现的编译输入。
    required = (
        "version_code",
        "flutter_version",
        "defines_sha256",
        "build_info_sha256",
        "target",
    )
    missing_provenance = [
        key for key in ("source_commit",) if not expected.get(key)
    ]
    mismatches = [
        key
        for key in required
        if str(expected.get(key, "")) != str(actual.get(key, ""))
    ] + missing_provenance
    return GuardResult(
        allowed=not mismatches,
        blocked=[],
        deleted_assets=[],
        patch_inputs=[],
        ignored=[],
        mismatches=mismatches,
    )


def registered_assets_from_pubspec(text: str) -> list[str]:
    """提取 flutter.assets 下的目录/文件；足够覆盖本项目的简单 YAML。"""
    assets: list[str] = []
    in_flutter = False
    in_assets = False
    for line in text.splitlines():
        if re.match(r"^flutter:\s*$", line):
            in_flutter = True
            in_assets = False
            continue
        if in_flutter and line and not line.startswith(" "):
            in_flutter = False
            in_assets = False
        if not in_flutter:
            continue
        if re.match(r"^\s{2}assets:\s*$", line):
            in_assets = True
            continue
        if in_assets:
            if re.match(r"^\s{4}-\s+", line):
                value = re.sub(r"^\s{4}-\s+", "", line).strip()
                if value and not value.startswith("#"):
                    assets.append(value)
            elif line.strip() and not line.startswith(" "):
                in_assets = False
    return assets


def parse_name_status(text: str) -> list[tuple[str, str]]:
    changes = []
    for line in text.splitlines():
        if not line.strip():
            continue
        parts = line.split("\t")
        if len(parts) >= 2:
            # rename/copy 记录同时给 old/new；以新路径作为输入路径。
            changes.append((parts[0][0], parts[-1]))
    return changes


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--pubspec", default="pubspec.yaml")
    parser.add_argument("--name-status-file")
    parser.add_argument("--context-expected")
    parser.add_argument("--context-actual")
    parser.add_argument("--json", action="store_true")
    args = parser.parse_args()

    if args.context_expected and args.context_actual:
        expected = json.loads(pathlib.Path(args.context_expected).read_text())
        actual = json.loads(pathlib.Path(args.context_actual).read_text())
        result = verify_context(expected, actual)
        if not result.allowed:
            print(
                "OTA 编译上下文与宿主不一致: "
                + ", ".join(result.mismatches),
                file=sys.stderr,
            )
            return 2
        print("OTA 编译上下文一致")
        return 0

    if not args.name_status_file:
        parser.error("需要 --name-status-file 或上下文校验参数")
    pubspec = pathlib.Path(args.pubspec).read_text()
    assets = registered_assets_from_pubspec(pubspec)
    changes = parse_name_status(
        pathlib.Path(args.name_status_file).read_text()
    )
    result = classify(changes, assets)
    if args.json:
        print(json.dumps(result.as_dict(), ensure_ascii=False, indent=2))
    if not result.allowed:
        print("❌ 以下变化不能通过 Dart OTA 发布，请发布完整安装包：", file=sys.stderr)
        for path in result.blocked:
            print(f"  - {path}", file=sys.stderr)
        return 1
    print(
        f"✅ OTA 守卫通过：{len(result.patch_inputs)} 个 Dart/资源输入，"
        f"忽略 {len(result.ignored)} 个测试/文档/脚本文件"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
