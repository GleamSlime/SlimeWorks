#!/usr/bin/env python3
"""ffprobe 封装与媒体判定。

判定规则对应 PRD 第 4.3 节：扩展名只用于减少探测，最终以流信息为准；
封面 MJPEG 不能算视频；同名 `.ts` 源码不能被当成 MPEG-TS 视频。
"""

from __future__ import annotations

import json
from dataclasses import dataclass, field
from fractions import Fraction
from pathlib import Path
from typing import Any

from .common import ToolError, looks_like_text, run_cmd

COVER_CODECS = {"mjpeg", "png", "bmp", "gif", "webp"}
LOSSLESS_AUDIO = {"flac", "alac", "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le"}


class ProbeError(ToolError):
    """ffprobe 无法解析该文件。"""


@dataclass
class MediaInfo:
    """一次探测的归一化结果，供扫描、fixture 校验和校准复用。"""

    path: str
    kind: str  # video / audio / corrupt / non_media / unreadable
    probe_ok: bool
    container: str = ""
    duration: float = 0.0
    size_bytes: int = 0
    video_codecs: list[str] = field(default_factory=list)
    audio_codecs: list[str] = field(default_factory=list)
    subtitle_codecs: list[str] = field(default_factory=list)
    width: int = 0
    height: int = 0
    pix_fmt: str = ""
    video_bitrate: int = 0
    audio_bitrates: list[int] = field(default_factory=list)
    channels: list[int] = field(default_factory=list)
    frame_rate: float = 0.0
    avg_frame_rate: float = 0.0
    has_video: bool = False
    has_audio: bool = False
    has_cover: bool = False
    has_subtitles: bool = False
    has_chapters: bool = False
    multi_audio: bool = False
    multi_video: bool = False
    hdr: bool = False
    rotation: int = 0
    vfr: bool = False
    error: str = ""
    raw: dict[str, Any] = field(default_factory=dict, repr=False)

    def to_summary(self) -> dict[str, Any]:
        return {
            "kind": self.kind,
            "container": self.container,
            "duration": round(self.duration, 3),
            "size_bytes": self.size_bytes,
            "video_codecs": self.video_codecs,
            "audio_codecs": self.audio_codecs,
            "width": self.width,
            "height": self.height,
            "pix_fmt": self.pix_fmt,
            "video_bitrate": self.video_bitrate,
            "audio_bitrates": self.audio_bitrates,
            "channels": self.channels,
            "frame_rate": round(self.frame_rate, 3),
            "avg_frame_rate": round(self.avg_frame_rate, 3),
            "has_video": self.has_video,
            "has_audio": self.has_audio,
            "has_cover": self.has_cover,
            "has_subtitles": self.has_subtitles,
            "has_chapters": self.has_chapters,
            "multi_audio": self.multi_audio,
            "multi_video": self.multi_video,
            "hdr": self.hdr,
            "rotation": self.rotation,
            "vfr": self.vfr,
            "error": self.error,
        }


def probe_raw(path: Path) -> dict[str, Any]:
    """调用 ffprobe 返回原始 JSON；失败抛 ProbeError。"""
    argv = [
        "ffprobe",
        "-v",
        "error",
        "-print_format",
        "json",
        "-show_format",
        "-show_streams",
        "-show_chapters",
        str(path),
    ]
    try:
        result = run_cmd(argv, timeout=60, check=False)
    except ToolError as error:
        raise ProbeError(str(error)) from error
    if result.returncode != 0:
        detail = (result.stderr or "").strip().splitlines()
        raise ProbeError(detail[-1] if detail else f"ffprobe 退出码 {result.returncode}")
    try:
        return json.loads(result.stdout)
    except json.JSONDecodeError as error:
        raise ProbeError(f"ffprobe JSON 解析失败：{error}") from error


def _float(value: Any, default: float = 0.0) -> float:
    try:
        return float(value)
    except (TypeError, ValueError):
        return default


def _fraction(value: Any) -> float:
    try:
        fraction = Fraction(str(value))
        return float(fraction) if fraction > 0 else 0.0
    except (ValueError, ZeroDivisionError):
        return 0.0


def _is_cover(stream: dict[str, Any]) -> bool:
    disposition = stream.get("disposition") or {}
    if disposition.get("attached_pic") or disposition.get("still_image"):
        return True
    if stream.get("codec_name") not in COVER_CODECS:
        return False
    # 没有 nb_frames 的 MJPEG 可能是真实视频流，不能只凭编码猜封面。
    frames = _float(stream.get("nb_frames"), -1)
    duration = _float(stream.get("duration"), 0)
    return 0 <= frames <= 1 and duration <= 1.5


