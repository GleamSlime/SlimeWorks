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


if __name__ == "__main__":
    unittest.main()
