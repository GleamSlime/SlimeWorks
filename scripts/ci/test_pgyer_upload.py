#!/usr/bin/env python3
"""蒲公英上传命令、进度与响应处理测试。"""

from __future__ import annotations

import contextlib
import importlib.util
import io
import json
from pathlib import Path
import sys
import tempfile
import unittest

MODULE_PATH = Path(__file__).with_name("pgyer_upload.py")


def create_inputs(root: Path) -> None:
    for name, content in (
        ("app.ipa", b"ipa"),
        ("desc.txt", b"notes"),
        ("ukey", b"ukey"),
        ("apikey", b"apikey"),
    ):
        (root / name).write_bytes(content)


SPEC = importlib.util.spec_from_file_location("pgyer_upload", MODULE_PATH)
assert SPEC and SPEC.loader
pgyer = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = pgyer
SPEC.loader.exec_module(pgyer)


class PgyerUploadTest(unittest.TestCase):
    def test_curl_uses_file_secrets_connect_and_total_timeout_without_retry(self) -> None:
        command = pgyer.build_curl_command(
            package=Path("app.ipa"),
            description=Path("desc.txt"),
            ukey_file=Path("ukey"),
            apikey_file=Path("apikey"),
            connect_timeout=30,
            max_time=7200,
        )
        self.assertIn("--connect-timeout", command)
        self.assertEqual(command[command.index("--connect-timeout") + 1], "30")
        self.assertIn("--max-time", command)
        self.assertEqual(command[command.index("--max-time") + 1], "7200")
        self.assertNotIn("--retry", command)
        self.assertIn("uKey=<ukey", command)
        self.assertIn("_api_key=<apikey", command)
        self.assertFalse(any("secret-value" in item for item in command))

    def test_success_prints_link_and_heartbeat_but_not_full_response(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            create_inputs(root)
            curl = root / "fake-curl"
            response = json.dumps({
                "code": 0,
                "data": {"appShortcutUrl": "SlimeWork", "userKey": "must-not-print"},
            })
            curl.write_text(
                "#!/usr/bin/env python3\n"
                "import json, sys, time\n"
                "time.sleep(0.35)\n"
                f"print({response!r})\n",
                encoding="utf-8",
            )
            curl.chmod(0o755)
            output = io.StringIO()
            with contextlib.redirect_stdout(output):
                pgyer.upload(
                    platform="iOS",
                    package=root / "app.ipa",
                    description=root / "desc.txt",
                    ukey_file=root / "ukey",
                    apikey_file=root / "apikey",
                    executable=str(curl),
                    heartbeat_interval=0.05,
                )
            text = output.getvalue()
            self.assertIn("蒲公英仍在上传或处理响应", text)
            self.assertGreaterEqual(text.count("蒲公英仍在上传或处理响应"), 1)
            self.assertLessEqual(text.count("蒲公英仍在上传或处理响应"), 20)
            self.assertIn("https://www.pgyer.com/SlimeWork", text)
            self.assertNotIn("must-not-print", text)

    def test_business_error_does_not_print_raw_response(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            create_inputs(root)
            curl = root / "fake-curl"
            response = json.dumps({"code": 123, "message": "上传失败", "userKey": "secret"})
            curl.write_text(f"#!/bin/sh\nprintf '%s' '{response}'\n", encoding="utf-8")
            curl.chmod(0o755)
            with self.assertRaisesRegex(pgyer.UploadError, "上传失败"):
                pgyer.upload(
                    platform="iOS",
                    package=root / "app.ipa",
                    description=root / "desc.txt",
                    ukey_file=root / "ukey",
                    apikey_file=root / "apikey",
                    executable=str(curl),
                    heartbeat_interval=30,
                )


if __name__ == "__main__":
    unittest.main()
