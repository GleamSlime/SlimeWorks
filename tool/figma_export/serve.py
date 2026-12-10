#!/usr/bin/env python3
"""为 Figma 插件提供只读的页面 JSON 本机服务（带 CORS）。

用法：python3 tool/figma_export/serve.py
目录：build/figma_export，仅监听 127.0.0.1。
"""

from __future__ import annotations

import http.server
import os
from pathlib import Path

ROOT = Path(__file__).resolve().parents[2] / "build"
PORT = int(os.environ.get("FIGMA_EXPORT_PORT", "8765"))


class Handler(http.server.SimpleHTTPRequestHandler):
    def __init__(self, *args, **kwargs):
        super().__init__(*args, directory=str(ROOT), **kwargs)

    def end_headers(self):
        self.send_header("Access-Control-Allow-Origin", "*")
        self.send_header("Cache-Control", "no-store")
        super().end_headers()

    def log_message(self, fmt, *args):
        # 只记录请求路径，避免刷屏。
        print("[figma-export] " + fmt % args)


if __name__ == "__main__":
    ROOT.mkdir(parents=True, exist_ok=True)
    print(f"[figma-export] serving {ROOT}")
    print(f"[figma-export] desktop: http://127.0.0.1:{PORT}/figma_export/pages.json")
    print(f"[figma-export] mobile:  http://127.0.0.1:{PORT}/figma_mobile/pages.json")
    http.server.ThreadingHTTPServer(("127.0.0.1", PORT), Handler).serve_forever()
