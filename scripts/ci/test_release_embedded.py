#!/usr/bin/env python3
"""发布 workflow 三类产物（客户端版 / 无头版 / 内嵌版）构建的脚本化检查。"""

from __future__ import annotations

from pathlib import Path
import unittest

REPO_ROOT = Path(__file__).resolve().parents[2]
WORKFLOW = (REPO_ROOT / ".github" / "workflows" / "release.yml").read_text(encoding="utf-8")
MACOS_ACTION = (REPO_ROOT / ".github" / "actions" / "release-macos-desktop" / "action.yml").read_text(
    encoding="utf-8"
)
WINDOWS_ACTION = (
    REPO_ROOT / ".github" / "actions" / "release-windows-desktop" / "action.yml"
).read_text(encoding="utf-8")
ALL_RELEASE_YAML = WORKFLOW + "\n" + MACOS_ACTION + "\n" + WINDOWS_ACTION


class ReleaseEmbeddedWorkflowTest(unittest.TestCase):
    def test_macos_embedded_build_steps_present(self) -> None:
        for needle in (
            "构建内嵌节点二进制（macOS universal）",
            "lipo -create",
            "rust/target/embedded/slime_node",
            "Contents/MacOS/slime_node",
            'chmod +x "$DEST_BIN"',
            'codesign --force --sign "$MAC_SIGN_IDENTITY_NAME" --timestamp=none "$DEST_BIN"',
            "embedded-macos-dmg",
            'EMBED_DMG="$DIST_DIR/slime_works-${VERSION_FULL}-macos-embedded.dmg"',
            "if: inputs.variant == 'embedded'",
        ):
            self.assertIn(needle, MACOS_ACTION, f"macOS 内嵌版步骤缺少: {needle}")

    def test_windows_embedded_build_steps_present(self) -> None:
        for needle in (
            "构建内嵌节点二进制",
            r"rust\target\release\slime_node.exe",
            r"dist\embedded_stage",
            "render_inno_setup.py",
            "embedded-windows-exe",
            "if: inputs.variant == 'embedded'",
        ):
            self.assertIn(needle, WINDOWS_ACTION, f"Windows 内嵌版步骤缺少: {needle}")

    def test_verify_release_checks_client_and_splits_other_variants(self) -> None:
        for needle in (
            "MACOS_DMG_DIGEST: ${{ needs.build-client-macos.outputs.manifest-digest }}",
            "WINDOWS_EXE_DIGEST: ${{ needs.build-client-windows.outputs.manifest-digest }}",
            '--expected "client-macos-dmg=$MACOS_DMG_DIGEST"',
            '--expected "client-windows-exe=$WINDOWS_EXE_DIGEST"',
            "--scope client --require-sparkle-signature",
            "MACOS_EMBEDDED_DMG_DIGEST: ${{ needs.build-embedded-macos.outputs.manifest-digest }}",
            "WINDOWS_EMBEDDED_EXE_DIGEST: ${{ needs.build-embedded-windows.outputs.manifest-digest }}",
            '--expected "embedded-macos-dmg=$MACOS_EMBEDDED_DMG_DIGEST"',
            '--expected "embedded-windows-exe=$WINDOWS_EMBEDDED_EXE_DIGEST"',
            "--scope embedded",
            "--scope headless",
        ):
            self.assertIn(needle, WORKFLOW, f"verify 步骤缺少: {needle}")

    def test_macos_dmg_built_from_flutter_app_without_appdmg(self) -> None:
        # appdmg 临时挂载 HFS+ 镜像后 detach 在 macOS runner 上偶发失败；
        # 最终 DMG 本就由 hdiutil 从已签名 .app 重建，CI 直接 flutter build 出 .app。
        self.assertIn("flutter build macos --release", MACOS_ACTION)
        self.assertNotIn("fastforge package --platform macos", MACOS_ACTION)
        self.assertNotIn("npm install -g appdmg", MACOS_ACTION)
        self.assertIn(
            'DMG_PATH="$DIST_DIR/slime_works-${VERSION_FULL}-macos.dmg"',
            MACOS_ACTION,
        )
        self.assertIn(
            'EMBED_DMG="$DIST_DIR/slime_works-${VERSION_FULL}-macos-embedded.dmg"',
            MACOS_ACTION,
        )
        self.assertNotIn("find dist/ -maxdepth 1", ALL_RELEASE_YAML)
        self.assertIn("Get-ChildItem dist -Filter *.exe -Recurse", WINDOWS_ACTION)

    def test_appcast_and_size_use_client_installer_only(self) -> None:
        # release job 的 DMG/EXE 选择必须排除内嵌版与无头版，避免 appcast 指向其他产物
        self.assertIn(
            "DMG_PATH=$(find dist/ -name \"*.dmg\" -type f ! -name '*embedded*' ! -name '*headless*' | head -1)",
            WORKFLOW,
        )
        self.assertIn(
            "EXE_PATH=$(find dist/ -name \"*.exe\" -type f ! -name '*embedded*' ! -name '*headless*' | head -1)",
            WORKFLOW,
        )
        assets_script = (REPO_ROOT / "scripts" / "ci" / "verify_release_assets.py").read_text(
            encoding="utf-8"
        )
        self.assertIn('find_unique(root, "*.dmg", exclude="embedded")', assets_script)
        self.assertIn('find_unique(root, "*windows*.exe", exclude="embedded")', assets_script)
        self.assertIn('find_unique(root, "*embedded*.dmg")', assets_script)
        self.assertIn('find_unique(root, "*windows*embedded*.exe")', assets_script)
        self.assertIn("客户端版安装包名称不应包含 embedded/headless", assets_script)


if __name__ == "__main__":
    unittest.main()
