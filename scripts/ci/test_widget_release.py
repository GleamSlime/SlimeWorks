#!/usr/bin/env python3
"""Widget 发布脚本的离线回归测试；不接触钥匙串、证书或真实 profile。"""

from __future__ import annotations

import argparse
import datetime as dt
import os
import pathlib
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest
from unittest import mock

import widget_release as wr


class IosWidgetDisabledTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="widget-release-test-")
        self.root = pathlib.Path(self.temp.name)
        self.env = mock.patch.dict(
            os.environ,
            {"IOS_WIDGET_ENABLED": "false", "IOS_KEYBOARD_ENABLED": "false"},
        )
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


class IosKeyboardExtensionTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="keyboard-release-test-")
        self.root = pathlib.Path(self.temp.name)

    def tearDown(self) -> None:
        self.temp.cleanup()

    def _project_copy(self) -> pathlib.Path:
        ios = self.root / "ios"
        project_dir = ios / "Runner.xcodeproj"
        (ios / "Runner").mkdir(parents=True)
        project_dir.mkdir(parents=True)
        project = project_dir / "project.pbxproj"
        shutil.copyfile(wr.ROOT / "ios/Runner.xcodeproj/project.pbxproj", project)
        shutil.copyfile(
            wr.ROOT / "ios/Runner/Runner.entitlements",
            ios / "Runner/Runner.entitlements",
        )
        return project

    def _configure_args(self, project: pathlib.Path, **overrides) -> argparse.Namespace:
        values = dict(
            project=str(project),
            main_profile="Main",
            widget_profile="Widget",
            keyboard_profile="Keyboard",
            identity="Apple Distribution",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            keyboard_bundle_id=wr.KEYBOARD_BUNDLE_ID,
            disable_explicit_modules=True,
        )
        values.update(overrides)
        return argparse.Namespace(**values)

    def _release_block(self, text: str, bundle_id: str) -> str:
        import re

        for match in re.finditer(
            r"\t\t[A-Fa-f0-9]+ /\* Release \*/ = \{\n(.*?)\n\t\t\};",
            text,
            re.DOTALL,
        ):
            if f"PRODUCT_BUNDLE_IDENTIFIER = {bundle_id};" in match.group(1):
                return match.group(1)
        self.fail(f"找不到 {bundle_id} 的 Release 配置")

    def _embed_phase_block(self, text: str) -> str:
        marker = f"\t\t{wr.IOS_EMBED_EXTENSIONS_PHASE_ID} /* Embed App Extensions */ = {{"
        start = text.index(marker)
        end = text.index("\n\t\t};", start)
        return text[start:end]

    def test_install_profiles_validates_keyboard_role(self) -> None:
        github_env = self.root / "github.env"
        args = argparse.Namespace(
            main_env="MAIN_PROFILE",
            widget_env="WIDGET_PROFILE",
            keyboard_env="KEYBOARD_PROFILE",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            keyboard_bundle_id=wr.KEYBOARD_BUNDLE_ID,
            github_env=str(github_env),
            work_dir=str(self.root / "profiles"),
        )
        env = {
            "MAIN_PROFILE": "bWFpbg==",
            "WIDGET_PROFILE": "d2lkZ2V0",
            "KEYBOARD_PROFILE": "a2V5Ym9hcmQ=",
        }
        calls: list[dict] = []

        def fake_validate(profile, **kwargs):
            calls.append(kwargs)
            role = kwargs["role"]
            return (f"{role.title()}Profile", f"{role}-uuid")

        with (
            mock.patch.dict(
                os.environ,
                env,
                clear=False,
            ),
            mock.patch.dict(
                os.environ,
                {"IOS_WIDGET_ENABLED": "true", "IOS_KEYBOARD_ENABLED": "true"},
                clear=False,
            ),
            mock.patch.object(pathlib.Path, "home", return_value=self.root),
            mock.patch.object(wr, "decode_profile", return_value={}),
            mock.patch.object(wr, "validate_profile", side_effect=fake_validate),
            mock.patch.object(wr.shutil, "copyfile"),
            mock.patch.object(wr.os, "chmod"),
        ):
            wr.install_profiles(args)
        self.assertEqual([c["role"] for c in calls], ["main", "widget", "keyboard"])
        self.assertEqual(calls[2]["bundle_id"], wr.KEYBOARD_BUNDLE_ID)
        output = github_env.read_text()
        self.assertIn("IOS_KEYBOARD_PROFILE_NAME=KeyboardProfile", output)
        self.assertIn("IOS_KEYBOARD_PROFILE_UUID=keyboard-uuid", output)

    def test_configure_enables_all_three_manual_signing_targets(self) -> None:
        project = self._project_copy()
        args = self._configure_args(project)
        with mock.patch.dict(
            os.environ,
            {"IOS_WIDGET_ENABLED": "true", "IOS_KEYBOARD_ENABLED": "true"},
        ):
            wr.configure_ios_project(args)
            wr.configure_ios_project(args)
            wr.check_source(argparse.Namespace(platform="ios"))
        text = project.read_text()
        keyboard = self._release_block(text, wr.KEYBOARD_BUNDLE_ID)
        self.assertEqual(wr._existing_setting(keyboard, "CODE_SIGN_STYLE"), "Manual")
        self.assertEqual(
            wr._existing_setting(keyboard, "CODE_SIGN_ENTITLEMENTS"),
            wr.IOS_KEYBOARD_PROJECT_ENTITLEMENTS,
        )
        self.assertEqual(
            wr._existing_setting(keyboard, "PROVISIONING_PROFILE_SPECIFIER"),
            "Keyboard",
        )
        start = text.index("97C146ED1CF9000F007C117D /* Runner */ = {")
        end = text.index("\n\t\t};", start)
        runner = text[start:end]
        self.assertIn(wr.IOS_KEYBOARD_DEPENDENCY_ID, runner)
        self.assertIn(wr.IOS_EMBED_EXTENSIONS_PHASE_ID, runner)
        self.assertIn(wr.IOS_KEYBOARD_EMBED_BUILD_FILE_ID, text)
        self.assertIn(wr.IOS_WIDGET_EMBED_BUILD_FILE_ID, text)

    def test_configure_keyboard_disabled_removes_only_keyboard_embed(self) -> None:
        project = self._project_copy()
        args = self._configure_args(project, keyboard_profile="")
        with mock.patch.dict(
            os.environ,
            {"IOS_WIDGET_ENABLED": "true", "IOS_KEYBOARD_ENABLED": "false"},
        ):
            wr.configure_ios_project(args)
        text = project.read_text()
        start = text.index("97C146ED1CF9000F007C117D /* Runner */ = {")
        end = text.index("\n\t\t};", start)
        runner = text[start:end]
        self.assertNotIn(wr.IOS_KEYBOARD_DEPENDENCY_ID, runner)
        self.assertIn(wr.IOS_WIDGET_DEPENDENCY_ID, runner)
        self.assertIn(wr.IOS_EMBED_EXTENSIONS_PHASE_ID, runner)
        embed = self._embed_phase_block(text)
        self.assertNotIn(wr.IOS_KEYBOARD_EMBED_BUILD_FILE_ID, embed)
        self.assertIn(wr.IOS_WIDGET_EMBED_BUILD_FILE_ID, embed)
        main = self._release_block(text, wr.MAIN_BUNDLE_ID)
        self.assertEqual(
            wr._existing_setting(main, "CODE_SIGN_ENTITLEMENTS"),
            "Runner/Runner.entitlements",
        )

    def test_configure_widget_disabled_keeps_shared_entitlements_for_keyboard(self) -> None:
        project = self._project_copy()
        args = self._configure_args(project, widget_profile="")
        with mock.patch.dict(
            os.environ,
            {"IOS_WIDGET_ENABLED": "false", "IOS_KEYBOARD_ENABLED": "true"},
        ):
            wr.configure_ios_project(args)
        text = project.read_text()
        start = text.index("97C146ED1CF9000F007C117D /* Runner */ = {")
        end = text.index("\n\t\t};", start)
        runner = text[start:end]
        self.assertNotIn(wr.IOS_WIDGET_DEPENDENCY_ID, runner)
        self.assertIn(wr.IOS_KEYBOARD_DEPENDENCY_ID, runner)
        self.assertIn(wr.IOS_EMBED_EXTENSIONS_PHASE_ID, runner)
        embed = self._embed_phase_block(text)
        self.assertNotIn(wr.IOS_WIDGET_EMBED_BUILD_FILE_ID, embed)
        self.assertIn(wr.IOS_KEYBOARD_EMBED_BUILD_FILE_ID, embed)
        main = self._release_block(text, wr.MAIN_BUNDLE_ID)
        self.assertEqual(
            wr._existing_setting(main, "CODE_SIGN_ENTITLEMENTS"),
            "Runner/Runner.entitlements",
        )
        keyboard = self._release_block(text, wr.KEYBOARD_BUNDLE_ID)
        self.assertEqual(wr._existing_setting(keyboard, "CODE_SIGN_STYLE"), "Manual")
        self.assertEqual(
            wr._existing_setting(keyboard, "PROVISIONING_PROFILE_SPECIFIER"),
            "Keyboard",
        )
        self.assertFalse((self.root / "ios/Runner/CIWithoutWidget.entitlements").exists())

    def test_export_options_includes_keyboard_profile(self) -> None:
        output = self.root / "ExportOptions.plist"
        args = argparse.Namespace(
            output=str(output),
            main_profile="Main",
            widget_profile="Widget",
            keyboard_profile="Keyboard",
            team_id=wr.DEFAULT_TEAM_ID,
            main_bundle_id=wr.MAIN_BUNDLE_ID,
            widget_bundle_id=wr.WIDGET_BUNDLE_ID,
            keyboard_bundle_id=wr.KEYBOARD_BUNDLE_ID,
            method="release-testing",
        )
        with mock.patch.dict(
            os.environ,
            {"IOS_WIDGET_ENABLED": "true", "IOS_KEYBOARD_ENABLED": "true"},
        ):
            wr.write_export_options(args)
        options = plistlib.loads(output.read_bytes())
        self.assertEqual(
            options["provisioningProfiles"],
            {
                wr.MAIN_BUNDLE_ID: "Main",
                wr.WIDGET_BUNDLE_ID: "Widget",
                wr.KEYBOARD_BUNDLE_ID: "Keyboard",
            },
        )

    def _build_ios_app(self, *, with_keyboard: bool) -> pathlib.Path:
        app = self.root / "Runner.app"
        if app.exists():
            shutil.rmtree(app)
        app.mkdir(parents=True)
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
        if with_keyboard:
            keyboard = app / "PlugIns/SlimeWorksKeyboard.appex"
            keyboard.mkdir(parents=True)
            (keyboard / "SlimeWorksKeyboard").write_bytes(b"binary")
            (keyboard / "Info.plist").write_bytes(
                plistlib.dumps(
                    {
                        "CFBundleIdentifier": wr.KEYBOARD_BUNDLE_ID,
                        "CFBundleExecutable": "SlimeWorksKeyboard",
                        "CFBundleShortVersionString": "1.0.0",
                        "CFBundleVersion": "1",
                        "NSExtension": {
                            "NSExtensionPointIdentifier": wr.KEYBOARD_POINT_ID,
                            "NSExtensionPrincipalClass": "SlimeWorksKeyboard.KeyboardViewController",
                            "NSExtensionAttributes": {
                                "PrimaryLanguage": "zh-Hans",
                                "RequestsOpenAccess": False,
                            },
                        },
                    }
                )
            )
        return app

    def test_static_verify_accepts_keyboard_only_app_and_rejects_when_disabled(self) -> None:
        app = self._build_ios_app(with_keyboard=True)
        args = argparse.Namespace(
            platform="ios", mode="static", require_arm64=False
        )
        with (
            mock.patch.dict(
                os.environ,
                {"IOS_WIDGET_ENABLED": "false", "IOS_KEYBOARD_ENABLED": "true"},
            ),
            mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}),
        ):
            wr.verify_bundle(wr.Bundle(app, "main"), args)
        with (
            mock.patch.dict(
                os.environ,
                {"IOS_WIDGET_ENABLED": "false", "IOS_KEYBOARD_ENABLED": "false"},
            ),
            mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}),
        ):
            with self.assertRaises(wr.ValidationError):
                wr.verify_bundle(wr.Bundle(app, "main"), args)
        shutil.rmtree(app / "PlugIns")
        with (
            mock.patch.dict(
                os.environ,
                {"IOS_WIDGET_ENABLED": "false", "IOS_KEYBOARD_ENABLED": "true"},
            ),
            mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}),
        ):
            with self.assertRaises(wr.ValidationError):
                wr.verify_bundle(wr.Bundle(app, "main"), args)


