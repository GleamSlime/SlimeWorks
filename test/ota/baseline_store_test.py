#!/usr/bin/env python3
"""baseline_store 的离线测试：用假 gh 验证选择、防覆盖与恢复。"""

from __future__ import annotations

import hashlib
import importlib.util
import io
import json
import sys
import tarfile
import tempfile
import unittest
from pathlib import Path
from unittest import mock

ROOT = Path(__file__).resolve().parents[2]
SPEC = importlib.util.spec_from_file_location(
    "baseline_store", ROOT / "scripts/ota/baseline_store.py"
)
assert SPEC and SPEC.loader
store = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = store
SPEC.loader.exec_module(store)


def make_release(path: Path, fingerprint: str) -> None:
    release = {
        "schema": 5,
        "flavor": "default",
        "version_code": "123",
        "abi": "ios-arm64",
        "compile": {"fingerprint": fingerprint, "manifest_sha256": "a" * 64},
    }
    with tarfile.open(path, "w:gz") as archive:
        payload = json.dumps(release).encode()
        info = tarfile.TarInfo("baseline/release.manifest.json")
        info.size = len(payload)
        archive.addfile(info, io.BytesIO(payload))


class BaselineStoreTest(unittest.TestCase):
    def test_verify_draft_reads_json_and_rejects_published_release(self) -> None:
        calls = []

        def fake_gh(args, *, check=True):
            calls.append(args)
            return mock.Mock(returncode=0, stdout='{"isDraft": true}', stderr="")

        with mock.patch.object(store, "run_gh", side_effect=fake_gh):
            store.ensure_draft_release("owner/repo")
        self.assertIn("--json", calls[0])
        self.assertIn("isDraft", calls[0])

        with mock.patch.object(
            store,
            "run_gh",
            return_value=mock.Mock(returncode=0, stdout='{"isDraft": false}', stderr=""),
        ):
            with self.assertRaises(RuntimeError):
                store.ensure_draft_release("owner/repo")

    def test_only_compile_referenced_by_release_is_selected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fp = "b" * 64
            release = root / "release-default-123-ios-arm64.tar.gz"
            compile_object = root / f"compile-{fp}.tar.gz"
            unrelated = root / f"compile-{'c' * 64}.tar.gz"
            make_release(release, fp)
            compile_object.write_bytes(b"compile")
            unrelated.write_bytes(b"other")
            files = store.collect_upload_files(root, "123")
            self.assertEqual(files, [release, compile_object])

    def test_release_manifest_at_archive_root_is_accepted(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fp = "e" * 64
            release = root / "release-default-123-ios-arm64.tar.gz"
            release_payload = {
                "schema": 5,
                "compile": {"fingerprint": fp, "manifest_sha256": "a" * 64},
            }
            with tarfile.open(release, "w:gz") as archive:
                payload = json.dumps(release_payload).encode()
                info = tarfile.TarInfo("release.manifest.json")
                info.size = len(payload)
                archive.addfile(info, io.BytesIO(payload))
            self.assertEqual(store.compile_name_for_release(release), f"compile-{fp}.tar.gz")

    def test_existing_same_hash_accepted_but_different_hash_rejected(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp) / f"compile-{'d' * 64}.tar.gz"
            path.write_bytes(b"same")
            digest = hashlib.sha256(b"same").hexdigest()
            assets = {path.name: {"digest": f"sha256:{digest}"}}
            with (
                mock.patch.object(store, "ensure_draft_release"),
                mock.patch.object(store, "list_assets", return_value=assets),
            ):
                receipt = store.upload("owner/repo", [path])[0]
                self.assertEqual(receipt["status"], "existing")
            assets[path.name]["digest"] = f"sha256:{'0' * 64}"
            with (
                mock.patch.object(store, "ensure_draft_release"),
                mock.patch.object(store, "list_assets", return_value=assets),
            ):
                with self.assertRaisesRegex(RuntimeError, "拒绝覆盖"):
                    store.upload("owner/repo", [path])

    def test_download_restores_release_and_linked_compile_with_digest(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            fp = "e" * 64
            release_name = "release-default-456-ios-arm64.tar.gz"
            compile_name = f"compile-{fp}.tar.gz"
            source = root / "source"
            source.mkdir()
            make_release(source / release_name, fp)
            (source / compile_name).write_bytes(b"compile")
            assets = {
                name: {
                    "name": name,
                    "digest": "sha256:"
                    + hashlib.sha256((source / name).read_bytes()).hexdigest(),
                }
                for name in [release_name, compile_name]
            }

            def fake_gh(args, *, check=True):
                if args[:2] == ["release", "view"]:
                    return mock.Mock(
                        returncode=0,
                        stdout=json.dumps({"assets": list(assets.values())}),
                        stderr="",
                    )
                if args[:2] == ["release", "download"]:
                    pattern = args[args.index("--pattern") + 1]
                    destination = Path(args[args.index("--dir") + 1])
                    destination.mkdir(parents=True, exist_ok=True)
                    (destination / pattern).write_bytes((source / pattern).read_bytes())
                    return mock.Mock(returncode=0, stdout="", stderr="")
                raise AssertionError(args)

            destination = root / "store"
            with mock.patch.object(store, "run_gh", side_effect=fake_gh):
                selected = store.download("owner/repo", "456", destination)
            self.assertEqual(selected, [release_name, compile_name])
            self.assertEqual((destination / compile_name).read_bytes(), b"compile")

    def test_available_hosts_sorts_numerically_and_ignores_incomplete_sets(self) -> None:
        assets = {
            "host-context-31.json": {},
            "host-build-info-31.dart": {},
            "release-default-31-ios-arm64.tar.gz": {},
            "host-context-100.json": {},
            "host-build-info-100.dart": {},
            "release-default-100-ios-arm64.tar.gz": {},
            # 缺 build_info，不能复现编译上下文。
            "host-context-101.json": {},
            "release-default-101-ios-arm64.tar.gz": {},
        }
        hosts = store.available_hosts(assets)
        self.assertEqual([host["version_code"] for host in hosts], ["100", "31"])

    def test_host_context_round_trip_uses_versioned_names(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            context = root / "context-input.json"
            build_info = root / "build_info-input.dart"
            context.write_text('{"version_code":"789"}')
            build_info.write_text("// host build info\n")
            uploaded = {}

            def fake_upload(repo, files):
                for path in files:
                    uploaded[path.name] = path.read_bytes()
                return [{"name": path.name} for path in files]

            with mock.patch.object(store, "upload", side_effect=fake_upload):
                store.upload_context("owner/repo", "789", context, build_info)

            self.assertEqual(
                set(uploaded),
                {"host-context-789.json", "host-build-info-789.dart"},
            )
            assets = {
                name: {
                    "digest": "sha256:" + hashlib.sha256(payload).hexdigest(),
                }
                for name, payload in uploaded.items()
            }

            def fake_gh(args, *, check=True):
                if args[:2] == ["release", "download"]:
                    pattern = args[args.index("--pattern") + 1]
                    destination = Path(args[args.index("--dir") + 1])
                    destination.mkdir(parents=True, exist_ok=True)
                    (destination / pattern).write_bytes(uploaded[pattern])
                    return mock.Mock(returncode=0, stdout="", stderr="")
                raise AssertionError(args)

            destination = root / "restored"
            with (
                mock.patch.object(store, "list_assets", return_value=assets),
                mock.patch.object(store, "run_gh", side_effect=fake_gh),
            ):
                restored_context, restored_build_info = store.download_context(
                    "owner/repo", "789", destination
                )
            self.assertEqual(restored_context.read_bytes(), context.read_bytes())
            self.assertEqual(
                restored_build_info.read_bytes(), build_info.read_bytes()
            )


if __name__ == "__main__":
    unittest.main()
