#!/usr/bin/env python3
"""把逐页 JSON 合并为 Figma 插件读取的 pages.json。

只读取 build/figma_export 下的导出产物，不碰应用源码与业务数据。
"""

from __future__ import annotations

import base64
import json
import re
import sys
from datetime import datetime
from pathlib import Path

TOOL_DIR = Path(__file__).resolve().parent
ROOT = Path(__file__).resolve().parents[2] / "build" / "figma_export"


def merge(root: Path, routes_file: Path) -> int:
    report_dir = root / "report"
    pages_dir = root / "pages"
    shots_dir = root / "shots"
    reports = []
    pages = []

    for report_file in sorted(report_dir.glob("*.json")):
        report = json.loads(report_file.read_text("utf-8"))
        reports.append(report)
        page_file = pages_dir / f"{report['slug']}.json"
        if not page_file.exists():
            continue
        data = json.loads(page_file.read_text("utf-8"))
        # 单页 JSON 由旧版本导出或字段缺失时，以同 slug 报告为元数据兜底。
        data.setdefault("slug", report["slug"])
        if report.get("path"):
            data.setdefault("path", report["path"])
        if report.get("name"):
            data.setdefault("name", report["name"])
        shot = shots_dir / f"{report['slug']}.png"
        if shot.exists() and not data.get("screenshotBase64"):
            data["screenshotBase64"] = base64.b64encode(shot.read_bytes()).decode("ascii")
        # 可选：真实运行 App 的人工校对截图，尺寸/状态可能与 Mock 导出不同。
        real_shot = root / "real" / f"{report['slug']}.png"
        if real_shot.exists():
            data["realScreenshotBase64"] = base64.b64encode(
                real_shot.read_bytes()
            ).decode("ascii")
        pages.append(data)

    # 路由清单是页面全集；没有 report/page 的项标记为 missing，不能静默消失。
    route_entries = re.findall(
        r"ExportRoute\(\s*'([^']+)'\s*,\s*'([^']+)'[\s\S]*?slug:\s*'([^']+)'",
        routes_file.read_text("utf-8"),
    )
    known_routes = {slug: (path, name) for path, name, slug in route_entries}
    reported_slugs = {report["slug"] for report in reports}
    for slug, (path, name) in known_routes.items():
        if slug in reported_slugs:
            continue
        report = {
            "slug": slug,
            "path": path,
            "name": name,
            "ok": False,
            "warnings": ["未生成 report/page：导出中断、超时或尚未运行"],
            "missing": True,
        }
        reports.append(report)
        pages.append({
            "name": name,
            "slug": slug,
            "path": path,
            "nodes": [],
            "exportError": "未导出：该路由本轮没有生成有效页面数据",
        })

    # 报告文件按 slug 命名，不能用文件名决定 Figma 中的顺序；以路由清单为唯一顺序来源。
    order = {slug: index for index, slug in enumerate(known_routes)}
    pages.sort(key=lambda item: order.get(item.get("slug"), len(order)))
    for index, page in enumerate(pages):
        page["index"] = index + 1
    for report in reports:
        report["index"] = order.get(report.get("slug"), len(order)) + 1

    payload = {
        "format": "slime-figma-pages/v1",
        "exportedAt": datetime.now().isoformat(timespec="seconds"),
        "pages": pages,
        "report": reports,
    }
    (root / "pages.json").write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    ok = sum(1 for item in reports if item.get("ok"))
    size_mb = (root / "pages.json").stat().st_size / 1024 / 1024
    print(f"merged {len(pages)} pages ({ok} reports), {size_mb:.1f} MB")
    return len(pages)


def main() -> None:
    mobile = "--mobile" in sys.argv[1:]
    if mobile:
        merge(ROOT.parent / "figma_mobile", TOOL_DIR / "mobile" / "routes.dart")
    else:
        merge(ROOT, TOOL_DIR / "routes.dart")


if __name__ == "__main__":
    main()
