#!/usr/bin/env python3
"""patch_guard.py 的离线测试：只验证变更分类，不访问 Git 远端。"""

from __future__ import annotations

import importlib.util
import sys
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "patch_guard", ROOT / "scripts/ota/patch_guard.py"
)
assert SPEC and SPEC.loader
guard = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = guard
SPEC.loader.exec_module(guard)


class PatchGuardTest(unittest.TestCase):
    def test_pure_dart_and_registered_assets_allowed(self) -> None:
        result = guard.classify(
            [
                ("M", "lib/pages/about/about_page.dart"),
                ("A", "assets/images/new_icon.png"),
                ("M", "assets/icons/app_icon.svg"),
            ],
            registered_assets=["assets/images/", "assets/icons/"],
        )
        self.assertTrue(result.allowed)
        self.assertEqual(result.blocked, [])

    def test_rust_and_frb_changes_require_full_release(self) -> None:
        for path in [
            "rust/src/api/media_collection.rs",
            "rust/Cargo.toml",
            "packages/slime_rust/lib/rust/frb_generated.dart",
            "rust_builder/lib/rust_lib_slime_works.dart",
        ]:
            with self.subTest(path=path):
                result = guard.classify(
                    [("M", path)], registered_assets=[]
                )
                self.assertFalse(result.allowed)
                self.assertIn(path, result.blocked)

    def test_native_plugin_sdk_and_defines_require_full_release(self) -> None:
        for path in [
            "ios/Runner/AppDelegate.swift",
            "android/app/build.gradle.kts",
            "pubspec.yaml",
            "pubspec.lock",
            ".fvmrc",
            ".env",
            "flutter_rust_bridge.yaml",
        ]:
            with self.subTest(path=path):
                result = guard.classify(
                    [("M", path)], registered_assets=[]
                )
                self.assertFalse(result.allowed)

    def test_deleted_asset_is_blocked_but_deleted_test_is_ignored(self) -> None:
        result = guard.classify(
            [
                ("D", "assets/images/old.png"),
                ("D", "test/old_test.dart"),
                ("D", "docs/old.md"),
            ],
            registered_assets=["assets/images/"],
        )
        self.assertFalse(result.allowed)
        self.assertIn("assets/images/old.png", result.deleted_assets)

    def test_test_and_generated_dart_changes_do_not_enter_patch(self) -> None:
        result = guard.classify(
            [
                ("M", "test/ota/ota_update_service_test.dart"),
                ("M", "integration_test/simple_test.dart"),
                ("M", "lib/gen/assets.gen.dart"),
            ],
            registered_assets=[],
        )
        self.assertTrue(result.allowed)
        self.assertEqual(result.patch_inputs, ["lib/gen/assets.gen.dart"])

    def test_unknown_top_level_path_is_not_silently_allowed(self) -> None:
        result = guard.classify(
            [("M", "tool/native_patch.dart")], registered_assets=[]
        )
        self.assertFalse(result.allowed)

    def test_build_context_hash_must_match(self) -> None:
        result = guard.verify_context(
            expected={
                "version_code": "123",
                "source_commit": "abc",
                "flutter_version": "3.50.0",
                "defines_sha256": "same",
                "build_info_sha256": "same",
            },
            actual={
                "version_code": "123",
                "source_commit": "abc",
                "flutter_version": "3.50.0",
                "defines_sha256": "different",
                "build_info_sha256": "same",
            },
        )
        self.assertFalse(result.allowed)
        self.assertIn("defines_sha256", result.mismatches)

    def test_flutter_sdk_version_must_match_host(self) -> None:
        expected = {
            "version_code": "123",
            "source_commit": "abc",
            "flutter_version": "3.50.0",
            "defines_sha256": "same",
            "build_info_sha256": "same",
        }
        actual = dict(expected, flutter_version="3.50.1")
        result = guard.verify_context(expected, actual)
        self.assertFalse(result.allowed)
        self.assertEqual(result.mismatches, ["flutter_version"])

    def test_missing_host_flutter_version_is_rejected(self) -> None:
        expected = {
            "version_code": "123",
            "source_commit": "abc",
            "defines_sha256": "same",
            "build_info_sha256": "same",
        }
        actual = dict(expected, flutter_version="3.50.1")
        result = guard.verify_context(expected, actual)
        self.assertFalse(result.allowed)
        self.assertIn("flutter_version", result.mismatches)


if __name__ == "__main__":
    unittest.main()
