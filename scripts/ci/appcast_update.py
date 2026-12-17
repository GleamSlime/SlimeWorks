#!/usr/bin/env python3
"""生成并安全回写 Sparkle/WinSparkle appcast。"""

from __future__ import annotations

import argparse
from datetime import datetime, timezone
import os
from pathlib import Path
import re
import subprocess
import sys
import xml.etree.ElementTree as ET
from xml.sax.saxutils import escape

APPCAST_RELATIVE_PATH = "docs/appcast.xml"
SPARKLE_NS = "http://www.andymatuschak.org/xml-namespaces/sparkle"
SPARKLE_VERSION = f"{{{SPARKLE_NS}}}version"
SPARKLE_OS = f"{{{SPARKLE_NS}}}os"
URL_CREDENTIAL_PATTERN = re.compile(r"(https://)[^@\s/]+@")


def _xml_text(value: object) -> str:
    return escape(str(value), {'"': "&quot;", "'": "&apos;"})


def build_code(xml_text: str) -> int:
    """读取 macOS item 的纯数字构建号，用于判断新旧。"""
    try:
        root = ET.fromstring(xml_text)
    except ET.ParseError as error:
        raise ValueError(f"appcast XML 无法解析: {error}") from error
    for item in root.findall("./channel/item"):
        enclosure = item.find("enclosure")
        if enclosure is None or enclosure.get(SPARKLE_OS) != "macos":
            continue
        version = item.find(SPARKLE_VERSION)
        if version is None or not (version.text or "").strip().isdigit():
            break
        code = int(version.text.strip())
        if code <= 0:
            break
        return code
    raise ValueError("appcast 缺少有效的 macOS sparkle:version 构建号")


def render_appcast(
    *,
    repo: str,
    version: str,
    build_label: str,
    build_code: int,
    tag: str,
    dmg_filename: str,
    exe_filename: str,
    dmg_size: int,
    exe_size: int,
    ed_signature: str,
    date: str | None = None,
) -> str:
    if build_code <= 0:
        raise ValueError("构建号必须为正整数")
    if "]]>" in build_label:
        raise ValueError("build_label 不能包含 CDATA 结束标记")
    pub_date = date or datetime.now(timezone.utc).strftime(
        "%a, %d %b %Y %H:%M:%S +0000"
    )
    win_version = f"{version}.{build_code}"
    base_url = f"https://github.com/{repo}/releases/download/{tag}"
    return f"""<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="{SPARKLE_NS}">
  <channel>
    <title>SlimeWorks</title>
    <language>zh-CN</language>
    <link>https://github.com/{_xml_text(repo)}</link>
    <item>
      <title>{_xml_text(version)}</title>
      <description>
        <![CDATA[Auto build v{version}+{build_label}]]>
      </description>
      <pubDate>{_xml_text(pub_date)}</pubDate>
      <sparkle:version>{build_code}</sparkle:version>
      <sparkle:shortVersionString>{_xml_text(version)}</sparkle:shortVersionString>
      <enclosure
        url="{_xml_text(base_url + '/' + dmg_filename)}"
        sparkle:os="macos"
        sparkle:edSignature="{_xml_text(ed_signature)}"
        length="{dmg_size}"
        type="application/octet-stream" />
    </item>
    <item>
      <title>{_xml_text(version)}</title>
      <pubDate>{_xml_text(pub_date)}</pubDate>
      <enclosure
        url="{_xml_text(base_url + '/' + exe_filename)}"
        sparkle:os="windows"
        sparkle:version="{_xml_text(win_version)}"
        sparkle:shortVersionString="{_xml_text(version)}"
        length="{exe_size}"
        type="application/octet-stream" />
    </item>
  </channel>
</rss>
"""


def merge_appcast(existing: str | None, candidate: str) -> tuple[str, bool]:
    """只允许更高构建号覆盖，防止较旧 release 晚结束时回退更新。"""
    candidate_code = build_code(candidate)
    if existing is None:
        return candidate, True
    existing_code = build_code(existing)
    if existing_code > candidate_code:
        return existing, False
    return candidate, existing != candidate


def _run_git(repo: Path, args: list[str], *, check: bool = True) -> subprocess.CompletedProcess[str]:
    env = os.environ.copy()
    env["GIT_TERMINAL_PROMPT"] = "0"
    for key in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE"):
        env.pop(key, None)
    result = subprocess.run(
        ["git", *args],
        cwd=repo,
        text=True,
        capture_output=True,
        env=env,
        check=False,
    )
    if check and result.returncode != 0:
        detail = URL_CREDENTIAL_PATTERN.sub(r"\1<redacted>@", result.stderr.strip())
        raise RuntimeError(f"git {' '.join(args)} 失败: {detail}")
    return result


