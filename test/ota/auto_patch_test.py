#!/usr/bin/env python3
"""自动 OTA 宿主选择与发布决策的离线测试。"""

from __future__ import annotations

import importlib.util
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2]


def load(name: str, relative: str):
    spec = importlib.util.spec_from_file_location(name, ROOT / relative)
    assert spec and spec.loader
    module = importlib.util.module_from_spec(spec)
    sys.modules[name] = module
    spec.loader.exec_module(module)
    return module


store = load("baseline_store", "scripts/ota/baseline_store.py")
auto = load("auto_patch", "scripts/ota/auto_patch.py")


class HostSelectionTest(unittest.TestCase):
    def test_available_hosts_sorts_and_requires_all_context_objects(self) -> None:
        assets = {
            "host-context-31.json": {},
            "host-build-info-31.dart": {},
            "release-default-31-ios-arm64.tar.gz": {},
            "host-context-306.json": {},
            "host-build-info-306.dart": {},
            # 缺少 release，不能作为补丁目标。
            "host-context-307.json": {},
            "host-build-info-307.dart": {},
        }
        hosts = store.available_hosts(assets)
        self.assertEqual([host["version_code"] for host in hosts], ["31"])

    def test_select_largest_host_older_than_current(self) -> None:
        hosts = [
            {"version_code": "31"},
            {"version_code": "305"},
            {"version_code": "300"},
        ]
        selected = auto.select_host(hosts, "306")
        self.assertEqual(selected["version_code"], "305")
        self.assertIsNone(auto.select_host(hosts, "30"))

    def test_explicit_target_must_exist_and_be_older(self) -> None:
        hosts = [{"version_code": "31"}, {"version_code": "306"}]
        self.assertEqual(
            auto.select_host(hosts, "307", "31")["version_code"], "31"
        )
        with self.assertRaises(auto.DecisionError):
            auto.select_host(hosts, "307", "999")
        with self.assertRaises(auto.DecisionError):
            auto.select_host(hosts, "306", "306")

    def test_github_output_and_summary_accept_string_paths(self) -> None:
        # argparse 传给 _run_select/_run_decide 的是字符串，不能假设为 Path。
        with tempfile.TemporaryDirectory() as directory:
            output = str(Path(directory) / "github-output")
            summary = str(Path(directory) / "step-summary")
            auto._write_output(output, {"version_code": "309"})
            auto._append_summary(summary, ["### iOS OTA 自动补丁"])
            self.assertEqual(
                Path(output).read_text(encoding="utf-8"),
                "version_code=309\n",
            )
            self.assertIn("iOS OTA", Path(summary).read_text(encoding="utf-8"))


class PatchDecisionTest(unittest.TestCase):
    def decide(self, changes, **kwargs):
        params = {
            "host_commit": "a" * 40,
            "fix_commit": "b" * 40,
            "ancestor": True,
            "registered_assets": [],
        }
        params.update(kwargs)
        return auto.decide(changes, params.pop("registered_assets"), **params)

    def test_pure_dart_changes_publish(self) -> None:
        result = self.decide([("M", "lib/pages/about/about_page.dart")])
        self.assertTrue(result["should_publish"])
        self.assertEqual(result["skip_reason"], "")

    def test_native_or_rust_change_skips_with_blocked_paths(self) -> None:
        result = self.decide(
            [
                ("M", "lib/main.dart"),
                ("M", "rust/src/api/media_collection.rs"),
                ("M", "ios/Runner/AppDelegate.swift"),
            ]
        )
        self.assertFalse(result["should_publish"])
        self.assertEqual(result["skip_reason"], "full_release_required")
        self.assertIn("rust/src/api/media_collection.rs", result["blocked"])
        self.assertIn("ios/Runner/AppDelegate.swift", result["blocked"])

    def test_docs_only_change_has_no_patch_inputs(self) -> None:
        result = self.decide(
            [("M", "docs/appcast.xml"), ("M", "test/ota/auto_patch_test.py")]
        )
        self.assertFalse(result["should_publish"])
        self.assertEqual(result["skip_reason"], "no_patch_inputs")

    def test_deleted_registered_asset_requires_full_release(self) -> None:
        result = self.decide(
            [("D", "assets/images/old.png")],
            registered_assets=["assets/images/"],
        )
        self.assertFalse(result["should_publish"])
        self.assertEqual(result["skip_reason"], "full_release_required")

    def test_non_ancestor_commit_skips_patch(self) -> None:
        result = self.decide([("M", "lib/main.dart")], ancestor=False)
        self.assertFalse(result["should_publish"])
        self.assertEqual(result["skip_reason"], "host_not_ancestor")

    def test_parse_git_name_status_text(self) -> None:
        # 防止把 splitlines() 后的数组再次传给只接受文本的解析器。
        changes = auto.parse_name_status("M\tlib/main.dart\nA\tassets/a.png\n")
        self.assertEqual(
            changes,
            [("M", "lib/main.dart"), ("A", "assets/a.png")],
        )

    def test_same_fix_commit_audit_is_idempotent(self) -> None:
        audit = {
            "fix_commit": "b" * 40,
            "status": "published",
            "withdrawal": False,
        }
        result = self.decide(
            [("M", "lib/main.dart")],
            prior_audit=audit,
        )
        self.assertFalse(result["should_publish"])
        self.assertEqual(result["skip_reason"], "already_published")


if __name__ == "__main__":
    unittest.main()
