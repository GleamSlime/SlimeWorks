#!/usr/bin/env python3
"""appcast 版本合并与并发回写测试。"""

from __future__ import annotations

import importlib.util
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import tempfile
import unittest

MODULE_PATH = Path(__file__).with_name("appcast_update.py")
SPEC = importlib.util.spec_from_file_location("appcast_update", MODULE_PATH)
assert SPEC and SPEC.loader
appcast = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(appcast)


def render(build_code: int, label: str | None = None) -> str:
    return appcast.render_appcast(
        repo="GleamSlime/SlimeWorks",
        version="1.0.0",
        build_label=label or f"20261217.test{build_code}",
        build_code=build_code,
        tag=f"v1.0.0+{build_code}",
        dmg_filename=f"slime-{build_code}.dmg",
        exe_filename=f"slime-{build_code}.exe",
        dmg_size=100 + build_code,
        exe_size=200 + build_code,
        ed_signature=f"signature-{build_code}",
        date="Thu, 17 Dec 2026 01:00:00 +0000",
    )


class AppcastMergeTest(unittest.TestCase):
    def test_newer_build_replaces_both_platform_items(self) -> None:
        merged, changed = appcast.merge_appcast(render(553), render(554))
        self.assertTrue(changed)
        self.assertIn("v1.0.0+554", merged)
        self.assertIn("signature-554", merged)
        self.assertNotIn("v1.0.0+553", merged)
        self.assertEqual(appcast.build_code(merged), 554)

    def test_older_build_keeps_existing_newer_appcast(self) -> None:
        existing = render(554)
        merged, changed = appcast.merge_appcast(existing, render(553))
        self.assertFalse(changed)
        self.assertEqual(merged, existing)

    def test_same_build_retry_can_refresh_artifact_metadata(self) -> None:
        existing = render(554)
        rebuilt = render(554).replace("signature-554", "rebuilt-signature-554")
        merged, changed = appcast.merge_appcast(existing, rebuilt)
        self.assertTrue(changed)
        self.assertIn("rebuilt-signature-554", merged)

    def test_same_content_is_idempotent(self) -> None:
        existing = render(554)
        merged, changed = appcast.merge_appcast(existing, render(554))
        self.assertFalse(changed)
        self.assertEqual(merged, existing)

    def test_missing_build_is_rejected(self) -> None:
        with self.assertRaisesRegex(ValueError, "构建号"):
            appcast.build_code("<rss><channel><item /></channel></rss>")


class AppcastWorkflowContractTest(unittest.TestCase):
    def test_release_uses_version_aware_appcast_script(self) -> None:
        workflow = (Path(__file__).resolve().parents[2] / ".github/workflows/release.yml").read_text(
            encoding="utf-8"
        )
        self.assertIn("scripts/ci/appcast_update.py render", workflow)
        self.assertIn("scripts/ci/appcast_update.py publish", workflow)
        self.assertNotIn("git rebase origin/main", workflow)