class MacosWidgetDisabledTest(unittest.TestCase):
    def setUp(self) -> None:
        self.temp = tempfile.TemporaryDirectory(prefix="mac-widget-test-")
        self.root = pathlib.Path(self.temp.name)
        self.env = mock.patch.dict(os.environ, {"MACOS_WIDGET_ENABLED": "false"})
        self.env.start()

    def tearDown(self) -> None:
        self.env.stop()
        self.temp.cleanup()

    def _project_copy(self) -> tuple[pathlib.Path, pathlib.Path]:
        macos = self.root / "macos"
        project_dir = macos / "Runner.xcodeproj"
        runner_dir = macos / "Runner"
        project_dir.mkdir(parents=True)
        runner_dir.mkdir()
        project = project_dir / "project.pbxproj"
        shutil.copyfile(wr.ROOT / "macos/Runner.xcodeproj/project.pbxproj", project)
        shutil.copyfile(
            wr.ROOT / "macos/Runner/Release.entitlements",
            runner_dir / "Release.entitlements",
        )
        return macos, project

    def test_disable_command_is_idempotent_and_removes_restricted_groups(self) -> None:
        macos, project = self._project_copy()
        args = argparse.Namespace(project=str(project))
        wr.disable_macos_widget(args)
        wr.disable_macos_widget(args)

        text = project.read_text()
        start = text.index("33CC10EC2044A3C60003C045 /* Runner */ = {")
        end = text.index("\n\t\t};", start)
        runner = text[start:end]
        self.assertNotIn("70A168DAAB51636F24A1682F", runner)
        self.assertNotIn("8CE0F54D631E559402229AAE", runner)
        entitlements = plistlib.loads(
            (macos / "Runner/Release.entitlements").read_bytes()
        )
        self.assertNotIn(wr.APP_GROUP_KEY, entitlements)
        self.assertNotIn(wr.KEYCHAIN_GROUP_KEY, entitlements)
        self.assertTrue(entitlements["com.apple.security.network.client"])

    @unittest.skipUnless(sys.platform == "darwin", "plutil 仅 macOS 提供")
    def test_disable_command_keeps_xcode_project_syntax_valid(self) -> None:
        _, project = self._project_copy()
        args = argparse.Namespace(project=str(project))
        wr.disable_macos_widget(args)
        lint = subprocess.run(
            ["plutil", "-lint", str(project)], capture_output=True, text=True
        )
        self.assertEqual(lint.returncode, 0, lint.stdout + lint.stderr)

    def test_check_source_without_widget_only_checks_main_file_exists(self) -> None:
        with mock.patch.object(wr, "ROOT", self.root):
            main = self.root / "macos/Runner/Release.entitlements"
            main.parent.mkdir(parents=True)
            main.write_bytes(plistlib.dumps({"com.apple.security.network.client": True}))
            wr.check_source(argparse.Namespace(platform="macos"))

    def test_verify_without_widget_rejects_appex_and_accepts_main_only(self) -> None:
        app = self.root / "Slime.app"
        widget = app / "Contents/PlugIns/SlimeWidgets.appex"
        (app / "Contents/MacOS").mkdir(parents=True)
        widget.mkdir(parents=True)
        common = {
            "CFBundleShortVersionString": "1.0.0",
            "CFBundleVersion": "1",
            "WidgetAppGroup": wr.EXPECTED_GROUPS["macos"],
            "WidgetKeychainAccessGroup": wr.EXPECTED_KEYCHAIN_GROUP,
        }
        (app / "Contents/Info.plist").write_bytes(
            plistlib.dumps(
                {
                    **common,
                    "CFBundleIdentifier": wr.MAIN_BUNDLE_ID,
                    "CFBundleExecutable": "Slime",
                }
            )
        )
        (widget / "Info.plist").write_bytes(
            plistlib.dumps(
                {
                    **common,
                    "CFBundleIdentifier": wr.WIDGET_BUNDLE_ID,
                    "CFBundleExecutable": "SlimeWidgets",
                    "NSExtension": {
                        "NSExtensionPointIdentifier": wr.WIDGET_POINT_ID
                    },
                }
            )
        )
        args = argparse.Namespace(
            platform="macos", mode="static", require_arm64=False
        )
        with mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}):
            with self.assertRaises(wr.ValidationError):
                wr.verify_bundle(wr.Bundle(app, "main"), args)

        shutil.rmtree(widget)
        with mock.patch.object(wr.Bundle, "architectures", return_value={"arm64"}):
            wr.verify_bundle(wr.Bundle(app, "main"), args)


