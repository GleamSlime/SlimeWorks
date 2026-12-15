#!/usr/bin/env python3
"""参数校准：用候选预设直接调用 FFmpeg，输出可复现的指标报告。

注意：
- 这里跑的是“候选参数矩阵”，不是产品实现；校准结论需要人工复核后才能写入
  代码集中配置和 PRD 5.4。
- 合成 fixture 只能验证流程与指标管线，不能代表真实画质结论。
- 输出目录不得位于样本来源目录内；来源文件只读。
"""

from __future__ import annotations

import csv
import json
import os
import re
import signal
import subprocess
import time
from dataclasses import dataclass, field
from pathlib import Path
from typing import Any

from .common import (
    ROOT,
    ToolError,
    assert_output_root,
    ensure_dir,
    expand_path,
    ffmpeg_filters,
    git_state,
    human_size,
    load_json,
    now_iso,
    render_template,
    run_cmd,
    sha256_file,
    tool_version,
    write_json,
    write_text,
)
from .probe import MediaInfo, ProbeError, classify

PRESET_CONFIG = Path(__file__).resolve().parents[1] / "config" / "preset-candidates.json"
TEMPLATE = Path(__file__).resolve().parents[1] / "templates" / "calibration-report.md"
LOSSLESS = {"flac", "alac", "pcm_s16le", "pcm_s24le", "pcm_s32le", "pcm_f32le"}
CONTAINER_SUPPORT = {
    "mp4": {"h264", "hevc", "av1", "aac", "mp3", "ac3", "alac", "flac"},
    "m4a": {"aac", "alac", "mp3", "ac3"},
    "mkv": {"h264", "hevc", "av1", "vp9", "mpeg2video", "aac", "mp3", "ac3", "flac", "opus", "vorbis"},
    "mp3": {"mp3"},
    "flac": {"flac"},
    "ogg": {"vorbis", "opus"},
    "opus": {"opus"},
    "wav": {"pcm_s16le", "pcm_s24le", "pcm_s32le"},
}


@dataclass
class InputFile:
    path: Path
    info: MediaInfo
    label: str


@dataclass
class Job:
    input: InputFile
    preset_id: str
    preset_label: str
    scale_label: str
    target_bitrate_kbps: int | None
    output: Path
    argv: list[str] = field(default_factory=list)
    video_mode: str = "crf"
    video_codec: str = ""
    audio_codec: str = ""
    container: str = ""
    note: str = ""


def load_config() -> dict[str, Any]:
    return load_json(PRESET_CONFIG)


def _preset_map(config: dict[str, Any]) -> dict[str, dict[str, Any]]:
    return {str(item["id"]): item for item in config.get("presets") or []}


def _container_family(info: MediaInfo) -> str:
    name = info.container or ""
    if "mp4" in name or "mov" in name:
        return "mp4"
    if "matroska" in name or "webm" in name:
        return "mkv"
    if "mpegts" in name:
        return "mpegts"
    if "avi" in name:
        return "avi"
    if "mp3" in name:
        return "mp3"
    if "flac" in name:
        return "flac"
    if "ogg" in name:
        return "ogg"
    if "wav" in name:
        return "wav"
    return "mkv"


def _audio_bitrate(preset: dict[str, Any], channels: int) -> int:
    table = (preset.get("audio") or {}).get("aac_bitrate_kbps_by_channels") or {}
    return int(table.get(str(channels)) or table.get("2") or 128)


def _can_copy(codec: str, container: str) -> bool:
    supported = CONTAINER_SUPPORT.get(container)
    return bool(supported and codec in supported)


def _audio_plan(preset: dict[str, Any], info: MediaInfo, video_container: str, audio_only: bool = False) -> tuple[str, str]:
    """返回 (audio_codec, reason)；audio_codec 为 copy 表示流复制。"""
    audio = preset.get("audio") or {}
    mode = str(audio.get("mode", "auto"))
    source_codec = info.audio_codecs[0] if info.audio_codecs else ""
    if not info.has_audio:
        return "none", "无音轨"
    if mode == "copy":
        return "copy", "预设要求音频流复制"

    if mode in {"auto", "copy_or_flac"}:
        if source_codec and source_codec not in LOSSLESS and audio.get("copy_lossy") and _can_copy(source_codec, video_container):
            return "copy", f"有损源 {source_codec} 与容器兼容，直接复制"
        if source_codec in LOSSLESS and audio.get("lossless_to_flac"):
            if source_codec == "flac":
                return "copy", "FLAC 源直接复制"
            if audio_only or _can_copy("flac", video_container):
                return "flac", f"无损源 {source_codec} 转 FLAC"
        if mode == "copy_or_flac" and source_codec not in LOSSLESS:
            return "copy", "保音质：有损源不再二次编码"

    return "aac", f"按声道数编码 AAC {_audio_bitrate(preset, max(info.channels or [2]))} kbps"


