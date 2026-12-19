#!/usr/bin/env python3
"""内嵌版 Inno Setup 脚本渲染的回归测试。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import unittest

SCRIPT_PATH = Path(__file__).with_name("render_inno_setup.py")
SPEC = importlib.util.spec_from_file_location("render_inno_setup", SCRIPT_PATH)
assert SPEC and SPEC.loader
render = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(render)

REPO_ROOT = Path(__file__).resolve().parents[2]
TEMPLATE = REPO_ROOT / "windows" / "packaging" / "exe" / "inno_setup.iss"


class RenderInnoSetupTest(unittest.TestCase):
    def test_render_repository_template_for_embedded(self) -> None:
        content = render.render_script(
            TEMPLATE.read_text(encoding="utf-8"),
            source_dir="embedded_stage",
            app_id="com.gleamslime.works",
            app_version="1.2.3",
            icon="windows/runner/resources/app_icon.ico",
            output_base_name="史莱姆工坊_1.2.3_windows_x64_embedded",
        )
        self.assertIn("AppId=com.gleamslime.works", content)
        self.assertIn("AppVersion=1.2.3", content)
        self.assertIn('Source: "embedded_stage\\*"', content)
        self.assertIn("SetupIconFile=windows/runner/resources/app_icon.ico", content)
        self.assertIn(
            "OutputBaseFilename=史莱姆工坊_1.2.3_windows_x64_embedded",
            content,
        )
        self.assertNotIn("{{", content)
        self.assertIn("StopRunningApp", content)

    def test_missing_output_line_rejected(self) -> None:
        with self.assertRaisesRegex(ValueError, "OutputBaseFilename"):
            render.render_script(
                "[Setup]\nAppId={{APP_ID}}\n",
                source_dir="stage",
                app_id="com.example.app",
                app_version="1.0.0",
                icon="icon.ico",
                output_base_name="app_embedded",
            )


if __name__ == "__main__":
    unittest.main()