class MacosProvisioningRequirementTest(unittest.TestCase):
    def test_signed_widget_requires_matching_provision_profiles(self) -> None:
        app = pathlib.Path("/tmp/unused-macos-widget.app")
        main = wr.Bundle.__new__(wr.Bundle)
        main.path = app
        main.role = "main"
        widget = wr.Bundle.__new__(wr.Bundle)
        widget.path = app / "Contents/PlugIns/SlimeWidgets.appex"
        widget.role = "widget"
        with self.assertRaises(wr.ValidationError):
            wr._verify_embedded_macos_profiles(main, widget)


class IosProfileEntitlementTest(unittest.TestCase):
    def _profile(self, keychain_groups):
        return {
            "Name": "Test",
            "UUID": "7944d4bb-ce90-4e15-9f61-c5d3b0137f1b",
            "TeamIdentifier": [wr.DEFAULT_TEAM_ID],
            "ExpirationDate": dt.datetime.now(dt.timezone.utc) + dt.timedelta(days=30),
            "Entitlements": {
                "application-identifier": f"{wr.DEFAULT_TEAM_ID}.{wr.MAIN_BUNDLE_ID}",
                wr.APP_GROUP_KEY: ["group.com.gleamslime.works.widgets"],
                wr.KEYCHAIN_GROUP_KEY: keychain_groups,
            },
        }

    def test_team_wildcard_keychain_group_is_accepted(self):
        name, uuid = wr.validate_profile(
            self._profile([f"{wr.DEFAULT_TEAM_ID}.*", "com.apple.token"]),
            role="main",
            team_id=wr.DEFAULT_TEAM_ID,
            bundle_id=wr.MAIN_BUNDLE_ID,
            expected_group="group.com.gleamslime.works.widgets",
        )
        self.assertEqual((name, uuid), ("Test", "7944d4bb-ce90-4e15-9f61-c5d3b0137f1b"))

    def test_explicit_shared_keychain_group_is_accepted(self):
        wr.validate_profile(
            self._profile([wr.EXPECTED_KEYCHAIN_GROUP]),
            role="main",
            team_id=wr.DEFAULT_TEAM_ID,
            bundle_id=wr.MAIN_BUNDLE_ID,
            expected_group="group.com.gleamslime.works.widgets",
        )

    def test_foreign_keychain_team_is_rejected(self):
        with self.assertRaises(wr.ValidationError):
            wr.validate_profile(
                self._profile(["OTHER.*"]),
                role="main",
                team_id=wr.DEFAULT_TEAM_ID,
                bundle_id=wr.MAIN_BUNDLE_ID,
                expected_group="group.com.gleamslime.works.widgets",
            )