def choose_output_ext(info: InputFile, video_mode: str, video_codec: str, audio_codec: str) -> str:
    source = info.info
    family = _container_family(source)
    if source.has_video:
        if video_mode == "copy":
            if family in {"mp4", "mkv"}:
                return family
            return "mkv"
        if video_codec == "libx264" or video_codec == "libx265":
            # 保持源容器优先；AVI/TS 等不适合承载新编码时改 MKV。
            return "mp4" if family == "mp4" else "mkv"
        return "mkv"
    # 纯音频
    if audio_codec == "copy":
        if "mp3" in source.container:
            return "mp3"
        if "flac" in source.container:
            return "flac"
        if "ogg" in source.container:
            return "ogg"
        return "m4a"
    if audio_codec == "flac":
        return "flac"
    return "m4a"


def _scale_dims(width: int, height: int, long_edge: int) -> tuple[int, int] | None:
    longest = max(width, height)
    if longest <= long_edge or longest <= 0:
        return None
    factor = long_edge / longest
    target_w = max(2, int(round(width * factor / 2) * 2))
    target_h = max(2, int(round(height * factor / 2) * 2))
    return target_w, target_h


def build_job(
    input_file: InputFile,
    preset: dict[str, Any],
    config: dict[str, Any],
    *,
    scale_label: str,
    target_bitrate_kbps: int | None,
    output_dir: Path,
    index: int,
) -> Job:
    info = input_file.info
    preset_id = str(preset["id"])
    video = preset.get("video") or {}
    video_codec = str(video.get("codec", "libx264"))
    target_bitrate = target_bitrate_kbps
    video_mode = "copy" if not info.has_video else str(video.get("mode", "crf"))
    if info.has_video and info.video_codecs and info.video_codecs[0] in (video.get("copy_source_codecs") or []):
        video_mode = "copy"
        video_codec = info.video_codecs[0]
    if target_bitrate is not None and video_mode != "copy":
        video_mode = "bitrate"

    # 先按视频编码选择容器，再决定音频是否能复制。
    provisional_ext = choose_output_ext(input_file, video_mode, "libx264" if video_codec.startswith("libx") else video_codec, "aac")
    audio_codec, audio_reason = _audio_plan(preset, info, provisional_ext, audio_only=not info.has_video)
    extension = choose_output_ext(
        input_file,
        video_mode,
        "libx264" if video_codec.startswith("libx") else video_codec,
        audio_codec,
    )
    # FLAC 不适合塞进 MP4/M4A；视频改 MKV，纯音频改 FLAC，保持“无损转 FLAC”语义。
    if audio_codec == "flac" and extension in {"mp4", "m4a"}:
        extension = "mkv" if info.has_video else "flac"
    stem = re.sub(r"[^0-9A-Za-z._\-\u4e00-\u9fff]+", "_", input_file.path.stem)[:80]
    variant = scale_label if scale_label != "original" else "orig"
    if target_bitrate:
        variant += f"-{target_bitrate}k"
    output = output_dir / f"{index:03d}_{preset_id}_{stem}_{variant}.{extension}"

    argv = [
        "ffmpeg", "-hide_banner", "-nostdin", "-y",
        "-i", str(input_file.path),
        "-map", "0:v:0?", "-map", "0:a?",
    ]
    if info.has_video and video_mode == "copy":
        argv += ["-c:v", "copy"]
    elif info.has_video:
        argv += ["-c:v", video_codec]
        if video_mode == "bitrate":
            argv += [
                "-b:v", f"{target_bitrate}k",
                "-maxrate", f"{target_bitrate}k",
                "-bufsize", f"{target_bitrate * 2}k",
            ]
        else:
            argv += ["-crf", str(video.get("crf", 23))]
        if video_codec == "libx265":
            argv += ["-x265-params", "log-level=error"]
        argv += ["-preset", str(video.get("preset", "medium"))]

    scale_long_edge = None
    if scale_label != "original":
        scale_long_edge = int((config.get("scale_ladder_long_edge") or {}).get(scale_label) or 0)
    if scale_long_edge and info.has_video and video_mode != "copy":
        dims = _scale_dims(info.width, info.height, scale_long_edge)
        if dims:
            argv += ["-vf", f"scale={dims[0]}:{dims[1]}:flags=lanczos"]

    if audio_codec == "copy":
        argv += ["-c:a", "copy"]
    elif audio_codec == "flac":
        argv += ["-c:a", "flac"]
    elif audio_codec == "aac" and info.has_audio:
        argv += ["-c:a", "aac"]
        for stream_index, channels in enumerate(info.channels or [2]):
            argv += [f"-b:a:{stream_index}", f"{_audio_bitrate(preset, channels)}k"]

    if extension in {"mp4", "m4a"}:
        argv += ["-movflags", "+faststart"]
    argv += ["-progress", "pipe:1", "-nostats", str(output)]
    return Job(
        input=input_file,
        preset_id=preset_id,
        preset_label=str(preset.get("label", preset_id)),
        scale_label=scale_label,
        target_bitrate_kbps=target_bitrate,
        output=output,
        argv=argv,
        video_mode=video_mode,
        video_codec=video_codec,
        audio_codec=audio_codec,
        container=extension,
        note=audio_reason,
    )


