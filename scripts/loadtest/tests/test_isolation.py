#!/usr/bin/env python3
"""隔离目录与生产保护校验的 Python 回归测试。"""

from __future__ import annotations

import json
import os
from pathlib import Path
import sys
import tempfile
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import isolation  # noqa: E402


class IsolationTests(unittest.TestCase):
    def setUp(self) -> None:
        self.temp_dir = tempfile.TemporaryDirectory(prefix="slime-lt-test-")
        self.addCleanup(self.temp_dir.cleanup)
        self.base = Path(self.temp_dir.name).resolve()
        # 伪 HOME 不放在 /tmp 下（/tmp 是隔离根容器），避免触发「隔离根包含家目录」拒绝。
        self.fake_home = Path("/slime-loadtest-test-home")
        self.env = {"HOME": str(self.fake_home)}

    def test_create_and_validate_isolated_tree(self) -> None:
        root = isolation.create_isolation_root(env=self.env)
        self.addCleanup(lambda: __import__("shutil").rmtree(root, ignore_errors=True))
        data_dir = root / "data"
        data_dir.mkdir()
        validated = isolation.validate_isolated_path(
            data_dir, role="--data-dir", env=self.env
        )
        self.assertEqual(validated.resolved, data_dir.resolve())
        self.assertEqual(validated.marker_root, root.resolve())

    def test_rejects_missing_marker(self) -> None:
        plain = self.base / "plain"
        plain.mkdir()
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path(plain, role="--data-dir", env=self.env)

    def test_rejects_relative_path(self) -> None:
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path("relative/dir", role="--data-dir", env=self.env)

    def test_rejects_home_and_descendant(self) -> None:
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path(
                self.fake_home, role="--data-dir", env=self.env
            )
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path(
                self.fake_home / "anything", role="--data-dir", env=self.env
            )

    def test_rejects_system_directories(self) -> None:
        for path in ("/etc", "/usr/local", "/"):
            with self.subTest(path=path):
                with self.assertRaises(isolation.IsolationError):
                    isolation.validate_isolated_path(path, role="--data-dir", env=self.env)

    def test_rejects_production_directory_inside_temp(self) -> None:
        root = isolation.create_isolation_root(
            self.base / "isolated-root", env=self.env
        )
        production = root / "real-production"
        production.mkdir()
        env = dict(self.env)
        env["SLIME_LOADTEST_PRODUCTION_DIRS"] = str(production)
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path(
                production, role="--data-dir", env=env
            )

    def test_rejects_symlink_escape_to_non_isolated_dir(self) -> None:
        root = isolation.create_isolation_root(
            self.base / "isolated-root2", env=self.env
        )
        outside = self.base / "outside"
        outside.mkdir()
        link = root / "escape"
        link.symlink_to(outside, target_is_directory=True)
        with self.assertRaises(isolation.IsolationError):
            isolation.validate_isolated_path(link, role="--data-dir", env=self.env)

    def test_config_requires_loopback_auth_and_isolated_media(self) -> None:
        root = isolation.create_isolation_root(
            self.base / "isolated-root3", env=self.env
        )
        data_dir = root / "data"
        media_dir = root / "media"
        data_dir.mkdir()
        media_dir.mkdir()
        config = {
            "host": "127.0.0.1",
            "port": 17888,
            "name": "test",
            "auth": "dummy-auth-for-test",
            "data_dir": str(data_dir),
            "media_roots": [str(media_dir)],
            "auto_update": False,
            "trusted_tls_termination": False,
        }
        config_path = root / "node.json"
        config_path.write_text(json.dumps(config), encoding="utf-8")
        validated = isolation.validate_node_config(config_path, data_dir, env=self.env)
        self.assertEqual(validated["data_dir"], str(data_dir.resolve()))
        self.assertEqual(validated["media_roots"], [str(media_dir.resolve())])

        bad_cases = [
            {"host": "0.0.0.0"},
            {"auth": ""},
            {"auto_update": True},
            {"media_roots": [str(self.base / "outside-media")]},
        ]
        for patch in bad_cases:
            with self.subTest(patch=patch):
                bad = dict(config)
                bad.update(patch)
                bad_path = root / "bad.json"
                bad_path.write_text(json.dumps(bad), encoding="utf-8")
                with self.assertRaises(isolation.IsolationError):
                    isolation.validate_node_config(bad_path, data_dir, env=self.env)

    def test_sanitized_env_removes_production_overrides(self) -> None:
        env = {
            "HOME": str(self.fake_home),
            "SLIME_NODE_DATA_DIR": str(self.fake_home / "prod"),
            "SLIME_NODE_AUTH": "prod-auth",
            "KEEP_ME": "1",
        }
        sanitized = isolation.sanitized_node_env(self.base / "data", env)
        self.assertNotIn("SLIME_NODE_DATA_DIR", sanitized)
        self.assertNotIn("SLIME_NODE_AUTH", sanitized)
        self.assertEqual(sanitized["KEEP_ME"], "1")
        self.assertEqual(sanitized["HOME"], str((self.base / "data").resolve()))

    def test_production_snapshot_detects_changes(self) -> None:
        env = dict(self.env)
        prod = self.base / "prod-state"
        env["SLIME_LOADTEST_PRODUCTION_DIRS"] = str(prod)
        before = isolation.snapshot_production_state(env)
        self.assertFalse(before[str(prod.resolve())]["exists"])
        prod.mkdir()
        (prod / "changed.txt").write_text("x", encoding="utf-8")
        after = isolation.snapshot_production_state(env)
        self.assertNotEqual(before, after)


if __name__ == "__main__":
    unittest.main()