class IosWidgetSwitchTest(unittest.TestCase):
    def test_default_remains_enabled(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("IOS_WIDGET_ENABLED", None)
            self.assertTrue(wr.ios_widget_enabled())

    def test_invalid_value_is_rejected(self) -> None:
        with mock.patch.dict(os.environ, {"IOS_WIDGET_ENABLED": "maybe"}):
            with self.assertRaises(wr.ValidationError):
                wr.ios_widget_enabled()

    def test_keyboard_default_remains_enabled(self) -> None:
        with mock.patch.dict(os.environ, {}, clear=False):
            os.environ.pop("IOS_KEYBOARD_ENABLED", None)
            self.assertTrue(wr.ios_keyboard_enabled())

    def test_keyboard_invalid_value_is_rejected(self) -> None:
        with mock.patch.dict(os.environ, {"IOS_KEYBOARD_ENABLED": "maybe"}):
            with self.assertRaises(wr.ValidationError):
                wr.ios_keyboard_enabled()


class DmgAttachRetryTest(unittest.TestCase):
    def _result(self, code: int, stderr: str = "") -> subprocess.CompletedProcess:
        return subprocess.CompletedProcess(args=["hdiutil"], returncode=code, stdout="", stderr=stderr)

    def test_transient_attach_failure_is_retried(self) -> None:
        results = [
            self._result(1, "hdiutil: attach failed - Resource temporarily unavailable"),
            self._result(1, "hdiutil: attach failed - Resource temporarily unavailable"),
            self._result(0),
        ]
        with (
            mock.patch.object(wr, "run", side_effect=results) as run,
            mock.patch.object(wr.time, "sleep") as sleep,
        ):
            wr._attach_dmg(pathlib.Path("x.dmg"), pathlib.Path("mnt"))
        self.assertEqual(run.call_count, 3)
        self.assertEqual(sleep.call_count, 2)

    def test_attach_failure_after_retries_raises(self) -> None:
        with (
            mock.patch.object(
                wr,
                "run",
                return_value=self._result(1, "hdiutil: attach failed"),
            ) as run,
            mock.patch.object(wr.time, "sleep"),
        ):
            with self.assertRaises(wr.ValidationError):
                wr._attach_dmg(pathlib.Path("x.dmg"), pathlib.Path("mnt"))
        self.assertEqual(run.call_count, 5)


if __name__ == "__main__":
    unittest.main()
