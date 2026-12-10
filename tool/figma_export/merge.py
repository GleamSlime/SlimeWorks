#!/usr/bin/env python3
"""把逐页 JSON 合并为 Figma 插件读取的 pages.json。

只读取 build/figma_export 下的导出产物，不碰应用源码与业务数据。
"""

from __future__ import annotations

import base64
import json
import re
from datetime import datetime
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "build" / "figma_export"
ROUTES_FILE = Path(__file__).resolve().parent / "routes.dart"


def main() -> None:
    report_dir = ROOT / "report"
    pages_dir = ROOT / "pages"
    shots_dir = ROOT / "shots"
    reports = []
    pages = []

    for report_file in sorted(report_dir.glob("*.json")):
        report = json.loads(report_file.read_text("utf-8"))
        reports.append(report)
        page_file = pages_dir / f"{report['slug']}.json"
        if not page_file.exists():
            continue
        data = json.loads(page_file.read_text("utf-8"))
        shot = shots_dir / f"{report['slug']}.png"
        if shot.exists() and not data.get("screenshotBase64"):
            data["screenshotBase64"] = base64.b64encode(shot.read_bytes()).decode("ascii")
        pages.append(data)

    # 报告文件按 slug 命名，不能用文件名决定 Figma 中的顺序；以路由清单为唯一顺序来源。
    route_slugs = re.findall(r"slug:\s*'([^']+)'", ROUTES_FILE.read_text("utf-8"))
    order = {slug: index for index, slug in enumerate(route_slugs)}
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
    (ROOT / "pages.json").write_text(
        json.dumps(payload, ensure_ascii=False, separators=(",", ":")),
        encoding="utf-8",
    )
    ok = sum(1 for item in reports if item.get("ok"))
    print(f"merged {len(pages)} pages ({ok} reports), {len((ROOT / 'pages.json').read_bytes()) / 1024 / 1024:.1f} MB")


if __name__ == "__main__":
    main()
