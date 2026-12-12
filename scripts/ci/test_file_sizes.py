#!/usr/bin/env python3
"""文件规模棘轮测试。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

MODULE_PATH = Path(__file__).with_name("check_file_sizes.py")
SPEC = importlib.util.spec_from_file_location("check_file_sizes", MODULE_PATH)
assert SPEC and SPEC.loader
sizes = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = sizes
SPEC.loader.exec_module(sizes)


class FileSizeRatchetTest(unittest.TestCase):
    def test_new_large_file_is_rejected(self) -> None:
        with mock.patch.object(sizes, "source_files", return_value={"lib/new.dart": 801}), \
             mock.patch.object(sizes, "load_baseline", return_value={}):
            self.assertEqual(sizes.check(), 1)

    def test_existing_file_cannot_grow(self) -> None:
        with mock.patch.object(sizes, "source_files", return_value={"rust/large.rs": 1501}), \
             mock.patch.object(sizes, "load_baseline", return_value={"rust/large.rs": 1500}):
            self.assertEqual(sizes.check(), 1)

    def test_existing_file_can_shrink(self) -> None:
        with mock.patch.object(sizes, "source_files", return_value={"rust/large.rs": 1499}), \
             mock.patch.object(sizes, "load_baseline", return_value={"rust/large.rs": 1500}):
            self.assertEqual(sizes.check(), 0)

    def test_baseline_update_does_not_admit_new_large_file(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            baseline = Path(temporary) / "baseline.txt"
            baseline.write_text("801 rust/old.rs\n", encoding="utf-8")
            with mock.patch.object(sizes, "BASELINE", baseline), \
                 mock.patch.object(sizes, "source_files", return_value={
                     "rust/old.rs": 700,
                     "rust/new.rs": 900,
                 }), \
                 mock.patch.object(sizes, "load_baseline", return_value={"rust/old.rs": 801}):
                sizes.check(update=True)
            text = baseline.read_text(encoding="utf-8")
            self.assertNotIn("rust/new.rs", text)
            self.assertNotIn("rust/old.rs", text)


if __name__ == "__main__":
    unittest.main()
