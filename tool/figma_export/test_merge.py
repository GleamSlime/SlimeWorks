import json
import sys
import tempfile
import unittest
from pathlib import Path

sys.path.insert(0, str(Path(__file__).resolve().parent))
from merge import merge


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
                "slug: 'first'\nslug: 'second'", encoding="utf-8"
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


if __name__ == "__main__":
    unittest.main()