def _rotation(stream: dict[str, Any]) -> int:
    for item in stream.get("side_data_list") or []:
        if "rotation" in item:
            try:
                return int(round(float(item["rotation"])))
            except (TypeError, ValueError):
                pass
    tags = stream.get("tags") or {}
    try:
        return int(round(float(tags.get("rotate", 0))))
    except (TypeError, ValueError):
        return 0


def _vfr(stream: dict[str, Any]) -> bool:
    r_rate = _fraction(stream.get("r_frame_rate"))
    avg_rate = _fraction(stream.get("avg_frame_rate"))
    if r_rate <= 0 or avg_rate <= 0:
        return False
    return abs(avg_rate - r_rate) / r_rate > 0.02


def _is_still_image(
    format_info: dict[str, Any],
    video_streams: list[dict[str, Any]],
    audio_streams: list[dict[str, Any]],
) -> bool:
    """把 jpg/png 等单帧图片与真正的 MJPEG 视频区分开。

    条件是：没有音频、所有视频流都是图片编码、不是视频容器，并且没有多帧或
    超过 1.5 秒的时长。这样 AVI/MKV 里的 MJPEG 视频仍会被判为视频。
    """
    if audio_streams or not video_streams:
        return False
    if not all(stream.get("codec_name") in COVER_CODECS for stream in video_streams):
        return False
    container = str(format_info.get("format_name") or "")
    if any(token in container for token in ("mp4", "mov", "matroska", "webm", "avi", "mpegts")):
        return False
    for stream in video_streams:
        frames = _float(stream.get("nb_frames"), -1)
        duration = _float(stream.get("duration"), 0)
        if frames > 1 or duration > 1.5:
            return False
    return True


def classify(path: Path) -> MediaInfo:
    """探测并分类；无法探测时用内容嗅探区分损坏媒体与伪装扩展名。"""
    size = path.stat().st_size if path.exists() else 0
    try:
        raw = probe_raw(path)
    except ProbeError as error:
        kind = "non_media" if looks_like_text(path) else "corrupt"
        return MediaInfo(
            path=str(path),
            kind=kind,
            probe_ok=False,
            size_bytes=size,
            error=str(error),
        )

    streams = raw.get("streams") or []
    video_streams = [
        stream
        for stream in streams
        if stream.get("codec_type") == "video" and not _is_cover(stream)
    ]
    cover_streams = [stream for stream in streams if _is_cover(stream)]
    audio_streams = [stream for stream in streams if stream.get("codec_type") == "audio"]
    subtitle_streams = [stream for stream in streams if stream.get("codec_type") == "subtitle"]
    format_info = raw.get("format") or {}

    if not streams:
        kind = "non_media" if looks_like_text(path) else "corrupt"
    elif video_streams and _is_still_image(format_info, video_streams, audio_streams):
        kind = "non_media"
    elif video_streams:
        kind = "video"
    elif audio_streams:
        kind = "audio"
    else:
        kind = "non_media"

    primary_video = video_streams[0] if video_streams else {}
    durations = [_float(format_info.get("duration"))]
    durations.extend(_float(stream.get("duration")) for stream in streams)
    duration = max(durations) if durations else 0.0

    color_transfer = str(primary_video.get("color_transfer") or "")
    pix_fmt = str(primary_video.get("pix_fmt") or "")
    info = MediaInfo(
        path=str(path),
        kind=kind,
        probe_ok=True,
        container=str(format_info.get("format_name") or ""),
        duration=duration,
        size_bytes=size or int(_float(format_info.get("size"))),
        video_codecs=[str(stream.get("codec_name") or "") for stream in video_streams],
        audio_codecs=[str(stream.get("codec_name") or "") for stream in audio_streams],
        subtitle_codecs=[str(stream.get("codec_name") or "") for stream in subtitle_streams],
        width=int(primary_video.get("width") or 0),
        height=int(primary_video.get("height") or 0),
        pix_fmt=pix_fmt,
        video_bitrate=int(_float(primary_video.get("bit_rate"))),
        audio_bitrates=[int(_float(stream.get("bit_rate"))) for stream in audio_streams],
        channels=[int(stream.get("channels") or 0) for stream in audio_streams],
        frame_rate=_fraction(primary_video.get("r_frame_rate")),
        avg_frame_rate=_fraction(primary_video.get("avg_frame_rate")),
        has_video=bool(video_streams),
        has_audio=bool(audio_streams),
        has_cover=bool(cover_streams),
        has_subtitles=bool(subtitle_streams),
        has_chapters=bool(raw.get("chapters")),
        multi_audio=len(audio_streams) > 1,
        multi_video=len(video_streams) > 1,
        # HDR10 / HLG 以传输函数为准；10-bit 单独由 pix_fmt 判断。
        hdr=color_transfer in {"smpte2084", "arib-std-b67"},
        rotation=_rotation(primary_video),
        vfr=_vfr(primary_video),
        raw=raw,
    )
    return info


