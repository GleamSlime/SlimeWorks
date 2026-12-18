#!/usr/bin/env python3
"""蒲公英发布 workflow 的上传链路与安装设置契约测试。"""

from __future__ import annotations

from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[2]
RELEASE_WORKFLOW = ROOT / ".github" / "workflows" / "release.yml"
ACTION_SHA = "0a4203d98890749163ae0fb710f4378dbbfd6334"  # PGYER v2.1.0
TARGET_SHORTCUT = "SlimeWork"
TARGET_URL = f"https://www.pgyer.com/{TARGET_SHORTCUT}"


class PgyerWorkflowTest(unittest.TestCase):
    def setUp(self) -> None:
        self.workflow = RELEASE_WORKFLOW.read_text(encoding="utf-8")
        match = re.search(
            r"      - name: 上传 iOS 到蒲公英\n(.*?)(?=\n      - name: |\n  verify-release:)",
            self.workflow,
            re.DOTALL,
        )
        self.assertIsNotNone(match, "找不到蒲公英上传步骤")
        assert match is not None
        self.upload_step = match.group(1)
        guard_match = re.search(
            r"      - name: 校验蒲公英目标应用\n(.*?)(?=\n  verify-release:)",
            self.workflow,
            re.DOTALL,
        )
        self.assertIsNotNone(guard_match, "找不到蒲公英目标应用校验步骤")
        assert guard_match is not None
        self.guard_step = guard_match.group(1)

    def test_uses_pinned_official_fast_upload_action(self) -> None:
        self.assertIn(
            f"uses: PGYER/pgyer-upload-app-action@{ACTION_SHA}",
            self.upload_step,
        )
        self.assertNotIn("pgyer_upload.py", self.upload_step)
        self.assertNotIn("apiv1/app/upload", self.workflow)
        self.assertNotIn("PGYER_USER_KEY", self.upload_step)

    def test_inherits_existing_install_settings_and_bounds_wait_time(self) -> None:
        # 本应用是密码安装；不传这两个参数才会沿用上一版本设置，绝不能默认公开。
        self.assertNotIn("buildInstallType:", self.upload_step)
        self.assertNotIn("buildPassword:", self.upload_step)
        self.assertIn("processingTimeout: 1800", self.upload_step)
        self.assertRegex(self.upload_step, r"(?m)^        timeout-minutes: 40$")
        self.assertIn("appFilePath: ${{ env.IPA_PATH }}", self.upload_step)
        self.assertIn("_api_key: ${{ secrets.PGYER_API_KEY }}", self.upload_step)
        self.assertIn("buildUpdateDescription: ${{ steps.pgyer-desc.outputs.content }}", self.upload_step)

    def test_verifies_upload_targets_expected_pgyer_app(self) -> None:
        # 上传接口/密钥归属变化时蒲公英可能新建应用，必须校验命中的短链与客户端一致。
        self.assertIn("id: pgyer-upload", self.upload_step)
        self.assertIn(f"EXPECTED_PGYER_URL: {TARGET_URL}", self.guard_step)
        self.assertIn("steps.pgyer-upload.outputs.appPgyerURL", self.guard_step)
        self.assertIn("steps.pgyer-upload.outputs.buildShortcutUrl", self.guard_step)
        self.assertIn("exit 1", self.guard_step)
        script = (ROOT / "scripts" / "publish_ios.py").read_text(encoding="utf-8")
        self.assertIn(f'EXPECTED_PGYER_SHORTCUT = "{TARGET_SHORTCUT}"', script)
        self.assertIn("shortcut != EXPECTED_PGYER_SHORTCUT", script)

    def test_generates_release_notes_from_shared_script(self) -> None:
        match = re.search(
            r"      - name: 生成蒲公英更新说明\n(.*?)(?=\n      - name: 上传 iOS 到蒲公英)",
            self.workflow,
            re.DOTALL,
        )
        self.assertIsNotNone(match, "找不到更新说明生成步骤")
        assert match is not None
        step = match.group(1)
        self.assertIn("id: pgyer-desc", step)
        self.assertIn("scripts/ci_release_body.sh pgyer_desc.txt", step)
        self.assertIn("GITHUB_OUTPUT", step)
        self.assertIn("pgyer_desc.txt", step)


if __name__ == "__main__":
    unittest.main()
