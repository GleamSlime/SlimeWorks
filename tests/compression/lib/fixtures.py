#!/usr/bin/env python3
"""合成媒体 fixture 生成器。

fixture 只在这里生成，默认写入 `fixtures/generated/`（已加入 .gitignore），
也可以由 `SLIME_COMPRESSION_FIXTURES` 指到临时目录。仓库不提交任何媒体文件。
"""

from __future__ import annotations

import json
import os
import shutil
from pathlib import Path
from typing import Any

from .common import (
    ToolError,
    ensure_dir,
    ffmpeg_filters,
    load_json,
    now_iso,
    run_cmd,
    sha256_file,
    write_json,
)
from .probe import ProbeError, classify

FIXTURE_CONFIG = Path(__file__).resolve().parents[1] / "config" / "fixtures.json"
DEFAULT_OUT = Path(__file__).resolve().parents[1] / "fixtures" / "generated"


def fixture_out_dir(value: str | None = None) -> Path:
    if value:
        return Path(value).resolve()
    env_value = os.environ.get("SLIME_COMPRESSION_FIXTURES")
    return Path(env_value).resolve() if env_value else DEFAULT_OUT


def _ffmpeg(args: list[str], timeout: int = 900) -> None:
    run_cmd(["ffmpeg", "-hide_banner", "-loglevel", "error", "-nostdin", "-y", *args], timeout=timeout)


def _video_input(width: int, height: int, rate: int, duration: int) -> str:
    return f"testsrc2=size={width}x{height}:rate={rate}:duration={duration}"


def _audio_input(duration: int, sample_rate: int = 48000) -> str:
    return f"sine=frequency=440:sample_rate={sample_rate}:duration={duration}"


def _audio_args(channels: int) -> list[str]:
    if channels == 6:
        # 用同一单声道源铺成 5.1，覆盖多声道/降混相关测试。
        return ["-af", "pan=5.1|FL=c0|FR=c0|FC=c0|LFE=c0|BL=c0|BR=c0", "-ac", "6"]
    return ["-ac", str(channels)] if channels else []


def _recipe_video(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    params = spec.get("params") or {}
    width = int(params.get("width", 1280))
    height = int(params.get("height", 720))
    rate = int(params.get("rate", 30))
    duration = float(params.get("duration", 8))
    channels = int(params.get("audio_channels", 2))
    audio = bool(params.get("audio", True))
    args = ["-f", "lavfi", "-i", _video_input(width, height, rate, int(duration) or 1)]
    if audio:
        args += ["-f", "lavfi", "-i", _audio_input(int(duration) or 1)]
        args += _audio_args(channels)
    args += ["-map", "0:v:0"]
    if audio:
        args += ["-map", "1:a:0"]
    args += ["-c:v", params.get("vcodec", "libx264")]
    args += list(params.get("vargs") or ["-preset", "veryfast", "-crf", "23"])
    if audio:
        args += ["-c:a", params.get("acodec", "aac")]
        args += list(params.get("aargs") or ["-b:a", "128k"])
    args += ["-pix_fmt", params.get("pix_fmt", "yuv420p")]
    container = str(params.get("container", "mp4"))
    if container in {"mp4", "mov"}:
        args += ["-movflags", "+faststart"]
    if container == "mpegts":
        args += ["-f", "mpegts"]
    elif container == "avi":
        args += ["-f", "avi"]
    args += [str(out)]
    _ffmpeg(args)


def _recipe_audio(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    params = spec.get("params") or {}
    duration = int(params.get("duration", 10))
    channels = int(params.get("channels", 2))
    args = ["-f", "lavfi", "-i", _audio_input(duration)]
    args += _audio_args(channels)
    args += ["-c:a", params.get("acodec", "aac")]
    args += list(params.get("aargs") or ["-b:a", "160k"])
    args += [str(out)]
    _ffmpeg(args)


def _recipe_mkv_multi(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    ensure_dir(tmp)
    srt = tmp / "subs.srt"
    srt.write_text(
        "1\n00:00:00,000 --> 00:00:03,000\n你好，字幕测试\n\n"
        "2\n00:00:03,000 --> 00:00:06,000\nSecond line\n",
        encoding="utf-8",
    )
    chapters = tmp / "chapters.txt"
    chapters.write_text(
        ";FFMETADATA1\n"
        "[CHAPTER]\nTIMEBASE=1/1000\nSTART=0\nEND=3000\ntitle=第一章\n"
        "[CHAPTER]\nTIMEBASE=1/1000\nSTART=3000\nEND=6000\ntitle=Chapter 2\n",
        encoding="utf-8",
    )
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 24, 6),
            "-f", "lavfi", "-i", _audio_input(6),
            "-f", "lavfi", "-i", "sine=frequency=880:sample_rate=48000:duration=6",
            "-i", str(srt),
            "-i", str(chapters),
            "-map", "0:v:0", "-map", "1:a:0", "-map", "2:a:0", "-map", "3:s:0",
            "-map_metadata", "4", "-map_chapters", "4",
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30",
            "-c:a:0", "aac", "-c:a:1", "ac3", "-c:s", "srt",
            "-pix_fmt", "yuv420p", "-shortest", str(out),
        ],
        timeout=300,
    )