def build_jobs(
    inputs: list[InputFile],
    config: dict[str, Any],
    *,
    preset_ids: set[str] | None,
    ladders: bool,
    output_dir: Path,
) -> list[Job]:
    presets = _preset_map(config)
    selected = [preset for preset_id, preset in presets.items() if not preset_ids or preset_id in preset_ids]
    if not selected:
        raise ToolError(f"没有匹配的预设：{sorted(preset_ids or [])}")
    jobs: list[Job] = []
    index = 0
    for input_file in inputs:
        for preset in selected:
            index += 1
            jobs.append(
                build_job(
                    input_file,
                    preset,
                    config,
                    scale_label="original",
                    target_bitrate_kbps=None,
                    output_dir=output_dir,
                    index=index,
                )
            )
        if ladders and input_file.info.has_video and not input_file.info.hdr:
            ladder_variants = [("1080p", None), ("original", 5000), ("720p", 2000)]
            for scale_label, bitrate in ladder_variants:
                if scale_label != "original" and input_file.info.height <= (int((config.get("scale_ladder_long_edge") or {}).get(scale_label) or 0)):
                    continue
                index += 1
                jobs.append(
                    build_job(
                        input_file,
                        selected[0],
                        config,
                        scale_label=scale_label,
                        target_bitrate_kbps=bitrate,
                        output_dir=output_dir,
                        index=index,
                    )
                )
    return jobs


def load_inputs(
    paths: list[str],
    manifest_path: str | None,
    *,
    limit: int | None,
    max_duration: float | None,
) -> list[InputFile]:
    candidates: list[Path] = []
    if manifest_path:
        manifest = load_json(expand_path(manifest_path))
        base_root = Path(manifest.get("base_root") or manifest.get("dest_root") or "")
        for entry in manifest.get("entries") or []:
            if entry.get("error"):
                continue
            path = base_root / entry["relative_path"]
            if path.is_file():
                candidates.append(path)
    for raw in paths:
        path = expand_path(raw)
        if path.is_dir():
            for current, dirs, files in os.walk(path, followlinks=False):
                dirs[:] = sorted(d for d in dirs if d not in {".git", ".SlimeWorks"})
                candidates.extend(Path(current) / name for name in sorted(files))
        elif path.is_file():
            candidates.append(path)
        else:
            raise ToolError(f"校准输入不存在：{path}")

    inputs: list[InputFile] = []
    seen = set()
    for path in candidates:
        key = str(path.resolve())
        if key in seen:
            continue
        seen.add(key)
        try:
            info = classify(path)
        except (ProbeError, OSError):
            continue
        if info.kind not in {"video", "audio"}:
            continue
        if max_duration and info.duration > max_duration:
            continue
        inputs.append(InputFile(path=path, info=info, label=path.name))
        if limit and len(inputs) >= limit:
            break
    if not inputs:
        raise ToolError("没有可校准的音视频输入")
    return inputs