def expect_media(info: MediaInfo, expected: dict[str, Any]) -> list[str]:
    """按 fixture 预期逐项比对，返回人类可读的不一致项。"""
    problems: list[str] = []

    def require(condition: bool, message: str) -> None:
        if not condition:
            problems.append(message)

    if "kind" in expected:
        require(info.kind == expected["kind"], f"kind={info.kind}，预期 {expected['kind']}")
    if "video_codec" in expected:
        wanted = expected["video_codec"]
        candidates = [wanted] if isinstance(wanted, str) else list(wanted)
        require(
            any(codec in info.video_codecs for codec in candidates),
            f"video_codecs={info.video_codecs}，预期包含 {candidates}",
        )
    if "audio_codec" in expected:
        wanted = expected["audio_codec"]
        candidates = [wanted] if isinstance(wanted, str) else list(wanted)
        require(
            any(codec in info.audio_codecs for codec in candidates),
            f"audio_codecs={info.audio_codecs}，预期包含 {candidates}",
        )
    if "audio_codecs_all" in expected:
        wanted_all = [str(codec) for codec in expected["audio_codecs_all"]]
        require(
            all(codec in info.audio_codecs for codec in wanted_all),
            f"audio_codecs={info.audio_codecs}，预期同时包含 {wanted_all}",
        )
    if "video_codecs_all" in expected:
        wanted_all = [str(codec) for codec in expected["video_codecs_all"]]
        require(
            all(codec in info.video_codecs for codec in wanted_all),
            f"video_codecs={info.video_codecs}，预期同时包含 {wanted_all}",
        )
    if "container_contains" in expected:
        needle = str(expected["container_contains"])
        require(needle in info.container, f"container={info.container}，预期包含 {needle}")
    if "min_height" in expected:
        require(info.height >= int(expected["min_height"]), f"height={info.height}，预期 >= {expected['min_height']}")
    if "max_height" in expected:
        require(info.height <= int(expected["max_height"]), f"height={info.height}，预期 <= {expected['max_height']}")
    if "min_width" in expected:
        require(info.width >= int(expected["min_width"]), f"width={info.width}，预期 >= {expected['min_width']}")
    if "min_duration" in expected:
        require(
            info.duration >= float(expected["min_duration"]),
            f"duration={info.duration:.2f}，预期 >= {expected['min_duration']}",
        )
    if "max_duration" in expected:
        require(
            info.duration <= float(expected["max_duration"]),
            f"duration={info.duration:.2f}，预期 <= {expected['max_duration']}",
        )
    for key, attribute in (
        ("has_video", "has_video"),
        ("has_audio", "has_audio"),
        ("has_cover", "has_cover"),
        ("has_subtitles", "has_subtitles"),
        ("has_chapters", "has_chapters"),
        ("multi_audio", "multi_audio"),
        ("multi_video", "multi_video"),
        ("hdr", "hdr"),
        ("vfr", "vfr"),
    ):
        if key in expected:
            actual = getattr(info, attribute)
            require(actual == bool(expected[key]), f"{key}={actual}，预期 {bool(expected[key])}")
    if "rotation" in expected:
        wanted = int(expected["rotation"])
        require(info.rotation == wanted, f"rotation={info.rotation}，预期 {wanted}")
    if "channels_at_least" in expected:
        minimum = int(expected["channels_at_least"])
        require(bool(info.channels) and max(info.channels) >= minimum, f"channels={info.channels}，预期至少 {minimum}")
    if "pix_fmt_10bit" in expected:
        wanted = bool(expected["pix_fmt_10bit"])
        actual = "10" in info.pix_fmt
        require(actual == wanted, f"pix_fmt={info.pix_fmt}，10-bit 预期 {wanted}")
    if "min_size_bytes" in expected:
        require(info.size_bytes >= int(expected["min_size_bytes"]), f"size={info.size_bytes}，预期 >= {expected['min_size_bytes']}")
    return problems
