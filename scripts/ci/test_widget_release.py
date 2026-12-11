#!/usr/bin/env python3
"""Widget 发布脚本的离线回归测试；不接触钥匙串、证书或真实 profile。"""

from __future__ import annotations

import argparse
import os
import pathlib
import plistlib
import shutil
import tempfile
import unittest
from unittest import mock

import widget_release as wr


class IosWidgetDisabledTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="widget-release-test-")
        self.root = pathlib.Path(self.temp.name)
        self.env = mock.patch.dict(os.environ, {"IOS_WIDGET_ENABLED": "false"})
        self.env.start()

    def tearDown(self) -> None:
        self.env.stop()
        self.temp.cleanup()

    def _project_copy(self) -> tuple[pathlib.Path, pathlib.Path]:
        ios = self.root / "ios"
        project_dir = ios / "Runner.xcodeproj"
        runner_dir = ios / "Runner"
        project_dir.mkdir(parents=True)
        runner_dir.mkdir()
        project = project_dir / "project.pbxproj"
        shutil.copyfile(
            wr.ROOT / "ios/Runner.xcodeproj/project.pbxproj", project
        )
        shutil.copyfile(wr.ROOT / "ios/Runner/Runner.entitlements", runner_dir / "Runner.entitlements")
        return ios, project

    def test_install_profiles_without_widget_only_validates_main(self) -> None:
        github_env = self.root / "github.env"
        args = argparse.Namespace(
            main_env="MAIN_PROFILE",
            widget_env="WIDGET_PROFILE",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            github_env=str(github_env),
            work_dir=str(self.root / "profiles"),
        )
        env = {"MAIN_PROFILE": "bWFpbg==", "WIDGET_PROFILE": ""}
        with (
            mock.patch.dict(os.environ, env, clear=False),
            mock.patch.object(pathlib.Path, "home", return_value=self.root),
            mock.patch.object(wr, "decode_profile", return_value={}),
            mock.patch.object(wr, "validate_profile", return_value=("Main", "uuid")) as validate,
            mock.patch.object(wr.shutil, "copyfile"),
            mock.patch.object(wr.os, "chmod"),
        ):
            wr.install_profiles(args)

        self.assertEqual(validate.call_count, 1)
        self.assertEqual(validate.call_args.kwargs["role"], "main")
        self.assertIn("IOS_MAIN_PROFILE_NAME=Main", github_env.read_text())
        self.assertNotIn("IOS_WIDGET_PROFILE_NAME", github_env.read_text())

    def test_configure_without_widget_removes_dependency_and_group_entitlements(self) -> None:
        ios, project = self._project_copy()
        args = argparse.Namespace(
            project=str(project),
            main_profile="Main",
            widget_profile="",
            identity="Apple Development",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            disable_explicit_modules=True,
        )
        wr.configure_ios_project(args)
        wr.configure_ios_project(args)

        text = project.read_text()
        start = text.index("97C146ED1CF9000F007C117D /* Runner */ = {")
        end = text.index("\n\t\t};", start)
        runner = text[start:end]
        self.assertNotIn("B6F00082D8B824FD7942B034", runner)
        self.assertNotIn("95541768B8D31C1D780B9C73", runner)
        release_blocks = []
        for match in __import__("re").finditer(
            r"\t\t[A-Fa-f0-9]+ /\* Release \*/ = \{\n(.*?)\n\t\t\};",
            text,
            __import__("re").DOTALL,
        ):
            if f'PRODUCT_BUNDLE_IDENTIFIER = {wr.MAIN_BUNDLE_ID};' in match.group(1):
                release_blocks.append(match.group(1))
        self.assertEqual(len(release_blocks), 1)
        self.assertEqual(
            wr._existing_setting(release_blocks[0], "CODE_SIGN_ENTITLEMENTS"),
            "Runner/CIWithoutWidget.entitlements",
        )

        entitlements_path = ios / "Runner/CIWithoutWidget.entitlements"
        entitlements = plistlib.loads(entitlements_path.read_bytes())
        self.assertNotIn(wr.APP_GROUP_KEY, entitlements)
        self.assertNotIn(wr.KEYCHAIN_GROUP_KEY, entitlements)

    def test_export_options_without_widget_contains_only_main(self) -> None:
        output = self.root / "ExportOptions.plist"
        args = argparse.Namespace(
            output=str(output),
            main_profile="Main",
            widget_profile="",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            method="release-testing",
        )
        wr.write_export_options(args)
        options = plistlib.loads(output.read_bytes())
        self.assertEqual(
            options["provisioningProfiles"], {wr.MAIN_BUNDLE_ID: "Main"}
        )

    def test_static_verify_without_widget_accepts_main_only_app(self) -> None:
        app = self.root / "Runner.app"
        app.mkdir()
        (app / "Runner").write_bytes(b"binary")
        (app / "Info.plist").write_bytes(
            plistlib.dumps(
                {
                    "CFBundleIdentifier": wr.MAIN_BUNDLE_ID,
                    "CFBundleExecutable": "Runner",
                    "CFBundleShortVersionString": "1.0.0",
                    "CFBundleVersion": "1",
                }
            )
        )
        args = argparse.Namespace(
            platform="ios", mode="static", require_arm64=False
        )
        with mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}):
            wr.verify_bundle(wr.Bundle(app, "main"), args)

    def test_signed_verify_without_widget_only_checks_main_profile(self) -> None:
        app = self.root / "Runner-signed.app"
        app.mkdir()
        (app / "Runner").write_bytes(b"binary")
        (app / "Info.plist").write_bytes(
            plistlib.dumps(
                {
                    "CFBundleIdentifier": wr.MAIN_BUNDLE_ID,
                    "CFBundleExecutable": "Runner",
                    "CFBundleShortVersionString": "1.0.0",
                    "CFBundleVersion": "1",
                }
            )
        )
        args = argparse.Namespace(
            platform="ios", mode="signed", require_arm64=True
        )
        with (
            mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}),
            mock.patch.object(wr, "_verify_codesign") as codesign,
            mock.patch.object(wr, "_codesign_entitlements", return_value={}),
            mock.patch.object(wr, "_verify_embedded_ios_profile") as profile,
        ):
            wr.verify_bundle(wr.Bundle(app, "main"), args)
        codesign.assert_called_once()
        profile.assert_called_once()
        self.assertEqual(profile.call_args.args[0].role, "main")


class IosWidgetSwitchTest(unittest.TestCase):
    def test_default_remains_enabled(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("IOS_WIDGET_ENABLED", None)
            self.assertTrue(wr.ios_widget_enabled())

    def test_invalid_value_is_rejected(self) -> None:
        with mock.patch.dict(os.environ, {"IOS_WIDGET_ENABLED": "maybe"}):
            with self.assertRaises(wr.ValidationError):
                wr.ios_widget_enabled()


if __name__ == "__main__":
    unittest.main()
