#!/usr/bin/env python3
"""发布资产结构检查的回归测试。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import struct
import tarfile
import tempfile
import unittest
import zipfile

MODULE_PATH = Path(__file__).with_name("verify_release_assets.py")
SPEC = importlib.util.spec_from_file_location("verify_release_assets", MODULE_PATH)
assert SPEC and SPEC.loader
verify = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(verify)


class ReleaseAssetsTest(unittest.TestCase):
    def test_headless_archive_requires_both_binaries(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            archive = root / "node.tar.gz"
            with tarfile.open(archive, "w:gz") as tar:
                for name in ("slime_node-linux-x86_64", "slime_node_updater-linux-x86_64"):
                    source = root / name
                    source.write_bytes(b"binary")
                    tar.add(source, arcname=name)
            verify.verify_headless_archive(archive, "linux")

            with tarfile.open(archive, "w:gz") as tar:
                source = root / "slime_node-linux-x86_64"
                tar.add(source, arcname=source.name)
            with self.assertRaisesRegex(ValueError, "缺少文件"):
                verify.verify_headless_archive(archive, "linux")

    def test_windows_archive_and_pe_header(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            installer = root / "setup.exe"
            data = bytearray(b"\0" * 128)
            data[:2] = b"MZ"
            struct.pack_into("<I", data, 0x3C, 64)
            data[64:68] = b"PE\0\0"
            installer.write_bytes(data)
            verify.verify_windows_installer(installer)

            archive = root / "node.zip"
            with zipfile.ZipFile(archive, "w") as zipped:
                zipped.writestr("slime_node-windows-x86_64.exe", b"node")
                zipped.writestr("slime_node_updater-windows-x86_64.exe", b"updater")
            verify.verify_headless_archive(archive, "windows")

    def test_embedded_assets_are_matched_separately(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            for name in (
                "史莱姆工坊_1.0.0_macos.dmg",
                "史莱姆工坊_1.0.0_macos_embedded.dmg",
                "史莱姆工坊_1.0.0_windows_x64.exe",
                "史莱姆工坊_1.0.0_windows_x64_embedded.exe",
            ):
                (root / name).write_bytes(b"asset")

            self.assertEqual(
                verify.find_unique(root, "*.dmg", exclude="embedded").name,
                "史莱姆工坊_1.0.0_macos.dmg",
            )
            self.assertEqual(
                verify.find_unique(root, "*embedded*.dmg").name,
                "史莱姆工坊_1.0.0_macos_embedded.dmg",
            )
            self.assertEqual(
                verify.find_unique(root, "*windows*.exe", exclude="embedded").name,
                "史莱姆工坊_1.0.0_windows_x64.exe",
            )
            self.assertEqual(
                verify.find_unique(root, "*windows*embedded*.exe").name,
                "史莱姆工坊_1.0.0_windows_x64_embedded.exe",
            )

            (root / "duplicate_embedded.dmg").write_bytes(b"asset")
            with self.assertRaisesRegex(ValueError, "应恰好有 1 个"):
                verify.find_unique(root, "*embedded*.dmg")

    def test_scopes_verify_three_categories_independently(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            dmg_bytes = b"\0" * 512 + b"koly" + b"\0" * 508
            for name in (
                "史莱姆工坊-1.0.0-macos.dmg",
                "史莱姆工坊-1.0.0-macos-embedded.dmg",
            ):
                (root / name).write_bytes(dmg_bytes)

            pe = bytearray(b"\0" * 128)
            pe[:2] = b"MZ"
            struct.pack_into("<I", pe, 0x3C, 64)
            pe[64:68] = b"PE\0\0"
            for name in (
                "史莱姆工坊-1.0.0-windows-x64.exe",
                "史莱姆工坊-1.0.0-windows-x64_embedded.exe",
            ):
                (root / name).write_bytes(pe)

            for archive_name, names in (
                (
                    "slime_node-1.0.0-macos-arm64.tar.gz",
                    ("slime_node-macos-arm64", "slime_node_updater-macos-arm64"),
                ),
                (
                    "slime_node-1.0.0-linux-x86_64.tar.gz",
                    ("slime_node-linux-x86_64", "slime_node_updater-linux-x86_64"),
                ),
            ):
                archive = root / archive_name
                with tarfile.open(archive, "w:gz") as tar:
                    for name in names:
                        source = root / name
                        source.write_bytes(b"binary")
                        tar.add(source, arcname=name)
                        source.unlink()
            windows_archive = root / "slime_node-1.0.0-windows-x86_64.zip"
            with zipfile.ZipFile(windows_archive, "w") as zipped:
                zipped.writestr("slime_node-windows-x86_64.exe", b"node")
                zipped.writestr("slime_node_updater-windows-x86_64.exe", b"updater")

            self.assertIn("客户端版", verify.verify_scope(root, "client"))
            self.assertIn("无头", verify.verify_scope(root, "headless"))
            self.assertIn("内嵌版", verify.verify_scope(root, "embedded"))

            (root / "sparkle_ed_signature.txt").write_text("A" * 64, encoding="utf-8")
            self.assertIn("Sparkle", verify.verify_scope(root, "client", require_sparkle_signature=True))
            (root / "sparkle_ed_signature.txt").write_text("bad", encoding="utf-8")
            with self.assertRaisesRegex(ValueError, "Sparkle"):
                verify.verify_scope(root, "client", require_sparkle_signature=True)

            (root / "史莱姆工坊-1.0.0-macos.dmg").unlink()
            (root / "headless-client.dmg").write_bytes(dmg_bytes)
            with self.assertRaisesRegex(ValueError, "headless"):
                verify.verify_scope(root, "client")


if __name__ == "__main__":
    unittest.main()
