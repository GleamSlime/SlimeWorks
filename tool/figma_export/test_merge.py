import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from merge import merge


def routes_source(*slugs: str) -> str:
    return "\n".join(
        f"ExportRoute('/{slug}', '{slug}', slug: '{slug}')"
        for slug in slugs
    )


class MergeTest(unittest.TestCase):
    def test_merge_uses_given_root_and_route_order(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "report").mkdir()
            (root / "pages").mkdir()
            for slug in ("second", "first"):
                (root / "report" / f"{slug}.json").write_text(
                    json.dumps({"slug": slug, "ok": True}), encoding="utf-8"
                )
                (root / "pages" / f"{slug}.json").write_text(
                    json.dumps({"name": slug, "nodes": []}), encoding="utf-8"
                )
            routes = root / "routes.dart"
            routes.write_text(
                routes_source("first", "second"), encoding="utf-8"
            )

            count = merge(root, routes)

            self.assertEqual(count, 2)
            payload = json.loads((root / "pages.json").read_text("utf-8"))
            self.assertEqual(
                [page["slug"] for page in payload["pages"]],
                ["first", "second"],
            )
            self.assertEqual(
                [page["index"] for page in payload["pages"]], [1, 2]
            )

    def test_clean_distinguishes_warnings_from_written_pages(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "report").mkdir()
            (root / "pages").mkdir()
            for slug, warnings in (("clean", []), ("warned", ["overflow"])):
                (root / "report" / f"{slug}.json").write_text(
                    json.dumps(
                        {"slug": slug, "ok": True, "warnings": warnings}
                    ),
                    encoding="utf-8",
                )
                (root / "pages" / f"{slug}.json").write_text(
                    json.dumps({"name": slug, "nodes": []}), encoding="utf-8"
                )
            routes = root / "routes.dart"
            routes.write_text(
                routes_source("clean", "warned", "missing"),
                encoding="utf-8",
            )

            merge(root, routes)

            payload = json.loads((root / "pages.json").read_text("utf-8"))
            reports = {item["slug"]: item for item in payload["report"]}
            self.assertTrue(reports["clean"]["clean"])
            self.assertFalse(reports["warned"]["clean"])
            self.assertFalse(reports["missing"]["clean"])
            self.assertFalse(reports["missing"]["ok"])

    def test_visible_error_banner_marks_report_unclean(self):
        with tempfile.TemporaryDirectory() as temp:
            root = Path(temp)
            (root / "report").mkdir()
            (root / "pages").mkdir()
            pages = {
                "failed": ["初始化失败: mock 未实现"],
                "normal": ["错误日志", "暂无连接失败记录"],
            }
            for slug, texts in pages.items():
                (root / "report" / f"{slug}.json").write_text(
                    json.dumps({"slug": slug, "ok": True}), encoding="utf-8"
                )
                nodes = [{"kind": "TEXT", "text": text} for text in texts]
                (root / "pages" / f"{slug}.json").write_text(
                    json.dumps({"name": slug, "nodes": nodes}),
                    encoding="utf-8",
                )
            routes = root / "routes.dart"
            routes.write_text(
                routes_source("failed", "normal"), encoding="utf-8"
            )

            merge(root, routes)

            payload = json.loads((root / "pages.json").read_text("utf-8"))
            reports = {item["slug"]: item for item in payload["report"]}
            self.assertFalse(reports["failed"]["clean"])
            self.assertIn("初始化失败", reports["failed"]["visibleErrors"][0])
            self.assertTrue(reports["normal"]["clean"])
            self.assertNotIn("visibleErrors", reports["normal"])


if __name__ == "__main__":
    unittest.main()
