#!/usr/bin/env python3
"""私密信息增量扫描规则测试。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import sys
import unittest

MODULE_PATH = Path(__file__).with_name("check_private_strings.py")
SPEC = importlib.util.spec_from_file_location("check_private_strings", MODULE_PATH)
assert SPEC and SPEC.loader
private = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = private
SPEC.loader.exec_module(private)


class PrivateStringsTest(unittest.TestCase):
    def test_detects_personal_path_and_token_without_printing_value(self) -> None:
        home = "/" + "Users/alice/secret/project"
        token = "ghp_" + "a" * 36
        self.assertIn("personal-home", private.scan_line(f'path = "{home}"'))
        self.assertIn("github-token", private.scan_line(f'token = "{token}"'))

    def test_allows_placeholders_and_example_domains(self) -> None:
        self.assertEqual([], private.scan_line('path = "/' + 'Users/example/project"'))
        self.assertEqual([], private.scan_line('url = "https://node.example.com"'))
        self.assertEqual([], private.scan_line("export SLIME_NODE_HOST=node.local"))

    def test_detects_pgyer_ukey_and_bare_long_hex(self) -> None:
        key = "a1b2c3d4" * 4  # 32 位 hex，模拟蒲公英上传密钥/UKey
        self.assertIn("pgyer-ukey", private.scan_line(f'_api_key = "{key}"'))
        self.assertIn("pgyer-ukey", private.scan_line(f"ukey: {key}"))
        self.assertIn("long-hex", private.scan_line(f'const secret = "{key}";'))

    def test_allows_digest_lines_for_long_hex(self) -> None:
        digest = "0123456789abcdef" * 4
        self.assertEqual([], private.scan_line(f'  sha256: "{digest}"'))

    def test_detects_chinese_address_and_meter_id(self) -> None:
        address = "测试" + "小区" + "9-8-7"
        self.assertIn("cn-address", private.scan_line(f'address = "{address}"'))
        self.assertIn("meter-id", private.scan_line("表号=" + "12345" + "678901"))

    def test_allows_placeholder_address_and_meter_id(self) -> None:
        self.assertEqual([], private.scan_line("示例小区1-1-101"))
        self.assertEqual([], private.scan_line("电表号 00000000000"))

    def test_parses_only_added_lines_and_new_line_numbers(self) -> None:
        diff = "\n".join(
            [
                "diff --git a/a.txt b/a.txt",
                "--- a/a.txt",
                "+++ b/a.txt",
                "@@ -3,2 +3,3 @@",
                " context",
                "-removed",
                "+added",
                " context",
            ]
        )
        entries = private.parse_diff(diff)
        self.assertEqual(entries, [("a.txt", 4, "added")])


if __name__ == "__main__":
    unittest.main()