def run_encode(job: Job, log_dir: Path, timeout: int) -> dict[str, Any]:
    ensure_dir(job.output.parent)
    ensure_dir(log_dir)
    log_path = log_dir / f"{job.output.stem}.stderr.log"
    start = time.monotonic()
    stdout = ""
    returncode = -1
    error = ""
    with log_path.open("w", encoding="utf-8") as error_handle:
        try:
            process = subprocess.Popen(
                job.argv,
                stdout=subprocess.PIPE,
                stderr=error_handle,
                text=True,
                start_new_session=True,
            )
        except OSError as exc:
            return {"status": "failed", "error": f"无法启动 ffmpeg：{exc}", "wall_seconds": 0.0}
        try:
            stdout, _ = process.communicate(timeout=max(1, timeout))
            returncode = process.returncode
        except subprocess.TimeoutExpired:
            error = f"编码超时（{timeout}s），已结束进程组"
            try:
                os.killpg(process.pid, signal.SIGKILL)
            except OSError:
                pass
            process.communicate(timeout=10)
            returncode = -9
    wall = time.monotonic() - start
    progress = [line for line in stdout.splitlines() if "=" in line]
    tail = ""
    if log_path.exists():
        lines = log_path.read_text(encoding="utf-8", errors="replace").strip().splitlines()
        tail = " | ".join(lines[-5:])
    if returncode != 0:
        return {
            "status": "failed",
            "error": error or f"ffmpeg 退出码 {returncode}：{tail}",
            "wall_seconds": wall,
            "progress_samples": len(progress),
        }
    return {
        "status": "ok",
        "wall_seconds": wall,
        "progress_samples": len(progress),
        "last_progress": progress[-8:],
    }


def _run_metric(
    argv: list[str],
    log_path: Path,
    pattern: re.Pattern[str],
    *,
    cwd: Path | None = None,
) -> tuple[float | None, str]:
    try:
        result = run_cmd(argv, timeout=1800, check=False, cwd=cwd)
    except ToolError as error:
        return None, str(error)
    text = (result.stderr or "") + "\n" + (result.stdout or "")
    match = pattern.search(text)
    if result.returncode != 0 or not match:
        tail = " | ".join(text.strip().splitlines()[-3:])
        log_path.write_text(text, encoding="utf-8")
        return None, tail or f"退出码 {result.returncode}"
    return float(match.group(1)), ""


def measure_metrics(output: Path, reference: Path, out_info: MediaInfo, metric_dir: Path) -> dict[str, Any]:
    """在输出分辨率上与源比较 SSIM/PSNR/VMAF；缺失滤镜明确记录而不是造假。"""
    result: dict[str, Any] = {"ssim": None, "psnr": None, "vmaf": None, "notes": []}
    if not out_info.has_video or out_info.width <= 0 or out_info.height <= 0:
        result["notes"].append("输出无视频流，跳过画质指标")
        return result
    ensure_dir(metric_dir)
    width, height = out_info.width - out_info.width % 2, out_info.height - out_info.height % 2
    base_filter = (
        f"[0:v]setpts=PTS-STARTPTS,scale={width}:{height}:flags=bicubic[d];"
        f"[1:v]setpts=PTS-STARTPTS,scale={width}:{height}:flags=bicubic[r];"
    )
    filters = ffmpeg_filters()

    if "ssim" in filters:
        argv = [
            "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "info",
            "-i", str(output), "-i", str(reference),
            "-lavfi", base_filter + "[d][r]ssim", "-f", "null", "-",
        ]
        value, error = _run_metric(argv, metric_dir / "ssim.log", re.compile(r"All:([0-9.]+)"))
        result["ssim"] = value
        if error:
            result["notes"].append(f"SSIM 失败：{error}")
    else:
        result["notes"].append("FFmpeg 无 ssim 滤镜")

    if "psnr" in filters:
        argv = [
            "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "info",
            "-i", str(output), "-i", str(reference),
            "-lavfi", base_filter + "[d][r]psnr", "-f", "null", "-",
        ]
        value, error = _run_metric(argv, metric_dir / "psnr.log", re.compile(r"average:([0-9.]+)"))
        result["psnr"] = value
        if error:
            result["notes"].append(f"PSNR 失败：{error}")
    else:
        result["notes"].append("FFmpeg 无 psnr 滤镜")

    if "libvmaf" in filters:
        vmaf_log = metric_dir / "vmaf.json"
        argv = [
            "ffmpeg", "-hide_banner", "-nostdin", "-loglevel", "error",
            "-i", str(output), "-i", str(reference),
            "-lavfi", base_filter + "[d][r]libvmaf=log_fmt=json:log_path=vmaf.json",
            "-f", "null", "-",
        ]
        value, error = _run_metric(
            argv,
            metric_dir / "vmaf.log",
            re.compile(r"VMAF score:\s*([0-9.]+)"),
            cwd=metric_dir,
        )
        if value is not None:
            result["vmaf"] = value
        elif vmaf_log.exists():
            try:
                payload = json.loads(vmaf_log.read_text(encoding="utf-8"))
                result["vmaf"] = float(payload["pooled_metrics"]["vmaf"]["mean"])
            except (KeyError, ValueError, json.JSONDecodeError):
                result["notes"].append(f"VMAF 日志解析失败：{error}")
        else:
            result["notes"].append(f"VMAF 失败：{error}")
    else:
        result["notes"].append("FFmpeg 无 libvmaf 滤镜，未计算 VMAF")
    return result


