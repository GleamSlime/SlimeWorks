#!/usr/bin/env python3
"""发布 workflow 三类显式 job 与产物隔离的回归测试。"""

from __future__ import annotations

from pathlib import Path
import unittest

import yaml

REPO_ROOT = Path(__file__).resolve().parents[2]
WORKFLOW_PATH = REPO_ROOT / ".github" / "workflows" / "release.yml"
MACOS_ACTION = REPO_ROOT / ".github" / "actions" / "release-macos-desktop" / "action.yml"
WINDOWS_ACTION = REPO_ROOT / ".github" / "actions" / "release-windows-desktop" / "action.yml"


def load_yaml(path: Path) -> dict:
    with path.open(encoding="utf-8") as handle:
        data = yaml.safe_load(handle)
    if not isinstance(data, dict):
        raise AssertionError(f"{path} 不是 YAML 映射")
    return data


class ReleaseWorkflowVariantsTest(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.workflow_text = WORKFLOW_PATH.read_text(encoding="utf-8")
        cls.workflow = load_yaml(WORKFLOW_PATH)
        cls.jobs = cls.workflow["jobs"]
        cls.macos_action_text = MACOS_ACTION.read_text(encoding="utf-8")
        cls.windows_action_text = WINDOWS_ACTION.read_text(encoding="utf-8")
        cls.all_text = "\n".join(
            (cls.workflow_text, cls.macos_action_text, cls.windows_action_text)
        )

    def test_all_workflow_and_action_yaml_parse(self) -> None:
        paths = sorted((REPO_ROOT / ".github" / "workflows").glob("*.yml"))
        paths += sorted((REPO_ROOT / ".github" / "actions").rglob("*.yml"))
        self.assertTrue(paths, "未找到 workflow/action YAML")
        for path in paths:
            data = load_yaml(path)
            key = "runs" if path.name == "action.yml" else "jobs"
            self.assertIn(key, data, f"{path} 结构异常")

    def test_three_explicit_job_groups_exist(self) -> None:
        for job in (
            "build-client-macos",
            "build-client-windows",
            "build-headless-macos",
            "build-headless-linux",
            "build-headless-windows",
            "build-embedded-macos",
            "build-embedded-windows",
        ):
            self.assertIn(job, self.jobs, f"缺少显式 job: {job}")
        self.assertNotIn("build-macos", self.jobs, "旧 build-macos 应拆为 build-client/embedded")
        self.assertNotIn("build-windows", self.jobs, "旧 build-windows 应拆为 build-client/embedded")

    def test_desktop_variants_share_composite_actions(self) -> None:
        for job_name, variant, action in (
            ("build-client-macos", "client", "./.github/actions/release-macos-desktop"),
            ("build-embedded-macos", "embedded", "./.github/actions/release-macos-desktop"),
            ("build-client-windows", "client", "./.github/actions/release-windows-desktop"),
            ("build-embedded-windows", "embedded", "./.github/actions/release-windows-desktop"),
        ):
            steps = self.jobs[job_name]["steps"]
            uses = [step.get("uses") for step in steps]
            self.assertIn(action, uses, f"{job_name} 未复用复合动作 {action}")
            action_step = next(step for step in steps if step.get("uses") == action)
            self.assertEqual(action_step["with"]["variant"], variant)
            self.assertEqual(
                self.jobs[job_name]["outputs"]["manifest-digest"],
                "${{ steps.build.outputs.manifest-digest }}",
            )

    def test_artifact_and_manifest_names_distinct(self) -> None:
        for needle in (
            "name: client-macos-dmg",
            "name: client-windows-exe",
            "name: client-macos-sparkle-signature",
            "name: embedded-macos-dmg",
            "name: embedded-windows-exe",
            "name: headless-macos",
            "name: headless-linux",
            "name: headless-windows",
            "--name client-macos-dmg",
            "--name client-windows-exe",
            "--name embedded-macos-dmg",
            "--name embedded-windows-exe",
            "--name headless-macos",
            "--name headless-linux",
            "--name headless-windows",
        ):
            self.assertIn(needle, self.all_text, f"缺少产物/清单命名: {needle}")

    def test_appcast_and_verify_scopes_isolated(self) -> None:
        verify_release = self.jobs["verify-release"]
        verify_headless = self.jobs["verify-headless"]
        verify_embedded = self.jobs["verify-embedded"]
        self.assertEqual(
            verify_release["needs"],
            ["detect-version", "build-client-macos", "build-client-windows"],
        )
        self.assertIn("--scope client --require-sparkle-signature", str(verify_release))
        self.assertIn("--scope headless", str(verify_headless))
        self.assertIn("--scope embedded", str(verify_embedded))

        appcast_step = next(
            step for step in self.jobs["release"]["steps"] if step.get("name") == "更新 appcast.xml"
        )
        appcast_run = appcast_step["run"]
        self.assertIn("! -name '*embedded*'", appcast_run)
        self.assertIn("! -name '*headless*'", appcast_run)
        self.assertNotIn("embedded-macos-dmg", appcast_run)
        self.assertNotIn("headless-macos", appcast_run)

    def test_release_waits_for_all_three_verifications(self) -> None:
        for job in ("verify-release", "verify-headless", "verify-embedded"):
            self.assertIn(job, self.jobs["release"]["needs"])
        notify_needs = self.jobs["notify"]["needs"]
        for job in (
            "build-client-macos",
            "build-client-windows",
            "build-headless-macos",
            "build-headless-windows",
            "build-embedded-macos",
            "build-embedded-windows",
            "verify-release",
            "verify-headless",
            "verify-embedded",
        ):
            self.assertIn(job, notify_needs, f"notify 缺少依赖: {job}")


if __name__ == "__main__":
    unittest.main()
