#!/usr/bin/env python3
"""发布前检查安装包与无头节点压缩包的基本结构。"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys
import tarfile
import zipfile


def find_unique(root: Path, pattern: str, *, exclude: str | None = None) -> Path:
    matches = sorted(
        path
        for path in root.rglob(pattern)
        if path.is_file() and not (exclude and exclude in path.name)
    )
    label = f"{pattern}（排除 {exclude}）" if exclude else pattern
    if len(matches) != 1:
        raise ValueError(f"{label} 应恰好有 1 个，实际 {len(matches)} 个")
    return matches[0]


def verify_dmg(path: Path) -> None:
    with path.open("rb") as handle:
        handle.seek(-512, 2)
        if handle.read(4) != b"koly":
            raise ValueError(f"DMG 缺少 UDIF 尾部标识: {path.name}")


def verify_windows_installer(path: Path) -> None:
    with path.open("rb") as handle:
        if handle.read(2) != b"MZ":
            raise ValueError(f"Windows 安装包缺少 MZ 头: {path.name}")
        handle.seek(0x3C)
        offset = int.from_bytes(handle.read(4), "little")
        handle.seek(offset)
        if handle.read(4) != b"PE\0\0":
            raise ValueError(f"Windows 安装包缺少 PE 签名: {path.name}")


def verify_headless_archive(path: Path, platform: str) -> None:
    if platform == "windows":
        with zipfile.ZipFile(path) as archive:
            if archive.testzip() is not None:
                raise ValueError(f"无头节点 ZIP 已损坏: {path.name}")
            names = {Path(info.filename).name for info in archive.infolist() if not info.is_dir()}
            required = {"slime_node-windows-x86_64.exe", "slime_node_updater-windows-x86_64.exe"}
    else:
        with tarfile.open(path, "r:gz") as archive:
            names = {Path(member.name).name for member in archive.getmembers() if member.isfile()}
            required = {
                f"slime_node-{platform}-x86_64" if platform == "linux" else "slime_node-macos-arm64",
                f"slime_node_updater-{platform}-x86_64" if platform == "linux" else "slime_node_updater-macos-arm64",
            }
    missing = required - names
    if missing:
        raise ValueError(f"{path.name} 缺少文件: {', '.join(sorted(missing))}")


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, required=True)
    parser.add_argument("--require-sparkle-signature", action="store_true")
    args = parser.parse_args()
    root = args.root.resolve()

    try:
        dmg = find_unique(root, "*.dmg", exclude="embedded")
        embedded_dmg = find_unique(root, "*embedded*.dmg")
        exe = find_unique(root, "*windows*.exe", exclude="embedded")
        embedded_exe = find_unique(root, "*windows*embedded*.exe")
        macos_node = find_unique(root, "slime_node-*-macos-arm64.tar.gz")
        linux_node = find_unique(root, "slime_node-*-linux-x86_64.tar.gz")
        windows_node = find_unique(root, "slime_node-*-windows-x86_64.zip")

        verify_dmg(dmg)
        verify_dmg(embedded_dmg)
        verify_windows_installer(exe)
        verify_windows_installer(embedded_exe)
        verify_headless_archive(macos_node, "macos")
        verify_headless_archive(linux_node, "linux")
        verify_headless_archive(windows_node, "windows")

        if args.require_sparkle_signature:
            signature = root / "sparkle_ed_signature.txt"
            if not signature.is_file():
                matches = list(root.rglob("sparkle_ed_signature.txt"))
                if len(matches) != 1:
                    raise ValueError("Sparkle EdDSA 签名缺失或存在多份")
                signature = matches[0]
            value = signature.read_text(encoding="utf-8").strip()
            if not re.fullmatch(r"[A-Za-z0-9+/=:_-]{40,}", value):
                raise ValueError("Sparkle EdDSA 签名格式无效")

        print("发布资产结构校验通过：DMG、Windows 安装包、Win/mac 内嵌版安装包、三平台无头节点包"
              + ("、Sparkle 签名" if args.require_sparkle_signature else ""))
        return 0
    except (OSError, ValueError, tarfile.TarError, zipfile.BadZipFile) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
