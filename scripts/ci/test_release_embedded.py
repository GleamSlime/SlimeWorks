#!/usr/bin/env python3
"""发布 workflow 内嵌版构建的脚本化检查。"""

from __future__ import annotations

from pathlib import Path
import unittest

REPO_ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (REPO_ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")


class ReleaseEmbeddedWorkflowTest(unittest.TestCase):
    def test_macos_embedded_build_steps_present(self) -> None:
        for needle in (
            "构建内嵌节点二进制（macOS universal）",
            "lipo -create",
            "rust/target/embedded/slime_node",
            "Contents/MacOS/slime_node",
            "chmod +x \"$DEST_BIN\"",
            "codesign --force --sign \"$MAC_SIGN_IDENTITY_NAME\" --timestamp=none \"$DEST_BIN\"",
            "macos-embedded-dmg",
            "${NORMAL_DMG%.dmg}-embedded.dmg",
            "embedded-manifest-digest",
        ):
            self.assertIn(needle, WORKFLOW, f"macOS 内嵌版步骤缺少: {needle}")

    def test_windows_embedded_build_steps_present(self) -> None:
        for needle in (
            "构建内嵌节点二进制",
            "rust\\target\\release\\slime_node.exe",
            "dist\\embedded_stage",
            "render_inno_setup.py",
            "windows-embedded-exe",
            "embedded-manifest-digest",
        ):
            self.assertIn(needle, WORKFLOW, f"Windows 内嵌版步骤缺少: {needle}")

    def test_verify_release_checks_embedded_digests_and_assets(self) -> None:
        self.assertIn("MACOS_EMBEDDED_DMG_DIGEST", WORKFLOW)
        self.assertIn("WINDOWS_EMBEDDED_EXE_DIGEST", WORKFLOW)
        self.assertIn("--expected \"macos-embedded-dmg=$MACOS_EMBEDDED_DMG_DIGEST\"", WORKFLOW)
        self.assertIn("--expected \"windows-embedded-exe=$WINDOWS_EMBEDDED_EXE_DIGEST\"", WORKFLOW)

    def test_embedded_packaging_finds_versioned_dist_artifacts(self) -> None:
        # fastforge 会把普通版安装包放进 dist/<version>/，内嵌版步骤必须递归查找
        self.assertIn(
            "NORMAL_DMG=$(find dist/ -name '*.dmg' -type f ! -name '*embedded*' | head -1)",
            WORKFLOW,
        )
        self.assertIn("Get-ChildItem dist -Filter *.exe -Recurse", WORKFLOW)
        self.assertNotIn("find dist/ -maxdepth 1", WORKFLOW)

    def test_appcast_and_size_use_normal_installer_only(self) -> None:
        # release job 的 DMG/EXE 选择必须排除内嵌版，避免 appcast 指向 embedded 包
        self.assertIn("DMG_PATH=$(find dist/ -name \"*.dmg\" -type f ! -name '*embedded*' | head -1)", WORKFLOW)
        self.assertIn("EXE_PATH=$(find dist/ -name \"*.exe\" -type f ! -name '*embedded*' | head -1)", WORKFLOW)
        assets_script = (REPO_ROOT / "scripts" / "ci" / "verify_release_assets.py").read_text(
            encoding="utf-8"
        )
        self.assertIn('find_unique(root, "*.dmg", exclude="embedded")', assets_script)
        self.assertIn('find_unique(root, "*windows*.exe", exclude="embedded")', assets_script)
        self.assertIn('find_unique(root, "*embedded*.dmg")', assets_script)
        self.assertIn('find_unique(root, "*windows*embedded*.exe")', assets_script)


if __name__ == "__main__":
    unittest.main()