def _recipe_cover(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    ensure_dir(tmp)
    cover = tmp / "cover.jpg"
    _ffmpeg(["-f", "lavfi", "-i", "color=c=blue:size=300x300:duration=1", "-frames:v", "1", str(cover)])
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _audio_input(8, 44100),
            "-i", str(cover),
            "-map", "0:a:0", "-map", "1:v:0",
            "-c:a", "aac", "-b:a", "128k",
            "-c:v", "mjpeg", "-disposition:v:0", "attached_pic",
            str(out),
        ],
        timeout=300,
    )


def _recipe_vfr(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    # 前 2 秒约 30fps，之后逐步变成 20fps，制造 avg_frame_rate 与 r_frame_rate 差异。
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 30, 10),
            "-vf",
            "setpts='if(lt(N,60),N*33.33,if(lt(N,150),N*50,N*40))/1000/TB'",
            "-fps_mode", "vfr",
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30",
            "-pix_fmt", "yuv420p", str(out),
        ],
        timeout=300,
    )


def _recipe_rotation(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    ensure_dir(tmp)
    base = tmp / "rotation-base.mp4"
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 24, 4),
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30",
            "-pix_fmt", "yuv420p", "-movflags", "+faststart", str(base),
        ],
        timeout=300,
    )
    # 用 display matrix 写入旋转元数据，而不是把画面物理转置。
    _ffmpeg(["-display_rotation", "90", "-i", str(base), "-c", "copy", str(out)], timeout=120)


def _recipe_hdr10(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    x265_params = (
        "log-level=error:hdr-opt=1:repeat-headers=1:colorprim=bt2020:"
        "transfer=smpte2084:colormatrix=bt2020nc:"
        "master-display=G(13250,34500)B(7500,3000)R(34000,16000)WP(15635,16450)L(10000000,1):"
        "max-cll=1000,400"
    )
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 24, 3),
            "-c:v", "libx265", "-preset", "ultrafast", "-crf", "30",
            "-pix_fmt", "yuv420p10le",
            "-color_primaries", "bt2020", "-color_trc", "smpte2084", "-colorspace", "bt2020nc",
            "-x265-params", x265_params,
            str(out),
        ],
        timeout=300,
    )


def _recipe_multi_video(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 24, 4),
            "-f", "lavfi", "-i", _video_input(320, 180, 24, 4),
            "-map", "0:v:0", "-map", "1:v:0",
            "-c:v", "libx264", "-preset", "ultrafast", "-crf", "30",
            "-pix_fmt", "yuv420p", str(out),
        ],
        timeout=300,
    )