def _summary_table(results: list[dict[str, Any]]) -> str:
    lines = [
        "| 预设 | 任务数 | 平均节省率 | 平均 SSIM | 平均 VMAF | 中位速度 | 无收益数 |",
        "|---|---:|---:|---:|---:|---:|---:|",
    ]
    presets = sorted({str(item["preset"]) for item in results})
    for preset in presets:
        subset = [item for item in results if item["preset"] == preset and item["status"] == "ok"]
        if not subset:
            lines.append(f"| {preset} | 0 | — | — | — | — | — |")
            continue
        savings = [item["savings_pct"] for item in subset]
        ssims = [item["ssim"] for item in subset if item.get("ssim") is not None]
        vmafs = [item["vmaf"] for item in subset if item.get("vmaf") is not None]
        speeds = sorted(item["speed"] for item in subset)
        median_speed = speeds[len(speeds) // 2]
        grew = sum(1 for item in subset if item["grew"])
        lines.append(
            f"| {preset} | {len(subset)} | {sum(savings)/len(savings):.2f}% | "
            f"{f'{sum(ssims)/len(ssims):.4f}' if ssims else '—'} | "
            f"{f'{sum(vmafs)/len(vmafs):.2f}' if vmafs else '—'} | "
            f"{median_speed:.2f}x | {grew} |"
        )
    return "\n".join(lines)


def _detail_table(results: list[dict[str, Any]]) -> str:
    lines = [
        "| 输入 | 预设 | 尺寸/码率 | 模式 | 输出容器 | 源体积 | 新体积 | 节省率 | 视频码率 | 音频码率 | 速度 | SSIM | VMAF | 状态 |",
        "|---|---|---|---|---|---:|---:|---:|---|---|---|---:|---:|---|",
    ]
    for item in results:
        audio = "/".join(str(value) for value in item.get("output_audio_bitrates") or []) or "—"
        video = f"{item['output_video_bitrate']//1000} kbps" if item.get("output_video_bitrate") else "—"
        variant = item.get("scale") or "original"
        if item.get("target_bitrate_kbps"):
            variant += f"/{item['target_bitrate_kbps']}k"
        lines.append(
            f"| {Path(item['input']).name} | {item['preset']} | {variant} | {item['video_mode']} | "
            f"{item['output_container']} | {human_size(item['source_size'])} | {human_size(item['output_size'])} | "
            f"{item['savings_pct']:.2f}% | {video} | {audio} | {item['speed']:.2f}x | "
            f"{item['ssim'] if item.get('ssim') is not None else '—'} | "
            f"{item['vmaf'] if item.get('vmaf') is not None else '—'} | {item['status']} |"
        )
    return "\n".join(lines)


def _failure_table(results: list[dict[str, Any]]) -> str:
    failures = [item for item in results if item["status"] != "ok"]
    if not failures:
        return "无失败任务。"
    lines = ["| 输入 | 预设 | 状态 | 错误 |", "|---|---|---|---|"]
    for item in failures:
        error = str(item.get("error", "")).replace("|", "\\|")
        lines.append(f"| {Path(item['input']).name} | {item['preset']} | {item['status']} | {error} |")
    return "\n".join(lines)


def _write_csv(path: Path, results: list[dict[str, Any]]) -> None:
    fields = [
        "input", "preset", "scale", "target_bitrate_kbps", "video_mode", "video_codec",
        "audio_codec", "output_container", "source_size", "output_size", "savings_pct",
        "source_video_bitrate", "output_video_bitrate", "output_audio_bitrates",
        "wall_seconds", "speed", "ssim", "psnr", "vmaf", "status", "error",
    ]
    with path.open("w", encoding="utf-8", newline="") as handle:
        writer = csv.DictWriter(handle, fieldnames=fields, extrasaction="ignore")
        writer.writeheader()
        for item in results:
            row = dict(item)
            row["output_audio_bitrates"] = "/".join(str(value) for value in item.get("output_audio_bitrates") or [])
            writer.writerow(row)


def calibrate(
    inputs: list[InputFile],
    config: dict[str, Any],
    work_dir: Path,
    *,
    preset_ids: set[str] | None = None,
    ladders: bool = False,
    timeout: int = 1800,
    hash_source: bool = False,
    dry_run: bool = False,
    source_root: Path | None = None,
) -> dict[str, Any]:
    output_dir = ensure_dir(work_dir / "outputs")
    log_dir = ensure_dir(work_dir / "logs")
    metric_dir = ensure_dir(work_dir / "metrics")
    if source_root is not None:
        assert_output_root(work_dir, source_root)

    jobs = build_jobs(inputs, config, preset_ids=preset_ids, ladders=ladders, output_dir=output_dir)
    plan = [
        {
            "input": str(job.input.path),
            "preset": job.preset_id,
            "scale": job.scale_label,
            "target_bitrate_kbps": job.target_bitrate_kbps,
            "output": str(job.output),
            "video_mode": job.video_mode,
            "audio_note": job.note,
            "argv": job.argv,
        }
        for job in jobs
    ]
    write_json(work_dir / "plan.json", {"schema": 1, "created_at": now_iso(), "jobs": plan})
    if dry_run:
        for item in plan:
            print(" ".join(item["argv"]))
        return {"dry_run": True, "jobs": plan}

    before = {}
    for input_file in inputs:
        stat = input_file.path.stat()
        before[str(input_file.path)] = {
            "size": stat.st_size,
            "mtime_ns": stat.st_mtime_ns,
            "sha256": sha256_file(input_file.path) if hash_source else None,
        }

    results: list[dict[str, Any]] = []
    for index, job in enumerate(jobs, 1):
        print(f"[{index}/{len(jobs)}] {job.preset_id} <- {job.input.path.name} ({job.scale_label})")
        run = run_encode(job, log_dir, timeout)
        record: dict[str, Any] = {
            "input": str(job.input.path),
            "preset": job.preset_id,
            "preset_label": job.preset_label,
            "scale": job.scale_label,
            "target_bitrate_kbps": job.target_bitrate_kbps,
            "video_mode": job.video_mode,
            "video_codec": job.video_codec,
            "audio_codec": job.audio_codec,
            "output_container": job.container,
            "source_size": job.input.info.size_bytes,
            "output_size": 0,
            "savings_bytes": 0,
            "savings_pct": 0.0,
            "grew": False,
            "source_video_bitrate": job.input.info.video_bitrate,
            "output_video_bitrate": 0,
            "output_audio_bitrates": [],
            "source_duration": round(job.input.info.duration, 3),
            "output_duration": 0.0,
            "wall_seconds": round(float(run.get("wall_seconds", 0.0)), 3),
            "speed": 0.0,
            "ssim": None,
            "psnr": None,
            "vmaf": None,
            "metrics_note": "",
            "status": run.get("status", "failed"),
            "error": run.get("error", ""),
            "argv": job.argv,
        }
        if run.get("status") == "ok" and job.output.is_file():
            try:
                out_info = classify(job.output)
            except (ProbeError, OSError) as error:
                record["status"] = "failed"
                record["error"] = f"输出探测失败：{error}"
            else:
                record["output_size"] = out_info.size_bytes
                record["savings_bytes"] = record["source_size"] - out_info.size_bytes
                record["savings_pct"] = (
                    record["savings_bytes"] / record["source_size"] * 100 if record["source_size"] else 0.0
                )
                record["grew"] = out_info.size_bytes >= record["source_size"]
                record["output_video_bitrate"] = out_info.video_bitrate
                record["output_audio_bitrates"] = out_info.audio_bitrates
                record["output_duration"] = round(out_info.duration, 3)
                record["output_probe"] = out_info.to_summary()
                if out_info.kind != job.input.info.kind:
                    record["status"] = "failed"
                    record["error"] = f"输出类型变化：{job.input.info.kind} -> {out_info.kind}"
                if record["wall_seconds"] > 0:
                    record["speed"] = (out_info.duration or job.input.info.duration) / record["wall_seconds"]
                metrics = measure_metrics(job.output, job.input.path, out_info, metric_dir / job.output.stem)
                record.update(
                    {
                        "ssim": metrics.get("ssim"),
                        "psnr": metrics.get("psnr"),
                        "vmaf": metrics.get("vmaf"),
                        "metrics_note": "；".join(metrics.get("notes") or []),
                    }
                )
        if record["status"] != "ok":
            print(f"    -> {record['status']}：{record['error']}")
        else:
            print(f"    -> 节省 {record['savings_pct']:.2f}%，速度 {record['speed']:.2f}x")
        results.append(record)

    source_problems = []
    for input_file in inputs:
        key = str(input_file.path)
        stat = input_file.path.stat()
        old = before[key]
        if stat.st_size != old["size"] or stat.st_mtime_ns != old["mtime_ns"]:
            source_problems.append(f"{key} 的大小/mtime 变化")
        if hash_source and sha256_file(input_file.path) != old["sha256"]:
            source_problems.append(f"{key} 的内容哈希变化")
    if source_problems:
        for problem in source_problems:
            print(f"来源安全告警：{problem}")

    state = git_state()
    filters = ffmpeg_filters()
    vmaf_status = "可用" if "libvmaf" in filters else "不可用（本机 FFmpeg 未编译 libvmaf；报告中的 VMAF 为 —）"
    output_count = len({str(item["input"]) for item in results})
    values = {
        "GENERATED_AT": now_iso(),
        "COMMIT": state["commit"] + ("（工作区有未提交改动）" if state["dirty"] else ""),
        "FFMPEG_VERSION": tool_version("ffmpeg"),
        "RULES_VERSION": str(config.get("rules_version_candidate", "unknown")),
        "SAMPLE_MODE": "合成 fixture / 测试副本" if source_root is None else f"测试副本（来源：{source_root}）",
        "INPUT_COUNT": str(output_count),
        "VMAF_STATUS": vmaf_status,
        "ARTIFACT_DIR": str(work_dir),
        "SUMMARY_TABLE": _summary_table(results),
        "DETAIL_TABLE": _detail_table(results),
        "FAILURE_TABLE": _failure_table(results),
        "NOTES": (
            "本报告由 `tests/compression` 的候选矩阵自动生成。"
            "合成 fixture 只验证流程和指标管线，不代表真实画质结论；"
            "真实样本结论必须人工复核 HDR、音画同步、字幕和主观画质后再定稿。"
            + ("" if not source_problems else " 来源安全告警：" + "；".join(source_problems))
        ),
    }
    template = TEMPLATE.read_text(encoding="utf-8")
    rendered, unresolved = render_template(template, values)
    if unresolved:
        raise ToolError("校准报告模板存在未替换占位符：" + "、".join(unresolved))
    write_text(work_dir / "calibration-report.md", rendered)
    write_json(
        work_dir / "results.json",
        {
            "schema": 1,
            "created_at": now_iso(),
            "config": config,
            "environment": {"ffmpeg": tool_version("ffmpeg"), "git": state, "filters_available": sorted(filters)},
            "source_problems": source_problems,
            "results": results,
        },
    )
    _write_csv(work_dir / "results.csv", results)
    print(f"报告：{work_dir / 'calibration-report.md'}")
    print(f"结果：{work_dir / 'results.json'}")
    return {
        "report": str(work_dir / "calibration-report.md"),
        "results": str(work_dir / "results.json"),
        "source_problems": source_problems,
        "jobs": len(results),
        "failed": sum(1 for item in results if item["status"] != "ok"),
    }
