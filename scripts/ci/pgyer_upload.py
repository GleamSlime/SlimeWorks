#!/usr/bin/env python3
"""上传蒲公英并定期输出等待进度；不自动重试，避免重复发包。"""

from __future__ import annotations

import argparse
import json
from pathlib import Path
import subprocess
import sys
import threading
import time

for stream in (sys.stdout, sys.stderr):
    stream.reconfigure(encoding="utf-8", errors="replace")


class UploadError(RuntimeError):
    pass


def build_curl_command(
    *,
    package: Path,
    description: Path,
    ukey_file: Path,
    apikey_file: Path,
    connect_timeout: int,
    max_time: int,
) -> list[str]:
    return [
        "curl",
        "--silent",
        "--show-error",
        "--connect-timeout", str(connect_timeout),
        "--max-time", str(max_time),
        "--form", f"file=@{package}",
        # 从文件读取密钥，避免出现在进程命令行。
        "--form", f"uKey=<{ukey_file}",
        "--form", f"_api_key=<{apikey_file}",
        "--form", f"updateDescription=<{description}",
        "https://upload.pgyer.com/apiv1/app/upload",
    ]


def parse_response(raw: str) -> tuple[str, str]:
    try:
        data = json.loads(raw)
    except json.JSONDecodeError as error:
        raise UploadError("蒲公英响应不是合法 JSON，请到控制台确认是否已生成安装包") from error

    if str(data.get("code", -1)) != "0":
        message = str(data.get("message") or "未知错误")[:500]
        raise UploadError(f"蒲公英上传失败：{message}")

    short = str(data.get("data", {}).get("appShortcutUrl") or "")
    return short, str(data.get("data", {}).get("appVersionNo") or "")


def upload(
    *,
    platform: str,
    package: Path,
    description: Path,
    ukey_file: Path,
    apikey_file: Path,
    executable: str = "curl",
    connect_timeout: int = 30,
    max_time: int = 7200,
    heartbeat_interval: float = 30,
) -> None:
    for path in (package, description, ukey_file, apikey_file):
        if not path.is_file() or path.stat().st_size == 0:
            raise UploadError(f"上传所需文件缺失或为空：{path}")

    command = build_curl_command(
        package=package,
        description=description,
        ukey_file=ukey_file,
        apikey_file=apikey_file,
        connect_timeout=connect_timeout,
        max_time=max_time,
    )
    command[0] = executable
    print(f"📦 上传 {platform} 到蒲公英：{package.name}", flush=True)
    started = time.monotonic()
    try:
        process = subprocess.Popen(
            command,
            stdout=subprocess.PIPE,
            stderr=None,
            text=True,
            encoding="utf-8",
            errors="replace",
        )
    except OSError as error:
        raise UploadError(f"无法启动 curl：{error}") from error

    stop_heartbeat = threading.Event()

    def report_progress() -> None:
        while not stop_heartbeat.wait(heartbeat_interval):
            if stop_heartbeat.is_set():
                return
            elapsed = int(time.monotonic() - started)
            print(
                f"⏳ 蒲公英仍在上传或处理响应，已等待 {elapsed // 60} 分 {elapsed % 60} 秒；"
                f"总超时 {max_time // 60} 分钟",
                flush=True,
            )

    heartbeat = threading.Thread(target=report_progress, name="pgyer-progress", daemon=True)
    heartbeat.start()
    stdout, _ = process.communicate()
    stop_heartbeat.set()
    heartbeat.join(timeout=1)

    if process.returncode != 0:
        raise UploadError(
            f"蒲公英请求失败（curl 退出码 {process.returncode}）。"
            "未自动重试；请先在蒲公英控制台确认是否已出现新包，再决定是否手动重跑。"
        )

    short, build = parse_response(stdout)
    suffix = f"，构建号 {build}" if build else ""
    if short:
        print(f"✅ {platform} 蒲公英上传成功{suffix}：https://www.pgyer.com/{short}", flush=True)
    else:
        print(f"✅ {platform} 蒲公英上传成功{suffix}，但响应未提供安装短链", flush=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--platform", default="iOS")
    parser.add_argument("--package", type=Path, required=True)
    parser.add_argument("--description", type=Path, required=True)
    parser.add_argument("--ukey-file", type=Path, required=True)
    parser.add_argument("--apikey-file", type=Path, required=True)
    parser.add_argument("--connect-timeout", type=int, default=30)
    parser.add_argument("--max-time", type=int, default=7200)
    args = parser.parse_args()

    try:
        upload(
            platform=args.platform,
            package=args.package,
            description=args.description,
            ukey_file=args.ukey_file,
            apikey_file=args.apikey_file,
            connect_timeout=args.connect_timeout,
            max_time=args.max_time,
        )
        return 0
    except UploadError as error:
        print(f"::error::{error}", file=sys.stderr, flush=True)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