def _recipe_av1(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    _ffmpeg(
        [
            "-f", "lavfi", "-i", _video_input(640, 360, 24, 3),
            "-c:v", "libsvtav1", "-preset", "12", "-crf", "40",
            "-pix_fmt", "yuv420p", str(out),
        ],
        timeout=300,
    )


def _recipe_corrupt(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    # 带合法 ftyp 头但内容被截断/填充随机字节，ffprobe 应失败。
    header = b"\x00\x00\x00\x18ftypmp42\x00\x00\x00\x00mp42isom"
    payload = bytes(range(256)) * 16
    out.write_bytes(header + payload)


def _recipe_empty(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    out.write_bytes(b"")


def _recipe_text(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    out.write_text(
        "// 扩展名是 .ts，但内容是 TypeScript 源码，不是 MPEG-TS 视频。\n"
        "export interface Fixture { name: string }\n"
        "export const notMedia = true;\n",
        encoding="utf-8",
    )


def _recipe_image(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    _ffmpeg(["-f", "lavfi", "-i", "color=c=green:size=320x240:duration=1", "-frames:v", "1", str(out)])


def _recipe_symlink(spec: dict[str, Any], out: Path, tmp: Path) -> None:
    target = Path(spec.get("params", {}).get("target", "../nested"))
    ensure_dir(out.parent)
    if out.is_symlink() or out.exists():
        out.unlink()
    os.symlink(target, out, target_is_directory=True)


RECIPES = {
    "video": _recipe_video,
    "audio": _recipe_audio,
    "mkv_multi": _recipe_mkv_multi,
    "cover": _recipe_cover,
    "vfr": _recipe_vfr,
    "rotation": _recipe_rotation,
    "hdr10": _recipe_hdr10,
    "multi_video": _recipe_multi_video,
    "av1": _recipe_av1,
    "corrupt": _recipe_corrupt,
    "empty": _recipe_empty,
    "text": _recipe_text,
    "image": _recipe_image,
    "symlink": _recipe_symlink,
}


def load_fixture_specs() -> list[dict[str, Any]]:
    payload = load_json(FIXTURE_CONFIG)
    fixtures = payload.get("fixtures")
    if not isinstance(fixtures, list):
        raise ToolError(f"{FIXTURE_CONFIG} 缺少 fixtures 数组")
    return fixtures


def _selected(spec: dict[str, Any], groups: set[str]) -> bool:
    return "all" in groups or str(spec.get("group", "core")) in groups


def generate_fixture(spec: dict[str, Any], out_dir: Path, force: bool = False) -> dict[str, Any]:
    relative = Path(str(spec["path"]))
    target = (out_dir / relative).resolve()
    expected = spec.get("expect") or {}
    entry: dict[str, Any] = {
        "id": spec["id"],
        "group": spec.get("group", "core"),
        "path": relative.as_posix(),
        "recipe": spec.get("recipe"),
        "expect": expected,
        "status": "reused",
    }

    is_symlink = spec.get("recipe") == "symlink"
    if is_symlink:
        if force or not target.is_symlink():
            recipe = RECIPES["symlink"]
            recipe(spec, target, out_dir / ".tmp" / str(spec["id"]))
            entry["status"] = "generated"
        entry["is_symlink"] = True
        entry["size_bytes"] = 0
        entry["sha256"] = ""
        return entry

    if not force and target.is_file() and target.stat().st_size > 0:
        try:
            info = classify(target)
        except ProbeError:
            info = None
        if info is not None and not (expected.get("kind") in {"corrupt"} and info.probe_ok):
            entry["size_bytes"] = target.stat().st_size
            entry["sha256"] = sha256_file(target)
            entry["probe"] = info.to_summary()
            return entry

    recipe_name = str(spec.get("recipe"))
    recipe = RECIPES.get(recipe_name)
    if recipe is None:
        raise ToolError(f"未知 fixture recipe：{recipe_name}（{spec['id']}）")
    ensure_dir(target.parent)
    tmp = out_dir / ".tmp" / str(spec["id"])
    if tmp.exists():
        shutil.rmtree(tmp)
    ensure_dir(tmp)
    recipe(spec, target, tmp)
    if not target.exists():
        raise ToolError(f"fixture 生成后文件不存在：{target}")
    entry["status"] = "generated"
    entry["size_bytes"] = target.stat().st_size
    entry["sha256"] = sha256_file(target)
    try:
        entry["probe"] = classify(target).to_summary()
    except ProbeError as error:
        entry["probe"] = {"kind": "corrupt", "error": str(error)}
    return entry


def generate(
    out_dir: Path,
    groups: set[str],
    *,
    force: bool = False,
    only: set[str] | None = None,
) -> dict[str, Any]:
    specs = [spec for spec in load_fixture_specs() if _selected(spec, groups)]
    if only:
        specs = [spec for spec in specs if str(spec["id"]) in only]
    if not specs:
        raise ToolError(f"没有匹配的 fixture；groups={sorted(groups)} only={sorted(only or [])}")

    ensure_dir(out_dir)
    entries = []
    failures = []
    for index, spec in enumerate(specs, 1):
        label = f"[{index}/{len(specs)}] {spec['id']}"
        try:
            entry = generate_fixture(spec, out_dir, force=force)
            entries.append(entry)
            print(f"{label} -> {entry['status']} ({entry.get('size_bytes', 0)} B)")
        except (ToolError, OSError) as error:
            message = str(error)
            failures.append({"id": spec["id"], "error": message})
            entries.append(
                {
                    "id": spec["id"],
                    "group": spec.get("group", "core"),
                    "path": spec.get("path"),
                    "status": "failed",
                    "error": message,
                    "expect": spec.get("expect") or {},
                }
            )
            print(f"{label} -> FAILED：{message}")

    manifest = {
        "schema": 1,
        "generated_at": now_iso(),
        "out_dir": str(out_dir),
        "groups": sorted(groups),
        "ffmpeg_filters": sorted(ffmpeg_filters()),
        "fixtures": entries,
        "failures": failures,
    }
    write_json(out_dir / "manifest.json", manifest)
    return manifest
