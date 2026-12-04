#!/usr/bin/env python3
"""flutter_patcher baseline 上限兼容补丁测试。"""

from __future__ import annotations

import importlib.util
import pathlib
import tempfile
import unittest

ROOT = pathlib.Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "patch_patcher", ROOT / "scripts/ota/patch_patcher.py"
)
assert SPEC and SPEC.loader
patcher = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(patcher)


class PatchPatcherTest(unittest.TestCase):
    def test_replaces_only_baseline_limit_and_is_idempotent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "manifest.dart"
            source = (
                "valid(await File(path).length() <= 64 * 1024 * 1024);\n"
                "final other = 64 * 1024 * 1024;\n"
            )
            path.write_text(source)
            self.assertTrue(patcher.patch_manifest(path))
            self.assertIn("<= 256 * 1024 * 1024", path.read_text())
            self.assertIn("final other = 64 * 1024 * 1024;", path.read_text())
            self.assertFalse(patcher.patch_manifest(path))

    def test_workspace_cargokit_copy_is_idempotent(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "workspace.dart"
            path.write_text(
                "    await copy(top, whole, top);\n"
                "    for (final manifest in manifests.entries) {\n"
            )
            self.assertTrue(patcher.patch_workspace(path))
            text = path.read_text()
            self.assertIn("p.basename(original) == 'rust_builder'", text)
            self.assertIn("p.join(p.dirname(whole), 'rust')", text)
            self.assertFalse(patcher.patch_workspace(path))

    def test_changed_upstream_fails_closed(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = pathlib.Path(tmp) / "manifest.dart"
            path.write_text("// upstream changed\n")
            with self.assertRaises(RuntimeError):
                patcher.patch_manifest(path)
            workspace = pathlib.Path(tmp) / "workspace.dart"
            workspace.write_text("// upstream changed\n")
            with self.assertRaises(RuntimeError):
                patcher.patch_workspace(workspace)


if __name__ == "__main__":
    unittest.main()
