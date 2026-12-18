#!/usr/bin/env python3
"""page 层 slime_rust 导入守卫测试。"""

from __future__ import annotations

import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest import mock

MODULE_PATH = Path(__file__).with_name("check_page_imports.py")
SPEC = importlib.util.spec_from_file_location("check_page_imports", MODULE_PATH)
assert SPEC and SPEC.loader
page_imports = importlib.util.module_from_spec(SPEC)
sys.modules[SPEC.name] = page_imports
SPEC.loader.exec_module(page_imports)


class PageImportGuardTest(unittest.TestCase):
    def test_new_page_import_is_rejected(self) -> None:
        with mock.patch.object(
            page_imports,
            "import_counts",
            return_value={"lib/pages/new_page.dart": 1},
        ), mock.patch.object(page_imports, "load_baseline", return_value={}):
            self.assertEqual(page_imports.check(), 1)

    def test_baselined_page_cannot_add_imports(self) -> None:
        with mock.patch.object(
            page_imports,
            "import_counts",
            return_value={"lib/pages/old_page.dart": 3},
        ), mock.patch.object(
            page_imports, "load_baseline", return_value={"lib/pages/old_page.dart": 2}
        ):
            self.assertEqual(page_imports.check(), 1)

    def test_baselined_page_may_shrink(self) -> None:
        with mock.patch.object(
            page_imports,
            "import_counts",
            return_value={"lib/pages/old_page.dart": 1},
        ), mock.patch.object(
            page_imports, "load_baseline", return_value={"lib/pages/old_page.dart": 2}
        ):
            self.assertEqual(page_imports.check(), 0)

    def test_baseline_update_does_not_admit_new_page(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            baseline = Path(temporary) / "baseline.txt"
            baseline.write_text("2 lib/pages/old_page.dart\n", encoding="utf-8")
            with mock.patch.object(page_imports, "BASELINE", baseline), \
                 mock.patch.object(
                     page_imports,
                     "import_counts",
                     return_value={
                         "lib/pages/old_page.dart": 2,
                         "lib/pages/new_page.dart": 1,
                     },
                 ), mock.patch.object(
                     page_imports,
                     "load_baseline",
                     return_value={"lib/pages/old_page.dart": 2},
                 ):
                page_imports.check(update=True)
            text = baseline.read_text(encoding="utf-8")
            self.assertIn("lib/pages/old_page.dart", text)
            self.assertNotIn("lib/pages/new_page.dart", text)

    def test_import_detection_matches_package_paths_only(self) -> None:
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            pages = root / "lib" / "pages"
            pages.mkdir(parents=True)
            (pages / "hit.dart").write_text(
                "import 'package:slime_rust/rust/api/manga.dart';\n"
                "// import 'package:slime_rust/rust/api/commented.dart';\n"
                "import 'package:slime_works/core/index.dart';\n",
                encoding="utf-8",
            )
            with mock.patch.object(page_imports, "ROOT", root):
                counts = page_imports.import_counts()
            self.assertEqual(counts, {"lib/pages/hit.dart": 1})


if __name__ == "__main__":
    unittest.main()
