#!/usr/bin/env python3
"""受控调整 flutter_patcher 1.1.3 的两处项目兼容问题。

1. baseline JSON 上限：SlimeWorks interface_detailed.json 约 71.3 MB，
   超过默认 64 MiB，但 JSON 本身有效；放宽到 256 MiB。
2. Cargokit 包外 crate：rust_builder 的 podspec 通过 ../../rust 引用
   应用根目录的 Rust crate。patcher 将 path 依赖单独复制到
   dependencies/N 后该相对路径失效，因此把 rust/ 同步到
   dependencies/rust，保持 Cargokit 的目录关系。

不修改补丁签名、归档或设备端限制。每次替换都必须匹配唯一原文；
插件升级后若文本变化会直接失败，避免静默漏补丁。
"""

from __future__ import annotations

import argparse
import pathlib
import sys

LIMIT_OLD = "await File(path).length() <= 64 * 1024 * 1024"
LIMIT_NEW = "await File(path).length() <= 256 * 1024 * 1024"

WORKSPACE_OLD = """    await copy(top, whole, top);
    for (final manifest in manifests.entries) {"""
WORKSPACE_NEW = """    await copy(top, whole, top);
    if (p.basename(original) == 'rust_builder') {
      // SlimeWorks 的 Cargokit 从 rust_builder/ios/../../rust 读取 crate；
      // 单独复制到 dependencies/N 后，需要补齐同级的 dependencies/rust。
      final rustSource = p.normalize(p.join(original, '..', 'rust'));
      final rustDestination = p.join(p.dirname(whole), 'rust');
      if (!await File(p.join(rustSource, 'Cargo.toml')).exists()) {
        throw Failure(
          'BUILD_PROJECT_INVALID',
          'Missing Rust crate next to rust_builder: $rustSource',
        );
      }
      await copy(rustSource, rustDestination, rustSource);
    }
    for (final manifest in manifests.entries) {"""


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


def patch_workspace(path: pathlib.Path) -> bool:
    text = path.read_text(encoding="utf-8")
    if "SlimeWorks 的 Cargokit" in text:
        return False
    count = text.count(WORKSPACE_OLD)
    if count != 1:
        raise RuntimeError(
            f"{path}: 期望唯一 path 依赖复制入口，实际 {count} 处；"
            "请重新评估 flutter_patcher 版本"
        )
    path.write_text(text.replace(WORKSPACE_OLD, WORKSPACE_NEW, 1), encoding="utf-8")
    return True


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("manifest", type=pathlib.Path)
    parser.add_argument("workspace", type=pathlib.Path)
    args = parser.parse_args()
    limit_changed = patch_manifest(args.manifest)
    workspace_changed = patch_workspace(args.workspace)
    print(
        "flutter_patcher 兼容补丁已应用 "
        f"(baseline_limit={limit_changed}, cargokit_rust={workspace_changed})"
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (OSError, RuntimeError) as exc:
        print(f"patch_patcher: {exc}", file=sys.stderr)
        raise SystemExit(1)
