#!/usr/bin/env python3
"""产物清单生成与校验的回归测试。"""

from __future__ import annotations

import argparse
import hashlib
import importlib.util
import json
import os
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest

MODULE_PATH = Path(__file__).with_name("artifact_manifest.py")
SPEC = importlib.util.spec_from_file_location("artifact_manifest", MODULE_PATH)
assert SPEC and SPEC.loader
manifest = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(manifest)


class ArtifactManifestTest(unittest.TestCase):
    def test_create_and_verify_binds_expected_digest(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "app.dmg").write_bytes(b"dmg")
            output = root / "app.sha256.json"
            github_output = root / "github-output"
            args = argparse.Namespace(
                root=root,
                name="app",
                include=["*.dmg"],
                output=output,
                github_output=github_output,
            )
            manifest.create_manifest(args)
            expected = (github_output.read_text().strip().removeprefix("digest="))

            verify_args = argparse.Namespace(root=root, expected=[f"app={expected}"])
            self.assertEqual(manifest.verify_manifests(verify_args), 0)

            raw = json.loads(output.read_text())
            raw["files"]["app.dmg"] = "0" * 64
            output.write_text(json.dumps(raw))
            with self.assertRaises(ValueError):
                manifest.verify_manifest(output, None)

    def test_rejects_wrong_expected_manifest(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "node.tar.gz").write_bytes(b"node")
            output = root / "node.sha256.json"
            args = argparse.Namespace(
                root=root,
                name="node",
                include=["*.tar.gz"],
                output=output,
                github_output=None,
            )
            manifest.create_manifest(args)
            with self.assertRaisesRegex(ValueError, "清单摘要不匹配"):
                manifest.verify_manifest(output, "0" * 64)

    def test_rejects_path_traversal(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            outside = root.parent / "outside"
            outside.write_bytes(b"secret")
            self.addCleanup(outside.unlink)
            with self.assertRaisesRegex(ValueError, "非法文件名"):
                manifest.safe_entry(root, "../outside")

    def test_exclude_keeps_embedded_assets_separate(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "app_macos.dmg").write_bytes(b"dmg")
            (root / "app_macos_embedded.dmg").write_bytes(b"embedded")
            normal = root / "normal.sha256.json"
            embedded = root / "embedded.sha256.json"
            manifest.create_manifest(
                argparse.Namespace(
                    root=root,
                    name="normal",
                    include=["*.dmg"],
                    exclude=["*embedded*"],
                    output=normal,
                    github_output=None,
                )
            )
            manifest.create_manifest(
                argparse.Namespace(
                    root=root,
                    name="embedded",
                    include=["*embedded*.dmg"],
                    exclude=[],
                    output=embedded,
                    github_output=None,
                )
            )
            self.assertEqual(list(json.loads(normal.read_text())["files"]), ["app_macos.dmg"])
            self.assertEqual(
                list(json.loads(embedded.read_text())["files"]),
                ["app_macos_embedded.dmg"],
            )

    def test_cli_supports_cp1252_console_encoding(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            (root / "node.zip").write_bytes(b"zip")
            env = os.environ.copy()
            env["PYTHONIOENCODING"] = "cp1252"
            process = subprocess.run(
                [
                    sys.executable,
                    str(MODULE_PATH),
                    "create",
                    "--root", str(root),
                    "--name", "node",
                    "--include", "*.zip",
                ],
                env=env,
                capture_output=True,
                text=True,
                encoding="utf-8",
                errors="replace",
            )
            self.assertEqual(process.returncode, 0, process.stderr)
            self.assertIn("SHA-256", process.stdout)


if __name__ == "__main__":
    unittest.main()
