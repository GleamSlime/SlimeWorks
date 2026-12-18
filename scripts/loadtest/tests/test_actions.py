#!/usr/bin/env python3
"""节点只读 action 分类清单与压测接口覆盖回归测试。"""

from __future__ import annotations

import json
from pathlib import Path
import re
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import loadtest_node  # noqa: E402

LOADTEST_DIR = Path(__file__).resolve().parents[1]
REPO_ROOT = LOADTEST_DIR.parents[1]
CATALOG_PATH = LOADTEST_DIR / "action_catalog.json"


def minimal_state() -> dict:
    """构造覆盖 build_endpoints 所有字段的最小 seed state。"""
    return {
        "first_book": {
            "id": "novel-1",
            "title": "压测书",
            "file_path": "/tmp/isolated/novel-1.txt",
            "folder_id": "folder-1",
        },
        "search_keyword": "压测关键词",
        "media": {
            "collection_id": "collection-1",
            "collection_title": "集合",
            "item_id": "item-1",
            "item_path": "/tmp/isolated/media/image.png",
            "item_count": 6,
            "folder_id": "media-folder-1",
            "waveform_file": "/tmp/isolated/media/av/sample.wav",
        },
        "compression": {"directory_id": "dir-1", "job_id": "job-1"},
        "markdown": {
            "folder_id": "md-folder-1",
            "document_id": "md-doc-1",
            "image_ref": "image.png",
            "asset_ref": "asset.txt",
        },
        "music": {"playlist_id": "playlist-1", "item_id": "music-1", "cue_path": "/tmp/isolated/a.cue"},
        "ledger": {"account_id": 1, "category_id": 2, "rule_id": 3, "email_id": 4},
        "sentry": {"project_id": "1", "event_id": "0" * 31 + "1"},
        "automation": {"power_meter_id": "meter-1", "mijia_did": "did-1"},
        "debug_logs": {"device_id": "device-1", "date": "2026-12-18"},
        "novel_extras": {"ai_task_id": "task-1"},
    }


def collect_source_actions() -> set[str]:
    """从 Rust 节点分发器与各子模块枚举当前仓库里的全部 action。"""
    actions: set[str] = set()
    handlers = (REPO_ROOT / "rust/src/node_server/handlers.rs").read_text(encoding="utf-8")
    for line in handlers.splitlines():
        # 只取 dispatch_action_inner 顶层 match 分支（8 空格缩进），避免把内部小 match 的取值当 action。
        if re.match(r'^ {8}"[a-z][a-z0-9_]+"(\s*\|\s*"[a-z][a-z0-9_]+")*\s*=>', line):
            actions.update(re.findall(r'"([a-z][a-z0-9_]+)"', line.split("=>")[0]))
    details = (REPO_ROOT / "rust/src/node_server/novel_details.rs").read_text(encoding="utf-8")
    for line in details.splitlines():
        if re.match(r'^\s*"get_novel_details"|^\s*"get_novel_reading_stats"|^\s*"recommend_novels"|^\s*"add_novel_reading_seconds"', line):
            actions.add(line.strip().split('"')[1])
    compression = (REPO_ROOT / "rust/compression_module/src/api.rs").read_text(encoding="utf-8")
    match = re.search(r"pub const ACTIONS:.*?\[(.*?)\];", compression, re.S)
    if match:
        actions.update(re.findall(r'"([a-z0-9_]+)"', match.group(1)))
    for rel in (
        "rust/markdown_module/src/lib.rs",
        "rust/markdown_module/src/v2.rs",
        "rust/markdown_module/src/backup.rs",
    ):
        text = (REPO_ROOT / rel).read_text(encoding="utf-8")
        for line in text.splitlines():
            if re.match(
                r'^\s*"(?:markdown|vault|backup)_[a-z0-9_]+"(\s*\|\s*"(?:markdown|vault|backup)_[a-z0-9_]+")*\s*=>',
                line,
            ):
                actions.update(re.findall(r'"([a-z0-9_]+)"', line.split("=>")[0]))
    location = (REPO_ROOT / "rust/location_module/src/runtime.rs").read_text(encoding="utf-8")
    for line in location.splitlines():
        if re.match(r'^\s*"location_[a-z0-9_]+"(\s*\|\s*"location_[a-z0-9_]+")*\s*=>', line):
            actions.update(re.findall(r'"([a-z0-9_]+)"', line.split("=>")[0]))
    return actions - {
        "bmp",
        "gif",
        "jpeg",
        "jpg",
        "png",
        "webp",
        "queued",
        "running",
        "completed",
        "failed",
        "skipped",
        "cancelled",
        "needs_attention",
        "total",
    }


class ActionCatalogTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls) -> None:
        cls.catalog = json.loads(CATALOG_PATH.read_text(encoding="utf-8"))
        cls.actions = cls.catalog["actions"]
        cls.endpoints = loadtest_node.build_endpoints(minimal_state(), "a" * 64)

    def test_catalog_covers_all_source_actions(self) -> None:
        source_actions = collect_source_actions()
        missing = sorted(source_actions - set(self.actions))
        self.assertEqual(missing, [], f"以下 action 尚未登记分类: {missing}")

    def test_catalog_structure_and_uncovered_reasons(self) -> None:
        for name, entry in self.actions.items():
            with self.subTest(action=name):
                self.assertIsInstance(entry["read_only"], bool)
                if entry["read_only"] and not entry.get("endpoint"):
                    self.assertTrue(entry.get("reason"), f"未覆盖只读 action 缺少原因: {name}")
                if not entry["read_only"]:
                    self.assertIsNone(entry.get("endpoint"))
                    self.assertTrue(entry.get("reason"))

    def test_all_exercised_endpoints_are_read_only_and_registered(self) -> None:
        exercised: dict[str, set[str]] = {}
        for endpoint in self.endpoints:
            if endpoint.spec.method == "POST" and endpoint.spec.path == "/node/call":
                action = json.loads(endpoint.spec.body)["action"]
                exercised.setdefault(action, set()).add(endpoint.name)
                entry = self.actions.get(action)
                self.assertIsNotNone(entry, f"压测调用了未登记 action: {action}")
                self.assertTrue(entry["read_only"], f"压测不得调用写/破坏性 action: {action}")
                self.assertIn(entry["endpoint"], exercised[action])
            else:
                self.assertIn(endpoint.spec.method, {"GET"})
        self.assertEqual(len(exercised), self.catalog["tested_actions"])
        self.assertGreaterEqual(len(exercised), 85)

    def test_core_modules_are_covered(self) -> None:
        tested_actions = set(self.actions) - {
            name
            for name, entry in self.actions.items()
            if not entry.get("endpoint")
        }
        expected = {
            "list_novels",
            "list_media_collections",
            "list_media_folders",
            "get_media_collection_items",
            "read_media_waveform",
            "compression_get_capabilities",
            "compression_get_status",
            "compression_list_jobs",
            "compression_list_delete_candidates",
            "markdown_get_tree",
            "markdown_get_document",
            "markdown_download_chunk",
            "markdown_backup_status",
            "ledger_list_transactions",
            "ledger_stats_by_month",
            "music_list_playlists",
            "music_get_favorites",
            "music_parse_cue",
            "mijia_get_overviews",
            "mijia_get_trend",
            "power_stats_get_summary",
            "aliyun_get_status",
            "list_novel_ai_tasks",
            "get_novel_ai_task",
            "list_novel_annotations",
            "query_debug_log_events",
            "widget_get_snapshot",
        }
        self.assertTrue(expected.issubset(tested_actions), sorted(expected - tested_actions))

    def test_destructive_actions_are_not_exercised(self) -> None:
        for endpoint in self.endpoints:
            if endpoint.spec.method == "POST" and endpoint.spec.path == "/node/call":
                action = json.loads(endpoint.spec.body)["action"]
                self.assertFalse(
                    action.startswith(("delete_", "create_", "upload_"))
                    or action in {"save_dashboard_layout", "set_media_library_roots"},
                    f"破坏性 action 混入压测: {action}",
                )

    def test_http_routes_include_health_and_sentry_readonly(self) -> None:
        paths = {(method, path) for _, method, path in self.catalog["http_routes"]}
        self.assertIn(("GET", "/health"), paths)
        self.assertIn(("GET", "/node/novel_folder_cover"), paths)
        self.assertIn(("GET", "/node/media"), paths)
        for path in ("/sentry/stats", "/sentry/projects", "/sentry/logs"):
            self.assertIn(("GET", path), paths)


if __name__ == "__main__":
    unittest.main()