def _read_origin_appcast(repo: Path) -> str | None:
    exists = _run_git(
        repo, ["cat-file", "-e", f"origin/main:{APPCAST_RELATIVE_PATH}"], check=False
    )
    if exists.returncode != 0:
        return None
    return _run_git(repo, ["show", f"origin/main:{APPCAST_RELATIVE_PATH}"]).stdout


def publish_appcast(
    *,
    repo: Path,
    candidate: Path,
    message: str,
    attempts: int = 5,
    delay: float = 10,
) -> bool:
    """每轮从最新 origin/main 建提交，避免重放旧 rebase 冲突。"""
    import time

    candidate_xml = candidate.read_text(encoding="utf-8")
    last_error: Exception | None = None
    for attempt in range(1, attempts + 1):
        try:
            _run_git(repo, ["fetch", "origin", "main"])
            # 不在旧提交上 rebase：直接以最新远端为基底，冲突由构建号比较处理。
            _run_git(repo, ["switch", "-C", "appcast-bot", "origin/main"])
            merged, changed = merge_appcast(_read_origin_appcast(repo), candidate_xml)
            target = repo / APPCAST_RELATIVE_PATH
            target.parent.mkdir(parents=True, exist_ok=True)
            target.write_text(merged, encoding="utf-8")
            if not changed:
                print("远端 appcast 构建号不低于本次版本，无需回写")
                return False

            _run_git(repo, ["add", "--", APPCAST_RELATIVE_PATH])
            cached = _run_git(repo, ["diff", "--cached", "--quiet"], check=False)
            if cached.returncode == 0:
                print("appcast.xml 无变化，跳过提交")
                return False
            if cached.returncode != 1:
                raise RuntimeError("无法检查 appcast 暂存差异")
            _run_git(repo, ["commit", "-m", message])
            _run_git(repo, ["push", "origin", "HEAD:main"])
            print("appcast.xml 已推送")
            return True
        except (RuntimeError, ValueError) as error:
            last_error = error
            if attempt == attempts:
                break
            print(f"第 {attempt} 次回写失败，{delay:g} 秒后重试: {error}", file=sys.stderr)
            if delay > 0:
                time.sleep(delay)
    raise RuntimeError(f"appcast 回写多次失败: {last_error}") from last_error


def _parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description=__doc__)
    subparsers = parser.add_subparsers(dest="command", required=True)

    render = subparsers.add_parser("render", help="生成候选 appcast")
    render.add_argument("--repo", required=True)
    render.add_argument("--version", required=True)
    render.add_argument("--build-label", required=True)
    render.add_argument("--build-code", required=True, type=int)
    render.add_argument("--tag", required=True)
    render.add_argument("--dmg-filename", required=True)
    render.add_argument("--exe-filename", required=True)
    render.add_argument("--dmg-size", required=True, type=int)
    render.add_argument("--exe-size", required=True, type=int)
    render.add_argument("--ed-signature", required=True)
    render.add_argument("--date")
    render.add_argument("--output", required=True, type=Path)

    publish = subparsers.add_parser("publish", help="合并并推送到 main")
    publish.add_argument("--repo", type=Path, default=Path("."))
    publish.add_argument("--candidate", required=True, type=Path)
    publish.add_argument("--message", required=True)
    publish.add_argument("--attempts", type=int, default=5)
    publish.add_argument("--delay", type=float, default=10)
    return parser.parse_args()


def main() -> int:
    args = _parse_args()
    if args.command == "render":
        xml_text = render_appcast(
            repo=args.repo,
            version=args.version,
            build_label=args.build_label,
            build_code=args.build_code,
            tag=args.tag,
            dmg_filename=args.dmg_filename,
            exe_filename=args.exe_filename,
            dmg_size=args.dmg_size,
            exe_size=args.exe_size,
            ed_signature=args.ed_signature,
            date=args.date,
        )
        args.output.parent.mkdir(parents=True, exist_ok=True)
        args.output.write_text(xml_text, encoding="utf-8")
        return 0

    publish_appcast(
        repo=args.repo,
        candidate=args.candidate,
        message=args.message,
        attempts=args.attempts,
        delay=args.delay,
    )
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (RuntimeError, ValueError) as error:
        print(f"::error::{error}", file=sys.stderr)
        raise SystemExit(1)