class AppcastPublishTest(unittest.TestCase):
    def test_non_fast_forward_retries_from_latest_main(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            remote = root / "remote.git"
            seed = root / "seed"
            clone_a = root / "clone-a"
            clone_b = root / "clone-b"
            subprocess.run(["git", "init", "--bare", str(remote)], check=True, capture_output=True)
            # 不同平台的 init.defaultBranch 可能是 master；固定远端 HEAD，
            # 否则 clone_b 会在无父提交的 master 上准备“竞争版本”。
            self._git(["symbolic-ref", "HEAD", "refs/heads/main"], cwd=remote)
            self._git(["init", "-b", "main", str(seed)], cwd=root)
            self._configure(seed)
            self._write_appcast(seed, 553)
            self._git(["add", "docs/appcast.xml"], cwd=seed)
            self._git(["commit", "-m", "seed"], cwd=seed)
            self._git(["remote", "add", "origin", str(remote)], cwd=seed)
            self._git(["push", "-u", "origin", "main"], cwd=seed)
            self._git(["clone", str(remote), str(clone_a)], cwd=root)
            self._git(["clone", str(remote), str(clone_b)], cwd=root)
            self._configure(clone_a)
            self._configure(clone_b)
            # 只保留 FETCH_HEAD，验证每轮读取的是刚 fetch 的提交而非旧跟踪引用。
            self._git(["config", "--unset-all", "remote.origin.fetch"], cwd=clone_a)

            # B 先准备更新的 557。用 PATH 包装器在 A 第一次 push 前推送 B，
            # 不依赖 CI 的 hooksPath 或 Git 钩子环境。
            self._write_appcast(clone_b, 557)
            self._git(["add", "docs/appcast.xml"], cwd=clone_b)
            self._git(["commit", "-m", "newer release"], cwd=clone_b)
            real_git = shutil.which("git")
            assert real_git
            wrapper_dir = root / "bin"
            wrapper_dir.mkdir()
            marker = root / "race-triggered"
            wrapper = wrapper_dir / "git"
            wrapper.write_text(
                "#!/bin/sh\n"
                f"if [ \"$1\" = push ] && [ ! -f {shlex.quote(str(marker))} ]; then\n"
                f"  touch {shlex.quote(str(marker))}\n"
                "  unset GIT_DIR GIT_WORK_TREE GIT_INDEX_FILE\n"
                f"  {shlex.quote(real_git)} -C {shlex.quote(str(clone_b))} push origin HEAD:main || exit 1\n"
                "fi\n"
                f"exec {shlex.quote(real_git)} \"$@\"\n",
                encoding="utf-8",
            )
            wrapper.chmod(0o755)

            candidate = root / "candidate.xml"
            candidate.write_text(render(556), encoding="utf-8")
            previous_path = os.environ.get("PATH", "")
            previous_git_dir = os.environ.get("GIT_DIR")
            os.environ["PATH"] = f"{wrapper_dir}{os.pathsep}{previous_path}"
            os.environ["GIT_DIR"] = str(clone_a / ".git")
            try:
                appcast.publish_appcast(
                    repo=clone_a,
                    candidate=candidate,
                    message="docs: appcast 556",
                    attempts=3,
                    delay=0,
                )
            finally:
                os.environ["PATH"] = previous_path
                if previous_git_dir is None:
                    os.environ.pop("GIT_DIR", None)
                else:
                    os.environ["GIT_DIR"] = previous_git_dir

            # A 重试时读到竞争方更高的 557，不再提交较旧的 556。
            self.assertEqual(appcast.build_code(self._read_appcast(clone_a)), 557)
            self._git(["fetch", "origin", "main"], cwd=clone_a)
            remote_text = self._git(["show", "FETCH_HEAD:docs/appcast.xml"], cwd=clone_a)
            self.assertEqual(appcast.build_code(remote_text), 557)

            candidate.write_text(render(558), encoding="utf-8")
            appcast.publish_appcast(
                repo=clone_a,
                candidate=candidate,
                message="docs: appcast 558",
                attempts=1,
                delay=0,
            )
            self._git(["fetch", "origin", "main"], cwd=clone_a)
            remote_text = self._git(["show", "FETCH_HEAD:docs/appcast.xml"], cwd=clone_a)
            self.assertEqual(appcast.build_code(remote_text), 558)

    @staticmethod
    def _git(args: list[str], cwd: Path) -> str:
        result = subprocess.run(
            ["git", *args], cwd=cwd, check=True, text=True, capture_output=True
        )
        return result.stdout

    @classmethod
    def _configure(cls, repo: Path) -> None:
        cls._git(["config", "user.name", "test-bot"], cwd=repo)
        cls._git(["config", "user.email", "test@example.com"], cwd=repo)

    @classmethod
    def _write_appcast(cls, repo: Path, build_code: int) -> None:
        path = repo / "docs/appcast.xml"
        path.parent.mkdir(parents=True, exist_ok=True)
        path.write_text(render(build_code), encoding="utf-8")

    @staticmethod
    def _read_appcast(repo: Path) -> str:
        return (repo / "docs/appcast.xml").read_text(encoding="utf-8")


if __name__ == "__main__":
    unittest.main()
