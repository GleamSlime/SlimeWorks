#!/usr/bin/env python3
"""生成并校验 CI 发布产物的 SHA-256 清单。"""

from __future__ import annotations

import argparse
import fnmatch
import hashlib
import json
import os
from pathlib import Path
import sys

SCHEMA_VERSION = 1

# Windows runner 的 Git Bash 可能使用 cp1252，无法输出中文日志。
for stream in (sys.stdout, sys.stderr):
    stream.reconfigure(encoding="utf-8", errors="replace")


def file_digest(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


def artifact_files(
    root: Path,
    patterns: list[str],
    exclude: list[str] | None = None,
) -> list[Path]:
    files = []
    for path in root.rglob("*"):
        if not path.is_file() or path.is_symlink():
            continue
        if exclude and any(fnmatch.fnmatch(path.name, pattern) for pattern in exclude):
            continue
        if any(fnmatch.fnmatch(path.name, pattern) for pattern in patterns):
            files.append(path)
    return sorted(files, key=lambda item: item.relative_to(root).as_posix())


def create_manifest(args: argparse.Namespace) -> int:
    root = args.root.resolve()
    if not root.is_dir():
        raise ValueError(f"产物目录不存在: {root}")
    files = artifact_files(root, args.include, getattr(args, "exclude", None))
    if not files:
        raise ValueError(f"未找到匹配 {args.include} 的产物: {root}")

    names = [path.name for path in files]
    duplicates = sorted({name for name in names if names.count(name) > 1})
    if duplicates:
        raise ValueError(f"产物存在重名文件，无法按文件名校验: {', '.join(duplicates)}")

    payload = {
        "schema": SCHEMA_VERSION,
        "files": {path.name: file_digest(path) for path in files},
    }
    content = (json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n").encode()
    output = args.output or root / f"{args.name}.sha256.json"
    output.parent.mkdir(parents=True, exist_ok=True)
    output.write_bytes(content)
    manifest_digest = hashlib.sha256(content).hexdigest()

    if args.github_output:
        with Path(args.github_output).open("a", encoding="utf-8") as handle:
            handle.write(f"digest={manifest_digest}\n")

    print(f"已生成 {output}：{len(files)} 个文件，清单 SHA-256 {manifest_digest}")
    return 0


def expected_digests(values: list[str]) -> dict[str, str]:
    expected = {}
    for value in values:
        name, separator, digest = value.partition("=")
        digest = digest.lower()
        if not separator or not name or len(digest) != 64 or any(c not in "0123456789abcdef" for c in digest):
            raise ValueError(f"期望清单格式应为 name=<64 位 SHA-256>: {value}")
        if name in expected and expected[name] != digest:
            raise ValueError(f"清单 {name} 存在冲突的期望摘要")
        expected[name] = digest
    return expected


def safe_entry(root: Path, relative: str) -> Path:
    path = Path(relative)
    if path.is_absolute() or ".." in path.parts or len(path.parts) != 1:
        raise ValueError(f"清单包含非法文件名: {relative}")
    target = (root / path).resolve()
    if target.parent != root.resolve():
        raise ValueError(f"清单路径越过目录: {relative}")
    return target


def artifact_index(root: Path) -> dict[str, Path]:
    index = {}
    for path in root.rglob("*"):
        if not path.is_file() or path.name.endswith(".sha256.json"):
            continue
        if path.is_symlink():
            raise ValueError(f"下载产物包含符号链接: {path}")
        if path.name in index:
            raise ValueError(f"下载目录存在重名产物: {path.name}")
        index[path.name] = path
    return index


def verify_manifest(path: Path, expected: str | None, index: dict[str, Path] | None = None) -> int:
    raw = path.read_bytes()
    if expected and hashlib.sha256(raw).hexdigest() != expected:
        raise ValueError(f"清单摘要不匹配: {path}")

    data = json.loads(raw)
    if data.get("schema") != SCHEMA_VERSION:
        raise ValueError(f"不支持的清单版本: {path}")
    entries = data.get("files")
    if not isinstance(entries, dict) or not entries:
        raise ValueError(f"清单没有产物条目: {path}")

    if index is None:
        index = artifact_index(path.parent.resolve())
    for relative, recorded in entries.items():
        if not isinstance(relative, str) or not isinstance(recorded, str):
            raise ValueError(f"清单条目格式错误: {relative}")
        safe_entry(path.parent, relative)
        target = index.get(relative)
        if target is None:
            raise ValueError(f"产物缺失: {relative}")
        actual = file_digest(target)
        if actual != recorded.lower():
            raise ValueError(f"产物 SHA-256 不匹配: {relative}")
    print(f"校验通过 {path.name}：{len(entries)} 个文件")
    return len(entries)


def verify_manifests(args: argparse.Namespace) -> int:
    root = args.root.resolve()
    manifests = sorted(root.rglob("*.sha256.json"))
    if not manifests:
        raise ValueError(f"未找到任何 *.sha256.json: {root}")

    by_name = {}
    for path in manifests:
        name = path.name.removesuffix(".sha256.json")
        if name in by_name:
            raise ValueError(f"存在同名产物清单: {name}")
        by_name[name] = path

    expected = expected_digests(args.expected)
    selected = sorted(expected) if expected else sorted(by_name)
    missing = sorted(set(selected) - set(by_name))
    if missing:
        raise ValueError(f"缺少期望的产物清单: {', '.join(missing)}")

    index = artifact_index(root)
    count = 0
    for name in selected:
        count += verify_manifest(by_name[name], expected.get(name), index)
    print(f"全部产物摘要校验通过：{len(selected)} 份清单，{count} 个文件")
    return 0


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    create = subparsers.add_parser("create", help="生成产物清单")
    create.add_argument("--root", type=Path, required=True, help="产物根目录")
    create.add_argument("--name", required=True, help="清单名称，例如 macos-dmg")
    create.add_argument("--include", action="append", required=True, help="文件名匹配模式，可重复")
    create.add_argument("--exclude", action="append", default=[], help="排除的文件名匹配模式，可重复")
    create.add_argument("--output", type=Path, help="清单路径，默认位于 root 下")
    create.add_argument("--github-output", help="接收 digest 输出的 GITHUB_OUTPUT")
    create.set_defaults(handler=create_manifest)

    verify = subparsers.add_parser("verify", help="校验产物清单")
    verify.add_argument("--root", type=Path, required=True, help="下载后的产物根目录")
    verify.add_argument("--expected", action="append", default=[], help="期望清单摘要 name=sha256，可重复")
    verify.set_defaults(handler=verify_manifests)

    args = parser.parse_args()
    try:
        return args.handler(args)
    except (OSError, ValueError, json.JSONDecodeError) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
