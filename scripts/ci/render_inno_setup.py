#!/usr/bin/env python3
"""渲染内嵌版 Windows Inno Setup 安装脚本，复用仓库内同一份模板。"""

from __future__ import annotations

import argparse
from pathlib import Path
import re
import sys


def render_script(
    template: str,
    *,
    source_dir: str,
    app_id: str,
    app_version: str,
    icon: str,
    output_base_name: str,
) -> str:
    """替换模板占位符并改写输出文件名，缺少必要字段时抛 ValueError。"""
    content = template
    replacements = {
        "{{APP_ID}}": app_id,
        "{{APP_VERSION}}": app_version,
        "{{SETUP_ICON_FILE}}": icon,
        "{{SOURCE_DIR}}": source_dir,
    }
    for placeholder, value in replacements.items():
        content = content.replace(placeholder, value)
    content, replaced = re.subn(
        r"(?m)^OutputBaseFilename=.*$",
        f"OutputBaseFilename={output_base_name}",
        content,
        count=1,
    )
    if replaced != 1:
        raise ValueError("模板缺少 OutputBaseFilename 行")
    if re.search(r"\{\{[A-Z0-9_]+\}\}", content):
        raise ValueError("模板仍有未替换的占位符")
    return content


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--template", type=Path, required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--source-dir", required=True)
    parser.add_argument("--app-id", required=True)
    parser.add_argument("--app-version", required=True)
    parser.add_argument("--icon", required=True)
    parser.add_argument("--output-base-name", required=True)
    args = parser.parse_args()
    try:
        rendered = render_script(
            args.template.read_text(encoding="utf-8"),
            source_dir=args.source_dir,
            app_id=args.app_id,
            app_version=args.app_version,
            icon=args.icon,
            output_base_name=args.output_base_name,
        )
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(rendered, encoding="utf-8")
        print(
            f"已生成 Inno Setup 脚本: {args.output} "
            f"(OutputBaseFilename={args.output_base_name})"
        )
        return 0
    except (OSError, ValueError) as error:
        print(f"::error::{error}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
