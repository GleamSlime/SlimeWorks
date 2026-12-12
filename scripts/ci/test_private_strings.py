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
